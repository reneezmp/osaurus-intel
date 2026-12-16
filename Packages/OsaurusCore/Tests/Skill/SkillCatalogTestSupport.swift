//
//  SkillCatalogTestSupport.swift
//  OsaurusCoreTests
//
//  Fixtures for the signed skill catalog tests (#3761): an in-memory
//  minisign key pair, a signed index builder, and a transport that never
//  touches the network.
//

import CryptoKit
import Foundation

@testable import OsaurusCore

/// Serves canned bytes by URL and records every request. Anything not
/// canned fails, so a test can never reach a real server.
final class MockSkillCatalogTransport: SkillCatalogTransport, @unchecked Sendable {
    private let lock = NSLock()
    private var responses: [URL: Data] = [:]
    private var requested: [URL] = []

    func set(_ url: URL, _ data: Data) {
        lock.lock()
        defer { lock.unlock() }
        responses[url] = data
    }

    var requests: [URL] {
        lock.lock()
        defer { lock.unlock() }
        return requested
    }

    private func record(_ url: URL) -> Data? {
        lock.lock()
        defer { lock.unlock() }
        requested.append(url)
        return responses[url]
    }

    func data(from url: URL, maxBytes: Int) async throws -> Data {
        let data = record(url)
        guard let data else { throw SkillCatalogError.download("no canned response") }
        guard data.count <= maxBytes else { throw SkillCatalogError.tooLarge }
        return data
    }
}

struct SkillCatalogFixture {
    static let indexURL = "https://raw.githubusercontent.com/example/catalog/main/skill-catalog.json"
    static let signatureURL = "https://raw.githubusercontent.com/example/catalog/main/skill-catalog.json.minisig"

    let privateKey = Curve25519.Signing.PrivateKey()
    let keyId = Data([1, 2, 3, 4, 5, 6, 7, 8])

    /// Minisign public key text: base64("Ed" + key id + key).
    var publicKeyText: String {
        (Data([0x45, 0x64]) + keyId + privateKey.publicKey.rawRepresentation).base64EncodedString()
    }

    var trust: SkillCatalogTrust {
        SkillCatalogTrust(
            indexURL: Self.indexURL, signatureURL: Self.signatureURL, minisignPublicKey: publicKeyText)
    }

    func signature(for data: Data, key: Curve25519.Signing.PrivateKey? = nil) -> String {
        let signer = key ?? privateKey
        let sig = try! signer.signature(for: data)
        let line = (Data([0x45, 0x64]) + keyId + sig).base64EncodedString()
        return "untrusted comment: test\n\(line)\n"
    }

    static let invoiceMarkdown = """
        ---
        name: invoice-auditor
        description: Audit vendor invoices against purchase orders
        ---

        # Invoice Auditor

        Compare each invoice total with its purchase order and list the differences.
        """

    static let commit = String(repeating: "a", count: 40)

    static func entry(
        path: String = "skills/invoice-auditor", name: String = "Invoice Auditor",
        markdown: String = invoiceMarkdown, runsCode: Bool = false, commit: String = commit
    ) -> SkillCatalogEntry {
        SkillCatalogEntry(
            repo: "example/skills", path: path, name: name,
            summary: "Audit vendor invoices against purchase orders", category: "finance",
            publisher: "Example", license: "MIT", keywords: ["invoice", "audit", "vendor"],
            runsCode: runsCode, commit: commit,
            sha256: SkillCatalogService.sha256Hex(Data(markdown.utf8)))
    }

    func indexData(_ entries: [SkillCatalogEntry]) -> Data {
        try! JSONEncoder().encode(SkillCatalogIndex(version: 1, generatedAt: nil, entries: entries))
    }

    /// A transport serving the signed index for `entries`, plus each
    /// entry's `SKILL.md` text from `files` (by the entry's download URL).
    func transport(entries: [SkillCatalogEntry], files: [String: String] = [:]) -> MockSkillCatalogTransport {
        let transport = MockSkillCatalogTransport()
        let data = indexData(entries)
        transport.set(URL(string: Self.indexURL)!, data)
        transport.set(URL(string: Self.signatureURL)!, Data(signature(for: data).utf8))
        for entry in entries {
            if let url = entry.skillFileURL, let text = files[entry.id] {
                transport.set(url, Data(text.utf8))
            }
        }
        return transport
    }

    /// Runs `body` with a temporary data root and a catalog service wired to
    /// `transport`, then restores everything.
    @MainActor
    static func withCatalog(
        fixture: SkillCatalogFixture,
        transport: MockSkillCatalogTransport,
        suggestionsOn: Bool = true,
        _ body: @MainActor @Sendable (SkillCatalogService) async throws -> Void
    ) async throws {
        try await StoragePathsTestLock.shared.run { @MainActor in
            let root = FileManager.default.temporaryDirectory.appendingPathComponent(
                "osaurus-skill-catalog-\(UUID().uuidString)")
            let previousRoot = OsaurusPaths.overrideRoot
            let previousService = SkillCatalogService.shared
            try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
            OsaurusPaths.overrideRoot = root
            await SkillManager.shared.refresh()
            let service = SkillCatalogService(trust: fixture.trust, transport: transport)
            SkillCatalogService.shared = service
            service.agentSuggestionsEnabled = suggestionsOn

            let result: Result<Void, Error>
            do {
                try await body(service)
                result = .success(())
            } catch {
                result = .failure(error)
            }

            SkillCatalogService.shared = previousService
            OsaurusPaths.overrideRoot = previousRoot
            try? FileManager.default.removeItem(at: root)
            await SkillManager.shared.refresh()
            try result.get()
        }
    }
}
