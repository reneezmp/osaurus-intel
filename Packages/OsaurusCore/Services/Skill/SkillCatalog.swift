//
//  SkillCatalog.swift
//  osaurus
//
//  Intel's adaptation of upstream #3761's skills catalog. Upstream reads
//  public GitHub collections on device and trusts whatever a collection's
//  `SKILL.md` folders hold. Intel never installs unverified content, so the
//  catalog here is one signed index instead:
//
//  - The index (`skill-catalog.json`) and its minisign signature are published
//    by the app's owner next to the signed plugin specs. It is read only after
//    the signature checks out against the public key bundled with the app
//    (`SkillCatalogTrust`); a missing key or a bad signature means no catalog.
//  - Each entry pins a 40-hex commit and the SHA-256 of that skill's
//    `SKILL.md`. An add downloads exactly that file from that commit and
//    refuses anything whose digest differs.
//  - Only single-file, text-only skills are listed. Intel has no sandbox for
//    skill scripts, so an entry that ships code is never added.
//

import CryptoKit
import Foundation
import OsaurusRepository

// MARK: - Entries

public struct SkillCatalogEntry: Codable, Identifiable, Hashable, Sendable {
    /// Collection repository, `owner/repo`.
    public var repo: String
    /// Skill folder inside the repository.
    public var path: String
    public var name: String
    public var summary: String
    public var category: String?
    public var publisher: String
    public var license: String?
    public var keywords: [String]
    /// The skill ships scripts or other files besides `SKILL.md`. Intel never
    /// adds these (no sandbox for them).
    public var runsCode: Bool
    /// Full commit the digest was taken at.
    public var commit: String
    /// SHA-256 (hex) of the skill's `SKILL.md` at `commit`.
    public var sha256: String

    public var id: String { "\(repo.lowercased())/\(path)" }

    public init(
        repo: String, path: String, name: String, summary: String, category: String? = nil,
        publisher: String, license: String? = nil, keywords: [String] = [], runsCode: Bool = false,
        commit: String, sha256: String
    ) {
        self.repo = repo
        self.path = path
        self.name = name
        self.summary = summary
        self.category = category
        self.publisher = publisher
        self.license = license
        self.keywords = keywords
        self.runsCode = runsCode
        self.commit = commit
        self.sha256 = sha256
    }

    public var githubURL: URL? {
        URL(string: "https://github.com/\(repo)/tree/\(commit)/\(path)")
    }

    /// The only place an add downloads from. Nil when the entry's repo, path,
    /// or commit is not in the plain shape the signed index is allowed to use.
    public var skillFileURL: URL? {
        guard SkillCatalogValidation.isRepo(repo), SkillCatalogValidation.isCommit(commit),
            SkillCatalogValidation.isRelativePath(path)
        else { return nil }
        return URL(string: "https://raw.githubusercontent.com/\(repo)/\(commit)/\(path)/SKILL.md")
    }

    /// Whether the entry can be added at all on this build.
    public var isAddable: Bool {
        !runsCode && skillFileURL != nil && SkillCatalogValidation.isDigest(sha256)
    }
}

/// The signed document.
struct SkillCatalogIndex: Codable, Sendable {
    static let supportedVersion = 1
    var version: Int
    var generatedAt: String?
    var entries: [SkillCatalogEntry]
}

