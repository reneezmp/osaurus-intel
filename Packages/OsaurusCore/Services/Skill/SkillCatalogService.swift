//
//  SkillCatalogService.swift
//  osaurus
//
//  Intel's adaptation of upstream #3761's `SkillCatalogService`: the cached,
//  signature-checked skill index, on-device search for agent suggestions, and
//  the single add path `add_skill` uses. See `SkillCatalog.swift` for what
//  Intel verifies (signed index, pinned commit, SHA-256 per `SKILL.md`).
//

import CryptoKit
import Foundation

/// Fetches bytes for the catalog. Tests supply their own, so no test reaches
/// the network.
protocol SkillCatalogTransport: Sendable {
    func data(from url: URL, maxBytes: Int) async throws -> Data
}

/// HTTPS only, through the app's global proxy setting, capped in size.
struct SkillCatalogURLTransport: SkillCatalogTransport {
    func data(from url: URL, maxBytes: Int) async throws -> Data {
        guard url.scheme == "https", url.host?.lowercased() == "raw.githubusercontent.com" else {
            throw SkillCatalogError.download("only raw.githubusercontent.com over HTTPS is allowed")
        }
        let session = GlobalProxySettings.makeSession(base: .ephemeral)
        defer { session.finishTasksAndInvalidate() }
        var request = URLRequest(url: url)
        request.timeoutInterval = 30
        let (bytes, response) = try await session.bytes(for: request)
        guard let http = response as? HTTPURLResponse, http.statusCode == 200 else {
            throw SkillCatalogError.download("the server did not return the file")
        }
        var data = Data()
        for try await byte in bytes {
            data.append(byte)
            if data.count > maxBytes { throw SkillCatalogError.tooLarge }
        }
        return data
    }
}

@MainActor
public final class SkillCatalogService: ObservableObject {
    public internal(set) static var shared = SkillCatalogService()

    /// Entries of the last verified index.
    @Published public private(set) var entries: [SkillCatalogEntry] = []
    @Published public private(set) var isRefreshing = false
    /// Last refresh failure, in plain words.
    @Published public private(set) var failure: String?
    /// Lets agents find catalog skills in search and ask to add them. Off by
    /// default; an add still asks the person every time.
    @Published public var agentSuggestionsEnabled: Bool {
        didSet {
            guard agentSuggestionsEnabled != settings.agentSuggestions else { return }
            settings.agentSuggestions = agentSuggestionsEnabled
            SkillCatalogStore.saveSettings(settings)
        }
    }

    /// Indexes stay current for this long before a refresh asks again.
    static let refreshInterval: TimeInterval = 6 * 60 * 60
    static let maxIndexBytes = 2_000_000
    static let maxSkillBytes = 256_000

    let trust: SkillCatalogTrust
    private let transport: any SkillCatalogTransport
    private var settings: SkillCatalogStore.Settings
    private var hasLoadedCache = false
    private var lastRefresh: Date?

    init(
        trust: SkillCatalogTrust = .load(),
        transport: any SkillCatalogTransport = SkillCatalogURLTransport()
    ) {
        self.trust = trust
        self.transport = transport
        self.settings = SkillCatalogStore.loadSettings()
        self.agentSuggestionsEnabled = settings.agentSuggestions
    }

    /// False until the build carries the publisher's signing key.
    public var isConfigured: Bool { trust.isConfigured }

    // MARK: - Loading

    /// The cached index, verified again on every load. No network: agent
    /// search uses this so a chat turn never waits on GitHub.
    public func loadCachedIndexes() {
        guard !hasLoadedCache else { return }
        hasLoadedCache = true
        guard let cached = SkillCatalogStore.loadSignedIndex(),
            let index = try? trust.verifiedIndex(data: cached.data, signature: cached.signature)
        else { return }
        entries = index.entries
    }

    /// Forget what was loaded, so the next `loadCachedIndexes` reads the
    /// store again (tests move the storage root).
    func resetLoadedState() {
        hasLoadedCache = false
        entries = []
        lastRefresh = nil
        settings = SkillCatalogStore.loadSettings()
        agentSuggestionsEnabled = settings.agentSuggestions
    }

