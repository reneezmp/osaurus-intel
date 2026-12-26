//
//  IntelStubConformers.swift
//  OsaurusCore
//
//  M10.5 Phase A: Intel stub conformers — concretized (no existential protocol types).
//  All types use concrete types matching the Apple Silicon originals byte-for-byte.
//  Protocol conformances dropped — ChatView accesses these directly by type name.
//

#if OSAURUS_INTEL

import CryptoKit
import Foundation
import Network
import OsaurusRepository

// MARK: - Live voice audio (Intel stub)
//
// The voice pipeline itself is real on Intel (Apple Speech; see
// docs/VOICE_INTEL.md). What stays stubbed is upstream's direct-audio path
// for local omni models (`LiveVoiceAudioInputRegistry`, MLX pre-encoding):
// Intel sends models text, never raw audio.

/// Return type for `ModelRuntime.preencodeLiveVoiceAudioIfResident` —
/// FloatingInputCard logs every field on completion. Intel never
/// actually produces one (the method returns nil), but the type has
/// to exist for the closure body's `result.status.rawValue` access
/// path to type-check.
struct LiveVoicePreencodeResult: Sendable {
    enum Status: String, Sendable {
        case ok
        case skipped
        case failed
    }
    let status: Status
    let sampleCount: Int
    let sampleRate: Int
    let encodeMs: Int
    let message: String?
}

// MARK: - ModelManager (Intel stub)
//
// Upstream `Managers/Model/ModelManager.swift` orchestrates the MLX
// local-model lifecycle (download / load / unload / list). Intel has
// zero local models, so the stub exposes only the surface
// FloatingInputCard reads — empty everywhere.

final class ModelManager: ObservableObject, @unchecked Sendable {
    static let shared = ModelManager()
    @Published var availableModels: [ModelInfo] = []
    @Published var suggestedModels: [ModelInfo] = []
    @Published var downloadStates: [String: DownloadState] = [:]
    @Published var downloadMetrics: [String: DownloadMetrics] = [:]

    /// A locally-discovered model reference. ServerView reads `.id`.
    struct LocalModelRef: Sendable { let id: String }

    /// ServerView's API-reference example list calls this to enumerate
    /// locally-downloaded MLX models. Always empty on Intel (local
    /// model execution is amputated). Static to match the upstream
    /// call site `ModelManager.discoverLocalModels()`.
    static func discoverLocalModels() -> [LocalModelRef] { [] }

    enum DownloadState: Sendable, Equatable {
        case idle
        case downloading(Double)
        case completed
        case failed(String)
    }

    struct DownloadMetrics: Sendable {
        var bytesReceived: Int64? = nil
        var totalBytes: Int64? = nil
        var bytesPerSecond: Double? = nil
        var etaSeconds: Double? = nil
    }

    /// Upstream returns a newer model id when a known-deprecated MLX
    /// model gets selected (e.g., Qwen 3 → Qwen 3.5). Intel has no
    /// local-model catalogue, so deprecation never applies.
    static func replacementForDeprecatedModel(_ modelId: String) -> String? { nil }
}

// `ModelFamilyNames` is provided by upstream
// `Models/Configuration/ModelFamilyNames.swift` (not excluded). The
// Intel stub that used to live here was removed to avoid a
// redeclaration collision.

// MARK: - RemoteProviderManager (cloud-only, concretized)
//
// `RemoteProvidersView` (un-body-swapped in M11 Phase 11.A.2) reads
// `manager.configuration.providers` + `manager.providerStates` via
// `@ObservedObject`, and mutates the set via `addProvider`,
// `updateProvider`, `removeProvider`, `setEnabled`. Extended in M11
// Phase 11.A.2.0 to mirror the upstream public surface used by the
// view, with real on-disk persistence via
// `RemoteProviderConfigurationStore` (NOT excluded on Intel — see
// `Models/Configuration/RemoteProviderConfiguration.swift:500`).
// `@MainActor` matches upstream so the view's bindings stay on the
// main actor and Swift 6.3 actor-isolation diagnostics are quiet.
//
// What's deliberately NOT modeled: `connect` / `reconnect` /
// `testConnection` / `service(for:)` / `connectedServices()` — those
// route through `RemoteProviderService` which is excluded on Intel
// (cloud streaming happens via `OsaurusServer` + env-var
// `DEEPSEEK_API_KEY`, not through the configured provider list).
// The Intel stubs for those methods stay as no-ops so any chat-side
// caller doesn't crash.
@MainActor
final class RemoteProviderManager: ObservableObject, @unchecked Sendable {
    static let shared = RemoteProviderManager()

    @Published private(set) var configuration: RemoteProviderConfiguration {
        didSet { Self.refreshProviderNameCache(configuration.providers) }
    }

    /// Lock-protected id → display-name mirror so nonisolated loggers
    /// (Insights egress attribution) can label a provider without hopping
    /// to the main actor. (Upstream #2964, verbatim.)
    private nonisolated(unsafe) static var providerNameCache: [UUID: String] = [:]
    private nonisolated static let providerNameLock = NSLock()

    private nonisolated static func refreshProviderNameCache(_ providers: [RemoteProvider]) {
        var cache: [UUID: String] = [:]
        for provider in providers { cache[provider.id] = provider.name }
        providerNameLock.lock()
        providerNameCache = cache
        providerNameLock.unlock()
    }

    /// Display name of a configured remote provider, from any actor.
    nonisolated static func providerDisplayName(for id: UUID) -> String? {
        providerNameLock.lock()
        defer { providerNameLock.unlock() }
        return providerNameCache[id]
    }
    @Published private(set) var providerStates: [UUID: RemoteProviderState] = [:]
    @Published private(set) var isOsaurusRouterEnabled = OsaurusRouter.isEnabled

    /// Osaurus Router per-model metadata (pricing, context, capabilities),
    /// keyed by model id. Populated by `connectOsaurusRouterIfPossible` from the
    /// catalog and consumed by the model-picker builder to enrich router rows
    /// with a description + Vision badge. `providerStates.discoveredModels` only
    /// carries the bare ids, so this is where the rich metadata lives.
    @Published private(set) var routerModelMetadata: [String: OsaurusRouterModel] = [:]

    /// Vendor-advertised context windows for custom (non-router) providers'
    /// models, keyed by provider id then model id. Populated from the
    /// `/models` discovery probe when a custom OpenAI-compatible endpoint
    /// reports `max_model_len`/`context_length`/`max_context_length`/
    /// `context_window` (or DeepInfra's `metadata.context_length`) for a
    /// model, so the picker + context-budget logic can honor it instead of
    /// falling back to the generic default.
    @Published private(set) var customProviderContextLengths: [UUID: [String: Int]] = [:]

    /// The context window a `/models` entry advertises, if any. Upstream's
    /// precedence: vLLM `max_model_len`, OpenRouter/LM Studio
    /// `context_length`, llama.cpp `max_context_length`, gateway
    /// `context_window`, then DeepInfra's nested `metadata.context_length`
    /// (upstream #3068). Ints, finite doubles and numeric strings count; a
    /// non-object `metadata` just means no window.
    /// All pages of Anthropic's `/v1/models` (`has_more` / `last_id` ->
    /// `after_id`), decoded leniently so a malformed capability object only
    /// drops that metadata. The first page is the response already fetched.
    nonisolated static func fetchAnthropicModelInfos(
        firstPage: Data, url: URL, headers: [String: String]
    ) async -> [AnthropicModelInfo] {
        var all: [AnthropicModelInfo] = []
        var page = try? JSONDecoder().decode(AnthropicModelsResponse.self, from: firstPage)
        var pages = 0
        while let current = page, pages < 20 {
            all.append(contentsOf: current.data)
            pages += 1
            guard current.has_more, let lastId = current.last_id,
                var components = URLComponents(url: url, resolvingAgainstBaseURL: false)
            else { break }
            var items = (components.queryItems ?? []).filter { $0.name != "after_id" }
            items.append(URLQueryItem(name: "after_id", value: lastId))
            components.queryItems = items
            guard let next = components.url else { break }
            var req = URLRequest(url: next)
            req.httpMethod = "GET"
            req.timeoutInterval = 20
            for (k, v) in headers { req.setValue(v, forHTTPHeaderField: k) }
            guard let (data, response) = try? await GlobalProxySettings.makeSession().data(for: req),
                (response as? HTTPURLResponse).map({ (200...299).contains($0.statusCode) }) == true
            else { break }
            page = try? JSONDecoder().decode(AnthropicModelsResponse.self, from: data)
        }
        return all
    }

    nonisolated static func advertisedContextLength(in entry: [String: Any]) -> Int? {
        let metadata = entry["metadata"] as? [String: Any]
        let candidates = [
            entry["max_model_len"], entry["context_length"], entry["max_context_length"],
            entry["context_window"], metadata?["context_length"],
        ]
        for raw in candidates {
            if let n = raw as? Int, n > 0 { return n }
            if let d = raw as? Double, d.isFinite, d > 0 { return Int(d) }
            if let s = raw as? String, let n = Int(s.trimmingCharacters(in: .whitespaces)), n > 0 {
                return n
            }
        }
        return nil
    }

    func customProviderContextLength(providerId: UUID, modelId: String) -> Int? {
        customProviderContextLengths[providerId]?[modelId]
    }

    /// Billable image/video catalogs (upstream), kept apart from
    /// `discoveredModels`, which stays chat-only. Filled by Venice discovery
    /// (`IntelProviderDiscoveryExtras.fetchVeniceModelsDiscovery`).
    @Published private(set) var mediaModelCatalogs: [UUID: [MediaModelInfo]] = [:]

    struct CachedProviderMediaModels: Sendable {
        let providerId: UUID
        let providerName: String
        let models: [MediaModelInfo]
    }

    /// Connected billable media models (upstream). They never enter chat
    /// model lists; the media pickers and the `image`/`video` tools read them.
    func cachedMediaModels() -> [CachedProviderMediaModels] {
        configuration.providers.compactMap { provider in
            guard
                provider.enabled,
                providerStates[provider.id]?.isConnected == true,
                let models = mediaModelCatalogs[provider.id],
                !models.isEmpty
            else { return nil }
            return CachedProviderMediaModels(
                providerId: provider.id, providerName: provider.name, models: models)
        }
    }

    func mediaModel(for target: MediaModelTarget) -> MediaModelInfo? {
        guard case .remoteProvider(let providerID) = target.backend else { return nil }
        return mediaModelCatalogs[providerID]?.first { $0.target.modelID == target.modelID }
    }

    func configuredProvider(id: UUID) -> RemoteProvider? {
        configuration.providers.first { $0.id == id }
    }

    private init() {
        self.configuration = RemoteProviderConfigurationStore.load()
        Self.refreshProviderNameCache(configuration.providers)
        reconcileManagedOsaurusRouterProvider()
        seedConnectedStates()
        // Discover each enabled provider's models in the background so the
        // chat picker + the "N models available" counter populate at launch.
        Task { await refreshAllModels() }
        startNetworkRecoveryMonitor()
    }

    // MARK: - Network-recovery auto-reconnect (upstream #2415)

    /// When connectivity returns (or on the first "network up" reading at
    /// launch), providers whose last discovery failed *transiently* (offline,
    /// timeout, DNS/TLS) are probed again, so a provider that was offline at
    /// launch doesn't stay empty until the Providers tab is opened. Terminal
    /// failures (bad key, bad URL) are left alone.
    private nonisolated(unsafe) var networkPathMonitor: NWPathMonitor?
    private var lastNetworkPathWasSatisfied: Bool?
    private var networkRecoveryTask: Task<Void, Never>?

    private func startNetworkRecoveryMonitor() {
        guard !OsaurusPaths.isTestProcess else { return }
        let monitor = NWPathMonitor()
        networkPathMonitor = monitor
        monitor.pathUpdateHandler = { [weak self] path in
            let satisfied = path.status == .satisfied
            Task { @MainActor [weak self] in
                self?.handleNetworkPathUpdate(satisfied: satisfied)
            }
        }
        monitor.start(queue: DispatchQueue(label: "ai.osaurus.provider.pathmonitor"))
    }

    /// Internal so tests can drive connectivity edges without a real path.
    func handleNetworkPathUpdate(satisfied: Bool, settleDelay: TimeInterval = 2.0) {
        defer { lastNetworkPathWasSatisfied = satisfied }
        guard satisfied, lastNetworkPathWasSatisfied != true else { return }
        networkRecoveryTask?.cancel()
        networkRecoveryTask = Task { [weak self] in
            // Let routing/DNS settle after the path flips.
            try? await Task.sleep(nanoseconds: UInt64(settleDelay * 1_000_000_000))
            guard !Task.isCancelled else { return }
            await self?.reconnectTransientlyFailedProviders()
        }
    }

    func _testAwaitNetworkRecoverySweep() async {
        await networkRecoveryTask?.value
    }

    private func reconnectTransientlyFailedProviders() async {
        for provider in configuration.providers where provider.enabled {
            guard let state = providerStates[provider.id], !state.isConnected, state.lastFailureWasTransient
            else { continue }
            if provider.providerType == .osaurusRouter {
                await connectOsaurusRouterIfPossible()
            } else {
                await refreshModels(for: provider.id)
            }
        }
    }

    /// Waits up to `limit` for `model` to have a route while its provider is
    /// connecting, after a launch or a wake (upstream `awaitService`).
    /// Returns at once when it has one, or when nothing is connecting it.
    func awaitRoute(forModel model: String, limit: TimeInterval = 30) async {
        let deadline = Date().addingTimeInterval(limit)
        while isConnectingRoute(forModel: model), Date() < deadline, !Task.isCancelled {
            try? await Task.sleep(for: .milliseconds(200))
        }
    }

    func isConnectingRoute(forModel model: String) -> Bool {
        let lowered = model.lowercased()
        let candidates = configuration.providers.filter {
            $0.enabled
                && (!model.contains("/") || lowered.hasPrefix(IntelRemoteModelEligibility.providerPrefix($0.name) + "/"))
        }
        let routed = candidates.contains { provider in
            let bare = ChatEngine.bareModelId(model, for: provider)
            return provider.manualModelIds.contains(bare)
                || IntelRemoteModelEligibility.canRouteQualifiedModelDuringDiscovery(model, through: provider)
                || providerStates[provider.id]?.discoveredModels.contains(bare) == true
        }
        guard !routed else { return false }
        return candidates.contains { provider in
            guard let state = providerStates[provider.id] else { return true }
            guard !state.requiresAuth else { return false }
            return state.isConnecting || state.lastFailureWasTransient
                || (state.discoveredModels.isEmpty && state.lastError == nil)
        }
    }

    nonisolated static func isTransientURLErrorCode(_ code: URLError.Code) -> Bool {
        switch code {
        case .notConnectedToInternet, .timedOut, .networkConnectionLost,
            .cannotConnectToHost, .cannotFindHost, .dnsLookupFailed,
            .secureConnectionFailed, .resourceUnavailable, .badServerResponse:
            return true
        default:
            return false
        }
    }

    /// Upstream's classification, for the errors Intel's discovery throws.
    static func isTransientConnectError(_ error: Error) -> Bool {
        if let urlError = error as? URLError { return isTransientURLErrorCode(urlError.code) }
        // A typed 429 / 503 that outlived its bounded retry is still transient.
        if let cloud = error as? CloudChatError, case .rateLimited = cloud { return true }
        if case RemoteProviderError.apiKeyUnavailable = error { return true }
        if let routerError = error as? OsaurusRouterAPIError {
            switch routerError {
            case .transport, .invalidResponse, .rateLimited:
                return true
            case .server(_, _, let status):
                return status >= 500
            case .noIdentity, .firstActionPending, .invalidURL, .unauthorized,
                .belowMinimumTopUp, .insufficientFunds, .accountFrozen,
                .paidWebDisabled, .idempotencyConflict:
                return false
            }
        }
        let ns = error as NSError
        if ns.domain == NSURLErrorDomain { return isTransientURLErrorCode(URLError.Code(rawValue: ns.code)) }
        return false
    }