enum SkillCatalogValidation {
    static func isRepo(_ value: String) -> Bool {
        value.range(of: #"^[A-Za-z0-9_.-]{1,100}/[A-Za-z0-9_.-]{1,100}$"#, options: .regularExpression) != nil
            && !value.contains("..")
    }

    static func isCommit(_ value: String) -> Bool {
        value.range(of: #"^[0-9a-f]{40}$"#, options: .regularExpression) != nil
    }

    static func isDigest(_ value: String) -> Bool {
        value.range(of: #"^[0-9a-f]{64}$"#, options: .regularExpression) != nil
    }

    /// A folder path made of plain segments: no `..`, no leading slash.
    static func isRelativePath(_ value: String) -> Bool {
        guard !value.isEmpty, value.count <= 300, !value.hasPrefix("/"), !value.hasSuffix("/") else { return false }
        return value.split(separator: "/", omittingEmptySubsequences: false).allSatisfy { segment in
            !segment.isEmpty && segment != "." && segment != ".."
                && String(segment).range(of: #"^[A-Za-z0-9_.-]+$"#, options: .regularExpression) != nil
        }
    }
}

// MARK: - Trust

/// Where the signed index lives and which key may sign it. Bundled with the
/// app (`Resources/SkillCatalog/skill-catalog-trust.json`); the key stays
/// empty until the owner publishes a first signed index, and the catalog is
/// off while it is.
struct SkillCatalogTrust: Codable, Sendable, Equatable {
    var indexURL: String
    var signatureURL: String
    var minisignPublicKey: String

    static let resourceName = "skill-catalog-trust"

    var isConfigured: Bool {
        !minisignPublicKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && Self.isAllowedHost(indexURL) && Self.isAllowedHost(signatureURL)
    }

    /// Both documents come from GitHub over HTTPS only.
    static func isAllowedHost(_ urlString: String) -> Bool {
        guard let url = URL(string: urlString), url.scheme == "https",
            let host = url.host?.lowercased()
        else { return false }
        return host == "raw.githubusercontent.com"
    }

    static func load(bundle: Bundle = .module) -> SkillCatalogTrust {
        let empty = SkillCatalogTrust(indexURL: "", signatureURL: "", minisignPublicKey: "")
        let url =
            bundle.url(forResource: resourceName, withExtension: "json", subdirectory: "SkillCatalog")
            ?? bundle.url(forResource: resourceName, withExtension: "json")
        guard let url, let data = try? Data(contentsOf: url),
            let trust = try? JSONDecoder().decode(SkillCatalogTrust.self, from: data)
        else { return empty }
        return trust
    }

    /// Check `signature` over `data`, then decode. Throws unless both pass.
    func verifiedIndex(data: Data, signature: String) throws -> SkillCatalogIndex {
        guard isConfigured else { throw SkillCatalogError.notConfigured }
        let valid: Bool
        do {
            valid = try MinisignVerifier.verify(publicKey: minisignPublicKey, signature: signature, data: data)
        } catch {
            throw SkillCatalogError.badSignature
        }
        guard valid else { throw SkillCatalogError.badSignature }
        guard let index = try? JSONDecoder().decode(SkillCatalogIndex.self, from: data),
            index.version == SkillCatalogIndex.supportedVersion
        else { throw SkillCatalogError.unreadableIndex }
        return index
    }
}

// MARK: - Errors

public enum SkillCatalogError: LocalizedError, Equatable {
    case notConfigured
    case badSignature
    case unreadableIndex
    case notInCatalog
    case notAddable(String)
    case digestMismatch(String)
    case tooLarge
    case download(String)
    case unreadableSkill(String)
    case nameTaken(String)

    public var errorDescription: String? {
        switch self {
        case .notConfigured:
            return L("The skill catalog is not set up in this build.")
        case .badSignature:
            return L("The skill catalog's signature could not be verified, so it was not used.")
        case .unreadableIndex:
            return L("The skill catalog could not be read.")
        case .notInCatalog:
            return L("This skill is no longer in the catalog.")
        case .notAddable(let name):
            return L("\(name) cannot be added here because it includes code or files Osaurus cannot check.")
        case .digestMismatch(let name):
            return L("\(name) did not match the checked copy in the catalog, so it was not added.")
        case .tooLarge:
            return L("The skill file is larger than Osaurus allows.")
        case .download(let detail):
            return L("The skill could not be downloaded: \(detail)")
        case .unreadableSkill(let name):
            return L("\(name) is not a valid skill file.")
        case .nameTaken(let name):
            return L("A skill named \(name) already exists, so the catalog copy was not added.")
        }
    }
}

// MARK: - Store

/// Where the catalog keeps its switch, the last verified index, and the
/// record of what it added.
enum SkillCatalogStore {
    struct Settings: Codable, Equatable {
        /// Lets agents find catalog skills and ask to add them. Off by
        /// default on Intel.
        var agentSuggestions = false
    }

    /// A skill the catalog added, so it can be told apart from one the person
    /// made or imported by hand.
    struct InstalledRecord: Codable, Equatable {
        var entryId: String
        var skillId: UUID
        var commit: String
        var sha256: String
    }

    static func directory() -> URL {
        OsaurusPaths.skills().appendingPathComponent("catalog", isDirectory: true)
    }

    private static var settingsURL: URL { directory().appendingPathComponent("settings.json") }
    private static var installedURL: URL { directory().appendingPathComponent("installed.json") }
    static var indexURL: URL { directory().appendingPathComponent("index.json") }
    static var signatureURL: URL { directory().appendingPathComponent("index.minisig") }

    static func loadSettings() -> Settings {
        guard let data = try? Data(contentsOf: settingsURL),
            let settings = try? JSONDecoder().decode(Settings.self, from: data)
        else { return Settings() }
        return settings
    }

    static func saveSettings(_ settings: Settings) {
        write(try? JSONEncoder().encode(settings), to: settingsURL)
    }

    static func loadInstalled() -> [InstalledRecord] {
        guard let data = try? Data(contentsOf: installedURL),
            let records = try? JSONDecoder().decode([InstalledRecord].self, from: data)
        else { return [] }
        return records
    }

    static func saveInstalled(_ records: [InstalledRecord]) {
        write(try? JSONEncoder().encode(records), to: installedURL)
    }

    /// The raw signed bytes are cached, not a parsed copy, so every load
    /// verifies again and a tampered cache file is simply ignored.
    static func saveSignedIndex(data: Data, signature: String) {
        write(data, to: indexURL)
        write(signature.data(using: .utf8), to: signatureURL)
    }

    static func loadSignedIndex() -> (data: Data, signature: String)? {
        guard let data = try? Data(contentsOf: indexURL),
            let signature = try? String(contentsOf: signatureURL, encoding: .utf8)
        else { return nil }
        return (data, signature)
    }

    private static func write(_ data: Data?, to url: URL) {
        guard let data else { return }
        try? FileManager.default.createDirectory(at: directory(), withIntermediateDirectories: true)
        try? data.write(to: url, options: .atomic)
    }
}

// MARK: - Search

enum SkillCatalogSearch {
    /// Loose on-device match for an agent's sentence-shaped query: filler
    /// words are ignored and most of the remaining terms must hit.
    static func search(_ query: String, in entries: [SkillCatalogEntry], limit: Int) -> [SkillCatalogEntry] {
        let terms = Set(CapabilitySearch.tokens(query))
        guard !terms.isEmpty, limit > 0 else { return [] }
        let needed = max(1, Int((Double(terms.count) * 0.5).rounded(.up)))
        let scored: [(entry: SkillCatalogEntry, score: Double)] = entries.compactMap { entry in
            let nameTokens = Set(CapabilitySearch.tokens(entry.name))
            let keywordTokens = Set(entry.keywords.flatMap(CapabilitySearch.tokens))
            let bodyTokens = Set(CapabilitySearch.tokens("\(entry.summary) \(entry.category ?? "")"))
            var hits = 0
            var score = 0.0
            for term in terms {
                if nameTokens.contains(term) {
                    hits += 1
                    score += 3
                } else if keywordTokens.contains(term) {
                    hits += 1
                    score += 2
                } else if bodyTokens.contains(term) {
                    hits += 1
                    score += 1
                }
            }
            return hits >= needed ? (entry, score) : nil
        }
        return
            scored
            .sorted {
                $0.score != $1.score
                    ? $0.score > $1.score
                    : $0.entry.name.localizedCaseInsensitiveCompare($1.entry.name) == .orderedAscending
            }
            .prefix(limit)
            .map(\.entry)
    }
}