    /// Download the signed index and keep it only if its signature verifies.
    /// A failure leaves the previous verified index in place.
    public func refresh(force: Bool = false) async {
        loadCachedIndexes()
        guard trust.isConfigured else {
            failure = SkillCatalogError.notConfigured.localizedDescription
            return
        }
        if !force, let lastRefresh, Date().timeIntervalSince(lastRefresh) < Self.refreshInterval { return }
        guard !isRefreshing else { return }
        isRefreshing = true
        defer { isRefreshing = false }
        do {
            guard let indexURL = URL(string: trust.indexURL), let signatureURL = URL(string: trust.signatureURL) else {
                throw SkillCatalogError.notConfigured
            }
            let data = try await transport.data(from: indexURL, maxBytes: Self.maxIndexBytes)
            let signatureData = try await transport.data(from: signatureURL, maxBytes: 4_096)
            guard let signature = String(data: signatureData, encoding: .utf8) else {
                throw SkillCatalogError.badSignature
            }
            let index = try trust.verifiedIndex(data: data, signature: signature)
            SkillCatalogStore.saveSignedIndex(data: data, signature: signature)
            entries = index.entries
            failure = nil
            lastRefresh = Date()
        } catch {
            failure = error.localizedDescription
        }
    }

    // MARK: - Lookup

    public func entry(id: String) -> SkillCatalogEntry? {
        let wanted = id.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return entries.first { $0.id == wanted }
    }

    /// The installed skill the catalog added for `entry`, if it is still
    /// there.
    public func installedSkill(for entry: SkillCatalogEntry) -> Skill? {
        guard let record = SkillCatalogStore.loadInstalled().first(where: { $0.entryId == entry.id }) else {
            return nil
        }
        return SkillManager.shared.skill(for: record.skillId)
    }

    /// Catalog skills not added yet that match any of `queries`, best first.
    /// Empty unless the switch is on and the build is configured.
    public func suggestions(for queries: [String], limit: Int) -> [SkillCatalogEntry] {
        guard agentSuggestionsEnabled, isConfigured, limit > 0 else { return [] }
        loadCachedIndexes()
        let installed = Set(SkillCatalogStore.loadInstalled().map(\.entryId))
        let names = Set(SkillManager.shared.skills.map { Skill.agentSkillsSlug(for: $0.name) })
        let candidates = entries.filter {
            $0.isAddable && !installed.contains($0.id) && !names.contains(Skill.agentSkillsSlug(for: $0.name))
        }
        var best: [String: SkillCatalogEntry] = [:]
        var order: [String] = []
        for query in queries {
            for entry in SkillCatalogSearch.search(query, in: candidates, limit: limit * 3)
            where best[entry.id] == nil {
                best[entry.id] = entry
                order.append(entry.id)
            }
        }
        return order.prefix(limit).compactMap { best[$0] }
    }

    // MARK: - Add

    /// Add the skill `entry` names. This is the only place catalog content is
    /// installed, and it is only ever reached after the person approved the
    /// `add_skill` card (or pressed Add on the Skills page).
    ///
    /// Refuses unless the entry came from the verified index, is text only,
    /// and the downloaded `SKILL.md` hashes to the digest the signed index
    /// recorded for the pinned commit.
    @discardableResult
    public func add(_ entry: SkillCatalogEntry) async throws -> [Skill] {
        loadCachedIndexes()
        guard let listed = self.entry(id: entry.id), listed == entry else { throw SkillCatalogError.notInCatalog }
        guard !listed.runsCode, listed.isAddable, let url = listed.skillFileURL else {
            throw SkillCatalogError.notAddable(listed.name)
        }
        if let existing = installedSkill(for: listed) { return [existing] }
        let listedSlug = Skill.agentSkillsSlug(for: listed.name)
        if SkillManager.shared.skills.contains(where: { Skill.agentSkillsSlug(for: $0.name) == listedSlug }) {
            throw SkillCatalogError.nameTaken(listed.name)
        }

        let data = try await transport.data(from: url, maxBytes: Self.maxSkillBytes)
        guard Self.sha256Hex(data) == listed.sha256 else { throw SkillCatalogError.digestMismatch(listed.name) }
        guard let markdown = String(data: data, encoding: .utf8),
            let parsed = try? Skill.parseAnyFormat(from: markdown)
        else { throw SkillCatalogError.unreadableSkill(listed.name) }
        // The listed name is what the person approved; the file must agree.
        guard Skill.agentSkillsSlug(for: parsed.name) == listedSlug else {
            throw SkillCatalogError.unreadableSkill(listed.name)
        }

        let skill = try await SkillManager.shared.importSkillFromMarkdown(markdown)
        var records = SkillCatalogStore.loadInstalled().filter { $0.entryId != listed.id }
        records.append(
            .init(entryId: listed.id, skillId: skill.id, commit: listed.commit, sha256: listed.sha256))
        SkillCatalogStore.saveInstalled(records)
        return [skill]
    }

    nonisolated static func sha256Hex(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }
}