    /// True when an OAuth token-refresh failure means the stored tokens are
    /// permanently dead (`invalid_grant` / `invalid_token` on HTTP 400/401)
    /// and the user must sign in again (upstream, verbatim).
    nonisolated static func isPermanentOAuthFailure(_ error: Error) -> Bool {
        let message: String
        switch error {
        case OpenAICodexOAuthError.tokenRequestFailed(let m): message = m
        case XAIOAuthError.tokenRequestFailed(let m): message = m
        default: return false
        }
        let lowered = message.lowercased()
        guard lowered.contains("http 400") || lowered.contains("http 401") else { return false }
        return lowered.contains("invalid_grant") || lowered.contains("invalid_token")
    }

    /// Permanent OAuth failure: clear the dead tokens and set a durable
    /// `requiresAuth` state so the UI offers "Sign in again" (upstream).
    func handlePermanentOAuthFailure(providerId: UUID) {
        RemoteProviderKeychain.deleteOAuthTokens(for: providerId)
        var state = providerStates[providerId] ?? RemoteProviderState(providerId: providerId)
        state.requiresAuth = true
        state.isConnected = false
        state.isConnecting = false
        state.lastError = L("Session expired — please sign in again.")
        state.lastFailureWasTransient = false
        state.discoveredModels = []
        providerStates[providerId] = state
        notifyModelsChanged()
    }

    /// A chat request on an API-key provider came back 401 (#3810): the row
    /// stops looking connected and says to check the key. Upstream also drops
    /// the provider's models; Intel keeps them, because a model with no owner
    /// would be routed to the built-in DeepSeek path instead.
    func handleAPIKeyAuthFailure(providerId: UUID, detail: String) {
        guard let provider = configuration.providers.first(where: { $0.id == providerId }),
            provider.authType == .apiKey, var state = providerStates[providerId]
        else { return }
        state.requiresAuth = true
        state.isConnected = false
        state.isConnecting = false
        state.lastError =
            RemoteProviderError.authenticationFailed(providerName: provider.name, detail: detail).errorDescription
        state.lastFailureWasTransient = false
        providerStates[providerId] = state
        notifyModelsChanged()
    }

    /// Mark every enabled provider as "connected" so the Providers tab
    /// doesn't show a misleading "Disconnected" badge. On Intel,
    /// streaming goes through `OsaurusServer` + the env-var
    /// `DEEPSEEK_API_KEY` rather than a per-provider connection — so a
    /// configured + enabled provider IS effectively usable, and the
    /// stock "Disconnected" state confused users during the 11.A.2
    /// click-through. (Renée 2026-06-01/02.)
    private func seedConnectedStates() {
        for provider in configuration.providers where provider.enabled {
            var state = RemoteProviderState(providerId: provider.id)
            state.isConnected = true
            providerStates[provider.id] = state
        }
    }

    func isEphemeral(id: UUID) -> Bool { false }

    /// Tell the model picker to rebuild after the provider list changes, so a
    /// newly added/edited provider's models appear in the chat picker without
    /// an app relaunch. `ChatView` and the Intel `ModelPickerItemCache` both
    /// observe this. (Upstream's RemoteProviderService posts it on connect;
    /// Intel routes through env/saved keys, so we post it on config mutation.)
    private func notifyModelsChanged() {
        NotificationCenter.default.post(name: .remoteProviderModelsChanged, object: nil)
    }

    private func reconcileManagedOsaurusRouterProvider() {
        if isOsaurusRouterEnabled {
            return
        }
        configuration.providers.removeAll { $0.id == Self.osaurusRouterProviderId }
        providerStates.removeValue(forKey: Self.osaurusRouterProviderId)
        routerModelMetadata = [:]
    }

    /// GET the provider's `/models` endpoint: returns the discovered model ids
    /// and any vendor-advertised context window reported alongside each id in
    /// the discovery
    /// response (the OpenAI-compatible `data[]` shape only — the `models[]`
    /// fallback branch doesn't carry these vendor keys upstream either, so
    /// it returns an empty context-length map).
    private func probeModelsDiscovery(for provider: RemoteProvider) async throws -> (
        models: [String], contextLengths: [String: Int]
    ) {
        // #3810: fail before discovery when the key header can't be sent.
        if provider.authType == .apiKey,
            !IntelProviderCredentialCheck.hasSendableAPIKeyHeader(
                await provider.resolvedHeadersOffMainActor(), providerType: provider.providerType)
        {
            let availability = await RemoteProviderKeychain.runOffCooperativeExecutor {
                RemoteProviderKeychain.apiKeyAvailability(for: provider.id)
            }
            throw IntelProviderCredentialCheck.connectError(
                providerName: provider.name, availability: availability)
        }

        // OAuth providers don't answer a plain `/models` GET, so resolve their
        // catalogs before falling through to the generic probe. Upstream's
        // `RemoteProviderService.fetchModels` branches the same way; this Intel
        // mirror was missing both branches, so signing in to ChatGPT/Codex
        // showed its models during sign-in and then an empty picker forever
        // after — the probe was GETting `chatgpt.com/backend-api/models`
        // unauthenticated and swallowing the non-2xx.
        if let catalog = try await Self.oauthModelCatalog(
            providerType: provider.providerType,
            authType: provider.authType,
            providerId: provider.id
        ) {
            return (catalog, [:])
        }

        var headers = provider.customHeaders
        if provider.authType == .apiKey,
            let key = RemoteProviderKeychain.getAPIKey(for: provider.id),
            !key.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            switch provider.providerType {
            case .anthropic:
                headers["x-api-key"] = key
                if headers["anthropic-version"] == nil { headers["anthropic-version"] = "2023-06-01" }
            case .gemini:
                headers["x-goog-api-key"] = key
            case .azureOpenAI:
                headers["api-key"] = key
            default:
                headers["Authorization"] = "Bearer \(key)"
            }
        }
        // Upstream: Venice lists image/video models next to chat models;
        // they go to the media catalog, never into the chat list.
        if IntelProviderDiscoveryExtras.isVeniceProvider(provider) {
            if let discovery = await IntelProviderDiscoveryExtras.fetchVeniceModelsDiscovery(
                provider: provider, headers: headers)
            {
                mediaModelCatalogs[provider.id] = discovery.mediaModels
                return (discovery.chatModelIDs, [:])
            }
        } else if mediaModelCatalogs[provider.id] != nil {
            mediaModelCatalogs.removeValue(forKey: provider.id)
        }
        guard let url = provider.url(for: "/models") else { throw URLError(.badURL) }
        var req = URLRequest(url: url)
        req.httpMethod = "GET"
        req.timeoutInterval = 20
        for (k, v) in headers where IntelProviderDiscoveryExtras.isSafeHeader(name: k, value: v) {
            req.setValue(v, forHTTPHeaderField: k)
        }
        // A transport failure (offline, DNS, timeout) is thrown, as upstream:
        // the provider shows the error instead of "connected, 0 models", and
        // a transient one is retried when the network returns (#2415).
        // Upstream `requestFailedWithDiagnostics` (stage 5d row 38): a failed
        // discovery keeps a redacted request / response bundle for the
        // provider's Request evidence row. Intel carries it beside the thrown
        // error (`pendingReplayDiagnostics`) so error classification is unchanged.
        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await discoveryTransport(req)
        } catch {
            pendingReplayDiagnostics[provider.id] = ProviderReplayDiagnosticBundle(
                phase: "model_discovery", request: req, transportError: error,
                configuredSecretHeaderKeys: provider.secretHeaderKeys)
            throw error
        }
        guard let http = response as? HTTPURLResponse else {
            pendingReplayDiagnostics[provider.id] = ProviderReplayDiagnosticBundle(
                phase: "model_discovery", request: req,
                configuredSecretHeaderKeys: provider.secretHeaderKeys)
            throw URLError(.badServerResponse)
        }
        if !(200...299).contains(http.statusCode) {
            pendingReplayDiagnostics[provider.id] = ProviderReplayDiagnosticBundle(
                phase: "model_discovery", request: req, response: http, responseData: data,
                configuredSecretHeaderKeys: provider.secretHeaderKeys)
        }
        // Upstream: typed rate limit / unavailable before the generic decode,
        // so the connect phase can honour Retry-After with a bounded retry.
        // Discovery is an idempotent GET, so a plain 503 is retryable too.
        if let limited = IntelTransportRetry.rateLimited(from: http) { throw limited }
        if http.statusCode == 503 { throw CloudChatError.rateLimited(retryAfter: nil, statusCode: 503) }
        guard (200...299).contains(http.statusCode) else {
            // Upstream: a manual-model fallback for servers without a usable
            // `/models`; an MCP server URL pasted as an API provider says so;
            // any other HTTP error throws the provider's own message instead of
            // leaving a connected provider with no models (a bad key).
            if let manual = IntelProviderDiscoveryExtras.manualModelFallback(
                providerType: provider.providerType, statusCode: http.statusCode,
                manualModelIds: provider.manualModelIds)
            {
                return (manual, [:])
            }
            if await IntelProviderDiscoveryExtras.looksLikeMCPServer(
                providerType: provider.providerType, baseURL: provider.baseURL, headers: headers,
                transport: discoveryTransport)
            {
                throw IntelProviderDiscoveryExtras.MCPEndpointDetected()
            }
            throw IntelProviderDiscoveryExtras.RequestFailed(
                message: IntelProviderDiscoveryExtras.discoveryErrorMessage(
                    statusCode: http.statusCode, body: data))
        }
        let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
        if provider.providerType == .anthropic, json?["data"] is [[String: Any]] {
            // Anthropic's Models API publishes per-model thinking/effort
            // capabilities and `max_input_tokens`; keep both for the picker
            // and the request builder (upstream #3229).
            let infos = await Self.fetchAnthropicModelInfos(
                firstPage: data, url: url, headers: headers)
            if !infos.isEmpty {
                AnthropicModelCatalog.replace(providerId: provider.id, models: infos)
                return (infos.map(\.id).sorted(), AnthropicModelCatalog.contextLengths(of: infos))
            }
        }
        let decoded: (ids: [String], contextLengths: [String: Int])
        do {
            decoded = try IntelProviderDiscoveryExtras.decodeModelList(
                data: data, providerType: provider.providerType, manualModelIds: provider.manualModelIds)
        } catch {
            pendingReplayDiagnostics[provider.id] = ProviderReplayDiagnosticBundle(
                phase: "model_discovery", request: req, response: http, responseData: data,
                configuredSecretHeaderKeys: provider.secretHeaderKeys)
            throw error
        }
        if provider.authType == .apiKey, IntelProviderCredentialCheck.isOpenRouter(provider) {
            try await IntelProviderCredentialCheck.validateOpenRouterKey(
                provider: provider, providerName: provider.name,
                headers: await provider.resolvedHeadersOffMainActor(), transport: discoveryTransport)
        }
        // Upstream: Fireworks' `/models` lists only the account's own
        // deployments; merge the serverless catalog after them.
        if IntelProviderDiscoveryExtras.isFireworksProvider(provider) {
            let merged = await IntelProviderDiscoveryExtras.augmentFireworks(
                discovered: decoded.ids.sorted(), headers: headers)
            return (merged, decoded.contextLengths)
        }
        return (decoded.ids.sorted(), decoded.contextLengths)
    }

    // MARK: - Bounded rate-limit retry (upstream `withRateLimitRetry`)

    /// Total attempts (including the first) for connect-phase discovery that
    /// answers 429 / 503.
    static let connectRateLimitMaxAttempts = 3
    /// Ceiling on any single Retry-After / backoff wait, so a hostile
    /// `Retry-After: 86400` cannot pin the connect task.
    static let connectRateLimitMaxDelay: TimeInterval = 15
    /// Base delay of the exponential backoff between connect attempts.
    static let osaurusRouterConnectRetryBaseDelay: TimeInterval = 1.0
    /// Total attempts (including the first) for the Router connect.
    static let osaurusRouterConnectMaxAttempts = 3
    /// Test seam: replaces the real backoff sleep.
    var testRetrySleepOverride: (@MainActor (TimeInterval) async -> Void)?
    /// Test seam: the `/models` transport (tests never reach the network).
    var discoveryTransport: IntelProviderDiscoveryExtras.Transport = IntelProviderDiscoveryExtras.defaultTransport
    /// The redacted request / response evidence of the latest failed discovery
    /// per provider; `applyDiscovery` moves it to `lastReplayDiagnostics`.
    var pendingReplayDiagnostics: [UUID: ProviderReplayDiagnosticBundle] = [:]
    /// Test seam: the signed Router catalog fetch.
    var testRouterModelsOverride: (@MainActor () async throws -> [OsaurusRouterModel])?

    private func sleepForRetry(_ delay: TimeInterval) async {
        if let testRetrySleepOverride {
            await testRetrySleepOverride(delay)
        } else {
            try? await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
        }
    }

    /// Bounded retry for the idempotent discovery GET. Retries only a typed
    /// rate limit (429, or 503), waiting `max(Retry-After, backoff)` capped at
    /// `connectRateLimitMaxDelay`; everything else propagates immediately.
    func withRateLimitRetry<T: Sendable>(_ operation: @MainActor () async throws -> T) async throws -> T {
        var attempt = 1
        while true {
            do {
                return try await operation()
            } catch let error as CloudChatError {
                guard case .rateLimited(let retryAfter, _) = error,
                    attempt < Self.connectRateLimitMaxAttempts
                else { throw error }
                let backoff = Self.osaurusRouterConnectRetryBaseDelay * pow(2.0, Double(attempt - 1))
                await sleepForRetry(min(max(retryAfter ?? backoff, backoff), Self.connectRateLimitMaxDelay))
                attempt += 1
            }
        }
    }

    /// A server-provided Retry-After hint from a typed rate-limit error.
    static func retryAfterHint(from error: Error?) -> TimeInterval? {
        if let cloud = error as? CloudChatError, case .rateLimited(let retryAfter, _) = cloud {
            return retryAfter
        }
        if let router = error as? OsaurusRouterAPIError, case .rateLimited(let retryAfter) = router {
            return retryAfter.flatMap(TimeInterval.init)
        }
        return nil
    }

    /// Discover a provider's models with the bounded retry and merge the
    /// typed model ids (upstream `connect`). An Azure deployment list that
    /// cannot be fetched still connects on its typed ids.
    private func discoverModels(
        for provider: RemoteProvider
    ) async throws -> (models: [String], contextLengths: [String: Int]) {
        let found: (models: [String], contextLengths: [String: Int])
        do {
            found = try await withRateLimitRetry { try await self.probeModelsDiscovery(for: provider) }
        } catch {
            guard provider.providerType == .azureOpenAI, !provider.manualModelIds.isEmpty else { throw error }
            found = ([], [:])
        }
        return (provider.mergedModelIds(discovered: found.models), found.contextLengths)
    }

    /// Run discovery for one provider and record the outcome in its state:
    /// connected with its models, or disconnected with the real error and the
    /// transient flag (so the network-recovery sweep can retry it).
    private func applyDiscovery(for provider: RemoteProvider) async {
        pendingReplayDiagnostics.removeValue(forKey: provider.id)
        do {
            let (models, contextLengths) = try await discoverModels(for: provider)
            var state = providerStates[provider.id] ?? RemoteProviderState(providerId: provider.id)
            state.isConnected = true
            state.isConnecting = false
            state.lastError = nil
            state.lastReplayDiagnostics = nil
            state.lastFailureWasTransient = false
            state.requiresAuth = false
            state.discoveredModels = models
            state.lastConnectedAt = Date()
            providerStates[provider.id] = state
            customProviderContextLengths[provider.id] = contextLengths
            NSLog("[RemoteProviderManager] \(provider.name): discovered \(models.count) model(s) → \(models)")
        } catch {
            var state = providerStates[provider.id] ?? RemoteProviderState(providerId: provider.id)
            state.isConnected = false
            state.isConnecting = false
            state.lastError = error.localizedDescription
            state.lastReplayDiagnostics = pendingReplayDiagnostics.removeValue(forKey: provider.id)
            state.lastFailureWasTransient = Self.isTransientConnectError(error)
            state.requiresAuth = (error as? RemoteProviderError)?.requiresCredentialFix ?? false
            // Upstream: a failed discovery leaves no stale rows in the picker.
            state.discoveredModels = []
            providerStates[provider.id] = state
            mediaModelCatalogs.removeValue(forKey: provider.id)
        }
    }

    /// Probe one enabled provider and cache its models into
    /// `providerStates[id].discoveredModels` (which feeds the "N models
    /// available" counter, the chat picker, and `CloudChatEngine` routing),
    /// then notify observers.
    func refreshModels(for providerId: UUID) async {
        guard let provider = configuration.providers.first(where: { $0.id == providerId }),
            provider.enabled
        else { return }
        await applyDiscovery(for: provider)
        notifyModelsChanged()
    }

    /// Probe every enabled provider, in parallel (upstream `connectEnabledProviders`:
    /// N providers reach the picker in ~max(latency), and the Router's retry
    /// backoff no longer delays the others). Called at launch, when the
    /// Providers tab appears (so a late-started local server is picked up),
    /// and after any provider mutation.
    func refreshAllModels() async {
        let enabled = configuration.providers.filter { $0.enabled }
        await withTaskGroup(of: Void.self) { group in
            for provider in enabled {
                // The Osaurus Router's catalog lives behind an EIP-191-signed account
                // API (GET /models at the host root), not the plain unsigned /models
                // probe: route it through the signed path (with bounded retry).
                if provider.providerType == .osaurusRouter {
                    group.addTask { await self.connectOsaurusRouterWithRetry() }
                } else {
                    group.addTask { await self.applyDiscovery(for: provider) }
                }
            }
        }
        notifyModelsChanged()
    }

    // MARK: - Osaurus Router (hosted inference)

    /// Stable identity for the managed Osaurus Router provider (mirrors upstream).
    static let osaurusRouterProviderId = UUID(uuidString: "2CFBD528-62FD-4EF0-A143-3FE532F03840")!
    /// Upstream's first-run Osaurus Cloud model (DeepSeek V4.1 Flash),
    /// matched by final path component; also the first starter favourite.
    static let firstRunOsaurusModelSlug = "deepseek-v4-1-flash"

    /// The managed provider pointing the engine at `router.osaurus.ai`. `authType`
    /// is `.none` — the EIP-191 wallet signature is applied per-request by
    /// `CloudChatEngine` via `OsaurusRouterAuthSigner`, not a stored API key.
    private static func makeManagedOsaurusRouterProvider() -> RemoteProvider {
        RemoteProvider(
            id: osaurusRouterProviderId,
            name: "Osaurus",
            host: OsaurusRouter.defaultBaseURL.host ?? "router.osaurus.ai",
            providerProtocol: OsaurusRouter.defaultBaseURL.scheme == "http" ? .http : .https,
            port: OsaurusRouter.defaultBaseURL.port,
            basePath: "",
            authType: .none,
            providerType: .osaurusRouter,
            enabled: true,
            autoConnect: true,
            timeout: 120
        )
    }

    /// (Intel) Register the managed Osaurus Router provider (if absent) and refresh
    /// its model catalog via the signed account API. Called by
    /// `OsaurusRouterAccountService` once a wallet identity exists. Upstream routes
    /// this through `RemoteProviderService.connect`; Intel registers the provider
    /// directly so `CloudChatEngine` resolves the router endpoint + signed auth.
    func connectOsaurusRouterIfPossible() async {
        try? await connectOsaurusRouter()
    }

    /// One Router connect attempt (upstream `connect` for the managed router):
    /// success marks it connected with its catalog; failure leaves a real
    /// `lastError`, `isConnected == false` and the transient flag (so the
    /// network-recovery sweep retries a launch that was offline), then throws.
    /// The catalog fetch is an unbilled signed GET, so retrying it is free.
    func connectOsaurusRouter() async throws {
        guard isOsaurusRouterEnabled else { return }
        if !configuration.providers.contains(where: { $0.id == Self.osaurusRouterProviderId }) {
            configuration.add(Self.makeManagedOsaurusRouterProvider())
        }
        var state = providerStates[Self.osaurusRouterProviderId]
            ?? RemoteProviderState(providerId: Self.osaurusRouterProviderId)
        // Another path is already connecting: don't pile on a duplicate.
        guard !state.isConnecting else { return }
        state.isConnecting = true
        state.lastError = nil
        providerStates[Self.osaurusRouterProviderId] = state
        do {
            let models: [OsaurusRouterModel]
            if let override = testRouterModelsOverride {
                models = try await override()
            } else {
                models = try await OsaurusRouterAPIClient().models()
            }
            state.isConnecting = false
            state.isConnected = true
            state.discoveredModels = models.map(\.id).sorted()
            state.lastConnectedAt = Date()
            state.lastError = nil
            state.lastFailureWasTransient = false
            state.requiresAuth = false
            routerModelMetadata = Dictionary(models.map { ($0.id, $0) }, uniquingKeysWith: { _, new in new })
            providerStates[Self.osaurusRouterProviderId] = state
            seedStarterFavoritesFromOsaurusRouterCatalog()
            notifyModelsChanged()
        } catch {
            state.isConnecting = false
            state.isConnected = false
            state.lastError = error.localizedDescription
            state.lastFailureWasTransient = Self.isTransientConnectError(error)
            state.discoveredModels = []
            providerStates[Self.osaurusRouterProviderId] = state
            notifyModelsChanged()
            throw error
        }
    }

    /// Launch entry point (upstream `connectOsaurusRouterWithRetry`): bounded
    /// retry on transient failures only (offline, 5xx, 429), waiting at least
    /// the server's `Retry-After` (capped at 15 s). Terminal failures (no
    /// identity, auth, other 4xx) stop at once.
    func connectOsaurusRouterWithRetry(
        maxAttempts: Int = RemoteProviderManager.osaurusRouterConnectMaxAttempts
    ) async {
        let attempts = max(1, maxAttempts)
        for attempt in 1 ... attempts {
            do {
                try await connectOsaurusRouter()
                return
            } catch {
                guard Self.isTransientConnectError(error), attempt < attempts else { return }
                let backoff = Self.osaurusRouterConnectRetryBaseDelay * pow(2.0, Double(attempt - 1))
                await sleepForRetry(min(max(Self.retryAfterHint(from: error) ?? 0, backoff), Self.connectRateLimitMaxDelay))
                // Another path may have connected while we waited.
                if providerStates[Self.osaurusRouterProviderId]?.isConnected == true { return }
            }
        }
    }

    /// The picker's provider prefix (upstream `pickerPrefix(for:)`), used by
    /// the declarative config's model references.
    nonisolated static func pickerPrefix(for providerName: String) -> String {
        providerName
            .lowercased()
            .replacingOccurrences(of: " ", with: "-")
            .replacingOccurrences(of: "/", with: "-")
    }

    /// Upstream #2958: seed the Osaurus Cloud starter favourites once the
    /// Router catalog is known. Picker ids follow `ModelPickerItemCache`:
    /// `<provider name, lowercased and dashed>/<router model id>`.
    private func seedStarterFavoritesFromOsaurusRouterCatalog() {
        guard let provider = configuration.providers.first(where: { $0.id == Self.osaurusRouterProviderId }),
            let models = providerStates[Self.osaurusRouterProviderId]?.discoveredModels, !models.isEmpty
        else { return }
        let prefix = provider.name.lowercased()
            .replacingOccurrences(of: " ", with: "-")
            .replacingOccurrences(of: "/", with: "-")
        FavoriteModelsStore.shared.seedStarterFavoritesIfNeeded(
            routerModelIds: models.map { "\(prefix)/\($0)" },
            routerSourceKey: ModelPickerItem.Source.remote(
                providerName: provider.name, providerId: Self.osaurusRouterProviderId
            ).uniqueKey
        )
    }

    // MARK: - First-run model picks (upstream, for onboarding)

    /// Picker ids of a connected provider's discovered models, prefixed the
    /// way `ModelPickerItemCache` lists them; empty until it connects.
    private func pickerModelIds(forProviderId providerId: UUID) -> [String] {
        guard let provider = configuration.providers.first(where: { $0.id == providerId }),
            let state = providerStates[providerId], state.isConnected
        else { return [] }
        let prefix = provider.name.lowercased()
            .replacingOccurrences(of: " ", with: "-")
            .replacingOccurrences(of: "/", with: "-")
        return state.discoveredModels.map { "\(prefix)/\($0)" }
    }

    /// First chat-capable model of a connected provider (skips embedding /
    /// reranker ids, falls back to the first model). Onboarding pins it as
    /// the new agents' default after connecting a provider.
    func firstChatCapableModelId(forProviderId providerId: UUID) -> String? {
        let models = pickerModelIds(forProviderId: providerId)
        return models.first { !ModelPickerItem.isLikelyEmbeddingOrRerankerID($0) } ?? models.first
    }

    /// DeepSeek V4.1 Flash for first-run Cloud, with the chat-capable
    /// fallback if the Router temporarily omits that model.
    func firstRunOsaurusRouterModelId() -> String? {
        let models = pickerModelIds(forProviderId: Self.osaurusRouterProviderId)
        return models.first(where: Self.isFirstRunOsaurusModelId)
            ?? models.first { !ModelPickerItem.isLikelyEmbeddingOrRerankerID($0) }
            ?? models.first
    }

    static func isFirstRunOsaurusModelId(_ id: String) -> Bool {
        id.split(separator: "/").last?.lowercased() == firstRunOsaurusModelSlug
    }

    /// Upstream: a native Osaurus peer (`.osaurus`) with an empty catalog is a
    /// chat/delegation target, not a model provider, so the Cloud Models
    /// dashboard leaves it out.
    nonisolated static func exposesModelsForInference(
        providerType: RemoteProviderType, discoveredModels: [String]
    ) -> Bool {
        providerType != .osaurus || !discoveredModels.isEmpty
    }

    func exposesModelsForInference(_ provider: RemoteProvider) -> Bool {
        Self.exposesModelsForInference(
            providerType: provider.providerType,
            discoveredModels: providerStates[provider.id]?.discoveredModels ?? []
        )
    }

    /// Test hooks (upstream names): install a connected provider in memory
    /// only (nothing is saved), and remove it again.
    func _testInstallConnectedProvider(_ provider: RemoteProvider, discoveredModels: [String]) {
        configuration.add(provider)
        var state = RemoteProviderState(providerId: provider.id)
        state.isConnected = true
        state.discoveredModels = discoveredModels
        state.lastConnectedAt = Date()
        providerStates[provider.id] = state
    }

    func _testRemoveProviders(ids: [UUID]) {
        for id in ids {
            configuration.remove(id: id)
            providerStates.removeValue(forKey: id)
        }
    }

    /// Connected providers and their prefixed model ids (upstream
    /// `cachedAvailableModels`, without the provider type and host the
    /// Intel callers don't read). Server › Models lists these.
    func cachedAvailableModels() -> [(providerId: UUID, providerName: String, models: [String])] {
        return configuration.providers.compactMap { provider in
            guard exposesModelsForInference(provider) else { return nil }
            let models = pickerModelIds(forProviderId: provider.id)
            guard providerStates[provider.id]?.isConnected == true else { return nil }
            return (provider.id, provider.name, models)
        }
    }

    /// OpenAI-compatible model objects for all connected providers
    /// (upstream, `W-server-api`). Remote models are hidden from API listings
    /// by default; only models the user exposed in Server › Models are
    /// returned.
    func getOpenAIModels() -> [OpenAIModel] {
        var models: [OpenAIModel] = []
        let exposure = ModelExposureStore.shared

        for provider in configuration.providers where exposesModelsForInference(provider) {
            guard let state = providerStates[provider.id], state.isConnected else {
                continue
            }

            let prefix = provider.name
                .lowercased()
                .replacingOccurrences(of: " ", with: "-")
                .replacingOccurrences(of: "/", with: "-")

            for modelId in state.discoveredModels {
                let prefixedId = "\(prefix)/\(modelId)"
                guard exposure.isExposed(id: prefixedId, kind: .remote) else { continue }
                var model = OpenAIModel(modelName: prefixedId)
                model.owned_by = provider.name
                models.append(model)
            }
        }

        return models
    }

    func setOsaurusRouterEnabled(_ enabled: Bool) {
        guard enabled != isOsaurusRouterEnabled else { return }
        OsaurusRouter.setEnabled(enabled)
        isOsaurusRouterEnabled = enabled

        if enabled {
            Task { await connectOsaurusRouterWithRetry() }
        } else {
            configuration.providers.removeAll { $0.id == Self.osaurusRouterProviderId }
            providerStates.removeValue(forKey: Self.osaurusRouterProviderId)
            routerModelMetadata = [:]
            OsaurusRouterAccountService.shared.clearForDisabledRouter()
            notifyModelsChanged()
        }
    }

    func addProvider(
        _ provider: RemoteProvider,
        apiKey: String? = nil,
        oauthTokens: RemoteProviderOAuthTokens? = nil,
        isEphemeral: Bool = false
    ) {
        configuration.add(provider)
        RemoteProviderConfigurationStore.save(configuration)
        persistCredentials(apiKey: apiKey, oauthTokens: oauthTokens, for: provider.id)
        if provider.enabled {
            var state = RemoteProviderState(providerId: provider.id)
            state.isConnected = true
            providerStates[provider.id] = state
        }
        notifyModelsChanged()
        Task { await refreshModels(for: provider.id) }
    }

    func updateProvider(
        _ provider: RemoteProvider,
        apiKey: String? = nil,
        oauthTokens: RemoteProviderOAuthTokens? = nil
    ) {
        configuration.update(provider)
        RemoteProviderConfigurationStore.save(configuration)
        persistCredentials(apiKey: apiKey, oauthTokens: oauthTokens, for: provider.id)
        notifyModelsChanged()
        Task { await refreshModels(for: provider.id) }
    }

    func removeProvider(id: UUID) {
        configuration.remove(id: id)
        providerStates.removeValue(forKey: id)
        mediaModelCatalogs.removeValue(forKey: id)
        RemoteProviderConfigurationStore.save(configuration)
        RemoteProviderKeychain.deleteAPIKey(for: id)
        RemoteProviderKeychain.deleteOAuthTokens(for: id)
        notifyModelsChanged()
    }

    /// Persist the credential the user typed in Settings → Providers. The
    /// original Intel mirror dropped the `apiKey` entirely (it assumed the
    /// `DEEPSEEK_API_KEY` env var), so a double-clicked app — e.g. on Rosy with
    /// no env var — never had a key. `nil` apiKey means "keep current" (the edit
    /// dialog passes nil when the field is left blank), so only overwrite when a
    /// non-empty key is provided.
    private func persistCredentials(
        apiKey: String?, oauthTokens: RemoteProviderOAuthTokens?, for providerId: UUID
    ) {
        if let apiKey, !apiKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            RemoteProviderKeychain.saveAPIKey(apiKey, for: providerId)
        } else if let oauthTokens {
            RemoteProviderKeychain.saveOAuthTokens(oauthTokens, for: providerId)
        }
    }

    func setEnabled(_ enabled: Bool, for providerId: UUID) {
        configuration.setEnabled(enabled, for: providerId)
        RemoteProviderConfigurationStore.save(configuration)
        if enabled {
            var state = RemoteProviderState(providerId: providerId)
            state.isConnected = true
            providerStates[providerId] = state
            notifyModelsChanged()
            Task { await refreshModels(for: providerId) }
        } else {
            providerStates.removeValue(forKey: providerId)
            notifyModelsChanged()
        }
    }

    /// Persist a new provider order (drag-to-reorder sheet). The order is
    /// reflected in the provider list AND the chat model picker, which both
    /// iterate `configuration.providers`.
    func reorder(orderedIds: [UUID]) {
        configuration.reorder(orderedIds: orderedIds)
        RemoteProviderConfigurationStore.save(configuration)
        notifyModelsChanged()
    }

    // Cloud-routing no-ops kept for compatibility with chat-side callers.
    /// Intel has no persistent provider sessions: "connecting" is running
    /// discovery for that provider (`refreshModels`), with `isConnecting`
    /// set meanwhile so the dashboard shows progress. Failures land in the
    /// provider's `lastError`, as upstream's do.
    func connect(providerId: UUID) async throws {
        var state = providerStates[providerId] ?? RemoteProviderState(providerId: providerId)
        state.isConnecting = true
        providerStates[providerId] = state
        notifyModelsChanged()
        await refreshModels(for: providerId)
        providerStates[providerId]?.isConnecting = false
        notifyModelsChanged()
    }
    /// Upstream `disconnect`: the provider stops being connected and its
    /// models, media catalog and context windows are dropped, so the
    /// Providers tab shows "Disconnected" and the picker loses its rows.
    /// Intel has no provider session object to cancel. "Reconnect" (or the
    /// next refresh) runs discovery again.
    func disconnect(providerId: UUID) {
        if var state = providerStates[providerId] {
            state.isConnected = false
            state.isConnecting = false
            state.discoveredModels = []
            providerStates[providerId] = state
        }
        mediaModelCatalogs.removeValue(forKey: providerId)
        customProviderContextLengths.removeValue(forKey: providerId)
        AnthropicModelCatalog.remove(providerId: providerId)
        if providerId == Self.osaurusRouterProviderId { routerModelMetadata = [:] }
        notifyModelsChanged()
    }
    func reconnect(providerId: UUID) async throws { try await connect(providerId: providerId) }

    /// AgentDetailView's per-agent model picker calls `findService` to
    /// resolve a provider's live connection. Cloud streaming on Intel
    /// goes through `OsaurusServer` + the env-var key, not through a
    /// per-provider service object, so this returns nil.
    func findService(forModel model: String) -> Any? { nil }

    /// M12 follow-up (Renée 2026-06-03): the RemoteProviderEditSheet "Test"
    /// step probes the provider's `/models` endpoint. The upstream
    /// `RemoteProviderManager.testConnection` (excluded) pulls in
    /// `RemoteProviderService` + OAuth + Anthropic-specific helpers; this is a
    /// pragmatic Intel mirror that does the OpenAI-compatible GET /models probe
    /// (which covers DeepSeek and friends) so add/edit actually works. Returns
    /// the discovered model ids.
    /// Model catalog for providers whose credentials aren't an API key, or nil
    /// when the caller should fall through to the generic `/models` probe.
    ///
    /// - ChatGPT/Codex: refreshes an expired token (persisting the result) and
    ///   asks the service, which does a live fetch and falls back to its
    ///   built-in list. With no `providerId` there are no tokens to read, so
    ///   the built-in list is returned directly.
    /// - xAI (Grok): OAuth tokens are refused by `/models` with HTTP 403
    ///   upstream, so the built-in catalog is the only answer available.
    // Internal (not private) for direct testing.
    static func oauthModelCatalog(
        providerType: RemoteProviderType,
        authType: RemoteProviderAuthType,
        providerId: UUID?,
        strict: Bool = false
    ) async throws -> [String]? {
        if providerType == .openAICodex || authType == .openAICodexOAuth {
            guard let providerId else {
                if strict { throw IntelCodexCredentialsError.missing(providerId: UUID()) }
                return OpenAICodexOAuthService.supportedModels
            }
            let tokens = try await IntelCodexCredentials.shared.tokens(for: providerId)
            do {
                return try await OpenAICodexOAuthService.fetchAvailableModels(tokens: tokens)
            } catch {
                if strict { throw error }
                return OpenAICodexOAuthService.supportedModels
            }
        }
        if authType == .xaiOAuth {
            return XAIOAuthService.supportedModels
        }
        return nil
    }

    func testConnection(
        host: String,
        providerProtocol: RemoteProviderProtocol,
        port: Int?,
        basePath: String,
        authType: RemoteProviderAuthType,
        providerType: RemoteProviderType = .openaiLegacy,
        apiKey: String?,
        headers: [String: String],
        manualModelIds: [String] = [],
        providerId: UUID? = nil
    ) async throws -> [String] {
        // The Osaurus Router rejects a plain unsigned /models probe (its catalog
        // is behind the EIP-191-signed account API), so the generic probe below
        // would always fail "Test" for it. Validate the router via the signed
        // catalog fetch instead — the same call that populates the picker.
        if providerType == .osaurusRouter {
            return try await OsaurusRouterAPIClient().models().map(\.id).sorted()
        }

        if let catalog = try await Self.oauthModelCatalog(
            providerType: providerType,
            authType: authType,
            providerId: providerId,
            strict: true
        ) {
            return catalog
        }

        let tempProvider = RemoteProvider(
            name: "Test",
            host: host,
            providerProtocol: providerProtocol,
            port: port,
            basePath: basePath,
            customHeaders: headers,
            authType: authType,
            providerType: providerType,
            enabled: true,
            autoConnect: false,
            timeout: 30
        )

        var testHeaders = headers
        let apiKey = apiKey.map(RemoteProviderKeychain.normalizedAPIKey)
        if authType == .apiKey, let apiKey, !apiKey.isEmpty {
            switch providerType {
            case .anthropic:
                if testHeaders["x-api-key"] == nil { testHeaders["x-api-key"] = apiKey }
                if testHeaders["anthropic-version"] == nil {
                    testHeaders["anthropic-version"] = "2023-06-01"
                }
            case .gemini:
                if testHeaders["x-goog-api-key"] == nil { testHeaders["x-goog-api-key"] = apiKey }
            case .azureOpenAI:
                if testHeaders["api-key"] == nil { testHeaders["api-key"] = apiKey }
            default:
                if testHeaders["Authorization"] == nil {
                    testHeaders["Authorization"] = "Bearer \(apiKey)"
                }
            }
        }

        guard let url = tempProvider.url(for: "/models") else { throw URLError(.badURL) }
        var req = URLRequest(url: url)
        req.httpMethod = "GET"
        req.timeoutInterval = 30
        for (k, v) in testHeaders where IntelProviderDiscoveryExtras.isSafeHeader(name: k, value: v) {
            req.setValue(v, forHTTPHeaderField: k)
        }

        let (data, response) = try await discoveryTransport(req)
        if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
            if let manual = IntelProviderDiscoveryExtras.manualModelFallback(
                providerType: providerType, statusCode: http.statusCode, manualModelIds: manualModelIds)
            {
                return manual
            }
            if await IntelProviderDiscoveryExtras.looksLikeMCPServer(
                providerType: providerType, baseURL: tempProvider.baseURL, headers: testHeaders,
                transport: discoveryTransport)
            {
                throw IntelProviderDiscoveryExtras.MCPEndpointDetected()
            }
            // Upstream: the provider's own message, not a bare status.
            throw IntelProviderDiscoveryExtras.RequestFailed(
                message: IntelProviderDiscoveryExtras.discoveryErrorMessage(
                    statusCode: http.statusCode, body: data))
        }
        // Upstream: Gemini keeps only `generateContent` models (prefix
        // stripped); a body that is not a model list fails unless typed ids
        // exist, instead of a passing test with no models.
        let decoded = try IntelProviderDiscoveryExtras.decodeModelList(
            data: data, providerType: providerType, manualModelIds: manualModelIds)
        if authType == .apiKey, IntelProviderCredentialCheck.isOpenRouter(tempProvider) {
            try await IntelProviderCredentialCheck.validateOpenRouterKey(
                provider: tempProvider, providerName: "OpenRouter", headers: testHeaders,
                transport: discoveryTransport)
        }
        return decoded.ids.sorted()
    }
}

/// Tools that belong to a capability group (e.g. one Apple app) declare it
/// so pickers can bucket them. Upstream declares this in the excluded
/// Tools/ToolRegistry.swift.
protocol CapabilityToolGroupDeclaring: OsaurusTool {
    var capabilityGroupId: String { get }
}

// MARK: - ToolRegistry (stub)

@MainActor
final class ToolRegistry: ObservableObject {
    static let shared = ToolRegistry()

    nonisolated static let knowledgeToolNames: Set<String> = [
        "list_knowledge", "read_knowledge", "search_knowledge",
        // Writing follows the collection grant (upstream): the grant is the
        // boundary, the per-call approval card (paths + diff) is the consent,
        // and the write log makes every change revertable
        // (docs/KNOWLEDGE_WRITE_INTEL.md).
        "write_knowledge", "edit_knowledge", "delete_knowledge",
        // Staleness tickets (annotations; never change a document).
        "flag_knowledge_stale", "list_knowledge_tickets", "update_knowledge_ticket",
    ]

    /// Private agent database tools (docs/AGENT_DATABASE_INTEL_PLAN.md).
    /// Like Knowledge, the Database ability toggle is the grant: these bypass
    /// the Tools-tab allowlist and are gated on `effectiveDBEnabled` at
    /// prompt composition and again at dispatch.
    nonisolated static let databaseToolNames: Set<String> = [
        "db_schema", "db_create_table", "db_alter_table", "db_migrate",
        "db_insert", "db_upsert", "db_update", "db_delete", "db_restore",
        "db_query", "db_execute", "db_import", "db_export",
        "db_define_view", "db_run_view", "db_list_views", "db_drop_view",
    ]

    /// Built-in Apple app tools shipped on Intel (docs/APPLE_APPS_INTEL_PLAN.md).
    /// The agent's per-app toggle is the grant: these bypass the Tools-tab
    /// allowlist and are gated on `effectiveAppleApps` at prompt composition
    /// and again at dispatch.
    nonisolated static let appleAppToolNames: Set<String> = AppleApp.toolNames(for: Set(AppleApp.availableOnIntel))

    /// Agent-loop tools (upstream `AgentLoopTools` + `get_current_time` +
    /// `calculate`, upstream #3039).
    /// Chat affordances rather than agent capabilities: offered whenever the
    /// agent's tools are on, bypassing the Tools-tab allowlist like upstream's
    /// baseline. `complete`, `clarify` and `prompt_working_folder` end the run
    /// (see `AgentLoopRunEnd`).
    nonisolated static let agentLoopToolNames: Set<String> = ["todo", "complete", "clarify", "get_current_time", "calculate"]

    /// Optional built-ins a custom agent has switched off (upstream #3307
    /// `disabledOptionalToolNames`; Intel has no redaction tools). The
    /// Default agent never uses this.
    nonisolated static func disabledOptionalToolNames(_ settings: AgentSettings) -> Set<String> {
        var names: Set<String> = []
        if !settings.calculatorEnabled { names.insert(CalculatorTool.toolName) }
        if !settings.taskChecklistEnabled { names.formUnion(["todo", "complete"]) }
        if !settings.clarifyEnabled { names.insert("clarify") }
        if !settings.artifactsEnabled { names.insert("share_artifact") }
        return names
    }

    /// Upstream's Agent Channel tool names (verbatim). Intel doesn't ship the
    /// channel tools yet (`W-channels`); the set is here for upstream's
    /// Insights redaction in `ToolCallLog`, which keys off these names.
    // MARK: - External surface deny list (upstream; `W-server-api` stage 3)

    /// Host-mutation tool classes that must never be invocable from EXTERNAL
    /// surfaces (upstream's list).
    nonisolated static let externallyDeniedHostToolNames: Set<String> = [
        "file_write", "file_edit", "file_copy", "shell_run", "git_commit", "file_undo",
        "redact_file",
        "write_knowledge", "delete_knowledge", "edit_knowledge",
        "update_skill",
        // Installs catalog content: the person's card is the only consent
        // (upstream #3761), and no external caller can answer it.
        SkillAddTool.toolName,
        // Writes long-term memory that every later chat is primed with (#3693).
        "remember",
        // Sandbox tools run commands on this Mac: never from an external surface.
        "sandbox_exec", "sandbox_write_file", "sandbox_read_file", "sandbox_search_files",
        "sandbox_secret_check", "sandbox_secret_set", "sandbox_process", "sandbox_plugin_register",
        // Intel owner policy (W-computer-use stage 4): Computer Use drives the real
        // screen, mouse and keyboard, so no external caller (MCP, HTTP) ever starts it.
        "computer_use",
    ]

    /// Tool classes the `/mcp/call` bridge (and later the HTTP agent loop)
    /// refuses and `/mcp/tools` hides: host mutation, agent channels, the
    /// built-in Apple app tools (per-agent personal data), and the folder
    /// picker, which would pop a window on this Mac (upstream).
    nonisolated public static let externallyDeniedToolNames: Set<String> =
        externallyDeniedHostToolNames.union(agentChannelToolNames).union(AppleApp.allToolNames)
        .union([PromptWorkingFolderTool.toolName])

    /// Whether `name` is blocked because an external surface drives the call.
    /// (Upstream's authenticated folder-bounded exception comes with the
    /// agent-run routes, stage 4.)
    nonisolated static func isDeniedForCurrentSurface(_ name: String) -> Bool {
        ChatExecutionContext.isExternalSurface && externallyDeniedToolNames.contains(name)
    }

    /// The structured refusal external callers get for denied tool classes.
    nonisolated static func externalSurfaceDenialEnvelope(tool: String) -> String {
        if ChatExecutionContext.hasRemoteReviewer {
            // The owner's own phone (upstream): say why in terms they can act
            // on, so the model's reply tells them to pick this up on the Mac
            // instead of just reporting a failure. `requires_mac` lets the
            // phone label the tool row "Needs your Mac" rather than "Failed"
            // (MOBILE_PROTOCOL §16).
            return ToolEnvelope.failure(
                kind: .rejected,
                message:
                    "'\(tool)' can't run from the Osaurus phone app: it writes files, runs commands "
                    + "or uses the user's personal apps on their Mac, which only the Mac itself may do. "
                    + "Tell the user this step needs their Mac and they can continue this chat there.",
                tool: tool,
                retryable: false,
                metadata: ["requires_mac": true]
            )
        }
        return ToolEnvelope.failure(
            kind: .rejected,
            message:
                "'\(tool)' is not available to external callers. This tool can only run from the Osaurus app.",
            tool: tool
        )
    }

    nonisolated static let agentChannelToolNames: Set<String> = [
        "agent_channel_list_connections",
        "agent_channel_diagnostics",
        "agent_channel_list_spaces",
        "agent_channel_list_rooms",
        "agent_channel_read_messages",
        "agent_channel_read_thread",
        "agent_channel_search_messages",
        "agent_channel_draft_message",
        "agent_channel_send_message",
        "agent_channel_reply_thread",
        "agent_channel_edit_message",
        "agent_channel_delete_message",
        "agent_channel_add_reaction",
        "agent_channel_remove_reaction",
        "agent_channel_send_typing",
        "agent_channel_imessage_send_attachment",
        "agent_channel_imessage_send_effect",
        "agent_channel_imessage_create_poll",
        "agent_channel_imessage_manage_group",
        "agent_channel_whatsapp_send_attachment",
        "agent_channel_publish",
    ]

    /// Self-scheduling tools; the agent's Self-scheduling switch is the grant
    /// (`effectiveSelfSchedulingEnabled`), bypassing the Tools-tab allowlist.
    nonisolated static let selfSchedulingToolNames: Set<String> = ["schedule_next_run", "cancel_next_run", "notify"]

    /// The `speak` tool; the agent's Speak Tool switch is the grant
    /// (`effectiveSpeakEnabled`), bypassing the Tools-tab allowlist.
    nonisolated static let speakToolName = "speak"

    /// `image` / `video` (upstream names): the agent's Images / Video
    /// switches are the grants (`effectiveImageEnabled` /
    /// `effectiveVideoEnabled`), bypassing the Tools-tab allowlist.
    nonisolated static let imageToolName = "image"
    nonisolated static let videoToolName = "video"
    nonisolated static let appleScriptToolNames: Set<String> = [AppleScriptTool.toolName, MacQueryTool.toolName]
    nonisolated static let browserUseToolName = BrowserUseTool.toolName
    nonisolated static let computerUseToolName = ComputerUseTool.toolName
    nonisolated static let spawnAgentToolName = SubagentCapabilityRegistry.spawnAgentToolName

    init() {
        loadPersistedPolicies()
        registerKnowledgeTools()
        registerDatabaseTools()
        registerAppleAppTools()
        registerAgentLoopTools()
        registerSelfSchedulingTools()
        registerWebSearchTools()
        registerOutputTools()
        let folderPrompt = PromptWorkingFolderTool()
        toolsByName[folderPrompt.name] = folderPrompt
        builtInToolNames.insert(folderPrompt.name)
        // Automatic tool discovery (docs/TOOL_DISCOVERY_INTEL.md).
        let capabilities = CapabilitiesTool()
        toolsByName[capabilities.name] = capabilities
        builtInToolNames.insert(capabilities.name)
        registerIntelOrchestratorTools()
    }

    private func registerIntelOrchestratorTools() {
        let tools: [OsaurusTool] = [
            OsaurusConfigTool(),
            IntelOrchestratorDelegationTool(),
            IntelOrchestratorTargetsTool(),
            // Upstream's in-app guide (`osaurus_help`, W-ui-misc).
            OsaurusHelpTool(),
            // Read-only configuration snapshot (W-subagents stage 4).
            OsaurusInspectTool(),
        ]
        for tool in tools {
            toolsByName[tool.name] = tool
            builtInToolNames.insert(tool.name)
        }
    }

    func resolveExecutionMode(folderContext: FolderContext?, autonomousEnabled: Bool) -> ExecutionMode { .none }

    // M12 Gap 3: real tool storage + dispatch. The Intel chat already runs the
    // full agent tool-loop (ChatView sends `toolSpecs` and calls
    // `ToolRegistry.shared.execute`); it was inert only because this registry
    // held nothing and `execute` returned canned text. Folder tools
    // (file_read/write/edit/search/tree, shell_run, git_*) register here via
    // FolderToolManager when a working folder is selected, and unregister when
    // it's cleared. No sandbox/DB/capability built-ins (those are amputated) —
    // the folder tool suite is the Intel-supported set.
    ///
    /// Intel's registry isn't `@MainActor` (upstream's is), and tools register
    /// from several threads while main-actor listeners list them
    /// (`AgentManager` on `.toolsListChanged`). Unguarded, that crashed in
    /// `listAllTools()` (2026-11-28), so the storage and its memo are locked.
    private var toolsByName: [String: OsaurusTool] {
        get {
            storageLock.lock()
            defer { storageLock.unlock() }
            return storedTools
        }
        _modify {
            storageLock.lock()
            defer {
                invalidateListToolsLocked()
                storageLock.unlock()
            }
            yield &storedTools
        }
        set {
            storageLock.lock()
            defer { storageLock.unlock() }
            storedTools = newValue
            invalidateListToolsLocked()
        }
    }
    // The registry is `@MainActor` like upstream's, so the lock is no longer
    // what makes the storage safe; it is kept as cheap defence in depth.
    private var storedTools: [String: OsaurusTool] = [:]
    private let storageLock = NSRecursiveLock()
    /// Memoized `listTools()` (upstream #1672): it sorts every tool and builds
    /// each schema, slow enough on render paths to stall the main thread.
    /// Cleared whenever the tools or the global switches change.
    private var cachedListTools: [ToolEntry]?
    /// Bumped on every invalidation, so a list built from an older snapshot is
    /// never memoized.
    private var listToolsGeneration = 0

    private func invalidateListTools() {
        storageLock.lock()
        defer { storageLock.unlock() }
        invalidateListToolsLocked()
    }

    private func invalidateListToolsLocked() {
        listToolsGeneration &+= 1
        cachedListTools = nil
    }

    /// Knowledge retrieval is a real built-in on Intel. Visibility is gated
    /// by the agent/project grant scope at prompt composition and again at
    /// execution time inside each tool; registration itself is global so the
    /// tool loop can resolve an approved call without per-agent mutation.
    /// Upstream built-ins Intel never registered until 2026-10-11
    /// (W-tools-misc): `share_artifact` (baseline), `render_chart` and
    /// `search_memory` (per-agent switches, filtered at composition).
    private func registerOutputTools() {
        let tools: [OsaurusTool] = [
            ShareArtifactTool(), RenderChartTool(), SearchMemoryTool(),
            // Its write side (#3693): gated with `search_memory` plus Memory.
            RememberTool(),
            // Cloud media (`W-media-generation`); each agent's own switch is
            // the grant, like `speak`.
            ImageTool(), VideoTool(),
            // AppleScript automation (`W-applescript-agent`); the agent's
            // AppleScript switch is the grant.
            AppleScriptTool(), MacQueryTool(),
            // Browser Use (`W-browser-use`); the agent's switch is the grant.
            BrowserUseTool(),
            // Computer Use (`W-computer-use` stage 4); the agent's switch is
            // the grant and the kind refuses unattended runs.
            ComputerUseTool(),
            // Agent delegation (`W-subagents` stage 3); the launcher's Spawn
            // pool is the grant and the tool owns its approval.
            SpawnAgentTool(),
        ]
        for tool in tools {
            toolsByName[tool.name] = tool
            builtInToolNames.insert(tool.name)
        }
    }

    private func registerKnowledgeTools() {
        let tools: [OsaurusTool] = [
            SearchKnowledgeTool(),
            ReadKnowledgeTool(),
            ListKnowledgeTool(),
            WriteKnowledgeTool(),
            EditKnowledgeTool(),
            // Skill self-improvement (upstream Classic `update_skill`); on demand,
            // see `onDemandBuiltInToolNames`.
            SkillUpdateTool(),
            // Adds a catalog skill after the person approves (upstream #3761);
            // on demand, and never offered to runs nobody is watching.
            SkillAddTool(),
            DeleteKnowledgeTool(),
            FlagKnowledgeStaleTool(),
            ListKnowledgeTicketsTool(),
            UpdateKnowledgeTicketTool(),
        ]
        for tool in tools {
            toolsByName[tool.name] = tool
            builtInToolNames.insert(tool.name)
        }
    }

    private func registerDatabaseTools() {
        let tools: [OsaurusTool] = [
            DBSchemaTool(), DBCreateTableTool(), DBAlterTableTool(), DBMigrateTool(),
            DBInsertTool(), DBUpsertTool(), DBUpdateTool(), DBDeleteTool(), DBRestoreTool(),
            DBQueryTool(), DBExecuteTool(), DBImportTool(), DBExportTool(),
            DBDefineViewTool(), DBRunViewTool(), DBListViewsTool(), DBDropViewTool(),
        ]
        assert(Set(tools.map(\.name)) == Self.databaseToolNames)
        for tool in tools {
            toolsByName[tool.name] = tool
            builtInToolNames.insert(tool.name)
        }
    }

    private func registerAgentLoopTools() {
        let tools: [OsaurusTool] = [TodoTool(), CompleteTool(), ClarifyTool(), CurrentTimeTool(), CalculatorTool()]
        assert(Set(tools.map(\.name)) == Self.agentLoopToolNames)
        for tool in tools {
            toolsByName[tool.name] = tool
            builtInToolNames.insert(tool.name)
        }
        // Upstream registers `speak` with the agent-loop tools; on Intel it
        // is gated separately on the Speak Tool switch.
        let speak = SpeakTool()
        toolsByName[speak.name] = speak
        builtInToolNames.insert(speak.name)
    }

    private func registerSelfSchedulingTools() {
        let tools: [OsaurusTool] = [ScheduleNextRunTool(), CancelNextRunTool(), NotifyTool()]
        assert(Set(tools.map(\.name)) == Self.selfSchedulingToolNames)
        for tool in tools {
            toolsByName[tool.name] = tool
            builtInToolNames.insert(tool.name)
        }
    }

    private func registerAppleAppTools() {
        let tools = AppleAppToolCatalog.makeTools()
        assert(Set(tools.map(\.name)) == Self.appleAppToolNames)
        for tool in tools {
            toolsByName[tool.name] = tool
            builtInToolNames.insert(tool.name)
        }
    }

    /// First-party web search is available on Intel without the legacy native
    /// plugin. Prompt composition controls per-agent visibility.
    private func registerWebSearchTools() {
        let tools: [OsaurusTool] = [
            WebSearchTool(),
            SearchAndExtractTool(),
        ]
        for tool in tools {
            toolsByName[tool.name] = tool
            builtInToolNames.insert(tool.name)
        }
    }

    /// Register (or overwrite) a tool by name. Used by FolderToolManager.
    func register(_ tool: OsaurusTool) {
        mcpToolNames.remove(tool.name)
        pluginToolGroups.removeValue(forKey: tool.name)
        store(tool)
    }

    private func store(_ tool: OsaurusTool) {
        toolsByName[tool.name] = tool
        ToolWirePropertyOrder.register(toolName: tool.name, order: tool.parameterOrder)
        objectWillChange.send()
        NotificationCenter.default.post(name: .toolsListChanged, object: nil)
    }

    /// Names of remote MCP-provider tools (tracked so the capability picker can
    /// bucket them under their provider). M12 follow-up.
    private var mcpToolNames: Set<String> = []

    /// Register a remote MCP provider's tool. The real MCPProviderManager
    /// (un-excluded) registers each connected remote tool here so the chat
    /// tool-loop + ToolsManagerView + capability picker see them. False, and
    /// nothing changes, when the name belongs to one of Osaurus's own tools
    /// (a provider "Search" with a tool "memory" is exposed as
    /// `search_memory`).
    @discardableResult
    func registerMCPTool(_ tool: OsaurusTool) -> Bool {
        guard !isReservedToolName(tool.name) else {
            NSLog("[Osaurus] MCP tool '%@' not loaded: a built-in tool has this name", tool.name)
            return false
        }
        pluginToolGroups.removeValue(forKey: tool.name)
        mcpToolNames.insert(tool.name)
        store(tool)
        return true
    }

    /// Native (this-fork) plugin tools: toolName -> plugin display name. Lets
    /// the capability picker bucket them under their plugin and the Tools tab
    /// surface them, just like MCP-provider tools.
    private var pluginToolGroups: [String: String] = [:]

    /// Register a native plugin's tool, grouped under `group` (the plugin's
    /// display name) so it shows as a selectable per-plugin capability.
    ///
    /// False, and nothing changes, when the name belongs to one of Osaurus's
    /// own tools: unlike upstream, which lets a plugin replace a built-in and
    /// only logs it, Intel keeps the built-in (2026-12-24). The plugin's
    /// other tools load as usual.
    @discardableResult
    func registerPluginTool(_ tool: OsaurusTool, group: String) -> Bool {
        if isReservedToolName(tool.name) {
            NSLog("[Osaurus] '%@': tool '%@' not loaded: a built-in tool has this name", group, tool.name)
            return false
        }
        mcpToolNames.remove(tool.name)
        pluginToolGroups[tool.name] = group
        store(tool)
        return true
    }

    // MARK: Names that belong to Osaurus

    /// The folder tools' names, whether or not a folder was ever opened.
    static let reservedFolderToolNames: Set<String> = Set(
        (FolderToolFactory.buildCoreTools() + FolderToolFactory.buildGitTools()).map(\.name))

    /// True for a name one of Osaurus's own tools has or will have: the
    /// launch built-ins, the folder tools and the sandbox tools. Checked by
    /// name, so load order does not matter.
    func isReservedToolName(_ name: String) -> Bool {
        builtInToolNames.contains(name)
            || Self.reservedFolderToolNames.contains(name)
            || BuiltinSandboxTools.allToolNames.contains(name)
    }

    /// Which of a plugin's tool names are not loaded because Osaurus has a
    /// tool with that name.
    func toolNamesNotLoaded(_ names: [String]) -> [String] {
        names.filter { isReservedToolName($0) }.sorted()
    }

    /// The same for an installed, loaded plugin.
    func toolNamesNotLoaded(fromPlugin pluginId: String) -> [String] {
        let tools = PluginManager.shared.loadedPlugin(for: pluginId)?.tools.map(\.name) ?? []
        return toolNamesNotLoaded(tools)
    }

    /// Tool names belonging to native plugins (for the Tools tab grouping).
    var pluginToolNames: Set<String> { Set(pluginToolGroups.keys) }

    // MARK: Tool source predicates (for AgentCapabilityManagerView grouping)

    /// Always-loaded first-party tools. Per-agent visibility is filtered while
    /// composing the prompt.
    private(set) var builtInToolNames: Set<String> = []

    /// True for one of Osaurus's own always-loaded tools; no plugin can take
    /// such a name. As upstream, the saved per-tool switch never turns a
    /// built-in off; the per-agent switches and the permission policy are
    /// what gate it.
    private func isLiveBuiltIn(_ name: String) -> Bool { builtInToolNames.contains(name) }

    /// Built-in sandbox tool names that are registered right now
    /// (W-seatbelt-sandbox stage 3). Empty until an opted-in agent first
    /// uses the sandbox: nothing registers for everyone else.
    var builtInSandboxToolNames: Set<String> {
        BuiltinSandboxTools.allToolNames.filter { toolsByName[$0] != nil }
    }

    /// Register a sandbox tool. Like upstream's `registerSandboxTool`, minus
    /// the runtime-managed flag (Intel derives it from `isSandboxTool`).
    func registerSandboxTool(_ tool: OsaurusTool) {
        register(tool)
    }

    /// Tear down every registered built-in sandbox tool.
    func unregisterAllBuiltinSandboxTools() {
        unregister(names: Array(builtInSandboxToolNames))
    }

    /// Read-only snapshot of built-in sandbox tool names (mirrors upstream).
    var builtInSandboxToolNamesSnapshot: Set<String> { builtInSandboxToolNames }

    /// Folder-scoped tools provided by FolderToolManager (file_read, file_write,
    /// shell_run, etc.). FolderToolManager is un-excluded on Intel.
    static var folderToolNames: Set<String> {
        MainActor.assumeIsolated {
            Set(FolderToolManager.shared.folderToolNames)
        }
    }

    /// Runtime-managed tools = folder tools + built-in sandbox tools.
    /// Mirrors upstream: `folderToolNames.union(builtInSandboxToolNames)`.
    var runtimeManagedToolNames: Set<String> {
        Self.folderToolNames.union(builtInSandboxToolNames)
    }

    func isMCPTool(_ name: String) -> Bool { mcpToolNames.contains(name) }

    /// Built-in (always-registered) tools; the Tools catalog files them
    /// under Built-in.
    func isBuiltInTool(_ name: String) -> Bool { builtInToolNames.contains(name) }

    /// Plugin, MCP and other non-built-in tools: in Auto mode these are
    /// loaded on demand through `capabilities` instead of being sent up
    /// front (docs/TOOL_DISCOVERY_INTEL.md). Built-ins, folder tools and the
    /// Orchestrator's tools never are. Main actor: reads the folder tools.
    @MainActor
    func isLoadableDynamicTool(_ name: String) -> Bool {
        toolsByName[name] != nil
            && !builtInToolNames.contains(name)
            && !runtimeManagedToolNames.contains(name)
            && !Self.orchestratorOnlyToolNames.contains(name)
    }

    /// Immutable snapshot of every name `isLoadableDynamicTool` classifies as
    /// dynamic (upstream #2632 `dynamicToolNameSnapshot`). Feeds
    /// `AgentTaskState.dynamicToolClassifier`: the registry is MainActor-bound
    /// while the loop runs nonisolated, so the loop gets a value snapshot. The
    /// classifier is advisory-only, so a tool registered mid-run is merely
    /// missed until the next run.
    @MainActor
    func dynamicToolNameSnapshot() -> Set<String> {
        Set(toolsByName.keys.filter { isLoadableDynamicTool($0) })
    }

    /// Specs for the named registered tools (loaded capabilities), skipping
    /// names that are no longer registered.
    func openAISpecs(named names: [String]) -> [Tool] {
        // A loaded capability can never be a sandbox tool for an agent that
        // has not opted in (owner policy: the sandbox only ever restricts).
        let currentAgent = ChatExecutionContext.currentAgentId
        return names.compactMap { name in
            guard isGlobalEnabled(name) else { return nil }
            if isSandboxTool(name), !SandboxToolGate.allows(name, agentId: currentAgent) { return nil }
            return toolsByName[name].map { sandboxAwareSpec($0, agentId: currentAgent) }
        }
    }

    /// Native x86_64 plugin tools (this fork). True for tools registered via
    /// `registerPluginTool` so the picker buckets them under their plugin.
    func isPluginTool(_ name: String) -> Bool { pluginToolGroups[name] != nil }

    /// The sandbox tool family: the built-in `sandbox_*` tools and the tools of
    /// sandbox plugins an agent installed (stage 4).
    func isSandboxTool(_ name: String) -> Bool {
        BuiltinSandboxTools.allToolNames.contains(name) || SandboxPluginManager.shared.isPluginTool(name)
    }

    /// The spec a given agent sees. `sandbox_exec` advertises its
    /// `background` flag only to agents whose own switch is on.
    func sandboxAwareSpec(_ tool: OsaurusTool, agentId: UUID?) -> Tool {
        // An agent set to Memory scope "This agent only" is not offered the
        // cross-agent `agent_id` argument (the tool also ignores it).
        if tool is SearchMemoryTool, MemoryScopeResolver.restrictedAgentId(for: agentId) != nil {
            return SearchMemoryTool.scopedAgentSpec()
        }
        guard tool is SandboxExecTool else { return tool.asOpenAITool() }
        let background = agentId.flatMap { SandboxToolGate.config(for: $0) }?.backgroundProcessEnabled == true
        return SandboxExecTool(backgroundEnabled: background).asOpenAITool()
    }

    /// The provider/plugin group a tool belongs to: MCP provider name for
    /// remote tools, the plugin display name for native plugin tools.
    func groupName(for toolName: String) -> String? {
        if let group = pluginToolGroups[toolName] { return group }
        guard let tool = toolsByName[toolName] else { return nil }
        if let mcp = tool as? MCPProviderTool { return mcp.providerName }
        return nil
    }

    /// Explicit per-tool enablement and policy overrides, for the declarative
    /// config exporter/planner (upstream Classic `explicitToolSettings`).
    /// Intel keeps the global switch as `disabledToolNames`, so only
    /// switched-off tools appear in `enabled`.
    func explicitToolSettings() -> (enabled: [String: Bool], policies: [String: ToolPermissionPolicy]) {
        (Dictionary(uniqueKeysWithValues: disabledToolNames.filter { !isGlobalEnabled($0) }.map { ($0, false) }), _policies)
    }

    /// Which portable group owns a tool, for the declarative config document:
    /// MCP tools by server NAME, native plugin tools by plugin id (Intel
    /// groups plugin tools under the plugin's display name, so the id is
    /// looked up from the loaded plugins). Built-in tools return nil.
    @MainActor
    func portableToolGroup(for toolName: String) -> PortableToolGroup? {
        guard let tool = toolsByName[toolName] else { return nil }
        if let mcp = tool as? MCPProviderTool { return .mcpServer(mcp.providerName) }
        if let group = pluginToolGroups[toolName] {
            let id =
                PluginManager.shared.plugins.first {
                    ($0.plugin.manifest.name ?? $0.plugin.id) == group
                }?.plugin.id ?? group
            return .plugin(id)
        }
        return nil
    }

    /// Every registered tool name keyed by its portable group. Tools with no
    /// group are omitted. Snapshot for the declarative exporter/applier.
    @MainActor
    func portableToolGroups() -> [PortableToolGroup: [String]] {
        var groups: [PortableToolGroup: [String]] = [:]
        for name in toolsByName.keys {
            guard let group = portableToolGroup(for: name) else { continue }
            groups[group, default: []].append(name)
        }
        for key in groups.keys { groups[key]?.sort() }
        return groups
    }

    /// Unload a plugin's tools. Only names a plugin or MCP tool actually
    /// holds are removed: a name that was refused belongs to a built-in,
    /// folder or sandbox tool, which must stay.
    func unregisterExtensionTools(names: [String]) {
        unregister(names: names.filter { pluginToolGroups[$0] != nil || mcpToolNames.contains($0) })
    }

    /// Remove tools by name. Used by FolderToolManager when the folder clears
    /// and by MCPProviderManager on disconnect.
    func unregister(names: [String]) {
        guard !names.isEmpty else { return }
        for name in names {
            mcpToolNames.remove(name)
            pluginToolGroups.removeValue(forKey: name)
            toolsByName.removeValue(forKey: name)
        }
        objectWillChange.send()
        NotificationCenter.default.post(name: .toolsListChanged, object: nil)
    }

    /// Tool names the user has switched OFF in the Tools tab, persisted by
    /// bare name. Read through `isGlobalEnabled`, which ignores an entry whose
    /// name is now a built-in's.
    private var disabledToolNames: Set<String> = [] {
        didSet { invalidateListTools() }
    }

    /// OpenAI-compatible specs for the currently registered tools, fed into
    /// `ComposedContext.tools` so the model sees them on the next send.
    /// Globally-disabled tools are filtered out.
    /// Built-ins kept out of every default tool list and sent only when a caller
    /// asks for them by name through `openAISpecs(named:)` (upstream Classic's
    /// `onDemandBuiltInToolNames`: a spec in the baseline is a spec in every
    /// cached prompt prefix). Intel has no `capabilities_load`, so the
    /// composer pre-loads `update_skill` for an editable slash-invoked skill
    /// (`SkillManager.preloadedToolNames`), once that wiring lands.
    nonisolated static let onDemandBuiltInToolNames: Set<String> = [
        "update_skill",
        SkillAddTool.toolName,
    ]

    func openAISpecs(for agentID: UUID? = nil) -> [Tool] {
        // Sandbox tools reach only the agent that opted in; every other
        // caller (no agent, Default agent, other agents) never sees them.
        return toolsByName.values
            .filter { !Self.onDemandBuiltInToolNames.contains($0.name) }
            .filter { !isSandboxTool($0.name) || SandboxToolGate.allows($0.name, agentId: agentID) }
            .filter { isGlobalEnabled($0.name) }
            .filter { tool in
                !Self.orchestratorOnlyToolNames.contains(tool.name)
                    || agentID == Agent.defaultId
            }
            .sorted { $0.name < $1.name }
            .map { sandboxAwareSpec($0, agentId: agentID) }
    }

    func execute(name: String, argumentsJSON: String) async throws -> String {
        // External-surface deny list (upstream): refuse host-mutating and
        // app-only tool classes for MCP / HTTP-initiated executions.
        if Self.isDeniedForCurrentSurface(name) {
            return Self.externalSurfaceDenialEnvelope(tool: name)
        }
        // Intel asks for approval in the chat engine, before `execute`, so an
        // external caller would bypass the card. Upstream's gate refuses
        // `.ask` tools for callers with no approval UI; refuse them here.
        if ChatExecutionContext.isExternalSurface || ChatExecutionContext.denyUnapprovedToolPrompts {
            switch effectivePolicy(for: name, argumentsJSON: argumentsJSON) {
            case .deny:
                throw NSError(
                    domain: "ToolRegistry", code: 3,
                    userInfo: [NSLocalizedDescriptionKey: "Execution denied by policy for tool: \(name)"])
            case .ask where !handlesOwnApproval(for: name):
                throw NSError(
                    domain: "ToolRegistry", code: 3,
                    userInfo: [
                        NSLocalizedDescriptionKey:
                            "Tool '\(name)' needs approval in the Osaurus app, which external callers can't give. Set it to Auto in Tools to allow it here."
                    ])
            default:
                break
            }
        }
        // Read-only working folder (upstream 1.0): judged on the live setting
        // at every call, whatever the request's schema offered.
        if let refusal = readOnlyFolderRefusal(for: name) {
            return refusal
        }
        if let denial = await runtimeCapabilityDenial(for: name) {
            return denial
        }
        // Count real tool work for the run so `todo` can tell progress from
        // assertion (upstream; recorded at dispatch, success or not).
        ChatExecutionContext.agentTodoRunScope?.recordToolExecution(name: name)
        guard let tool = toolsByName[name] else {
            return ToolEnvelope.failure(
                kind: .toolNotFound,
                message:
                    "Tool '\(name)' is not registered. Pick a working folder to enable file/shell tools.",
                tool: name
            )
        }
        // Upstream's registry boundary (IntelToolRegistryBoundary.swift):
        // tool-owned shape repair, then schema coercion + validation. An
        // invalid call returns its `invalid_args` envelope without running
        // (the cloud engine also checks this before the approval card).
        let effectiveArgumentsJSON: String
        switch await Self.preflight(tool: tool, name: name, argumentsJSON: argumentsJSON) {
        case .rejected(let envelopeJSON):
            return envelopeJSON
        case .ready(let checked):
            effectiveArgumentsJSON = checked
        }
        // Every result is normalized (lossless compression, envelope, the
        // universal byte cap) and every body runs under the 120 s wall-clock
        // race unless the tool streams and opts out (upstream).
        let runBody: () async throws -> String = {
            if tool.bypassRegistryTimeout {
                return try await Self.normalizeExecutedToolResult(
                    try await Self.runToolBodyUntimed(tool, argumentsJSON: effectiveArgumentsJSON),
                    tool: name
                )
            }
            return try await Self.normalizeExecutedToolResult(
                try await Self.runToolBody(
                    tool,
                    argumentsJSON: effectiveArgumentsJSON,
                    timeoutSeconds: Self.defaultToolTimeoutSeconds
                ),
                tool: name
            )
        }
        // File history (upstream #2907 part A, docs/FILE_HISTORY_INTEL.md):
        // wrap mutating calls in a journal capture so every file the call
        // creates, edits, or deletes lands in the owning chat's history (and
        // can be reverted). Only when the call is attributable (session id
        // bound), and only the EXECUTING chat's folder (TaskLocal, never a
        // process-wide folder). Intel has no sandbox or bridge roots.
        if let sessionId = ChatExecutionContext.currentSessionId, !sessionId.isEmpty,
            tool.mutatesSandboxWorkspace || tool.mutatesHostFolder
        {
            let context = FileChangeCapture.Context(
                sessionId: sessionId,
                toolName: name,
                toolCallId: ChatExecutionContext.currentToolCallId,
                turnId: ChatExecutionContext.currentAssistantTurnId,
                folderRoot: ChatExecutionContext.currentFolderRoot
            )
            return try await FileChangeCapture.run(
                tool: tool,
                argumentsJSON: effectiveArgumentsJSON,
                context: context
            ) {
                try await runBody()
            }
        }
        return try await runBody()
    }

    /// The `invalid_args` envelope `execute` would return for these
    /// arguments, or nil when they pass. The cloud engine calls it before the
    /// approval card so nobody is asked to approve a call that cannot run
    /// (upstream runs preflight before its permission gate).
    func preflightRejection(name: String, argumentsJSON: String) async -> String? {
        // A call the read-only folder refuses raises no approval card.
        if let refusal = readOnlyFolderRefusal(for: name) { return refusal }
        guard let tool = toolsByName[name] else { return nil }
        let outcome = await Self.preflight(tool: tool, name: name, argumentsJSON: argumentsJSON)
        if case .rejected(let envelopeJSON) = outcome { return envelopeJSON }
        return nil
    }

    /// True for `PerCallApprovalTool`s: every call needs its own approval.
    func requiresApprovalEveryCall(_ name: String) -> Bool {
        (toolsByName[name] as? any PerCallApprovalTool)?.requiresApprovalEveryCall == true
    }

    /// Upstream's name for `requiresApprovalEveryCall(_:)`, used by the
    /// Tools catalog (the policy menu hides Auto for these tools).
    func requiresPerCallApproval(_ name: String) -> Bool {
        // Upstream #3481: MCP tools are pre-grantable, so the menu offers Auto
        // for them; a destructive one is left out of blanket approvals instead.
        requiresApprovalEveryCall(name)
    }

    /// Whether the registered tool asks on every call for SOME arguments
    /// (`ArgumentAwarePerCallApprovalTool`, e.g. `mail_compose` with
    /// `send: true`): `auto` still covers the other calls, so the planner adds
    /// a caveat instead of hiding the option (upstream).
    func mayRequirePerCallApproval(_ name: String) -> Bool {
        if toolsByName[name] is MCPProviderTool { return false }
        return toolsByName[name] is ArgumentAwarePerCallApprovalTool
    }

    /// O(1) single-tool lookup as a `ToolEntry` (upstream API; the Tools
    /// catalog patches one row after a toggle instead of relisting).
    func entry(named name: String) -> ToolEntry? {
        guard let tool = toolsByName[name] else { return nil }
        return ToolEntry(
            name: tool.name,
            description: tool.description,
            enabled: isGlobalEnabled(tool.name),
            parameters: tool.parameters
        )
    }

    /// Why a tool is callable now, loadable through the `capabilities`
    /// gateway, or unavailable (upstream #W-tool-catalog-ui). Read-only
    /// diagnostic: the composer and `runtimeCapabilityDenial` still enforce
    /// what is offered. Intel has no execution modes or preflight search, so
    /// those parameters only exist for signature parity.
    func availability(
        forTool toolName: String,
        agentAllowedNames: Set<String>? = nil,
        executionMode: Any? = nil,
        selectedPreflightNames: Set<String>? = nil
    ) -> ToolAvailability {
        guard toolsByName[toolName] != nil else {
            return ToolAvailability(
                toolName: toolName,
                runtime: nil,
                groupName: nil,
                reasonCodes: [.notRegistered],
                detail: L("tool is not registered; install or enable the plugin/provider that owns it")
            )
        }
        let builtIn = builtInToolNames.contains(toolName)
        let runtimeManaged = runtimeManagedToolNames.contains(toolName)
        let dynamic = !builtIn && !runtimeManaged
        let runtime: String =
            isMCPTool(toolName) ? "mcp" : isPluginTool(toolName) ? L("plugin") : builtIn ? L("builtin") : L("native")
        var reasons: [ToolAvailabilityReasonCode] = []
        var details: [String] = []
        func append(_ reason: ToolAvailabilityReasonCode, _ detail: String) {
            if !reasons.contains(reason) { reasons.append(reason) }
            details.append(detail)
        }
        if !isGlobalEnabled(toolName) { append(.disabled, L("globally disabled")) }
        if dynamic, let agentAllowedNames, !agentAllowedNames.contains(toolName) {
            append(.hiddenByAgentScope, L("not enabled for this agent"))
        }
        if let policy = policyInfo(for: toolName) {
            if policy.effectivePolicy == .deny { append(.permissionBlocked, L("permission policy is deny")) }
            let missing = policy.systemPermissionStates.filter { !$0.value }.map { $0.key.displayName }.sorted()
            if !missing.isEmpty {
                append(.missingPermission, L("missing system permission(s): \(missing.joined(separator: ", "))"))
            }
        }
        if reasons.isEmpty {
            if dynamic {
                append(.loadableViaCapabilitiesLoad, L("registered \(runtime) tool; load with capabilities_load"))
            } else {
                append(.alreadyLoaded, L("registered \(runtime) tool; already in the active baseline"))
            }
        }
        return ToolAvailability(
            toolName: toolName,
            runtime: runtime,
            groupName: groupName(for: toolName),
            reasonCodes: reasons,
            detail: details.joined(separator: "; ")
        )
    }

    /// Per-call check for one concrete call: static per-call tools, plus
    /// `ArgumentAwarePerCallApprovalTool`s whose arguments demand it (for
    /// example `mail_compose` with `send: true`).
    func requiresApprovalEveryCall(_ name: String, argumentsJSON: String) -> Bool {
        if requiresApprovalEveryCall(name) { return true }
        return (toolsByName[name] as? any ArgumentAwarePerCallApprovalTool)?
            .requiresApprovalEveryCall(argumentsJSON: argumentsJSON) == true
    }

    /// The policy that applies to this exact call: the tool's effective
    /// policy, raised from Auto to Ask when the call must be approved every
    /// time. Every approval site uses this, never the bare policy.
    func effectivePolicy(for name: String, argumentsJSON: String) -> ToolPermissionPolicy {
        let policy = policyInfo(for: name)?.effectivePolicy ?? .auto
        if policy == .auto, requiresApprovalEveryCall(name, argumentsJSON: argumentsJSON) { return .ask }
        return policy
    }

    /// What `ToolApprovalSafety` needs to know about a call (#3434): whether
    /// it must be approved every time, runs its own review, or is a tool its
    /// server declares destructive. Unknown tools are treated as having
    /// their own review, so nothing unregistered is ever auto-answered.
    func approvalSafetyFacts(for name: String, argumentsJSON: String) -> ToolApprovalSafety.Facts {
        guard let tool = toolsByName[name] else {
            return ToolApprovalSafety.Facts(toolName: name, handlesOwnApproval: true)
        }
        return ToolApprovalSafety.Facts(
            toolName: name,
            requiresApprovalEveryCall: requiresApprovalEveryCall(name, argumentsJSON: argumentsJSON),
            handlesOwnApproval: (tool as? any PermissionedTool)?.handlesOwnApproval == true,
            blanketExempt: (tool as? any BlanketApprovalExemptTool)?.isExemptFromBlanketApproval == true
        )
    }

    /// The approval-card manifest for a knowledge write tool (upstream
    /// `KnowledgeWritePreviewingTool`), or nil for every other tool.
    func knowledgeWritePreview(for name: String, argumentsJSON: String) async -> KnowledgeWritePreview? {
        guard let tool = toolsByName[name] as? any KnowledgeWritePreviewingTool else { return nil }
        return await tool.approvalPreview(argumentsJSON: argumentsJSON)
    }

    /// Where calling `name` will land, for the approval card (upstream
    /// `executionSurface(for:argumentsJSON:)`, #2734). Intel has no sandbox
    /// VM (`INC-containers`), so the workspace tools always run on this Mac;
    /// MCP tools follow their provider (HTTP = remote server).
    func executionSurface(for name: String, argumentsJSON: String) async -> ToolExecutionSurface {
        guard let mcp = toolsByName[name] as? MCPProviderTool else { return .nativeHost }
        let providerId = mcp.providerId
        let provider = await MainActor.run {
            MCPProviderManager.shared.configuration.providers.first { $0.id == providerId }
        }
        return .forMCPProvider(transport: provider?.transport, executionHost: provider?.executionHost)
    }

    /// The facts an approval card shows in place of the model's arguments
    /// (`ApprovalFactsTool`), or nil to show the arguments.
    func approvalFacts(for name: String, argumentsJSON: String) async -> String? {
        guard let tool = toolsByName[name] as? any ApprovalFactsTool else { return nil }
        return await tool.approvalFacts(argumentsJSON: argumentsJSON)
    }

    func handlesOwnApproval(for name: String) -> Bool {
        (toolsByName[name] as? any PermissionedTool)?.handlesOwnApproval == true
    }

    /// Exposed (prefixed) names of registered MCP tools whose server-side
    /// name is `canonical`. A registered tool literally named `canonical`
    /// always wins, so nothing is resolved for it.
    /// Every canonical MCP tool name mapped to its exposed names (what
    /// `mcpExposedNames(forCanonical:)` returns for each), as one value
    /// snapshot for nonisolated callers.
    func mcpExposedNameIndex() -> [String: [String]] {
        var index: [String: [String]] = [:]
        for tool in toolsByName.values.compactMap({ $0 as? MCPProviderTool }) {
            index[tool.mcpToolName, default: []].append(tool.name)
        }
        for canonical in Array(index.keys) {
            if toolsByName[canonical] != nil { index[canonical] = nil } else { index[canonical]?.sort() }
        }
        return index
    }

    func mcpExposedNames(forCanonical canonical: String) -> [String] {
        guard toolsByName[canonical] == nil else { return [] }
        return toolsByName.values
            .compactMap { $0 as? MCPProviderTool }
            .filter { $0.mcpToolName == canonical }
            .map(\.name)
            .sorted()
    }

    /// Dispatch is the final capability boundary. Prompt filtering keeps the
    /// model's schema honest, but restored sessions and older models can still
    /// submit a stale tool name. Re-check the live agent/configuration state
    /// here so a tool removed after turn one cannot run silently.
    private func runtimeCapabilityDenial(for name: String) async -> String? {
        if !isGlobalEnabled(name) {
            return ToolEnvelope.failure(
                kind: .unavailable,
                message: "This tool is disabled in the Tools settings.",
                tool: name
            )
        }

        if Self.orchestratorOnlyToolNames.contains(name),
            ChatExecutionContext.currentAgentId != Agent.defaultId
        {
            return ToolEnvelope.failure(
                kind: .unavailable,
                message: "This configuration tool is available only to the built-in Orchestrator.",
                tool: name
            )
        }

        // `prompt_working_folder` is a chat-surface affordance, not an agent
        // capability: the attended chat offers it (bypassing the Tools-tab
        // allowlist) and the tool itself refuses without that chat.
        if name == PromptWorkingFolderTool.toolName { return nil }
        if Self.agentLoopToolNames.contains(name) {
            if let agentId = ChatExecutionContext.currentAgentId,
                AgentManager.shared.effectiveToolsDisabled(for: agentId)
            {
                return ToolEnvelope.failure(
                    kind: .unavailable, message: "Tools are disabled for this agent.", tool: name)
            }
            if let agentId = ChatExecutionContext.currentAgentId, agentId != Agent.defaultId,
                let settings = AgentManager.shared.agent(for: agentId)?.settings,
                Self.disabledOptionalToolNames(settings).contains(name)
            {
                return ToolEnvelope.failure(
                    kind: .unavailable, message: "This tool is switched off for this agent.", tool: name)
            }
            return nil
        }

        // Apple app tools always need an agent that switched the app on;
        // with no agent context (or the Default agent) they never run.
        if let app = AppleApp.app(forTool: name) {
            let agentId = ChatExecutionContext.currentAgentId
            let enabled = agentId.map { AgentManager.shared.effectiveAppleApps(for: $0) } ?? []
            guard let agentId, enabled.contains(app),
                !AgentManager.shared.effectiveToolsDisabled(for: agentId)
            else {
                return ToolEnvelope.failure(
                    kind: .unavailable,
                    message: "\(app.displayName) is not turned on for this agent (Agents → Overview → Apple Apps).",
                    tool: name
                )
            }
            return nil
        }

        // Sandbox tools: the calling agent's own opt-in is the grant (not the
        // Tools-tab allowlist). With no agent, or one that never opted in,
        // they never run, whichever surface calls.
        if isSandboxTool(name) {
            guard let agentId = ChatExecutionContext.currentAgentId,
                SandboxToolGate.allows(name, agentId: agentId)
            else {
                return ToolEnvelope.failure(
                    kind: .unavailable,
                    message: "The sandbox is off for this agent (Agents → Sandbox).",
                    tool: name
                )
            }
            if AgentManager.shared.effectiveToolsDisabled(for: agentId) {
                return ToolEnvelope.failure(
                    kind: .unavailable, message: "Tools are disabled for this agent.", tool: name)
            }
            return nil
        }

        guard let agentId = ChatExecutionContext.currentAgentId else { return nil }

        if AgentManager.shared.effectiveToolsDisabled(for: agentId) {
            return ToolEnvelope.failure(
                kind: .unavailable,
                message: "Tools are disabled for this agent.",
                tool: name
            )
        }

        let liveRuntimeManagedToolNames = await MainActor.run {
            self.runtimeManagedToolNames
        }
        let isKnowledgeTool = Self.knowledgeToolNames.contains(name)
        let isDatabaseTool = Self.databaseToolNames.contains(name)
        if isDatabaseTool {
            // The ability toggle is the grant (Default agent never has it).
            guard AgentManager.shared.effectiveDBEnabled(for: agentId) else {
                return ToolEnvelope.failure(
                    kind: .unavailable,
                    message: "The Database ability is off for this agent.",
                    tool: name
                )
            }
            return nil
        }
        if name == CapabilitiesTool.toolName {
            // Discovery belongs to custom agents in Auto mode (the composer
            // only offers it there); the load itself is authorised against
            // the agent's catalog inside the tool.
            let mode = AgentManager.shared.effectiveToolSelectionMode(for: agentId)
            guard agentId != Agent.defaultId, mode == .auto else {
                return ToolEnvelope.failure(
                    kind: .unavailable,
                    message: "Capability discovery is only available to agents in Auto tool mode.",
                    tool: name
                )
            }
            return nil
        }
        if Self.onDemandBuiltInToolNames.contains(name) {
            // Never in an agent's saved tool list, so the list can't be the
            // grant: `add_skill` checks the catalog switch itself, and both
            // ask for approval first. An approved call was refused here for
            // every agent with a saved list (Rosy build 97).
            return nil
        }
        if name == Self.speakToolName {
            // The Speak Tool switch is the grant (not the allowlist).
            guard AgentManager.shared.effectiveSpeakEnabled(for: agentId) else {
                return ToolEnvelope.failure(
                    kind: .unavailable,
                    message: "The Speak Tool is off for this agent (Agents → Abilities → Output).",
                    tool: name
                )
            }
            return nil
        }
        if name == Self.imageToolName || name == Self.videoToolName {
            // The agent's Image / Video switch is the grant (not the allowlist).
            let enabled =
                name == Self.imageToolName
                ? AgentManager.shared.effectiveImageEnabled(for: agentId)
                : AgentManager.shared.effectiveVideoEnabled(for: agentId)
            guard enabled else {
                return ToolEnvelope.failure(
                    kind: .unavailable,
                    message: name == Self.imageToolName
                        ? "Image generation is off for this agent (Agents → Abilities → Images & Video)."
                        : "Video generation is off for this agent (Agents → Abilities → Images & Video).",
                    tool: name
                )
            }
            return nil
        }
        if name == Self.spawnAgentToolName {
            // A delegated child is never a spawner, and any other caller needs
            // a spawn pool (the grant is the pool, not the Tools-tab
            // allowlist). Gate 4 admission and the permission are judged again
            // by the kind at execution.
            guard ChatExecutionContext.currentSessionSource != .delegation,
                AgentManager.shared.effectiveSpawnAgentAvailable(for: agentId)
            else {
                return ToolEnvelope.failure(
                    kind: .unavailable,
                    message: "Delegation is not available for this agent: it has no spawnable agents.",
                    tool: name
                )
            }
            return nil
        }
        if name == Self.browserUseToolName {
            // The agent's Browser Use switch is the grant (not the allowlist).
            guard AgentManager.shared.effectiveBrowserUseEnabled(for: agentId) else {
                return ToolEnvelope.failure(
                    kind: .unavailable,
                    message: "Browser Use is off for this agent (Agents → Abilities → Browser Use).",
                    tool: name
                )
            }
            return nil
        }
        if name == Self.computerUseToolName {
            // The agent's Computer Use switch is the grant (not the allowlist).
            guard AgentManager.shared.effectiveComputerUseEnabled(for: agentId) else {
                return ToolEnvelope.failure(
                    kind: .unavailable,
                    message: "Computer Use is off for this agent (Agents → Abilities → Subagents → Computer Use).",
                    tool: name
                )
            }
            // Owner policy: never from an unattended or external run.
            if let refusal = ComputerUseKind.unattendedRefusal(
                source: ChatExecutionContext.currentSessionSource,
                isUnattendedDispatch: ChatExecutionContext.isUnattendedDispatch,
                isExternalSurface: ChatExecutionContext.isExternalSurface
            ) {
                return ToolEnvelope.failure(kind: .unavailable, message: refusal, tool: name)
            }
            return nil
        }
        if Self.appleScriptToolNames.contains(name) {
            // The agent's AppleScript switch is the grant (not the allowlist).
            guard AgentManager.shared.effectiveAppleScriptEnabled(for: agentId) else {
                return ToolEnvelope.failure(
                    kind: .unavailable,
                    message: "AppleScript is off for this agent (Agents → Abilities → AppleScript).",
                    tool: name
                )
            }
            return nil
        }
        if Self.selfSchedulingToolNames.contains(name) {
            // The Self-scheduling switch is the grant (not the allowlist).
            guard AgentManager.shared.effectiveSelfSchedulingEnabled(for: agentId) else {
                return ToolEnvelope.failure(
                    kind: .unavailable,
                    message: "Self-scheduling is disabled for this agent.",
                    tool: name
                )
            }
            return nil
        }
        let agentSettings = AgentManager.shared.agent(for: agentId)?.settings
        let switchGranted = Self.switchGrantedBuiltInNames(
            webSearch: agentSettings?.webSearchEnabled ?? false,
            renderChart: agentSettings?.renderChartEnabled ?? false,
            searchMemory: agentSettings?.searchMemoryEnabled ?? false,
            remember: (agentSettings?.searchMemoryEnabled ?? false)
                && !AgentManager.shared.effectiveMemoryDisabled(for: agentId))
        if !isKnowledgeTool,
            let enabled = AgentManager.shared.effectiveEnabledToolNames(for: agentId),
            !Self.isAdmittedBySeededAllowlist(
                name: name,
                enabledToolNames: Set(enabled),
                runtimeManagedToolNames: liveRuntimeManagedToolNames.union(switchGranted)
            )
        {
            return ToolEnvelope.failure(
                kind: .unavailable,
                message: "This tool is not assigned to the active agent.",
                tool: name
            )
        }

        if ["web_search", "search_and_extract"].contains(name) {
            let enabled = AgentManager.shared.agent(for: agentId)?.settings.webSearchEnabled ?? false
            guard enabled else {
                return ToolEnvelope.failure(
                    kind: .unavailable,
                    message: "Web Search is disabled for this agent.",
                    tool: name
                )
            }
        }

        if ["schedule_next_run", "cancel_next_run", "notify"].contains(name),
            !AgentManager.shared.effectiveSelfSchedulingEnabled(for: agentId)
        {
            return ToolEnvelope.failure(
                kind: .unavailable,
                message: "Self-scheduling is disabled for this agent.",
                tool: name
            )
        }

        if isKnowledgeTool {
            let allowed = await MainActor.run {
                var collections = AgentManager.shared.effectiveKnowledgeCollections(for: agentId)
                if let projectId = ChatExecutionContext.currentProjectId,
                    let project = ProjectManager.shared.project(for: projectId)
                {
                    let existing = Set(collections.map(\.id))
                    collections += KnowledgeManager.shared
                        .enabledCollections(withIds: project.knowledgeCollectionIds)
                        .filter { !existing.contains($0.id) }
                }
                return !collections.isEmpty
            }
            guard allowed else {
                return ToolEnvelope.failure(
                    kind: .unavailable,
                    message: "Knowledge is not enabled for this agent or project.",
                    tool: name
                )
            }
        }

        return nil
    }

    /// W-subagents stage 5 (upstream `orchestratorExcludedToolNames`): once
    /// `spawn_agent` is offered the Orchestrator reads its working folder
    /// (`file_read` / `file_search`) to brief agents and read their
    /// deliverables, and agents do the writing, shell, git and file-history
    /// work there. So every other folder tool, and `share_artifact` (agents
    /// deliver files themselves), leaves the Orchestrator's schema. Applies
    /// only to the Default agent and only while delegation is offered; with
    /// no runnable target the Orchestrator keeps its full folder tools.
    nonisolated static func orchestratorExcludesWhenDelegating(
        _ name: String,
        folderToolNames: Set<String>
    ) -> Bool {
        if name == "share_artifact" { return true }
        return folderToolNames.contains(name) && !["file_read", "file_search"].contains(name)
    }

    nonisolated static let orchestratorOnlyToolNames: Set<String> = [
        OsaurusConfigTool.toolName,
        IntelOrchestratorDelegationTool.toolName,
        IntelOrchestratorTargetsTool.toolName,
        OsaurusHelpTool.toolName,
        OsaurusInspectTool.toolName,
    ]

    /// Built-ins that an agent's own switch grants, so a saved tool list never
    /// hides them: `share_artifact` (baseline), Web Search, Charts and Memory
    /// Recall (upstream's `allowed.formUnion` in `SystemPromptComposer`). The
    /// Tools tab lists only plugin and MCP tools (#2050), so a saved list can't
    /// name them. Used by the composer and by the dispatch check, which must
    /// agree. Found 2026-11-28: agents with a saved list lost web search.
    nonisolated static func switchGrantedBuiltInNames(
        webSearch: Bool, renderChart: Bool, searchMemory: Bool, remember: Bool = false
    ) -> Set<String> {
        var names: Set<String> = ["share_artifact"]
        if webSearch { names.formUnion(["web_search", "search_and_extract"]) }
        if renderChart { names.insert("render_chart") }
        if searchMemory { names.insert("search_memory") }
        if remember { names.insert("remember") }
        return names
    }

    nonisolated static func isAdmittedBySeededAllowlist(
        name: String,
        enabledToolNames: Set<String>,
        runtimeManagedToolNames: Set<String>
    ) -> Bool {
        enabledToolNames.contains(name)
            || runtimeManagedToolNames.contains(name)
            || orchestratorOnlyToolNames.contains(name)
    }

    /// Mirror of upstream's `invalidToolArgumentsEnvelope`. When the model
    /// hallucinates tool arguments (detected by the caller via `_error:
    /// "invalid_tool_arguments"` in the result JSON), this returns a
    /// `ToolEnvelope.failure()` with diagnostic metadata so the agent loop
    /// can retry rather than treating the hallucination as a real tool error.
    nonisolated static func invalidToolArgumentsEnvelope(
        _ argumentsJSON: String,
        toolName: String
    ) -> String? {
        guard let data = argumentsJSON.data(using: .utf8),
            let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
            object["_error"] as? String == "invalid_tool_arguments"
        else { return nil }

        let message = object["_message"] as? String ?? "invalid tool arguments"
        let field = object["_field"] as? String
        let expected = object["_expected"] as? String
        return ToolEnvelope.failure(
            kind: .invalidArgs,
            message: message,
            field: field,
            expected: expected,
            tool: toolName,
            retryable: true
        )
    }

    /// Per-tool allow/deny policy state for `ConfigurationView`'s tool
    /// permission rows (un-body-swapped in M11 Phase 11.A.3.1). Intel
    /// keeps an in-memory map keyed by tool name. Unlike upstream —
    /// which persists policies to `tools.json` and enforces them in
    /// the sandbox executor — Intel's policy state is advisory only
    /// (sandbox tools are amputated; cloud tools run unconditionally).
    /// The map exists so the per-tool segmented picker round-trips and
    /// the `@Published`-style republish via `objectWillChange` keeps
    /// other rows in sync. Stored on the registry; reads/writes are
    /// main-thread (the view drives them).
    private var _policies: [String: ToolPermissionPolicy] = [:]

    /// Returns the configured policy for `toolName`, or nil if the
    /// user hasn't set one (meaning "Auto" / inherit-default).
    func configuredPolicy(for toolName: String) -> ToolPermissionPolicy? {
        _policies[toolName]
    }

    /// Sets the policy for `toolName` and republishes so observing rows
    /// refresh. Stores ALL three values explicitly — including `.auto`.
    ///
    /// Earlier this collapsed `.auto` into a `removeValue` (treating
    /// Auto as "clear the override"). That broke the picker for
    /// destructive tools: `shell_run` and `git_commit` default to
    /// `.ask`, so selecting "Auto" cleared the override, the
    /// `effectivePolicy` fell back to the `.ask` default, and the
    /// segmented control immediately snapped back to Ask — making
    /// Auto un-selectable. Storing the value explicitly lets the
    /// picker's `get: { configuredPolicy ?? defaultPolicy }` read
    /// back the user's actual choice. (M11 Phase 11.A.3 click-through
    /// fix, Renée 2026-06-01.)
    func setPolicy(_ policy: ToolPermissionPolicy, for toolName: String) {
        // Per-call tools (deletions) can never be set to run unasked.
        if policy == .auto, requiresApprovalEveryCall(toolName) { return }
        objectWillChange.send()
        _policies[toolName] = policy
        persistPolicies()
    }

    /// Used by `ConfigurationView`'s per-tool permission rows to clear
    /// a custom allow/deny policy back to the inherited default.
    func clearPolicy(for toolName: String) {
        objectWillChange.send()
        _policies.removeValue(forKey: toolName)
        persistPolicies()
    }

    // MARK: - Policy persistence (Intel)
    //
    // Upstream persists tool policies + enabled flags to disk and reloads them.
    // The Intel mirror previously kept both in memory only, so choices in the
    // Tools / Permissions tabs were lost on restart. Persist to
    // ~/.osaurus/config/tool-policies.json and load on init.
    private struct PolicyDisk: Codable {
        var disabled: [String] = []
        var policies: [String: ToolPermissionPolicy] = [:]
    }

    private static func policiesFileURL() -> URL {
        OsaurusPaths.config().appendingPathComponent("tool-policies.json")
    }

    private func loadPersistedPolicies() {
        guard let data = try? Data(contentsOf: Self.policiesFileURL()),
            let disk = try? JSONDecoder().decode(PolicyDisk.self, from: data)
        else { return }
        disabledToolNames = Set(disk.disabled)
        _policies = disk.policies
    }

    private func persistPolicies() {
        var disk = PolicyDisk()
        disk.disabled = Array(disabledToolNames).sorted()
        disk.policies = _policies
        let url = Self.policiesFileURL()
        OsaurusPaths.ensureExistsSilent(url.deletingLastPathComponent())
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        if let data = try? enc.encode(disk) {
            try? data.write(to: url, options: .atomic)
        }
    }

    /// Dynamic tools eligible for on-demand loading: enabled plugin, MCP and
    /// sandbox-plugin tools (upstream `listDynamicTools`). This used to return
    /// an empty list on the belief that Intel has no dynamic tools; native
    /// plugins and MCP providers register them, so capability seeding and
    /// `AgentManager.growEnabledToolNames` read the real set
    /// (W-tool-list-growth). Main actor: it reads the folder tools.
    @MainActor
    func listDynamicTools() -> [ToolEntry] {
        listTools().filter { $0.enabled && isLoadableDynamicTool($0.name) }
    }

    // MARK: - ToolsManagerView surface (M11 Phase 11.B.2)

    /// A registered tool as ToolsManagerView lists it. Mirrors upstream
    /// `ToolRegistry.ToolEntry`.
    struct ToolEntry: Identifiable, Sendable {
        var id: String { name }
        let name: String
        let description: String
        var enabled: Bool
        let parameters: JSONValue?
        /// Rough heuristic (~4 chars/token) — upstream uses
        /// ToolSpecTokenEstimator (excluded); the inline estimate is
        /// close enough for the tool-list token badge.
        var estimatedTokens: Int {
            (name.count + description.count) / 4
        }
    }

    /// Per-tool policy + permission detail, mirroring upstream
    /// `ToolRegistry.ToolPolicyInfo`.
    struct ToolPolicyInfo: Sendable {
        let isPermissioned: Bool
        let defaultPolicy: ToolPermissionPolicy
        let configuredPolicy: ToolPermissionPolicy?
        let effectivePolicy: ToolPermissionPolicy
        let requirements: [String]
        let grantsByRequirement: [String: Bool]
        let systemPermissions: [SystemPermission]
        let systemPermissionStates: [SystemPermission: Bool]
    }

    /// The tools registered on Intel — the folder tool suite once a working
    /// folder is selected (M12 Gap 3). ToolsManagerView renders the list.
    func listTools() -> [ToolEntry] {
        // Sandbox tools appear in catalogs only once some agent has the
        // sandbox, so every other listing stays exactly as it was.
        let all = listAllTools()
        guard all.contains(where: { isSandboxTool($0.name) }), !SandboxToolGate.anyAgentOptedIn else {
            return all
        }
        return all.filter { !isSandboxTool($0.name) }
    }

    private func listAllTools() -> [ToolEntry] {
        // Snapshot under the lock, build outside it: tool getters are arbitrary
        // code and must not run while it is held.
        storageLock.lock()
        if let cached = cachedListTools {
            storageLock.unlock()
            return cached
        }
        let snapshot = storedTools
        let generation = listToolsGeneration
        storageLock.unlock()
        let entries = snapshot.values
            .sorted { $0.name < $1.name }
            .map {
                ToolEntry(
                    name: $0.name,
                    description: $0.description,
                    enabled: isGlobalEnabled($0.name),
                    parameters: $0.parameters
                )
            }
        storageLock.lock()
        if generation == listToolsGeneration { cachedListTools = entries }
        storageLock.unlock()
        return entries
    }

    /// Whether a tool with this name is registered (upstream API; the
    /// declarative config applier skips names nothing provides).
    func isRegistered(_ name: String) -> Bool {
        toolsByName[name] != nil
    }

    /// Whether a tool is switched on globally (upstream API; Intel keeps the
    /// switch as `disabledToolNames`). Always true for a live built-in, even
    /// when the saved list still names it.
    func isGlobalEnabled(_ name: String) -> Bool {
        isLiveBuiltIn(name) || !disabledToolNames.contains(name)
    }

    /// False for a built-in: it has no global switch.
    func canSwitchOff(_ name: String) -> Bool { !isLiveBuiltIn(name) }

    /// Uninstall only (never disable, reload, update or quit): forget the
    /// saved switch and policy of the removed plugin's tools, so a later tool
    /// of the same name inherits nothing. For a name a built-in, another
    /// plugin or an MCP server still provides, only an "Allowed" is dropped:
    /// a Deny or Ask may have been meant for that tool.
    func forgetSettings(forUninstalledTools names: Set<String>, stillProvided: Set<String>) {
        var changed = false
        for name in names {
            let shared = stillProvided.contains(name) || mcpToolNames.contains(name)
            if !shared, disabledToolNames.remove(name) != nil { changed = true }
            let keepsRestrictions = shared || builtInToolNames.contains(name)
            if !keepsRestrictions || _policies[name] == .auto, _policies.removeValue(forKey: name) != nil {
                changed = true
            }
        }
        guard changed else { return }
        objectWillChange.send()
        persistPolicies()
        AgentManager.shared.bumpCapabilityRevision()
        NotificationCenter.default.post(name: .toolsListChanged, object: nil)
    }

    /// Toggle a tool on/off globally. Disabled tools are dropped from
    /// `openAISpecs()` (the model never sees them). Republishes so the Tools
    /// tab + capability picker reflect the change.
    func setEnabled(_ enabled: Bool, for name: String) {
        let changed: Bool
        if enabled {
            changed = disabledToolNames.remove(name) != nil
        } else if canSwitchOff(name) {
            changed = disabledToolNames.insert(name).inserted
        } else {
            changed = false
        }
        guard changed else { return }
        objectWillChange.send()
        persistPolicies()
        AgentManager.shared.bumpCapabilityRevision()
        NotificationCenter.default.post(name: .toolsListChanged, object: nil)
    }

    /// Policy detail for a tool, including the tool's declared Intel default
    /// and requirements. Sandbox-only permission sources remain amputated.
    func policyInfo(for name: String) -> ToolPolicyInfo? {
        guard let tool = toolsByName[name] else { return nil }
        let permissioned = tool as? any PermissionedTool
        let defaultPolicy = permissioned?.defaultPermissionPolicy ?? .auto
        var effective = _policies[name] ?? defaultPolicy
        // Per-call tools always ask unless the user denied them outright
        // (an old persisted Auto, or a hand-edited file, cannot skip it).
        if effective == .auto, requiresApprovalEveryCall(name) { effective = .ask }
        return ToolPolicyInfo(
            isPermissioned: permissioned != nil,
            defaultPolicy: defaultPolicy,
            configuredPolicy: _policies[name],
            effectivePolicy: effective,
            requirements: permissioned?.requirements ?? [],
            grantsByRequirement: [:],
            systemPermissions: [],
            systemPermissionStates: [:]
        )
    }

    /// Register/unregister the tools of a sandbox plugin (W-seatbelt-sandbox
    /// stage 4). A plugin can never replace a tool that is not a sandbox
    /// plugin tool, so a plugin named `sandbox` with a tool `exec` cannot
    /// shadow `sandbox_exec`. Visibility is per agent (`SandboxToolGate`).
    func registerSandboxPluginTools(plugin: SandboxPlugin) {
        for spec in plugin.tools ?? [] {
            let name = "\(plugin.id)_\(spec.id)"
            guard canRegisterSandboxPluginTool(named: name) else { continue }
            register(SandboxPluginTool(spec: spec, plugin: plugin))
        }
    }

    func unregisterSandboxPluginTools(pluginId: String) {
        let names = toolsByName.compactMap { entry -> String? in
            guard let tool = entry.value as? SandboxPluginTool, tool.plugin.id == pluginId else { return nil }
            return entry.key
        }
        if !names.isEmpty { unregister(names: names) }
    }

    /// True when `name` is free or already a sandbox plugin tool, and is not
    /// one of Osaurus's own, registered yet or not.
    func canRegisterSandboxPluginTool(named name: String) -> Bool {
        guard !isReservedToolName(name) else { return false }
        guard let existing = toolsByName[name] else { return true }
        return existing is SandboxPluginTool
    }
}

// MARK: - MemoryService
//
// The real Intel distillation orchestrator (buffer → debounce → one-call
// distill via CloudChatEngine → episode + pinned + identity) lives in
// `IntelMemoryService.swift`. The old no-op `bufferTurn` stub that used to sit
// here was removed in Phase 2.

// MARK: - SharedArtifact (stub)

struct ProcessingResult: Sendable {
    let enrichedToolResult: String
}
// SharedArtifact: the real one (Models/Chat/SharedArtifact.swift), un-excluded 2026-10-11 (W-tools-misc).


// MARK: - Data + SHA256

private extension Data {
    func sha256() -> String {
        SHA256.hash(data: self).compactMap { String(format: "%02x", $0) }.joined()
    }
}

#endif
