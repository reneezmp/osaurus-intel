//
//  CloudChatEngine.swift
//  OsaurusCore
//
//  M10 Phase 1: cloud-backed ChatEngine for Intel fork.
//  Replaces the excluded ChatEngine.swift and ChatEngineProtocol.swift.
//

#if OSAURUS_INTEL

import CryptoKit
import Foundation

// MARK: - Protocol (mirrors excluded ChatEngineProtocol.swift)

protocol ChatEngineProtocol: Sendable {
    func streamChat(request: ChatCompletionRequest) async throws -> AsyncThrowingStream<String, Error>
    func completeChat(request: ChatCompletionRequest) async throws -> ChatCompletionResponse
}

// MARK: - Response type (mirrors excluded OpenAIAPI.swift)

struct ChatCompletionResponse: Codable, Sendable {
    let id: String?
    let object: String?
    let created: Int?
    let model: String?
    let choices: [Choice]
    let usage: Usage?

    struct Choice: Codable, Sendable {
        let index: Int?
        let message: ResponseMessage?
        let finish_reason: String?
    }

    struct ResponseMessage: Codable, Sendable {
        let role: String?
        let content: String?
        let tool_calls: [ToolCall]?
        let reasoning_content: String?

        private enum CodingKeys: String, CodingKey {
            case role, content, tool_calls, reasoning_content
        }

        init(
            role: String?,
            content: String?,
            tool_calls: [ToolCall]?,
            reasoning_content: String?
        ) {
            self.role = role
            self.content = content
            self.tool_calls = tool_calls
            self.reasoning_content = reasoning_content
        }

        /// The Router's Qwen completion can return visible text as content
        /// parts. Accept only its exact text-part shape; malformed, tool, and
        /// media parts must remain decoding failures rather than becoming an
        /// empty distillation.
        private struct TextContentPart: Decodable {
            let text: String

            private enum CodingKeys: String, CodingKey { case type, text }

            init(from decoder: Decoder) throws {
                let container = try decoder.container(keyedBy: CodingKeys.self)
                let type = try container.decode(String.self, forKey: .type)
                guard type == "text" else {
                    throw DecodingError.dataCorruptedError(
                        forKey: .type,
                        in: container,
                        debugDescription: "Only text content parts are supported in chat completions"
                    )
                }
                text = try container.decode(String.self, forKey: .text)
            }
        }

        init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            role = try container.decodeIfPresent(String.self, forKey: .role)
            tool_calls = try container.decodeIfPresent([ToolCall].self, forKey: .tool_calls)
            reasoning_content = try container.decodeIfPresent(String.self, forKey: .reasoning_content)

            guard container.contains(.content), try !container.decodeNil(forKey: .content) else {
                content = nil
                return
            }
            do {
                content = try container.decode(String.self, forKey: .content)
            } catch DecodingError.typeMismatch(_, _) {
                let parts = try container.decode([TextContentPart].self, forKey: .content)
                content = parts.map(\.text).joined()
            }
        }
    }

    struct Usage: Codable, Sendable {
        let prompt_tokens: Int?
        let completion_tokens: Int?
        let total_tokens: Int?
    }
}

// MARK: - Errors

/// Surfaced when the provider returns a non-2xx HTTP status. Previously the
/// streaming path logged the status but then fell into the SSE parse loop,
/// found no `data:` lines in the JSON error body, reported "0 chunks", and
/// finished silently — the user saw an empty "poof" turn with no explanation.
enum CloudChatError: LocalizedError {
    case httpError(provider: String, status: Int, message: String)
    case outputLimit(provider: String, diagnostic: String)
    case responseDecoding(provider: String, message: String, diagnostic: String)
    /// Upstream `RemoteProviderServiceError.rateLimited`: 429, or 503 with a
    /// `Retry-After` hint. `retryAfter` is the parsed header in seconds.
    case rateLimited(retryAfter: TimeInterval?, statusCode: Int)
    /// Upstream's `streamingError` for a tool call whose arguments were cut
    /// off mid-stream (the call is quarantined, never run).
    case truncatedToolCall(toolName: String, finishMarker: String)
    /// Several different argument objects in one call: never guessed between.
    case concatenatedToolArguments(toolName: String)
    /// Upstream `RemoteProviderServiceError.requestFailed` for an error frame
    /// the provider streamed inside a 200 response (`tryDecodeStreamError`).
    case streamErrorFrame(String)

    var errorDescription: String? {
        switch self {
        case let .streamErrorFrame(message):
            return L("Request failed: \(ProviderDiagnosticRedactor.safe(message, maxLength: 500))")
        case let .rateLimited(retryAfter, statusCode):
            let condition =
                statusCode == 503
                ? L("The provider is temporarily unavailable (HTTP 503).")
                : L("The provider rate-limited this request (HTTP \(statusCode)).")
            if let retryAfter, retryAfter > 0 {
                return condition + " " + L("Retry in about \(Int(retryAfter.rounded(.up)))s.")
            }
            return condition + " " + L("Retry shortly.")
        case let .truncatedToolCall(toolName, finishMarker):
            // Upstream's `streamingError` text, localized through its own key.
            let message =
                "Stream ended before tool call '\(toolName)' arguments were complete "
                + "(finish marker: \(finishMarker)). The provider closed the connection "
                + "mid-argument; retry the request."
            return L("Streaming error: \(message)")
        case let .concatenatedToolArguments(toolName):
            return L("The model sent several sets of arguments for tool '\(toolName)' in one call, so it was not run. Send your message again.")
        case let .httpError(provider, status, message):
            let detail = message.isEmpty ? "no details returned" : message
            return "\(provider) API error \(status): \(detail)"
        case let .outputLimit(provider, diagnostic):
            return "\(provider) exhausted its output-token limit before returning assistant text. Response diagnostic (metadata only): \(diagnostic)"
        case let .responseDecoding(provider, message, diagnostic):
            return "\(provider) returned an unsupported completion response (\(message)). Response diagnostic (privacy-filtered, capped): \(diagnostic)"
        }
    }
}

/// An enabled managed Router owns its qualified `osaurus/...` models even
/// before its signed catalog finishes loading after a cold launch. This narrow
/// rule is shared by endpoint routing and Memory model resolution.
enum IntelRemoteModelEligibility {
    static func providerPrefix(_ name: String) -> String {
        name.lowercased()
            .replacingOccurrences(of: " ", with: "-")
            .replacingOccurrences(of: "/", with: "-")
    }

    static func canRouteQualifiedModelDuringDiscovery(
        _ model: String,
        through provider: RemoteProvider
    ) -> Bool {
        guard provider.enabled, provider.providerType == .osaurusRouter else { return false }
        return model.lowercased().hasPrefix(providerPrefix(provider.name) + "/")
    }

    /// The Router is a managed provider. During a cold launch its provider
    /// record is installed asynchronously, while Memory orphan recovery can
    /// begin immediately. A persisted `osaurus/...` selection must therefore
    /// remain routable in that small window. This does not bless arbitrary
    /// provider-prefixed names: only the managed Router's exact prefix is
    /// eligible, and only while the Router is enabled.
    static func canRouteManagedRouterModelDuringColdLaunch(_ model: String) -> Bool {
        guard OsaurusRouter.isEnabled else { return false }
        return model.lowercased().hasPrefix(providerPrefix("Osaurus") + "/")
    }

    static func provisionalManagedRouterProvider() -> RemoteProvider {
        RemoteProvider(
            id: UUID(uuidString: "2CFBD528-62FD-4EF0-A143-3FE532F03840")!,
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
}

/// Pull a human-readable message out of an OpenAI-style error body
/// (`{"error":{"message":"…"}}`), falling back to the raw text.
func extractAPIErrorMessage(_ body: String) -> String {
    let trimmed = body.trimmingCharacters(in: .whitespacesAndNewlines)
    if let data = trimmed.data(using: .utf8),
        let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
    {
        if let err = json["error"] as? [String: Any],
            var msg = err["message"] as? String, !msg.isEmpty
        {
            // OpenRouter wraps the upstream reason in `metadata.raw`
            // behind a generic "Provider returned error" (upstream #3051).
            if let upstream = openRouterUpstreamMessage(err) {
                msg = "\(msg): \(upstream)"
            }
            // Upstream `friendlyUpstreamRejection`.
            if msg.lowercased().contains("user message content must be a string") {
                return "This model rejected multimodal message content. Remove the attachment and retry, or switch to a model that supports that media type."
            }
            if let code = err["code"] as? String { return "\(msg) (code: \(code))" }
            if let code = err["code"] as? Int { return "\(msg) (code: \(code))" }
            return msg
        }
        if let msg = json["message"] as? String, !msg.isEmpty { return msg }
        // Alternative format: {"detail": "..."} (FastAPI-style gateways).
        if let detail = json["detail"] as? String, !detail.isEmpty { return detail }
    }
    // Raw fallback, capped like upstream `extractErrorMessage`: an HTML
    // gateway page must not fill the chat.
    return trimmed.count > 200 ? String(trimmed.prefix(200)) + "..." : trimmed
}

/// The upstream provider's message from an OpenRouter error's
/// `metadata.raw`, which is usually a JSON string with its own `message`
/// (or `error.message`) but can be plain text. Upstream
/// `RemoteProviderService.openRouterUpstreamMessage` (#3055).
func openRouterUpstreamMessage(_ error: [String: Any]) -> String? {
    guard let metadata = error["metadata"] as? [String: Any],
        let raw = metadata["raw"] as? String,
        !raw.isEmpty
    else { return nil }
    if let inner = try? JSONSerialization.jsonObject(with: Data(raw.utf8)) as? [String: Any] {
        if let message = inner["message"] as? String { return message }
        if let nested = inner["error"] as? [String: Any],
            let message = nested["message"] as? String
        {
            return message
        }
    }
    return raw.count > 300 ? String(raw.prefix(300)) + "..." : raw
}

// MARK: - Cloud Chat Engine

actor ChatEngine: Sendable, ChatEngineProtocol {
    private let source: InferenceSource
    /// Privacy Filter review policy for every request this engine sends
    /// (upstream `ChatEngine.privacyReviewMode`; `W-privacy-filter` stage 3).
    private let privacyReviewMode: PrivacyReviewMode
    private let model: String
    private let apiBase: String
    private let providerOverride: RemoteProvider?
    /// A caller-supplied session (tests, URLProtocol fixtures). When nil the
    /// engine builds its own through `GlobalProxySettings.makeSession`, as
    /// upstream's `RemoteProviderService.init` does (row 19, stage 5d).
    private let injectedSession: URLSession?
    private var ownedSessions: [String: URLSession] = [:]
    private let credentials: IntelCodexCredentials
    private let xaiCredentials: IntelXAICredentials
    private var codexResponsesLiteSessionIds: [String: String] = [:]
    private var codexResponsesLiteSessionOrder: [String] = []

    // MARK: Insights attribution (upstream CoreModelService / #2964)

    /// Machine label for a one-shot request (`chat_title`,
    /// `memory_distillation`, `compaction`…). Bound by the caller; the row's
    /// path becomes `/internal/<purpose>` as upstream's `CoreModelService`
    /// logs it, and `compaction` rows get the compaction category.
    @TaskLocal static var activityPurpose: String?
    /// Who drives the request when it isn't the engine's own `source`
    /// (delegated helper sessions log as Agent, upstream #2964).
    @TaskLocal static var activitySource: RequestSource?
    /// The orchestrator turn that dispatched a delegated helper, recorded as
    /// `parent_turn_id` (upstream `loggedParentTurnId`).
    @TaskLocal static var activityParentTurnId: UUID?

    /// Upstream logs one-shots as `.system` with no turn, so a title or
    /// memory request made during a reply never answers that reply's
    /// Inspect response (`focus(turnId:)` takes the newest matching row).
    /// Why an `.ask` tool didn't run: the user declined the card, or the
    /// caller has no approval UI (upstream's external-surface refusal).
    static var unapprovedReason: String {
        ChatExecutionContext.isUnattendedDispatch
            ? "it needs approval in the Osaurus app, and a scheduled or watcher run has no one there to give it (set it to Auto in Tools to allow it)"
            : ChatExecutionContext.approvalCardUnanswerable
            ? "it needs approval in the Osaurus app, which this caller can't give (set it to Auto in Tools to allow it)"
            : "you declined to run it this time"
    }

    /// Outcome of the Privacy Filter preflight for one request: the messages
    /// to send, and (when the filter is on for the provider) the pipeline
    /// context and the session's redaction map.
    private struct PrivacyPreflight {
        var request: ChatCompletionRequest
        var context: IntelPrivacyWire.Context?
        var map: RedactionMap?
        var redactedCount = 0
    }

    /// Scrub the request's messages before anything is sent. With the master
    /// switch (or this provider's override) off it returns the request as is
    /// and touches nothing: the send path is unchanged.
    private func privacyPreflight(request: ChatCompletionRequest, providerId: UUID?) async throws -> PrivacyPreflight {
        guard IntelPrivacyWire.isActive(providerId: providerId) else {
            return PrivacyPreflight(request: request, context: nil, map: nil)
        }
        var context = IntelPrivacyWire.Context(
            providerId: providerId ?? IntelPrivacyWire.noProviderId,
            sessionId: request.session_id,
            requestSource: source,
            reviewMode: privacyReviewMode)
        if let helper = IntelPrivacyWire.helper {
            context = await IntelPrivacyWire.helperContext(context, helper: helper)
        }
        let result = try await IntelPrivacyWire.preflight(request.messages, context: context)
        var scrubbed = request
        scrubbed.messages = result.messages
        let redacted = (await result.map?.snapshot().count) ?? 0
        return PrivacyPreflight(request: scrubbed, context: context, map: result.map, redactedCount: redacted)
    }

    private static func loggedSource(default engineSource: RequestSource) -> RequestSource {
        activitySource ?? (activityPurpose == nil ? engineSource : .system)
    }

    private static var loggedTurnId: UUID? {
        activityPurpose == nil ? ChatExecutionContext.currentAssistantTurnId : nil
    }

    private static func loggedPath(endpointURL: String) -> String {
        if let purpose = activityPurpose { return "/internal/\(purpose)" }
        return URL(string: endpointURL)?.path ?? "/chat/completions"
    }

    /// Upstream #3203 (same name on upstream's `ChatEngine`): the Insights
    /// row names the endpoint the request was really sent to (the probe's
    /// sanitized URL: no credentials, query or fragment), not the
    /// provider's configured base. On Intel this matters for native Gemini,
    /// whose stream URL is built per model from the models endpoint.
    static func inferenceLogDestination(
        connection: RequestConnectionInfo?, path: String, endpointURL: URL?
    ) -> (connection: RequestConnectionInfo?, path: String) {
        guard let endpointURL else { return (connection, path) }
        var observed = connection
        observed?.remoteEndpoint = endpointURL.absoluteString
        return (observed, endpointURL.path)
    }

    init(
        source: InferenceSource = .httpAPI,
        model: String = "deepseek-v4-pro",
        provider: RemoteProvider? = nil,
        session: URLSession? = nil,
        credentials: IntelCodexCredentials = .shared,
        xaiCredentials: IntelXAICredentials = .shared,
        privacyReviewMode: PrivacyReviewMode = .interactive
    ) {
        self.xaiCredentials = xaiCredentials
        self.source = source
        self.privacyReviewMode = privacyReviewMode
        self.model = model
        self.providerOverride = provider
        self.injectedSession = session
        self.credentials = credentials
        self.apiBase = "https://api.deepseek.com/v1/chat/completions"
    }

    deinit {
        for owned in ownedSessions.values { owned.finishTasksAndInvalidate() }
    }

    /// Upstream `RemoteProviderService.init` builds the chat session with
    /// `GlobalProxySettings.makeSession(base:)`, so chat honours the global
    /// proxy like discovery and Test do. Sessions are cached per proxy
    /// endpoint (a proxy change builds a fresh one and drains the old).
    func transportSession(for provider: RemoteProvider?) -> URLSession {
        if let injectedSession { return injectedSession }
        let configuration = Self.sessionConfiguration(for: provider)
        let key =
            "\(GlobalProxySettings.currentProxyCacheKey())|\(configuration.timeoutIntervalForRequest)"
            + "|\(configuration.timeoutIntervalForResource)"
        if let existing = ownedSessions[key] { return existing }
        // A proxy change makes every older key stale: drain them. A timeout
        // change for the same proxy only adds an entry (the engine is short
        // lived and `deinit` drains all of them).
        let proxyPrefix = "\(GlobalProxySettings.currentProxyCacheKey())|"
        for (oldKey, old) in ownedSessions where !oldKey.hasPrefix(proxyPrefix) {
            old.finishTasksAndInvalidate()
            ownedSessions[oldKey] = nil
        }
        let fresh = GlobalProxySettings.makeSession(base: configuration)
        ownedSessions[key] = fresh
        return fresh
    }

    /// Upstream `RemoteProviderService.init`: request timeout is
    /// `max(provider.timeout, 300)` (thinking models and slow local prefill
    /// can stay silent for minutes), resource timeout `max(timeout * 2, 600)`;
    /// Disable Timeout lifts both to `RemoteProvider.unboundedTimeout`.
    /// Providerless engines keep the fixed 300 / 600.
    static func requestTimeout(for provider: RemoteProvider?) -> TimeInterval {
        guard let provider else { return 300 }
        return provider.disableTimeout ? RemoteProvider.unboundedTimeout : max(provider.timeout, 300)
    }

    static func sessionConfiguration(for provider: RemoteProvider?) -> URLSessionConfiguration {
        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = requestTimeout(for: provider)
        if let provider {
            config.timeoutIntervalForResource =
                provider.disableTimeout ? RemoteProvider.unboundedTimeout : max(provider.timeout * 2, 600)
        } else {
            config.timeoutIntervalForResource = 600
        }
        return config
    }

    /// Keep Intel's replacement engine visible in Insights just like the
    /// upstream engine. Runtime-only request fields are already excluded by
    /// `ChatCompletionRequest.CodingKeys`.
    fileprivate static func serializeRequestForInsights(_ request: ChatCompletionRequest) -> String? {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        guard let data = try? encoder.encode(request),
            let s = String(data: data, encoding: .utf8)
        else { return nil }
        // Upstream: inline images (attachments, screenshots) are replaced by a
        // short marker so the activity log never keeps the base64 bytes.
        return redactInlineImagePayloads(in: s)
    }

    /// Upstream `ChatEngine.redactInlineImagePayloads`, verbatim: replace
    /// each `;base64,<payload>` (64+ chars) with a size marker, keeping the
    /// request shape and ordinary text intact.
    static func redactInlineImagePayloads(in json: String) -> String {
        guard
            let regex = try? NSRegularExpression(pattern: "(;base64,)([A-Za-z0-9+/=]{64,})")
        else { return json }
        let matches = regex.matches(
            in: json,
            range: NSRange(location: 0, length: (json as NSString).length)
        )
        guard !matches.isEmpty else { return json }
        var result = json as NSString
        // Apply replacements back-to-front so earlier ranges stay valid.
        for match in matches.reversed() {
            let payload = match.range(at: 2)
            guard payload.location != NSNotFound else { continue }
            result =
                result.replacingCharacters(
                    in: payload,
                    with: "[redacted \(payload.length)-char image]"
                ) as NSString
        }
        return result as String
    }

    fileprivate static func estimatedInputTokens(_ request: ChatCompletionRequest) -> Int {
        let messageCharacters = request.messages.reduce(0) { partial, message in
            partial + (message.content?.count ?? 0)
                + (message.tool_calls?.reduce(0) {
                    $0 + $1.function.name.count + $1.function.arguments.count
                } ?? 0)
        }
        let toolCharacters = request.tools?.reduce(0) {
            $0 + $1.function.name.count + ($1.function.description?.count ?? 0)
        } ?? 0
        return max(1, (messageCharacters + toolCharacters) / 4)
    }

    /// Accumulates one streamed tool call across DeepSeek's incremental
    /// `delta.tool_calls` fragments (id + name arrive first, arguments stream
    /// in pieces, keyed by `index`).
    private struct PartialToolCall {
        var id: String = ""
        var name: String = ""
        var arguments: String = ""
        /// Gemini thought signature, replayed on the echoed call.
        var thoughtSignature: String?
    }

    /// Serialize a ChatMessage into the OpenAI-compatible request shape,
    /// INCLUDING `tool_calls` (assistant) and `tool_call_id` (tool results) —
    /// the original Intel engine dropped both, so multi-turn tool context was
    /// lost. (M12 Gap 3.)
    // MARK: - Loop harness (upstream AgentToolLoop + AgentTaskState)

    /// Upstream `AgentToolLoop.dedupeNotice`.
    static let dedupeNotice =
        "[System Notice] You already retrieved this exact result this turn and it is unchanged. Use the result you already have instead of repeating the call."

    /// A result the harness supplies instead of running the call: a guard
    /// refusal, or a held replay of an identical earlier read (which also
    /// stages upstream's dedupe notice, or its escalation).
    static func harnessResult(
        _ state: AgentTaskState, name: String, arguments: String, notices: inout [String]
    ) -> String? {
        harnessOutcome(state, name: name, arguments: arguments, notices: &notices)?.result
    }

    /// `harnessResult` that also says whether the result is a replay of an
    /// earlier one (upstream `wasDeduped`), which the stop policy needs: a
    /// guard refusal is a new result, a held replay is not.
    static func harnessOutcome(
        _ state: AgentTaskState, name: String, arguments: String, notices: inout [String]
    ) -> (result: String, wasDeduped: Bool)? {
        if let guarded = state.guardedResult(name: name, argsJSON: arguments) {
            return (guarded, false)
        }
        guard let held = state.heldResult(name: name, argsJSON: arguments) else { return nil }
        if let escalation = state.lastReplayNotice {
            notices = ["[System Notice] " + escalation]
        } else {
            notices = [dedupeNotice]
        }
        return (held, true)
    }

    /// Upstream `AgentToolLoop.contextNearLimitNotice(spawnAvailable: false)`:
    /// Intel has no spawn tool yet (`W-subagents`).
    static let contextNearLimitNotice =
        "[System Notice] Context is nearly full — older messages are being compacted. "
        + "Wrap up the current work and provide a summary."

    /// Wire-token estimate of the offered tool schema (upstream reserves it
    /// out of the history budget).
    static func estimatedToolSpecTokens(_ specs: [[String: Any]]?) -> Int {
        guard let specs, !specs.isEmpty,
            let data = try? JSONSerialization.data(withJSONObject: specs)
        else { return 0 }
        return TokenEstimator.estimate(String(decoding: data, as: UTF8.self))
    }

    /// Upstream's chat loop post-processes `share_artifact` (copy the file
    /// into the chat's artifact folder, enrich the result so the transcript
    /// shows a file card, notify artifact plugins). Intel's engine runs the
    /// tool itself, so it does the same here with the chat's bindings.
    static func processedShareArtifactResult(name: String, result: String) async -> String {
        guard name == "share_artifact", !ToolEnvelope.isError(result) else { return result }
        let sessionId = ChatExecutionContext.currentSessionId.flatMap(UUID.init(uuidString:))
        let agentId = ChatExecutionContext.currentAgentId
        var mode = ChatExecutionContext.currentExecutionMode ?? .none
        // Intel's registry resolves every chat to `.none`, so the folder the
        // file tools really use decides which paths may be shared. Only its
        // root is read here.
        if case .none = mode, let root = ChatExecutionContext.currentFolderRoot {
            mode = .hostFolder(
                FolderContext(
                    rootPath: root, projectType: .unknown, tree: "", manifest: nil, gitStatus: nil,
                    isGitRepo: false))
        }
        let resolvedMode = mode
        let processed = await MainActor.run {
            ChatSession.processShareArtifactResult(
                toolResult: result, sessionId: sessionId, agentId: agentId, executionMode: resolvedMode)
        }
        if let artifact = SharedArtifact.fromEnrichedToolResult(processed) {
            await PluginManager.shared.notifyArtifactHandlers(artifact: artifact)
        }
        return processed
    }

    /// Upstream binds the parent turn's model and user text for nested
    /// subagents (`SubagentScope`); Intel binds them around each tool call
    /// (docs/SUBAGENTS_INTEL.md). The user text is the request's last user
    /// message.
    static func withSubagentScope<T>(
        model: String,
        request: ChatCompletionRequest,
        _ body: () async throws -> T
    ) async throws -> T {
        let userRequest = request.messages.last(where: { $0.role == "user" })?.content
        return try await ChatExecutionContext.$currentModelName.withValue(model) {
            try await ChatExecutionContext.$currentUserRequest.withValue(
                ChatExecutionContext.currentUserRequest ?? userRequest
            ) {
                try await body()
            }
        }
    }

    /// Upstream `stageBiasNotice`: the next-step bias rides first.
    static func stageBiasNotice(_ bias: String, into notices: inout [String]) {
        let notice = "[System Notice] " + bias
        notices.removeAll { $0 == notice }
        notices.insert(notice, at: 0)
    }

    /// Upstream `AgentLoopBudget.appendingTransientNotices`, Intel form:
    /// notices are appended to the trailing tool result's text (or ride as a
    /// trailing user message) in the outgoing request only. Upstream adds a
    /// second tool message with the same `tool_call_id`, which strict
    /// OpenAI-compatible hosts (DeepSeek) can reject.
    static func appendingTransientNotices(_ notices: [String], to messages: [[String: Any]]) -> [[String: Any]] {
        guard !notices.isEmpty else { return messages }
        var out = messages
        let text = notices.joined(separator: "\n")
        if let last = out.last, last["role"] as? String == "tool" {
            var tool = last
            if let parts = tool["content"] as? [[String: Any]] {
                tool["content"] = parts + [["type": "text", "text": text]]
            } else {
                tool["content"] = ((tool["content"] as? String) ?? "") + "\n\n" + text
            }
            out[out.count - 1] = tool
        } else {
            out.append(["role": "user", "content": text])
        }
        return out
    }

    /// One OpenAI chat-completions content part as a wire dict.
    static func wirePart(_ part: MessageContentPart) -> [String: Any] {
        switch part {
        case .text(let text):
            return ["type": "text", "text": text]
        case .imageUrl(let url, let detail):
            var image: [String: Any] = ["url": url]
            if let detail { image["detail"] = detail }
            return ["type": "image_url", "image_url": image]
        case .audioInput(let data, let format):
            return ["type": "input_audio", "input_audio": ["data": data, "format": format]]
        case .videoUrl(let url):
            return ["type": "video_url", "video_url": ["url": url]]
        }
    }

    private func encodeMessage(_ msg: ChatMessage, reasoning: IntelReasoningWire? = nil) -> [String: Any] {
        var m: [String: Any] = ["role": msg.role]
        // Images (and audio / video) ride as an OpenAI parts array, as
        // upstream's `ChatMessage` encodes them; text-only stays a string.
        if let parts = msg.contentParts, msg.hasMediaParts {
            m["content"] = parts.map(Self.wirePart)
        } else {
            m["content"] = msg.content ?? ""
        }
        if let calls = msg.tool_calls, !calls.isEmpty {
            m["tool_calls"] = calls.map { call -> [String: Any] in
                [
                    "id": call.id,
                    "type": "function",
                    "function": [
                        "name": call.function.name,
                        "arguments": call.function.arguments,
                    ],
                ]
            }
        }
        if let tcid = msg.tool_call_id { m["tool_call_id"] = tcid }
        // Signed Anthropic thinking from an earlier turn; the Anthropic
        // adapter replays it, other wires drop it (see `streamChat`).
        let thinking = IntelAnthropicMessagesAdapter.wireThinkingBlocks(msg.anthropic_thinking_blocks)
        if !thinking.isEmpty { m["anthropic_thinking_blocks"] = thinking }
        // Stage 5d rows 24 and 26 (upstream `RemoteReasoningPolicy.transformOutbound`):
        // prior-turn reasoning is dropped by default, echoed as `reasoning_content`
        // for DeepSeek, or folded into `<think>` content for MiniMax.
        if let reasoning { m = reasoning.applyingOutbound(reasoning: msg.reasoning_content, to: m) }
        return m
    }

    /// Upstream Classic `AgentToolLoop.uniquelyIdentifiedInvocations`: one
    /// batch, unique call ids. Some gateways and small local models emit the
    /// same `tool_call_id` (often `call_0`) for every call in a message; the id
    /// keys the live feed, the chat row and the paired tool result, so two
    /// siblings sharing one overwrite each other, and `sanitizeToolSequence`
    /// keeps duplicates as they are. The first occurrence keeps the model's id;
    /// later duplicates and missing ids are minted, in model order.
    static func uniquelyIdentifiedCallIds(_ supplied: [String]) -> [String] {
        var seen: Set<String> = []
        return supplied.map { raw in
            let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            let resolved: String
            if !trimmed.isEmpty, !seen.contains(trimmed) {
                resolved = trimmed == raw ? raw : trimmed
            } else {
                var minted = Self.mintCallId()
                while seen.contains(minted) { minted = Self.mintCallId() }
                resolved = minted
            }
            seen.insert(resolved)
            return resolved
        }
    }

    /// Upstream Classic `AgentToolLoop.mintCallId`: `call_` plus 24 hex digits.
    static func mintCallId() -> String {
        "call_" + String(UUID().uuidString.replacingOccurrences(of: "-", with: "").prefix(24))
    }

    /// Upstream Classic `runBatchInParallel`: after one call in a batch is not
    /// approved (Deny, a blocked policy, or a surface with no approval UI), the
    /// calls after it do not run; each gets a paired `rejected` envelope so no
    /// assistant `tool_calls` entry dangles.
    static func skippedAfterRejectionResult(toolName: String) -> String {
        ToolEnvelope.skippedAfterBatchRejection(tool: toolName)  // #3712
    }

    /// Repair a (possibly restored) wire-message sequence so it satisfies
    /// DeepSeek's strict tool-call schema. Sessions persisted by earlier Intel
    /// builds could drop `tool_call_id` on tool-result turns; DeepSeek then
    /// rejects the ENTIRE request with `400 … messages[N]: missing field
    /// tool_call_id`, permanently bricking that conversation. We rebuild a
    /// valid sequence:
    ///   • each `assistant.tool_calls` entry is guaranteed a non-empty id;
    ///   • each following `tool` message is matched, in order, to a pending
    ///     call id (preserving an already-valid id, backfilling a missing one);
    ///   • a `tool` message with no pending call is demoted to plain user text
    ///     so its content survives without breaking the schema;
    ///   • an `assistant.tool_calls` left unanswered gets synthetic empty tool
    ///     results so it isn't a dangling call.
    static func sanitizeToolSequence(_ input: [[String: Any]]) -> [[String: Any]] {
        var out: [[String: Any]] = []
        var pending: [String] = []  // call ids awaiting a tool result, in order
        // Deterministic counter for backfilling missing call ids (see below).
        var synthCounter = 0

        func flushPending() {
            for id in pending {
                out.append(["role": "tool", "tool_call_id": id, "content": "(no result)"])
            }
            pending.removeAll()
        }

        for var msg in input {
            switch msg["role"] as? String {
            case "assistant":
                flushPending()
                if var calls = msg["tool_calls"] as? [[String: Any]], !calls.isEmpty {
                    var ids: [String] = []
                    for i in calls.indices {
                        var id = (calls[i]["id"] as? String) ?? ""
                        if id.isEmpty {
                            // DETERMINISTIC synthetic id. This used to be a random
                            // UUID, regenerated on EVERY resend — so a tool-call
                            // message with a missing id (e.g. a conversation restored
                            // from an older build that dropped ids) produced different
                            // bytes each request, and DeepSeek's prefix cache missed on
                            // everything after the first tool call, re-billing the whole
                            // conversation every turn. A position-stable id keeps the
                            // resent history byte-identical so the cache holds.
                            // (Renée, 2026-06-12 — 11M cache-miss tokens.)
                            id = "call_synth_\(synthCounter)"
                            synthCounter += 1
                        }
                        calls[i]["id"] = id
                        ids.append(id)
                    }
                    msg["tool_calls"] = calls
                    pending = ids
                }
                out.append(msg)
            case "tool":
                let existing = (msg["tool_call_id"] as? String) ?? ""
                if !existing.isEmpty, let idx = pending.firstIndex(of: existing) {
                    pending.remove(at: idx)
                    out.append(msg)  // already valid
                } else if !pending.isEmpty {
                    msg["tool_call_id"] = pending.removeFirst()
                    out.append(msg)  // backfilled
                } else {
                    // Orphan tool result — preserve content as user text.
                    let content = (msg["content"] as? String) ?? ""
                    out.append(["role": "user", "content": content.isEmpty ? "(tool result)" : content])
                }
            default:
                flushPending()
                out.append(msg)
            }
        }
        flushPending()
        return out
    }

    /// OpenAI-compatible `tools` array from the request's tool specs. The
    /// JSON-Schema `parameters` come through `JSONValue.anyValue`.
    static func encodeTools(_ tools: [Tool]?, stripRestrictedTopLevelKeys: Bool = false) -> [[String: Any]]? {
        guard let tools, !tools.isEmpty else { return nil }
        return tools.map { tool in
            var fn: [String: Any] = ["name": tool.function.name]
            if let desc = tool.function.description { fn["description"] = desc }
            var params =
                tool.function.parameters?.withEmptyPropertiesIfMissing
                ?? .object(["type": .string("object"), "properties": .object([:])])
            if stripRestrictedTopLevelKeys { params = strippingRestrictedTopLevelSchemaKeys(params) }
            fn["parameters"] = params.anyValue
            return ["type": "function", "function": fn]
        }
    }

    /// Top-level JSON-Schema keywords that strict function-schema validators
    /// reject (upstream `RemoteProviderService.restrictedTopLevelSchemaKeys`).
    private static let restrictedTopLevelSchemaKeys: Set<String> = [
        "oneOf", "anyOf", "allOf", "enum", "const", "not",
    ]

    /// Upstream `enforcesTopLevelParameterSchemaRestrictions` (#3266): Router,
    /// Anthropic, Azure, Codex and openai.com 400 a tool whose top-level
    /// `parameters` has `anyOf` / `enum` / ... Local validation keeps the full
    /// schema; only the copy on the wire is narrowed.
    nonisolated static func enforcesTopLevelParameterSchemaRestrictions(
        providerType: RemoteProviderType, host: String
    ) -> Bool {
        switch providerType {
        case .azureOpenAI, .openAICodex, .anthropic, .osaurusRouter: return true
        default: break
        }
        let normalizedHost = host.lowercased()
        return normalizedHost == "api.openai.com" || normalizedHost.hasSuffix(".openai.com")
    }

    /// Strip only the top-level offenders; everything nested is preserved.
    static func strippingRestrictedTopLevelSchemaKeys(_ parameters: JSONValue) -> JSONValue {
        guard case .object(let object) = parameters else { return parameters }
        let sanitized = object.filter { !restrictedTopLevelSchemaKeys.contains($0.key) }
        return sanitized.count == object.count ? parameters : .object(sanitized)
    }

    /// Venice's own request settings (upstream
    /// `RemoteProviderService.buildVeniceParameters`): web search, thinking off
    /// and leaving out Venice's system prompt, from the model's Model Options.
    /// Sent only to venice.ai and only when something differs from Venice's
    /// defaults. Intel never sent them before 2026-11-01, so those three
    /// switches did nothing on a Venice provider.
    static func veniceParameters(_ options: [String: ModelOptionValue]?, host: String) -> [String: Any]? {
        guard host.lowercased().contains("venice.ai"), let options else { return nil }
        let webSearch = options["enableWebSearch"]?.stringValue
        let disableThinking = options["disableThinking"]?.boolValue
        let includeSystemPrompt = options["includeVeniceSystemPrompt"]?.boolValue
        var parameters: [String: Any] = [:]
        if let webSearch, webSearch != "off" { parameters["enable_web_search"] = webSearch }
        if disableThinking == true { parameters["disable_thinking"] = true }
        if includeSystemPrompt == false { parameters["include_venice_system_prompt"] = false }
        return parameters.isEmpty ? nil : parameters
    }

    static func applyVeniceParameters(
        _ options: [String: ModelOptionValue]?, host: String, into body: inout [String: Any]
    ) {
        if let parameters = veniceParameters(options, host: host) { body["venice_parameters"] = parameters }
    }

    /// Upstream's implicit output budget (`ChatEngine`: 16,384 when the
    /// caller sets none).
    static let implicitMaxOutputTokens = 16_384

    /// `max_tokens` for a streamed request (upstream
    /// `RemoteProviderService.remoteChatMaxTokens`): the Osaurus Router and
    /// Anthropic require an explicit cap, so they get the caller's value or
    /// the implicit budget; other providers get one only when the caller set
    /// it. Intel's streamed requests sent none at all until 2026-11-01, so the
    /// Router applied its own 1,024-token default: a reasoning model (Rosy's
    /// `e2ee-qwen3-8-27b`) spent it all and returned no visible text, and long
    /// answers on Router models were cut short.
    static func streamMaxTokens(
        requested: Int?, isOsaurusRouter: Bool, providerType: RemoteProviderType?
    ) -> Int? {
        if isOsaurusRouter || providerType == .osaurusRouter || providerType == .anthropic {
            return requested ?? implicitMaxOutputTokens
        }
        return requested
    }

    private func applyReasoningMode(
        _ request: ChatCompletionRequest, endpoint: ResolvedEndpoint, into body: inout [String: Any]
    ) {
        // DSV4 reasoning-mode translation (see RemoteProviderService.dsv4RemoteEffort).
        let effort = request.modelOptions?["reasoningEffort"]?.stringValue?
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
        let offForm = Self.reasoningOffForm(
            providerType: endpoint.provider?.providerType,
            host: URL(string: endpoint.url)?.host ?? "",
            isOsaurusRouter: endpoint.isOsaurusRouter,
            port: endpoint.provider?.port ?? URL(string: endpoint.url)?.port)
        let host = URL(string: endpoint.url)?.host ?? ""
        let wire = IntelReasoningWire.resolve(
            providerType: endpoint.provider?.providerType, host: host, model: endpoint.modelId)
        // Upstream `RemoteChatRequest`: `reasoning_effort`, plus a `reasoning`
        // object on hosts that read it (OpenRouter and compatible servers; never
        // Mistral, which 422s on it, nor openai.com).
        func applyEffort(_ value: String) {
            body["reasoning_effort"] = value
            if wire.allowsReasoningObject { body["reasoning"] = ["effort": value] }
        }
        if request.modelOptions?["disableThinking"]?.boolValue == true {
            Self.applyReasoningOff(offForm, into: &body)
            // Stage 5d row 35: `none` is a real effort on Mistral and on the
            // official OpenAI host (models whose table has it).
            if effort == "none", let accepted = wire.chatEffort(effort) { applyEffort(accepted) }
            return
        }
        switch effort {
        case "instruct", "chat", "none", "no_think", "nothink", "off", "disabled", "false":
            Self.applyReasoningOff(offForm, into: &body)
            if let accepted = wire.chatEffort(effort) { applyEffort(accepted) }
        case .some(let nonEmpty) where !nonEmpty.isEmpty:
            // Upstream #3115: a Gemini text model's effort goes only to a
            // route that forwards it, and only as one of its documented
            // levels; anything else sends nothing.
            guard
                GeminiReasoningContract.wireAccepts(
                    effort: nonEmpty, modelId: endpoint.modelId,
                    providerType: endpoint.provider?.providerType,
                    host: host)
            else { return }
            // DeepSeek accepts only its own effort set (upstream `acceptedEffort`).
            guard let accepted = wire.chatEffort(nonEmpty) else { return }
            applyEffort(accepted)
        case .some, .none:
            Self.applyReasoningOff(offForm, into: &body)
        }
    }

    /// How "reasoning off" reaches the wire for a host (upstream #3042,
    /// `RemoteReasoningPolicy.reasoningOffControls`).
    enum ReasoningOffForm: Equatable {
        /// DeepSeek's `thinking: {"type": "disabled"}`.
        case deepSeekThinking
        /// Self-hosted servers (vLLM, SGLang, llama.cpp, LM Studio) read
        /// `chat_template_kwargs.enable_thinking` and ignore a DeepSeek flag.
        case templateKwargs
        /// Ollama's `/v1` drops `chat_template_kwargs` and reads only
        /// `reasoning_effort: "none"` (upstream #3438 / #3435).
        case reasoningEffortNone
        /// Strict hosted schemas reject unknown fields: send nothing.
        case none
    }

    /// Ollama's default port, used by the Ollama preset.
    nonisolated static let ollamaDefaultPort = 11434

    /// Ollama, local (default port) or hosted (`ollama.com`). A server proxied
    /// to another port and host is indistinguishable from any other
    /// self-hosted server and keeps the generic controls (upstream #3438).
    nonisolated static func isOllama(host: String, port: Int?) -> Bool {
        port == ollamaDefaultPort || host.range(of: "ollama", options: .caseInsensitive) != nil
    }

    /// Hosted OpenAI-compatible APIs with strict request schemas (unknown
    /// fields are rejected) or their own reasoning switch (upstream list).
    nonisolated static let strictSchemaHosts = [
        "openai.com", "mistral.ai", "groq.com", "x.ai", "perplexity.ai", "googleapis.com",
        "anthropic.com", "cohere", "cerebras.ai", "venice.ai", "deepseek.com",
        "fireworks.ai", "openrouter.ai",
    ]

    /// Intel differences from upstream: the built-in DeepSeek path (no
    /// provider) and any `deepseek` host keep `thinking: disabled` for every
    /// model (Intel always sent it; upstream limits it to DSV4 models), and
    /// the Osaurus Router keeps it too (upstream sends nothing there; Intel's
    /// Router turns have always carried it, and dropping it could turn
    /// reasoning back on for Router models).
    nonisolated static func reasoningOffForm(
        providerType: RemoteProviderType?, host: String, isOsaurusRouter: Bool, port: Int? = nil
    ) -> ReasoningOffForm {
        guard let providerType else { return .deepSeekThinking }
        if isOsaurusRouter || providerType == .osaurusRouter { return .deepSeekThinking }
        switch providerType {
        case .openaiLegacy:
            let lowered = host.lowercased()
            if lowered.contains("deepseek") { return .deepSeekThinking }
            if strictSchemaHosts.contains(where: { lowered.contains($0) }) { return .none }
            if isOllama(host: host, port: port) { return .reasoningEffortNone }
            return .templateKwargs
        case .azureOpenAI, .anthropic, .openResponses, .openAICodex, .gemini, .osaurus, .osaurusRouter:
            return .none
        }
    }

    private static func applyReasoningOff(_ form: ReasoningOffForm, into body: inout [String: Any]) {
        switch form {
        case .deepSeekThinking: body["thinking"] = ["type": "disabled"]
        case .templateKwargs: body["chat_template_kwargs"] = ["enable_thinking": false]
        case .reasoningEffortNone: body["reasoning_effort"] = "none"
        case .none: break
        }
    }

    /// Resolve the API key. Order: the `DEEPSEEK_API_KEY` env var (dev
    /// convenience on the build machine), then the key the user saved in
    /// Settings → Providers (stored in the Keychain via RemoteProviderKeychain).
    /// The provider fallback is what lets a double-clicked app — e.g. on Rosy —
    /// work without launching from a terminal with an env var.
    private func resolveAPIKey() async -> String? {
        if let env = ProcessInfo.processInfo.environment["DEEPSEEK_API_KEY"],
            !env.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return env
        }
        return await MainActor.run {
            let providers = RemoteProviderManager.shared.configuration.providers.filter { $0.enabled }
            // Prefer a provider pointed at this engine's host (DeepSeek); fall
            // back to any enabled provider that has a stored key.
            let ordered = providers.sorted { a, b in
                a.host.localizedCaseInsensitiveContains("deepseek")
                    && !b.host.localizedCaseInsensitiveContains("deepseek")
            }
            for p in ordered {
                if let key = RemoteProviderKeychain.getAPIKey(for: p.id),
                    !key.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    return key
                }
            }
            return nil
        }
    }

    /// The resolved HTTP target for a chat request: which URL to POST to and
    /// the auth/extra headers to send.
    private struct ResolvedEndpoint {
        var url: String
        var headers: [String: String]
        let providerLabel: String
        let modelId: String
        /// When true, the request body must be EIP-191 wallet-signed via
        /// `OsaurusRouterAuthSigner` (the hosted Osaurus Router uses signed
        /// `x-wallet-*` headers instead of a Bearer key).
        var isOsaurusRouter: Bool = false
        var provider: RemoteProvider? = nil
        var isCodex: Bool { provider?.providerType == .openAICodex || provider?.authType == .openAICodexOAuth }
        /// OpenAI Responses wire: ChatGPT-login Codex and API-key OpenAI
        /// (`.openResponses`, the "OpenAI" preset). Both go through
        /// `IntelCodexResponsesAdapter` and its SSE decoder; only Codex uses
        /// the ChatGPT headers and Responses-Lite (W-provider-wire-formats).
        var usesResponsesWire: Bool { isCodex || provider?.providerType == .openResponses }
        /// Anthropic Messages wire (`IntelAnthropicMessagesAdapter`).
        var usesAnthropicWire: Bool { provider?.providerType == .anthropic }
        /// Gemini `streamGenerateContent` wire (`IntelGeminiAdapter`).
        var usesGeminiWire: Bool { provider?.providerType == .gemini }
        /// Gemini image models (Nano Banana) use non-streaming `generateContent`
        /// (row 29, upstream `geminiImageGenerateContent`).
        var usesGeminiImageGeneration: Bool {
            usesGeminiWire && IntelGeminiAdapter.isImageCapableModel(modelId)
        }
        /// Upstream #3266: strict targets reject top-level `anyOf` / `enum` / ...
        var restrictsTopLevelToolSchema: Bool {
            if isCodex || isOsaurusRouter { return true }
            guard let provider else { return false }
            return ChatEngine.enforcesTopLevelParameterSchemaRestrictions(
                providerType: provider.providerType, host: provider.host)
        }
    }

    /// Resolve the endpoint + headers for `model`. On Intel a request can route
    /// to EITHER the built-in DeepSeek path (hardcoded URL + `DEEPSEEK_API_KEY`
    /// / saved key) OR any user-configured provider that lists `model` in its
    /// `manualModelIds`. The latter is what lets a local llama.cpp server
    /// (Bonsai) or any OpenAI-compatible endpoint actually receive the request
    /// instead of it silently going to DeepSeek. Order:
    ///   1. An enabled provider that declares `model` wins — its baseURL +
    ///      per-`authType` headers. A no-auth local server is fine (no key).
    ///   2. Otherwise the built-in DeepSeek fallback.
    /// Returns nil only when neither a provider endpoint nor a DeepSeek key is
    /// available, so the caller can surface a clear error.
    private func resolveEndpoint(forModel model: String) async throws -> ResolvedEndpoint? {
        if let provider = providerOverride {
            let path = provider.authType == .openAICodexOAuth ? "/codex/responses" : provider.providerType.chatEndpoint
            guard let url = provider.url(for: path) else { throw EngineError(message: "Invalid provider URL") }
            return ResolvedEndpoint(url: url.absoluteString, headers: [:], providerLabel: provider.name,
                                    modelId: Self.bareModelId(model, for: provider),
                                    isOsaurusRouter: provider.providerType == .osaurusRouter, provider: provider)
        }
        let providerEndpoint: ResolvedEndpoint? = await MainActor.run {
            let manager = RemoteProviderManager.shared
            let providers = manager.configuration.providers.filter { $0.enabled }
            // Match the selected model against each provider's known ids:
            // live-discovered (`/models` probe) ∪ user-typed `manualModelIds`.
            let matchingProviders = providers.filter { provider in
                let discovered = manager.providerStates[provider.id]?.discoveredModels ?? []
                let bare = Self.bareModelId(model, for: provider)
                return discovered.contains(bare)
                    || provider.manualModelIds.contains(bare)
                    || IntelRemoteModelEligibility.canRouteQualifiedModelDuringDiscovery(
                        model,
                        through: provider
                    )
            }
            let owner: RemoteProvider?
            if model.contains("/") {
                owner = matchingProviders.first {
                    model.lowercased().hasPrefix(Self.providerPrefix($0.name) + "/")
                }
            } else {
                // Backward compatibility for old bare-id sessions. Route only
                // when ownership is unambiguous; duplicate ids stay inert until
                // the picker saves a provider-qualified id.
                owner = matchingProviders.count == 1 ? matchingProviders[0] : nil
            }
            // Use the provider's own chat endpoint, not a hardcoded path: the
            // Osaurus Router serves OpenAI-compatible inference under `/v1/...`
            // (its account API lives at root) while its provider `basePath` is
            // empty, so the `/v1` must come from `chatEndpoint`. Standard
            // OpenAI-compatible providers still resolve to `/chat/completions`
            // with any `/v1` carried by their own `basePath`.
            guard let owner else { return nil }
            let path = owner.authType == .openAICodexOAuth ? "/codex/responses" : owner.providerType.chatEndpoint
            guard let url = owner.url(for: path) else { return nil }

            // Credential reads happen after leaving MainActor, below.
            return ResolvedEndpoint(
                url: url.absoluteString,
                headers: [:],
                providerLabel: owner.name,
                modelId: Self.bareModelId(model, for: owner),
                isOsaurusRouter: owner.providerType == .osaurusRouter,
                provider: owner
            )
        }
        if var providerEndpoint {
            providerEndpoint.headers = try await requestHeaders(for: providerEndpoint)
            NSLog(
                "[CloudChatEngine] Routing model=\(model) → provider '\(providerEndpoint.providerLabel)' @ \(providerEndpoint.url)"
            )
            return providerEndpoint
        }
        // The managed Router's provider record is installed asynchronously at
        // launch. Memory recovery may run before that task has populated the
        // manager, so route a persisted qualified Router model through the
        // same managed endpoint rather than falsely falling back to DeepSeek
        // or declaring it unavailable. The signer still enforces identity and
        // the Router still validates the selected model.
        if IntelRemoteModelEligibility.canRouteManagedRouterModelDuringColdLaunch(model) {
            let provider = IntelRemoteModelEligibility.provisionalManagedRouterProvider()
            let path = provider.providerType.chatEndpoint
            guard let url = provider.url(for: path) else { return nil }
            var endpoint = ResolvedEndpoint(
                url: url.absoluteString,
                headers: [:],
                providerLabel: provider.name,
                modelId: Self.bareModelId(model, for: provider),
                isOsaurusRouter: true,
                provider: provider
            )
            endpoint.headers = try await requestHeaders(for: endpoint)
            return endpoint
        }
        // Built-in DeepSeek fallback.
        guard let key = await resolveAPIKey() else { return nil }
        return ResolvedEndpoint(
            url: apiBase,
            headers: ["Content-Type": "application/json", "Authorization": "Bearer \(key)"],
            providerLabel: "DeepSeek",
            modelId: model.split(separator: "/", maxSplits: 1).last.map(String.init) ?? model
        )
    }

    private nonisolated static func providerPrefix(_ name: String) -> String {
        IntelRemoteModelEligibility.providerPrefix(name)
    }

    nonisolated static func bareModelId(_ model: String, for provider: RemoteProvider) -> String {
        let prefix = providerPrefix(provider.name) + "/"
        guard model.lowercased().hasPrefix(prefix) else { return model }
        return String(model.dropFirst(prefix.count))
    }

    private func requestHeaders(for endpoint: ResolvedEndpoint) async throws -> [String: String] {
        guard let provider = endpoint.provider else { return endpoint.headers }
        if endpoint.isCodex {
            let tokens = try await credentials.tokens(for: provider.id)
            var headers = await provider.resolvedHeadersOffMainActor()
            // Use the refreshed value, not an independently cached token.
            headers["Authorization"] = "Bearer \(tokens.accessToken)"
            headers["chatgpt-account-id"] = tokens.accountId
            headers["OpenAI-Beta"] = "responses=experimental"
            headers["originator"] = "codex_cli_rs"
            headers["User-Agent"] = OpenAICodexOAuthService.codexUserAgent()
            headers["Accept"] = "text/event-stream"
            headers["Content-Type"] = "application/json"
            return headers
        }
        var headers = await provider.resolvedHeadersOffMainActor()
        if provider.authType == .xaiOAuth {
            // Upstream `refreshXAIOAuthIfNeeded` + `xaiOAuthHeaders`: refresh an
            // expired SuperGrok token before the request and merge the fresh
            // Bearer over the stored one (custom headers still apply).
            let tokens = try await xaiCredentials.tokens(for: provider.id)
            headers["Authorization"] = "Bearer \(tokens.accessToken)"
        }
        if headers["Content-Type"] == nil { headers["Content-Type"] = "application/json" }
        return headers
    }

    /// #3810: a 401 on an API-key provider will repeat on every turn.
    private static func noteRejectedAPIKey(_ provider: RemoteProvider?, status: Int, message: String) {
        guard status == 401, let provider, provider.authType == .apiKey else { return }
        Task { @MainActor in
            RemoteProviderManager.shared.handleAPIKeyAuthFailure(providerId: provider.id, detail: message)
        }
    }

    /// Reasoning effort for a Codex request. An explicit choice wins ("off"
    /// and friends send none). With no choice, a reasoning model gets the
    /// default its picker already shows: Codex only streams a reasoning
    /// summary (the chat's "Thinking") when a `reasoning` object is sent, so a
    /// fresh model such as GPT-6 otherwise answers with no Thinking at all.
    /// Whether `none` must reach the wire: the official OpenAI API takes it as
    /// a real effort on models whose table has it (upstream #3229).
    private static func officialOpenAIAcceptsNone(
        endpoint: ResolvedEndpoint, options: [String: ModelOptionValue]?
    ) -> Bool {
        guard endpoint.provider?.providerType == .openResponses,
            (URL(string: endpoint.url)?.host ?? "").lowercased().contains("openai.com")
        else { return false }
        return ModelPickerItem.officialOpenAIAcceptsNoneEffort(modelId: endpoint.modelId)
    }

    /// Whether a Responses request should ask for `reasoning.summary` when no
    /// effort was picked (upstream #3229): ChatGPT/Codex and the official API's
    /// reasoning families, never custom hosts, and not when the user turned
    /// reasoning off.
    private static func requestsReasoningSummary(
        providerType: RemoteProviderType?, isCodex: Bool, host: String, model: String,
        options: [String: ModelOptionValue]?
    ) -> Bool {
        if options?["disableThinking"]?.boolValue == true { return false }
        if let raw = options?["reasoningEffort"]?.stringValue,
            ["off", "disabled", "false", "none"].contains(
                raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased())
        {
            return false
        }
        if isCodex { return OpenAIReasoningProfile.matches(modelId: model) }
        guard providerType == .openResponses else { return false }
        let normalizedHost = host.lowercased()
        return (normalizedHost == "api.openai.com" || normalizedHost.hasSuffix(".openai.com"))
            && OpenAIReasoningProfile.matches(modelId: model)
            && !model.lowercased().contains("-chat")
    }

    static func codexReasoningEffort(
        modelId: String,
        options: [String: ModelOptionValue]?,
        officialOpenAIAcceptsNone: Bool = false
    ) -> String? {
        if let raw = options?["reasoningEffort"]?.stringValue {
            let effort = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            // The official API's `none` is a real effort on some models.
            if effort == "none", officialOpenAIAcceptsNone { return "none" }
            guard !effort.isEmpty, !["off", "disabled", "false", "none"].contains(effort) else {
                return nil
            }
            return effort
        }
        return ModelProfileRegistry.defaults(for: modelId)["reasoningEffort"]?.stringValue?.lowercased()
    }

    private func codexResponsesLiteSessionId(for sourceKey: String?) -> String {
        let key = sourceKey.flatMap { $0.isEmpty ? nil : $0 } ?? "request-\(UUID().uuidString)"
        if let existing = codexResponsesLiteSessionIds[key] { return existing }
        if codexResponsesLiteSessionIds.count >= 1_024,
            let oldest = codexResponsesLiteSessionOrder.first
        {
            codexResponsesLiteSessionIds.removeValue(forKey: oldest)
            codexResponsesLiteSessionOrder.removeFirst()
        }
        let generated = Self.makeUUIDv7()
        codexResponsesLiteSessionIds[key] = generated
        codexResponsesLiteSessionOrder.append(key)
        return generated
    }

    static func makeUUIDv7(now: Date = Date(), randomUUID: UUID = UUID()) -> String {
        var bytes = withUnsafeBytes(of: randomUUID.uuid) { Array($0) }
        let milliseconds = UInt64(max(0, now.timeIntervalSince1970 * 1_000))
        bytes[0] = UInt8((milliseconds >> 40) & 0xff)
        bytes[1] = UInt8((milliseconds >> 32) & 0xff)
        bytes[2] = UInt8((milliseconds >> 24) & 0xff)
        bytes[3] = UInt8((milliseconds >> 16) & 0xff)
        bytes[4] = UInt8((milliseconds >> 8) & 0xff)
        bytes[5] = UInt8(milliseconds & 0xff)
        bytes[6] = (bytes[6] & 0x0f) | 0x70
        bytes[8] = (bytes[8] & 0x3f) | 0x80
        let hex = bytes.map { String(format: "%02x", $0) }
        return "\(hex[0...3].joined())-\(hex[4...5].joined())-\(hex[6...7].joined())-\(hex[8...9].joined())-\(hex[10...15].joined())"
    }

    /// `tool_choice` in OpenAI Chat Completions form; the Anthropic and Codex
    /// adapters translate each form.
    /// Downgrade `tool_choice` values the provider rejects (upstream
    /// `RemoteReasoningPolicy.sanitizedToolChoice`, #1940 / #3051):
    /// - newer Claude generations reject forced tool use on every host;
    /// - DeepSeek (host or model) rejects `required` and named-function
    ///   choices with HTTP 400 "Thinking mode does not support this
    ///   tool_choice" unless `thinking: {"type": "disabled"}` is on the wire.
    /// Forced choices become `auto`; `auto` / `none` pass through. Intel: the
    /// built-in DeepSeek path (no provider) counts as an OpenAI-compatible
    /// provider.
    nonisolated static func sanitizedToolChoice(
        _ choice: ToolChoiceOption?,
        providerType: RemoteProviderType?,
        host: String,
        model: String,
        thinkingDisabled: Bool
    ) -> ToolChoiceOption? {
        guard let choice else { return nil }
        let forced: Bool
        switch choice {
        case .required, .function: forced = true
        case .auto, .none: forced = false
        }
        guard forced else { return choice }
        if rejectsForcedToolChoice(model: model) { return .auto }
        switch providerType {
        case nil, .some(.openaiLegacy), .some(.azureOpenAI):
            break
        case .some(.anthropic), .some(.openResponses), .some(.openAICodex), .some(.gemini),
            .some(.osaurus), .some(.osaurusRouter):
            return choice
        }
        let isDeepSeek =
            host.range(of: "deepseek", options: .caseInsensitive) != nil
            || model.range(of: "deepseek", options: .caseInsensitive) != nil
        guard isDeepSeek, !thinkingDisabled else { return choice }
        return .auto
    }

    /// Claude models that return HTTP 400 "tool_choice: type \"tool\" and
    /// \"any\" are not supported for this model" (upstream). Matched on the
    /// bare model id so OpenRouter and native ids both hit.
    nonisolated static func rejectsForcedToolChoice(model: String) -> Bool {
        let bare =
            (model.lowercased().split(separator: "/").last.map(String.init) ?? model.lowercased())
            .replacingOccurrences(of: ".", with: "-")
        let prefixes = ["claude-opus-5-5", "claude-sonnet-5-5", "claude-fable-5", "claude-mythos-5"]
        return prefixes.contains(where: { bare.hasPrefix($0) })
    }

    /// Upstream `RemoteProviderService.outputLimitToolCallError` (#2108).
    nonisolated static func outputLimitToolCallMessage(_ calls: [(name: String, argumentBytes: Int)]) -> String {
        let names = calls.map(\.name).filter { !$0.isEmpty }.joined(separator: "', '")
        let received = calls.reduce(0) { $0 + $1.argumentBytes }
        let label = names.isEmpty ? "tool call" : "tool call '\(names)'"
        return "Provider reached the output token limit while generating \(label) "
            + "arguments (finish_reason=length, received \(received) bytes). "
            + "Increase the agent's Max Tokens setting and retry."
    }

    /// The Insights row's finish reason from the provider's `finish_reason`
    /// (upstream `dispatchFinal` stats hint `stopReason`, stage 5d row 37):
    /// `length` and `tool_calls` are kept; `function_call` reads as
    /// `tool_calls`; everything else (`stop`, `content_filter`, a missing
    /// value) is `stop`. A round that ended with tool calls pending is
    /// `tool_calls` whatever the provider said (upstream sets it from the
    /// parsed calls).
    nonisolated static func insightsFinishReason(
        wire: String?, hasToolCalls: Bool = false
    ) -> RequestLog.FinishReason {
        if hasToolCalls { return .toolCalls }
        switch wire?.lowercased() {
        case "length": return .length
        case "tool_calls", "function_call": return .toolCalls
        default: return .stop
        }
    }

    /// Token counts for the run's Insights row: the sum over every model
    /// round when any round reported usage (a round that reported none adds
    /// nothing, so the row never claims more than the provider said), else
    /// the last round's counts, else nil (estimated).
    nonisolated static func loggedTokenCounts(
        runPrompt: Int, runCompletion: Int, lastPrompt: Int?, lastCompletion: Int?
    ) -> (prompt: Int?, completion: Int?) {
        (
            runPrompt > 0 ? runPrompt : lastPrompt,
            runCompletion > 0 ? runCompletion : lastCompletion
        )
    }

    // MARK: - Router idempotency (upstream Classic, `idempotency_key`)

    /// Short, stable fingerprint of the outbound body bytes. Upstream hashes
    /// the message array (`AgentToolLoop.stepIdempotencyFingerprint`); Intel
    /// hashes the whole canonical body, a superset of what reaches the wire.
    /// An identical re-POST dedupes on the same key; any body change (a retry
    /// notice, stripped images) mints a fresh key, because the Router answers
    /// a same-key, different-body request with 409 IDEMPOTENCY_CONFLICT.
    nonisolated static func bodyFingerprint(_ data: Data) -> String {
        SHA256.hash(data: data).prefix(8).map { String(format: "%02x", $0) }.joined()
    }

    /// Key for one logical generation attempt:
    /// `<base>:<round>:r<recovery ordinal>-<body fingerprint>` (upstream
    /// `recoveryAwareIdempotencySuffix`). The ordinal increments on the
    /// fresh-turn reasoning recovery, whose body is otherwise identical to
    /// the attempt it replaces. `base` is the chat surface's per-run key, or
    /// `auto-<UUID>` for surfaces that set none (plugin, HTTP, headless).
    nonisolated static func routerIdempotencyKey(
        base: String, round: Int, recoveryOrdinal: Int, bodyFingerprint: String
    ) -> String {
        "\(base):\(round):r\(max(0, recoveryOrdinal))-\(bodyFingerprint)"
    }

    /// Router-only: add `idempotency_key` to the (about to be signed) body.
    /// Returns the key sent, nil for every other provider, which must never
    /// see the field (some reject unknown keys with 422).
    nonisolated static func applyRouterIdempotency(
        to body: inout [String: Any], isOsaurusRouter: Bool, base: String, round: Int, recoveryOrdinal: Int
    ) throws -> String? {
        guard isOsaurusRouter else { return nil }
        body.removeValue(forKey: "idempotency_key")
        let fingerprint = bodyFingerprint(
            try JSONSerialization.data(withJSONObject: body, options: .osaurusCanonical))
        let key = routerIdempotencyKey(
            base: base, round: round, recoveryOrdinal: recoveryOrdinal, bodyFingerprint: fingerprint)
        body["idempotency_key"] = key
        return key
    }

    /// Upstream `RemoteProviderService.oneShotRequiresStreaming` (#3266 line):
    /// providers whose backend only serves streaming responses, so one-shot
    /// requests (titles, follow-ups, memory, compaction, delegation) must
    /// stream and collect the visible text. The native Osaurus agent and the
    /// streaming-first Osaurus Router return a `stream:false` body that is
    /// not a decodable chat completion (and never carries the Router billing
    /// summary); the ChatGPT/Codex backend rejects `stream:false` with HTTP 400.
    nonisolated static func oneShotRequiresStreaming(
        providerType: RemoteProviderType, authType: RemoteProviderAuthType
    ) -> Bool {
        switch providerType {
        case .osaurus, .osaurusRouter, .openAICodex:
            return true
        default:
            return authType == .openAICodexOAuth
        }
    }

    /// Upstream `buildURLRequest`: Router requests carry
    /// `clamp_to_balance: false` so a thin balance fails explicitly with
    /// 402 INSUFFICIENT_FUNDS instead of the Router silently shrinking the
    /// token cap. Router only (other providers may 422 on unknown fields);
    /// set before the idempotency fingerprint and the body signature.
    nonisolated static func applyRouterClampPolicy(to body: inout [String: Any], isOsaurusRouter: Bool) {
        guard isOsaurusRouter else { return }
        body["clamp_to_balance"] = false
    }

    /// Upstream `tryDecodeStreamError`: a structured error a provider streams
    /// inside a 200 response. The Router envelope reads "CODE: message" (so a
    /// Router out-of-credits frame reaches the out-of-credits notice, which
    /// matches `INSUFFICIENT_FUNDS`); any OpenAI-compatible `{"error":{"message"}}`
    /// reads as its message. Nil for a normal chunk.
    nonisolated static func tryDecodeStreamError(_ json: [String: Any], isOsaurusRouter: Bool) -> String? {
        guard let error = json["error"] as? [String: Any],
            let message = error["message"] as? String
        else { return nil }
        if isOsaurusRouter, let code = error["code"] as? String {
            return "\(code): \(message)"
        }
        return message
    }

    /// Signs a Router request. Tests replace it so no identity or keychain is
    /// touched; production always uses `OsaurusRouterAuthSigner`.
    nonisolated(unsafe) static var routerSignerOverride:
        (@Sendable (inout URLRequest, Data?) async throws -> Void)? = nil

    /// Where Router billing facts go. Tests replace both so the shared account
    /// service never fetches a balance (network, identity) from a fixture run.
    struct RouterAccountHooks: Sendable {
        var noteSummary: @Sendable (OsaurusRouterSummaryEvent.Summary) -> Void
        var reconcileWithoutSummary: @Sendable () -> Void

        static let live = RouterAccountHooks(
            noteSummary: { summary in
                Task { @MainActor in OsaurusRouterAccountService.shared.noteRouterSummary(summary) }
            },
            reconcileWithoutSummary: {
                Task { @MainActor in OsaurusRouterAccountService.shared.reconcileAfterStreamWithoutSummary() }
            })
    }
    nonisolated(unsafe) static var routerAccountHooks = RouterAccountHooks.live

    nonisolated static func signRouterRequest(_ request: inout URLRequest) async throws {
        if let override = routerSignerOverride {
            try await override(&request, request.httpBody)
        } else {
            try await OsaurusRouterAuthSigner().sign(request: &request, body: request.httpBody)
        }
    }

    nonisolated static func wireToolChoice(_ choice: ToolChoiceOption?) -> Any {
        switch choice {
        case nil, .some(.auto): return "auto"
        case .some(.none): return "none"
        case .some(.required): return "required"
        case .some(.function(let selector)):
            return ["type": selector.type, "function": ["name": selector.function.name]]
        }
    }

    func streamChat(request: ChatCompletionRequest) async throws -> AsyncThrowingStream<String, Error> {
        try await streamChat(request: request, finishNote: nil)
    }

    /// Why a streamed reply ended, for `completeChat`: the text stream itself
    /// carries no finish reason, so a reply cut at the output limit would
    /// otherwise look complete.
    private final class StreamFinishNote: @unchecked Sendable {
        private let lock = NSLock()
        private var stored: String?
        var reason: String? {
            get { lock.withLock { stored } }
            set { lock.withLock { stored = newValue } }
        }
    }

    private func streamChat(
        request: ChatCompletionRequest, finishNote: StreamFinishNote?
    ) async throws -> AsyncThrowingStream<String, Error> {
        let resolvedModel = request.model ?? model
        guard let endpoint = try await resolveEndpoint(forModel: resolvedModel) else {
            throw EngineError(
                message:
                    "No endpoint for model \"\(resolvedModel)\". Add a provider (and key, if it needs one) in Settings → Providers, or set the DEEPSEEK_API_KEY env var."
            )
        }
        try checkRouterSpendAuthorization(endpoint)
        // Privacy Filter (`W-privacy-filter` stage 3, upstream
        // `RemoteProviderService.applyPrivacyOutbound`): the first scrub runs
        // here, before the stream exists, so a blocked send or a canceled
        // review throws to the caller as upstream's `streamWithTools` does.
        // Master switch off: `privacy` is nil and nothing below changes.
        let privacy = try await privacyPreflight(request: request, providerId: endpoint.provider?.id)
        let request = privacy.request
        let privacyContext = privacy.context
        let privacyMap = privacy.map
        let toolSchemaStrict = endpoint.restrictsTopLevelToolSchema
        let toolSpecs = Self.encodeTools(request.tools, stripRestrictedTopLevelKeys: toolSchemaStrict)
        let usesResponsesLite = endpoint.isCodex
            && OpenAICodexOAuthService.usesResponsesLite(modelId: endpoint.modelId)
        // Upstream `toCodexOAuthPayloadData`: every Codex request carries the
        // conversation's session id (prompt-cache key and turn metadata); only
        // Responses Lite also sends the affinity headers and the Lite shape.
        let codexSessionId = endpoint.isCodex
            ? codexResponsesLiteSessionId(for: request.session_id)
            : nil
        let responsesLiteSessionId = usesResponsesLite ? codexSessionId : nil

        NSLog("[CloudChatEngine] Starting streamChat — model=\(resolvedModel), via=\(endpoint.providerLabel), messages=\(request.messages.count), tools=\(request.tools?.count ?? 0)")

        // Insights attribution (upstream #1350 / #2964): ChatView binds the
        // assistant turn, agent and chat around `streamChat`; capture them
        // here, since task-locals aren't reliable on the stream's end path.
        let loggedTurnId = Self.loggedTurnId
        let loggedPath = Self.loggedPath(endpointURL: endpoint.url)
        let loggedPathIsInternal = Self.activityPurpose != nil
        let loggedSource = Self.loggedSource(default: source)
        let loggedParentTurnId = Self.activityParentTurnId
        let loggedAgentId = ChatExecutionContext.currentAgentId
        let loggedSessionId = ChatExecutionContext.currentSessionId.flatMap(UUID.init(uuidString:))
        let connection = RequestConnectionInfo(
            providerId: endpoint.provider?.id,
            remoteEndpoint: endpoint.url,
            transport: .direct,
            mode: .remoteInference
        )
        // Intel builds its own requests (upstream's RemoteProviderService
        // isn't compiled), so it feeds the probe directly: the first round's
        // request bytes and endpoint, each response head (#3203: a rejected
        // attempt stays a receipt, and the body the provider accepted, e.g.
        // after the image fallback, is the one logged), and the raw response
        // stream, as upstream records them.
        let wireProbe = WireTransportProbe()
        if privacyContext != nil {
            // Insights: "privacy filter: N redacted" next to the wire bytes.
            wireProbe.recordPrivacyFilter(applied: privacyMap != nil, redactedCount: privacy.redactedCount)
        }

        let stream = AsyncThrowingStream<String, Error> { continuation in
            let task = Task {
                // Row 11: a host with no /responses endpoint is retried once on
                // Chat Completions, which swaps this copy's URL and wire.
                var endpoint = endpoint
                var usedResponsesFallback = false
                let inferenceStartedAt = Date()
                let requestBody = Self.serializeRequestForInsights(request)
                var responseText = ""
                var promptTokens: Int?
                var completionTokens: Int?
                var insightToolCalls: [ToolCallLog] = []
                var didLogInference = false
                // The latest round's real finish reason for the Insights row.
                var loggedFinishReason: RequestLog.FinishReason = .stop
                // Key of the Router request in flight (ledger / Insights request id).
                var routerRequestKey: String?

                // Automatic tool discovery (docs/TOOL_DISCOVERY_INTEL.md):
                // `capabilities` loads tools mid-run; they join the request
                // (and so the offered-tool check) from the next round on.
                var activeTools: [Tool]? = request.tools
                var liveToolSpecs = toolSpecs
                let loadBuffer = CapabilityLoadBuffer()

                // API requests (`reportsUsage`) get the provider's measured
                // counts as an in-band marker at the end of the stream
                // (`W-server-api`); app chats never see it.
                // Usage summed over the run's model rounds (upstream
                // `AgentRunUsage`): a round with no measured usage leaves
                // the run's counts incomplete, so none are reported.
                var runUsage = AgentRunUsage()
                var roundPromptTokens: Int?
                var roundCompletionTokens: Int?
                // Prompt-cache hits the provider reported for this round (#3212).
                var roundCachedTokens: Int?
                var roundUsageOpen = false
                func closeRoundUsage() {
                    guard roundUsageOpen else { return }
                    roundUsageOpen = false
                    runUsage.append(
                        promptTokens: roundPromptTokens, completionTokens: roundCompletionTokens,
                        tokensPerSecond: nil, cachedPromptTokens: roundCachedTokens)
                }
                func yieldUsageIfRequested() {
                    closeRoundUsage()
                    guard request.reportsUsage, runUsage.hasCompleteTokenCounts else { return }
                    continuation.yield(
                        StreamingUsageHint.encode(
                            promptTokens: runUsage.promptTokens, completionTokens: runUsage.completionTokens,
                            cachedPromptTokens: runUsage.cachedPromptTokens))
                }

                func captureResponseText(_ emission: String) {
                    guard !StreamingToolHint.isSentinel(emission),
                        StreamingReasoningHint.decode(emission) == nil,
                        StreamingStatsHint.decode(emission) == nil
                    else { return }
                    responseText += emission
                }

                func logInference(error: Error? = nil) {
                    guard !didLogInference else { return }
                    didLogInference = true
                    // Insights row = the whole run's tokens (every round summed,
                    // upstream `AgentRunUsage`), not the last round's.
                    closeRoundUsage()
                    let counts = Self.loggedTokenCounts(
                        runPrompt: runUsage.promptTokens, runCompletion: runUsage.completionTokens,
                        lastPrompt: promptTokens, lastCompletion: completionTokens)
                    let outputTokens = counts.completion
                        ?? max(responseText.isEmpty ? 0 : 1, responseText.count / 4)
                    let wire = wireProbe.snapshot()
                    let destination = Self.inferenceLogDestination(
                        connection: connection, path: loggedPath,
                        endpointURL: wireProbe.acceptedRequestEndpointURL ?? wireProbe.requestEndpointURL)
                    InsightsService.logInference(
                        source: loggedSource,
                        turnId: loggedTurnId,
                        parentTurnId: loggedParentTurnId,
                        requestId: routerRequestKey,
                        model: resolvedModel,
                        inputTokens: counts.prompt ?? Self.estimatedInputTokens(request),
                        outputTokens: outputTokens,
                        // upstream #3286: say whether the counts came from the provider.
                        inputTokenSource: counts.prompt == nil ? .estimated : .reported,
                        outputTokenSource: counts.completion == nil ? .estimated : .reported,
                        durationMs: Date().timeIntervalSince(inferenceStartedAt) * 1_000,
                        temperature: request.temperature.map(Float.init),
                        maxTokens: request.max_tokens,  // upstream #3308: nil when the request set no limit
                        toolCalls: insightToolCalls.isEmpty ? nil : insightToolCalls,
                        finishReason: error == nil ? loggedFinishReason : .error,
                        errorMessage: error?.localizedDescription,
                        requestBody: requestBody,
                        responseBody: responseText.isEmpty ? nil : responseText,
                        wireRequestBody: wire.request,
                        // A raw response that carries a `sandbox_secret_set` call may hold a
                        // secret `value` the model sent; it cannot be rewritten, so it is not
                        // kept (upstream omits such wire snapshots too).
                        wireResponseBody: (wire.response.isEmpty || SecretArgumentScrubber.wireMentionsSecretSet(wire.response))
                            ? nil : wire.response,
                        wireResponseTruncated: wire.truncated,  // upstream #3284
                        connection: destination.connection,
                        path: loggedPathIsInternal ? loggedPath : destination.path,
                        privacy: wireProbe.privacyOutcome,
                        agentId: loggedAgentId,
                        sessionId: loggedSessionId
                    )
                }

                do {
                    // Running conversation as wire dicts. We append the
                    // assistant tool-call message + tool-result messages after
                    // each tool round so the continuation request carries the
                    // full context. (M12 Gap 3 — engine-side agent loop, since
                    // the upstream RemoteProviderService tool path is amputated
                    // on Intel.)
                    // Stage 5d rows 23-26: how this provider exchanges reasoning.
                    let reasoningWire = IntelReasoningWire.resolve(
                        providerType: endpoint.provider?.providerType,
                        host: URL(string: endpoint.url)?.host ?? "", model: endpoint.modelId)
                    var wireMessages = Self.sanitizeToolSequence(
                        request.messages.map { self.encodeMessage($0, reasoning: reasoningWire) }
                    )
                    // A model that already refused images this session gets
                    // them flattened up front (IntelImageInputFallback).
                    if IntelImageInputFallback.isRejected(provider: endpoint.providerLabel, model: endpoint.modelId) {
                        wireMessages = IntelImageInputFallback.strippingImages(wireMessages)
                    }
                    var retriedWithoutImages = false
                    var imagePolicyCache: [String: String] = [:]
                    // Upstream `ChatView.maxTransientRetries`: a round cut off before
                    // anything was shown is re-asked up to twice, uncharged. Reset
                    // whenever a round finishes, so a later failure gets a fresh budget.
                    var transientRetries = 0
                    // One Insights row covers the run, so only the first
                    // accepted round's body replaces the first-built one.
                    var acceptedAttemptRecorded = false
                    // Upstream's loop harness (`AgentTaskState`, driven by
                    // `AgentToolLoop`): replays identical read calls instead of
                    // re-running them, guards known-bad repeats, and stages the
                    // next-step bias. Notices are transient: they ride on the
                    // next request only.
                    let taskState = AgentTaskState()
                    // Upstream #2632: dynamic (MCP/plugin) tool classification for
                    // the same-name run advisory (4 consecutive calls with varying
                    // arguments stage a nudge). One wiring point on Intel: chat,
                    // the HTTP agent run, plugin inference and subagents all drive
                    // this loop. A value snapshot because the registry is
                    // MainActor-bound.
                    let dynamicToolNames = await MainActor.run {
                        ToolRegistry.shared.dynamicToolNameSnapshot()
                    }
                    taskState.dynamicToolClassifier = { dynamicToolNames.contains($0) }
                    // Upstream: "Allow for This Task" grants last for this run only.
                    let permissionRunScope = ToolPermissionRunScope()
                    var pendingHarnessNotices: [String] = request.transientNotices
                    // #3574/#3590: the next-step bias last staged, so its runnable-mutation
                    // key is spent only once the notice actually rides on a request.
                    var stagedBias: String?
                    // Chat runs get what upstream wires through chat-only
                    // loop hooks: the grounded-claim checks (the chat splits a
                    // corrected answer into its own turn) and the history trim.
                    let interactiveChatRun = ChatExecutionContext.interactiveChatRun
                    // Upstream's `AgentToolLoop.run` also drives HTTP / plugin
                    // runs: same terminal recovery and history trim, none of the
                    // chat-only policies (stage 5c rows 40-41).
                    let agentRunRecovery = !interactiveChatRun && ChatExecutionContext.agentRunRecovery
                    let recoversTerminals = interactiveChatRun || agentRunRecovery
                    var grounded = IntelGroundedClaimGuard()
                    // Upstream's terminal recovery (IntelAgentLoopTerminal.swift):
                    // a round with no tool call that is empty, reasoning only,
                    // or cut at the output limit is not a finished answer.
                    var terminalRecovery = IntelTerminalRecovery()
                    var toolWorkThisRun = false
                    // Upstream scopes the config check to runs offering
                    // `osaurus_config`; read live, as `capabilities` loads tools.
                    func configToolOffered() -> Bool {
                        activeTools?.contains { $0.function.name == GroundedConfigClaimCheck.configToolName } == true
                    }
                    // Upstream's per-iteration history trim (chat runs): once
                    // the conversation outgrows the model's window, old tool
                    // results are summarized and the oldest middle messages
                    // dropped, stickily (`CompactionWatermark`). Window: the
                    // model catalog, else Settings' Context Length, else
                    // upstream's 128k fallback.
                    // Headless runs trim when they can loop (upstream
                    // `guard maxIterations > 1`).
                    let resolvedTrimWindow: Int? =
                        (interactiveChatRun || (agentRunRecovery && (request.maxToolRounds ?? 12) > 1))
                        ? await MainActor.run {
                            IntelContextBudget.resolveWindow(
                                modelId: resolvedModel,
                                agentContextLengthCap: IntelContextBudget.storedAgentContextLengthCap(
                                    for: ChatExecutionContext.currentAgentId))?.tokens
                        } ?? IntelWireHistoryTrim.fallbackContextWindow
                        : nil
                    // A delegated child's enforced position ceiling
                    // (`DelegatedRunContract.clampedContextWindow`, upstream
                    // Classic): history is trimmed to the tighter window on
                    // every round, so the ceiling holds as tool results grow.
                    let trimWindow = IntelWireHistoryTrim.effectiveWindow(
                        resolved: resolvedTrimWindow, contextPositionCap: request.contextPositionCap)
                    let compactionWatermark = CompactionWatermark()
                    var tokenBudgetNoticeFired = false
                    // Intel: automatic compaction attempts this run (cap: one).
                    var autoCompactionAttempts = 0
                    var codexReplayItems: [[String: Any]] = []
                    let maxToolRounds = request.maxToolRounds ?? 12
                    var round = 0
                    // Upstream `ForcedToolChoiceGate` (#3203): the chat's forced
                    // choice rides the first round only and is enforced at the
                    // execution boundary. Armed per round from what went on the wire.
                    let forcedToolGate = ForcedToolChoiceGate()
                    var totalChunks = 0
                    // Router idempotency (upstream Classic): the surface's per-run
                    // key, or a synthesized one; `recoveryOrdinal` bumps on the
                    // fresh-turn reasoning recovery; `routerRequestKey` is the key
                    // of the request in flight (ledger / Insights request id).
                    let idempotencyBase = request.idempotencyKey ?? "auto-\(UUID().uuidString)"
                    var recoveryOrdinal = 0
                    // Upstream data-movement relief: successful bulk loads are
                    // refunded against a separate, capped budget.
                    let maxDataMovementSteps = AgentToolLoop.maxDataMovementSteps(maxIterations: maxToolRounds)
                    var dataMovementStepsUsed = 0
                    var announcedDataMovementRelief = false

                    while round < maxToolRounds {
                        try Task.checkCancellation()
                        round += 1
                        closeRoundUsage()
                        roundPromptTokens = nil
                        roundCompletionTokens = nil
                        roundCachedTokens = nil
                        roundUsageOpen = true

                        // Upstream's mid-run steering (#1433, #2653): a
                        // text-only message the user queued during the run
                        // joins at this round boundary, after the previous
                        // round's tool results. It starts a new user message,
                        // so the notices staged for the previous one go
                        // (except the run's tool-budget warning) and the
                        // within-message tracking resets. The sentinel tells
                        // the chat to record the turn here, in stream order.
                        if round > 1, let steer = await ChatExecutionContext.midRunSteer?() {
                            if endpoint.usesResponsesWire {
                                codexReplayItems.append([
                                    "type": "message", "role": "user",
                                    "content": [["type": "input_text", "text": steer]],
                                ])
                            } else {
                                wireMessages.append(["role": "user", "content": steer])
                            }
                            pendingHarnessNotices = AgentToolLoop.noticesSurvivingNewUserMessage(
                                pendingHarnessNotices)
                            taskState.beginMessage()
                            continuation.yield(StreamingSteerHint.encode(steer))
                        }

                        // Trim first, then the transient notices (upstream's
                        // order): compaction decisions stay notice-independent.
                        var sendMessages = wireMessages
                        if let trimWindow {
                            let manager = IntelWireHistoryTrim.makeBudgetManager(
                                contextWindow: trimWindow,
                                systemPromptChars: (wireMessages.first?["role"] as? String == "system")
                                    ? ((wireMessages.first?["content"] as? String)?.count ?? 0) : 0,
                                toolTokens: Self.estimatedToolSpecTokens(liveToolSpecs),
                                maxResponseTokens: request.max_tokens)
                            // Upstream #3258, opt-in on Intel: once a tool batch
                            // is fully recorded and the history reached 85% of
                            // its budget, summarize the older messages (one
                            // paid request, at most once per run) before the
                            // trim. Fails closed: the run goes on uncompacted.
                            if round > 1, interactiveChatRun,
                                let autoCompaction = ChatExecutionContext.autoCompaction,
                                autoCompactionAttempts < IntelRunCompaction.maxAttemptsPerRun,
                                IntelRunCompaction.shouldCompact(
                                    historyTokens: IntelWireHistoryTrim.historyTokens(wireMessages),
                                    historyBudget: manager.historyBudget),
                                IntelRunCompaction.cutIndex(
                                    tail: (wireMessages.first?["role"] as? String == "system"
                                        ? Array(wireMessages.dropFirst()) : wireMessages
                                    ).map(IntelWireHistoryTrim.chatMessage)) != nil
                            {
                                autoCompactionAttempts += 1
                                continuation.yield(
                                    StreamingCompactionHint.encode(
                                        .init(kind: .start, model: autoCompaction.model)))
                                do {
                                    if let outcome = try await IntelRunCompaction.compact(
                                        .init(wire: wireMessages), config: autoCompaction)
                                    {
                                        wireMessages = outcome.wire
                                        continuation.yield(StreamingCompactionHint.encode(outcome.report))
                                    } else {
                                        continuation.yield(
                                            StreamingCompactionHint.encode(
                                                .init(kind: .skipped, model: autoCompaction.model)))
                                    }
                                } catch is CancellationError {
                                    throw CancellationError()
                                } catch {
                                    continuation.yield(
                                        StreamingCompactionHint.encode(
                                            .init(
                                                kind: .failed, model: autoCompaction.model,
                                                message: error.localizedDescription)))
                                }
                            }
                            sendMessages = IntelWireHistoryTrim.trim(
                                wireMessages, manager: manager, watermark: compactionWatermark)
                            // Upstream's mid-run near-limit notice, once per run.
                            if !tokenBudgetNoticeFired,
                                sendMessages.last?["role"] as? String == "tool",
                                manager.historyBudget > 0,
                                IntelWireHistoryTrim.historyTokens(sendMessages)
                                    >= Int(Double(manager.historyBudget) * 0.9)
                            {
                                tokenBudgetNoticeFired = true
                                pendingHarnessNotices.insert(Self.contextNearLimitNotice, at: 0)
                            }
                        }
                        // Row 31: the Router's strictest shared history shape
                        // (prefill dropped, string assistant content, no audio /
                        // video, no images for a model the catalog lists as
                        // text-only), before the transient notices.
                        var outboundMessages = IntelToolImageWire.preparedForSend(
                            sendMessages, keepsImagesInToolResults: endpoint.usesAnthropicWire)
                        if endpoint.isOsaurusRouter {
                            let catalogVision = await IntelRouterWire.catalogSupportsImageInput(endpoint.modelId)
                            outboundMessages = IntelRouterWire.compatibleMessages(
                                outboundMessages,
                                modelSupportsImageInput: catalogVision
                                    && !IntelImageInputFallback.isRejected(
                                        provider: endpoint.providerLabel, model: endpoint.modelId))
                        }
                        // Row 32 (upstream `RemoteImagePayloadPolicy.prepared`): attached
                        // images are sized (2048 px, 4 MB) and their MIME fixed here,
                        // the one send path every remote wire shares. Local only.
                        outboundMessages = RemoteImagePayloadPolicy.preparedWireMessages(
                            outboundMessages, cache: &imagePolicyCache)
                        // Privacy Filter, every round: tool results and the
                        // echoed history are scrubbed with the session's map
                        // (upstream scrubs per `RemoteProviderService` call).
                        // The Responses replay items are scrubbed likewise.
                        var roundReplayItems = codexReplayItems
                        if let privacyContext {
                            try await IntelPrivacyWire.scrubRound(
                                wire: &outboundMessages, items: &roundReplayItems, context: privacyContext)
                        }
                        var body: [String: Any] = [
                            "model": endpoint.modelId,
                            "messages": Self.appendingTransientNotices(
                                pendingHarnessNotices, to: outboundMessages),
                            "stream": true,
                        ]
                        let roundNotices = pendingHarnessNotices
                        pendingHarnessNotices.removeAll()
                        if let bias = stagedBias, roundNotices.contains("[System Notice] " + bias) {
                            taskState.biasDelivered()
                            stagedBias = nil
                        }
                        // This round's visible text, for the grounded checks.
                        let roundTextStart = responseText.utf8.count
                        // Nothing of this round reached the screen yet (text and
                        // reasoning both count as chunks): the only time a transient
                        // retry cannot duplicate visible output.
                        let roundChunkStart = totalChunks
                        func mayRetryTransient() -> Bool {
                            interactiveChatRun && transientRetries < IntelTransportRetry.maxTransientRetries
                                && totalChunks == roundChunkStart
                        }
                        func roundVisibleText() -> String {
                            String(decoding: responseText.utf8.dropFirst(roundTextStart), as: UTF8.self)
                        }
                        // Whether this round streamed any non-blank reasoning.
                        var roundHasReasoning = false
                        // This round's reasoning text, for the tool-round echo
                        // (DeepSeek `reasoning_content`, MiniMax `<think>`).
                        var roundReasoning = ""
                        func noteReasoning(_ text: String) {
                            roundReasoning += text
                            if !roundHasReasoning, text.contains(where: { !$0.isWhitespace }) {
                                roundHasReasoning = true
                            }
                        }
                        // Upstream `classifyTerminal` for a round that ended
                        // without a tool call (chat runs, like the grounded
                        // checks). No content is passed, so announce-only and
                        // continuation-request recovery stay off.
                        // Upstream data-movement relief: a round whose calls are ALL
                        // successful bulk loads is refunded (up to the cap) and
                        // the model is told once that bulk loads are cheap.
                        func refundDataMovementRound(_ flags: [Bool]) {
                            guard maxDataMovementSteps > 0, dataMovementStepsUsed < maxDataMovementSteps,
                                !flags.isEmpty, flags.allSatisfy({ $0 })
                            else { return }
                            dataMovementStepsUsed += 1
                            round -= 1
                            if !announcedDataMovementRelief {
                                announcedDataMovementRelief = true
                                let notice = AgentToolLoop.dataMovementReliefNotice(cap: maxDataMovementSteps)
                                if !pendingHarnessNotices.contains(notice) { pendingHarnessNotices.append(notice) }
                            }
                        }
                        func terminalAction(
                            visible: String, finishReason: String?, toolsOffered: Bool, exposed: Set<String>
                        ) async -> IntelTerminalRecovery.Action {
                            guard recoversTerminals, !request.isToolFreeWrapUp else { return .finish }
                            // The visible text is passed so announce-only and
                            // continuation-request turns are recognised (#2480).
                            let step = AgentLoopModelStep.classifyTerminal(
                                contentIsBlank: !visible.contains(where: { !$0.isWhitespace }),
                                thinkingIsBlank: !roundHasReasoning,
                                stopReason: finishReason,
                                // Upstream's HTTP and plugin loops pass `true`.
                                requiresVisibleFinalResponse: agentRunRecovery
                                    ? true
                                    : AgentLoopVisibleResponsePolicy.requiresVisibleFinalResponse(
                                        hasStructuredToolWork: toolWorkThisRun, isRemoteAgentTarget: false),
                                toolsWereOffered: toolsOffered,
                                content: visible
                            )
                            var pendingTodo = 0
                            var announcedRecovery: AgentToolLoop.AnnouncedToolCallRecovery?
                            // Upstream's HTTP / plugin hooks supply neither the
                            // todo count nor the announce buckets: a question
                            // with no tracked work stands, and the nudge is generic.
                            switch step {
                            case .continuationRequest where interactiveChatRun:
                                // Upstream `pendingTodoCount`: the session's unfinished todo items.
                                if let sessionId = ChatExecutionContext.currentSessionId,
                                    let todo = await AgentTodoStore.shared.todo(for: sessionId)
                                {
                                    pendingTodo = todo.totalCount - todo.doneCount
                                }
                            case .announcedToolCall where interactiveChatRun:
                                let agentId = ChatExecutionContext.currentAgentId
                                let catalog: CapabilityCatalog =
                                    exposed.contains(CapabilitiesTool.toolName)
                                    ? await MainActor.run {
                                        agentId.map { CapabilityCatalog.build(agentId: $0) } ?? .empty
                                    } : .empty
                                announcedRecovery = IntelAnnouncedRecovery.make(exposed: exposed, catalog: catalog)
                            default:
                                break
                            }
                            // Upstream's HTTP / plugin loops have no
                            // `prepareIncompleteReasoningContinuation`: reasoning
                            // with no answer ends the run at once, no retry.
                            if agentRunRecovery {
                                switch step {
                                case .incompleteReasoning, .incompleteVisibleResponse:
                                    return .finishWithText(AgentToolLoop.incompleteReasoningFallback)
                                default: break
                                }
                            }
                            let action = terminalRecovery.action(
                                for: step, completedToolWork: toolWorkThisRun,
                                pendingTodo: pendingTodo, announcedRecovery: announcedRecovery)
                            // Upstream's HTTP / plugin policy has no
                            // `wrapsUpIncompleteWork`: exhausted announce
                            // nudges accept the text as the answer.
                            if case .wrapUp = action, !interactiveChatRun { return .finish }
                            return action
                        }
                        // Headless runs surface an exhausted recovery as an error
                        // the surface maps (HTTP error event, plugin envelope);
                        // only an empty turn with no tool work shows its visible
                        // fallback, as upstream's HTTP `emitFallbackText` does.
                        func exhaustedRecoveryError(_ text: String) -> AgentRunRecoveryExhausted? {
                            guard agentRunRecovery, text != AgentToolLoop.emptyTurnFallback else { return nil }
                            return AgentRunRecoveryExhausted(message: text)
                        }
                        // Announce / continuation retries keep what the model
                        // said in its history (it is told it did not act), on
                        // whichever wire this endpoint speaks.
                        func keepRoundTextInHistory(_ text: String) {
                            guard text.contains(where: { !$0.isWhitespace }) else { return }
                            if endpoint.usesResponsesWire {
                                codexReplayItems.append([
                                    "type": "message", "role": "assistant",
                                    "content": [["type": "output_text", "text": text]],
                                ])
                            } else {
                                wireMessages.append(["role": "assistant", "content": text])
                            }
                        }
                        // Upstream chat policy `stopOnToolRejection`: a denied or
                        // `rejected` call (or a replayed failure) ends the run
                        // instead of asking the model again, so it cannot retry
                        // a refused side effect and the user is not re-prompted.
                        // A replayed retrieval failure becomes one tool-free
                        // status step instead. Returns true when the run ended.
                        func endRunAfterToolStop(_ outcomes: [IntelToolOutcome]) -> Bool {
                            guard interactiveChatRun, !request.isToolFreeWrapUp else { return false }
                            func replays(_ outcome: IntelToolOutcome) -> Int {
                                taskState.heldErrorReplayCount(name: outcome.toolName, argsJSON: outcome.argumentsJSON)
                            }
                            guard
                                let stop = outcomes.first(where: {
                                    AgentToolLoop.shouldStopAfterToolOutcome($0, heldErrorReplays: replays($0))
                                })
                            else { return false }
                            if let notice = AgentToolLoop.repeatedRetrievalWrapUpNotice(
                                for: stop, replays: replays(stop))
                            {
                                continuation.yield(StreamingRunEndHint.encodeWrapUp(notice: notice))
                                NSLog("[CloudChatEngine] Repeated retrieval failure; status step follows")
                            } else {
                                if let envelope = AgentToolLoop.terminalRejectionEnvelope(for: stop.result) {
                                    continuation.yield(StreamingRunEndHint.encodeToolRejectionEnvelope(envelope))
                                }
                                continuation.yield(
                                    StreamingRunEndHint.encodeToolRejected(
                                        text: AgentToolLoop.toolRejectionText(for: stop.result)))
                                NSLog("[CloudChatEngine] Run ended by a refused or failed '\(stop.toolName)' call")
                            }
                            logInference()
                            continuation.finish()
                            return true
                        }
                        // Explicit sampling (the agent's saved generation
                        // settings, upstream #3233): only what this provider
                        // accepts, else a clear error before any HTTP call.
                        // An API or plugin caller's own temperature, top_p,
                        // penalties, stop and seed ride underneath (upstream
                        // `buildChatRequest`, stage 5d row 21); the app's chat
                        // has none, so it is unchanged.
                        let samplingWire = IntelSamplingWire.wire(
                            providerType: endpoint.provider?.providerType,
                            host: URL(string: endpoint.url)?.host ?? "",
                            usesResponsesWire: endpoint.usesResponsesWire)
                        try IntelSamplingWire.apply(
                            IntelSamplingWire.effectiveSampling(
                                explicit: request.explicitSampling, caller: request.callerSampling,
                                wire: samplingWire),
                            wire: samplingWire,
                            rejectsSamplers: Self.rejectsSamplingTemperature(modelId: endpoint.modelId),
                            providerLabel: endpoint.providerLabel,
                            sendsResponsesSamplers: endpoint.usesResponsesWire && !endpoint.isCodex,
                            into: &body)
                        // JSON mode and structured output (row 22): mapped or
                        // refused per wire; the adapters translate it.
                        if let format = try IntelStructuredOutput.wireFormat(
                            request.response_format, providerType: endpoint.provider?.providerType,
                            host: URL(string: endpoint.url)?.host ?? "", modelId: endpoint.modelId,
                            providerLabel: endpoint.providerLabel)
                        {
                            body["response_format"] = format
                        }
                        if let liveToolSpecs {
                            body["tools"] = liveToolSpecs
                            // The caller's choice (an API client's
                            // `required` / `none` / named function, upstream);
                            // "auto" when unset, as before.
                            let roundToolChoice =
                                request.toolChoiceFirstRoundOnly && round > 1 ? ToolChoiceOption.auto : request.tool_choice
                            body["tool_choice"] = Self.wireToolChoice(roundToolChoice)
                            forcedToolGate.arm(request.toolChoiceFirstRoundOnly ? roundToolChoice : nil)
                        }
                        if endpoint.usesResponsesWire {
                            if let effort = Self.codexReasoningEffort(
                                modelId: endpoint.modelId, options: request.modelOptions,
                                officialOpenAIAcceptsNone: Self.officialOpenAIAcceptsNone(
                                    endpoint: endpoint, options: request.modelOptions))
                            {
                                body["reasoning_effort"] = effort
                            } else if Self.requestsReasoningSummary(
                                providerType: endpoint.provider?.providerType,
                                isCodex: endpoint.isCodex,
                                host: URL(string: endpoint.url)?.host ?? "", model: endpoint.modelId,
                                options: request.modelOptions)
                            {
                                // No effort picked: still ask for summaries so
                                // the Think panel has text at the model's own
                                // default effort (upstream #3229).
                                body["reasoning"] = ["summary": "auto"]
                            }
                            if !endpoint.isCodex {
                                // Upstream `toOpenResponsesRequest`: the cap goes out as
                                // `max_output_tokens`.
                                if let maxTokens = Self.streamMaxTokens(
                                    requested: request.max_tokens, isOsaurusRouter: false,
                                    providerType: endpoint.provider?.providerType)
                                {
                                    body["max_tokens"] = maxTokens
                                }
                                // `text.format` (JSON mode): `response_format` is already in
                                // `body` (set above); the adapter maps it for the OpenAI preset.
                            }
                            // Session-scoped prompt-cache routing for the OpenAI preset
                            // (openai.com only, as upstream's `supportsPromptCacheKey`).
                            var cacheRouting: [String: Any] = [:]
                            if !endpoint.isCodex {
                                Self.applyPromptCacheRouting(
                                    provider: endpoint.provider, sessionId: request.session_id, into: &cacheRouting)
                            }
                            body = try IntelCodexResponsesAdapter.makeRequest(
                                chatCompletions: body,
                                responsesLiteSessionId: responsesLiteSessionId,
                                target: endpoint.isCodex ? .codex : .openAI,
                                codexSessionId: codexSessionId,
                                promptCacheKey: cacheRouting["prompt_cache_key"] as? String
                            )
                            var input = body["input"] as? [[String: Any]] ?? []
                            input.append(contentsOf: roundReplayItems)
                            // Harness notices ride on this request only.
                            if !roundNotices.isEmpty {
                                input.append([
                                    "type": "message", "role": "user",
                                    "content": [["type": "input_text", "text": roundNotices.joined(separator: "\n")]],
                                ])
                            }
                            if responsesLiteSessionId != nil,
                                let stripped = IntelCodexResponsesAdapter.strippingImageDetail(from: input) as? [[String: Any]]
                            {
                                // Lite rejects the public API's image `detail` hint,
                                // including on replayed items and tool outputs.
                                input = stripped
                            }
                            body["input"] = input
                        } else {
                            // Ask for a final usage chunk so the prompt-cache hit/miss
                            // split is observable per request (logged below).
                            body["stream_options"] = ["include_usage": true]
                            if let maxTokens = Self.streamMaxTokens(
                                requested: request.max_tokens,
                                isOsaurusRouter: endpoint.isOsaurusRouter,
                                providerType: endpoint.provider?.providerType)
                            {
                                body["max_tokens"] = maxTokens
                            }
                            Self.applyPromptCacheRouting(
                                provider: endpoint.provider,
                                sessionId: request.session_id,
                                into: &body
                            )
                            self.applyReasoningMode(request, endpoint: endpoint, into: &body)
                            // After the reasoning switch: a forced choice is
                            // legal on DeepSeek only with thinking disabled.
                            if body["tool_choice"] != nil {
                                let thinkingDisabled =
                                    (body["thinking"] as? [String: Any])?["type"] as? String == "disabled"
                                let sentToolChoice = Self.sanitizedToolChoice(
                                    request.toolChoiceFirstRoundOnly && round > 1 ? ToolChoiceOption.auto : request.tool_choice,
                                    providerType: endpoint.provider?.providerType,
                                    host: URL(string: endpoint.url)?.host ?? "",
                                    model: endpoint.modelId,
                                    thinkingDisabled: thinkingDisabled
                                )
                                body["tool_choice"] = Self.wireToolChoice(sentToolChoice)
                                // A choice the provider rejects went out as `auto`:
                                // the gate must not enforce what was never asked.
                                forcedToolGate.arm(request.toolChoiceFirstRoundOnly ? sentToolChoice : nil)
                            }
                            Self.applyVeniceParameters(
                                request.modelOptions, host: URL(string: endpoint.url)?.host ?? "", into: &body)
                            if endpoint.usesAnthropicWire {
                                // The Models API contract decides thinking and
                                // effort; read the raw picker value, since the
                                // generic translation drops the Off id (#3229).
                                let anthropicCapabilities = endpoint.provider.flatMap {
                                    AnthropicModelCatalog.info(providerId: $0.id, modelId: endpoint.modelId)?
                                        .capabilities
                                }
                                let offRequested =
                                    request.modelOptions?["disableThinking"]?.boolValue == true
                                body = try IntelAnthropicMessagesAdapter.makeRequest(
                                    chatCompletions: body,
                                    capabilities: anthropicCapabilities,
                                    effort: offRequested
                                        ? AnthropicReasoningContract.offLevelId
                                        : request.modelOptions?["reasoningEffort"]?.stringValue)
                            } else if endpoint.usesGeminiWire {
                                body = try IntelGeminiAdapter.makeRequest(chatCompletions: body, modelOptions: request.modelOptions)
                            } else if let wireMessages = body["messages"] as? [[String: Any]] {
                                // Anthropic-only field; other chat wires may reject it.
                                body["messages"] = IntelAnthropicMessagesAdapter.strippingThinkingBlocks(wireMessages)
                            }
                        }

                        // Router only, inside the signed body (upstream Classic).
                        Self.applyRouterClampPolicy(to: &body, isOsaurusRouter: endpoint.isOsaurusRouter)
                        routerRequestKey = try Self.applyRouterIdempotency(
                            to: &body, isOsaurusRouter: endpoint.isOsaurusRouter,
                            base: idempotencyBase, round: round, recoveryOrdinal: recoveryOrdinal)

                        let requestURL =
                            endpoint.usesGeminiImageGeneration
                            ? IntelGeminiAdapter.generateURL(modelsEndpoint: endpoint.url, model: endpoint.modelId)
                            : endpoint.usesGeminiWire
                            ? IntelGeminiAdapter.streamURL(modelsEndpoint: endpoint.url, model: endpoint.modelId)
                            : endpoint.url
                        var urlRequest = URLRequest(url: URL(string: requestURL)!)
                        urlRequest.httpMethod = "POST"
                        // Upstream `isSafeHeader` (#3266): a custom header with CR/LF or control characters is dropped, not sent.
                        for (k, v) in self.addingOpenCodeSession(
                            try await self.requestHeaders(for: endpoint), endpoint: endpoint, sessionKey: request.session_id)
                        where IntelProviderDiscoveryExtras.isSafeHeader(name: k, value: v) { urlRequest.setValue(v, forHTTPHeaderField: k) }
                        if let responsesLiteSessionId {
                            urlRequest.setValue(responsesLiteSessionId, forHTTPHeaderField: "session-id")
                            urlRequest.setValue(responsesLiteSessionId, forHTTPHeaderField: "x-session-affinity")
                            urlRequest.setValue(OpenAICodexOAuthService.codexClientVersion, forHTTPHeaderField: "version")
                            urlRequest.setValue("true", forHTTPHeaderField: "x-openai-internal-codex-responses-lite")
                        }
                        // Upstream: `max(provider.timeout, 300)` between bytes, the 24 h
                        // ceiling when the provider has Disable Timeout on.
                        urlRequest.timeoutInterval = Self.requestTimeout(for: endpoint.provider)
                        // CANONICAL (sorted-key) serialization — bare JSONSerialization emits
        // keys in hash order, which differs across app launches (and can differ
        // per nested dict), changing the request bytes for a logically-identical
        // conversation. DeepSeek's prompt cache only matches a BYTE-identical
        // prefix, so non-canonical bytes meant every request missed the cache and
        // re-billed the whole history. Matches upstream's osaurusCanonical wire
        // contract (JSONDeterminism.swift). (Renée, 2026-06-13 — 11M cache miss.)
        urlRequest.httpBody = try JSONSerialization.data(
            withJSONObject: body, options: .osaurusCanonical)
        // Authored tool property order (upstream `ToolWirePropertyOrder`,
        // applied by RemoteProviderService right before send): constrained
        // decoders can only emit keys in declared order, so `file_edit`'s
        // `old_string` must precede `new_string`. Before any Router signing.
        urlRequest.httpBody = urlRequest.httpBody.map { ToolWirePropertyOrder.apply(to: $0) }
                        // Osaurus Router: EIP-191 wallet-sign the request body.
                        if endpoint.isOsaurusRouter {
                            try await Self.signRouterRequest(&urlRequest)
                        }
                        NSLog("[CloudChatEngine] Request body: model=\(resolvedModel) round=\(round) tools=\(liveToolSpecs?.count ?? 0)")
                        if let httpBody = urlRequest.httpBody {
                            wireProbe.recordRequestBody(httpBody, endpointURL: urlRequest.url)
                        }

                        // Upstream `connectWithRetry`: transient connect failures are
                        // retried (200 / 800 ms) before any byte arrives; the same signed
                        // request, Router `idempotency_key` included, is re-sent.
                        let (asyncBytes, response) = try await IntelTransportRetry.connectWithRetry(
                            session: self.transportSession(for: endpoint.provider), urlRequest: urlRequest)
                        let statusCode = (response as? HTTPURLResponse)?.statusCode ?? 0
                        if response is HTTPURLResponse {
                            let accepted = (200...299).contains(statusCode)
                            if !accepted || !acceptedAttemptRecorded {
                                wireProbe.recordAttempt(request: urlRequest, statusCode: statusCode, accepted: accepted)
                            }
                            if accepted { acceptedAttemptRecorded = true }
                        }
                        NSLog("[CloudChatEngine] HTTP status: \(statusCode)")
                        if !(200...299).contains(statusCode) {
                            // Non-2xx: the body is a JSON error, not an SSE
                            // stream. Drain it, log it, and surface it so the
                            // user sees WHY instead of a silent empty turn.
                            var errorBody = ""
                            for try await line in asyncBytes.lines { errorBody += line }
                            wireProbe.appendResponseChunk(Data(errorBody.utf8))
                            // A text-only model refused the images: remember it,
                            // strip them and retry this round once (upstream's
                            // Router quarantine, #2559, for every provider).
                            if statusCode == 400, !retriedWithoutImages,
                                IntelImageInputFallback.containsImages(wireMessages),
                                IntelImageInputFallback.isImageInputRejection(errorBody)
                            {
                                NSLog("[CloudChatEngine] \(endpoint.modelId) rejected image input; retrying without images")
                                IntelImageInputFallback.recordRejection(
                                    provider: endpoint.providerLabel, model: endpoint.modelId)
                                wireMessages = IntelImageInputFallback.strippingImages(wireMessages)
                                retriedWithoutImages = true
                                pendingHarnessNotices = roundNotices
                                round -= 1
                                continue
                            }
                            // Upstream `RemoteResponsesCapabilityFallback` (row 11): an
                            // OpenAI-preset host that has no /responses endpoint is
                            // retried once on Chat Completions. A missing endpoint is
                            // never billed. Only before any Responses state exists
                            // (`codexReplayItems` holds Responses-native items the chat
                            // wire cannot replay).
                            if !usedResponsesFallback, endpoint.provider?.providerType == .openResponses,
                                !endpoint.isCodex, codexReplayItems.isEmpty,
                                var fallbackProvider = endpoint.provider,
                                IntelResponsesCapabilityFallback.isUnsupportedEndpoint(
                                    status: statusCode, body: Data(errorBody.utf8), endpoint: urlRequest.url),
                                let chatURL = fallbackProvider.url(for: RemoteProviderType.openaiLegacy.chatEndpoint)
                            {
                                NSLog("[CloudChatEngine] \(endpoint.providerLabel) has no /responses endpoint; retrying on Chat Completions")
                                fallbackProvider.providerType = .openaiLegacy
                                endpoint.provider = fallbackProvider
                                endpoint.url = chatURL.absoluteString
                                usedResponsesFallback = true
                                pendingHarnessNotices = roundNotices
                                round -= 1
                                continue
                            }
                            // Upstream: 429 (or 503 + Retry-After) is a rate limit with a
                            // "Retry in about Ns" message, not a raw error body.
                            if let http = response as? HTTPURLResponse,
                                let rateLimited = IntelTransportRetry.rateLimited(from: http)
                            {
                                NSLog("[CloudChatEngine] HTTP \(statusCode) rate limited")
                                logInference(error: rateLimited)
                                continuation.finish(throwing: rateLimited)
                                return
                            }
                            let message = extractAPIErrorMessage(errorBody)
                            NSLog("[CloudChatEngine] HTTP \(statusCode) error body: \(message)")
                            Self.noteRejectedAPIKey(endpoint.provider, status: statusCode, message: message)
                            let httpError = CloudChatError.httpError(
                                provider: endpoint.providerLabel, status: statusCode, message: message)
                            // The failed request is on the record too (it reached
                            // the provider), with its wire bytes.
                            logInference(error: httpError)
                            continuation.finish(throwing: httpError)
                            return
                        }

                        var assistantContent = ""
                        // Client-side `stop` truncation for providers that ignore
                        // the field (upstream `applyStopSequences`, row 21).
                        var stopSequences = IntelStopSequences(request: request)
                        // Anthropic thinking blocks this round, replayed on the
                        // echoed assistant message (`W-anthropic-thinking-replay`).
                        var roundThinkingBlocks: [[String: Any]] = []
                        var partials: [Int: PartialToolCall] = [:]
                        // The round's finish reason (upstream #2108): `length`
                        // with tool calls pending means the arguments were cut.
                        var roundFinishReason: String?
                        loggedFinishReason = .stop
                        finishNote?.reason = nil
                        var announcedNames: Set<Int> = []
                        var slotResolver = IntelToolCallSlotResolver()
                        // The provider declared the end of this message.
                        var sawDone = false
                        // Row 24 (upstream `state.thinkSplitter`): MiniMax inlines
                        // `<think>` in `content`; split it to the Think panel.
                        var thinkSplitter: InlineThinkSplitter? =
                            reasoningWire.inbound == .inlineThink ? InlineThinkSplitter() : nil

                        // Router billing (upstream `RemoteProviderService`):
                        // however this round's stream ends, a connected Router
                        // stream that never delivered its summary frame may
                        // still have been charged, and the local balance
                        // decrement never ran. Ask for a debounced
                        // server-truth refresh.
                        var routerSummarySeen = false
                        defer {
                            if endpoint.isOsaurusRouter, !routerSummarySeen {
                                Self.routerAccountHooks.reconcileWithoutSummary()
                            }
                        }

                        // Text emissions of the Responses wire go through the stop
                        // sequences (upstream `response.output_text.delta`); hints
                        // and reasoning pass untouched. The stream is still read to
                        // its end so usage and the completion stay intact.
                        func stopFiltered(_ emission: String) -> String? {
                            guard !stopSequences.isEmpty, !StreamingToolHint.isSentinel(emission),
                                StreamingReasoningHint.decode(emission) == nil,
                                StreamingStatsHint.decode(emission) == nil
                            else { return emission }
                            let kept = stopSequences.apply(emission)
                            return kept.isEmpty ? nil : kept
                        }

                        if endpoint.usesResponsesWire {
                            let allowedTools = Set(activeTools?.map { $0.function.name } ?? [])
                            var decoder = IntelCodexResponsesSSEDecoder(allowedToolNames: allowedTools)
                            var buffer = Data()
                            let finalized: IntelCodexResponsesFinalization
                            do {
                            for try await byte in asyncBytes {
                                try Task.checkCancellation()
                                buffer.append(byte)
                                if buffer.count >= 2_048 {
                                    wireProbe.appendResponseChunk(buffer)
                                    for raw in try decoder.append(buffer) {
                                        guard let emission = stopFiltered(raw) else { continue }
                                        totalChunks += 1
                                        captureResponseText(emission)
                                        if let reasoning = StreamingReasoningHint.decode(emission) { noteReasoning(reasoning) }
                                        continuation.yield(emission)
                                    }
                                    buffer.removeAll(keepingCapacity: true)
                                }
                            }
                            if !buffer.isEmpty {
                                wireProbe.appendResponseChunk(buffer)
                                for raw in try decoder.append(buffer) {
                                    guard let emission = stopFiltered(raw) else { continue }
                                    totalChunks += 1
                                    captureResponseText(emission)
                                    if let reasoning = StreamingReasoningHint.decode(emission) { noteReasoning(reasoning) }
                                    continuation.yield(emission)
                                }
                            }
                            finalized = try decoder.finish().scrubbingSecretSetArguments()
                            transientRetries = 0
                            // Upstream `captureOpenResponsesUsage`: the provider's own
                            // counts for this round (Insights "Reported", API usage).
                            if let usage = finalized.completion.usage {
                                promptTokens = usage.inputTokens
                                completionTokens = usage.outputTokens
                                roundPromptTokens = usage.inputTokens
                                roundCompletionTokens = usage.outputTokens
                                roundCachedTokens = usage.cachedInputTokens
                                NSLog(
                                    "[CloudChatEngine] Responses usage in=\(usage.inputTokens) out=\(usage.outputTokens) cached=\(usage.cachedInputTokens ?? -1) round=\(round)"
                                )
                            }
                            for raw in finalized.emissions {
                                guard let emission = stopFiltered(raw) else { continue }
                                totalChunks += 1
                                captureResponseText(emission)
                                if let reasoning = StreamingReasoningHint.decode(emission) { noteReasoning(reasoning) }
                                continuation.yield(emission)
                            }
                            } catch let error as URLError
                                where IntelTransportRetry.isTransientStreamDrop(error) && mayRetryTransient()
                            {
                                // Upstream transient retry (row 11): the link dropped before
                                // anything was shown; ask again, same Router key.
                                transientRetries += 1
                                NSLog("[CloudChatEngine] Transient stream drop (retry \(transientRetries)/\(IntelTransportRetry.maxTransientRetries)): \(error.code.rawValue)")
                                continuation.yield(StreamingToolHint.encode(""))
                                pendingHarnessNotices = roundNotices
                                round -= 1
                                continue
                            } catch IntelCodexResponsesAdapter.Error.outputLimitDuringToolCall where agentRunRecovery {
                                // Upstream's HTTP / plugin loops: a cut call is a `length` stop.
                                throw AgentRunRecoveryExhausted(message: AgentToolLoop.lengthExhaustedFallback)
                            } catch IntelCodexResponsesAdapter.Error.outputLimitDuringToolCall(let toolName, let characters)
                                where interactiveChatRun && !request.isToolFreeWrapUp
                            {
                                // Upstream `.truncatedToolCall` on the Responses wire:
                                // one smaller-chunks retry, then the honest fallback.
                                continuation.yield(StreamingToolHint.encode(""))
                                switch terminalRecovery.action(
                                    for: .truncatedToolCall(toolName: toolName, argumentCharacters: characters),
                                    completedToolWork: toolWorkThisRun)
                                {
                                case .retry(let notice):
                                    pendingHarnessNotices = [notice]
                                    round -= 1
                                    continue
                                case .finishWithText(let text):
                                    if let exhausted = exhaustedRecoveryError(text) { throw exhausted }
                                    let tail = IntelTerminalRecovery.appendedText(text, afterVisible: roundVisibleText())
                                    responseText += tail
                                    continuation.yield(tail)
                                    NSLog("[CloudChatEngine] Tool call cut by the output limit twice; showed the fallback")
                                    yieldUsageIfRequested()
                                    logInference()
                                    continuation.finish()
                                    return
                                case .finish, .retryInFreshTurn, .retryKeepingText, .wrapUp:
                                    throw IntelCodexResponsesAdapter.Error.outputLimitDuringToolCall(
                                        toolName: toolName, argumentCharacters: characters)
                                }
                            }
                            loggedFinishReason = Self.insightsFinishReason(
                                wire: nil, hasToolCalls: !finalized.completion.toolCalls.isEmpty)
                            if finalized.completion.toolCalls.isEmpty {
                                // An incomplete response already failed the
                                // stream, so this path has no `length` stop.
                                switch await terminalAction(
                                    visible: roundVisibleText(), finishReason: nil,
                                    toolsOffered: !(liveToolSpecs?.isEmpty ?? true),
                                    exposed: Set(activeTools?.map { $0.function.name } ?? [])) {
                                case .finish:
                                    break
                                case .retry(let notice):
                                    pendingHarnessNotices = [notice]
                                    round -= 1
                                    continue
                                case .retryKeepingText(let notice):
                                    keepRoundTextInHistory(roundVisibleText())
                                    pendingHarnessNotices = [notice]
                                    round -= 1
                                    continue
                                case .wrapUp(let notice):
                                    continuation.yield(StreamingRunEndHint.encodeWrapUp(notice: notice))
                                    NSLog("[CloudChatEngine] Codex stream ended on announcements; status step follows")
                                    yieldUsageIfRequested()
                                    logInference()
                                    continuation.finish()
                                    return
                                case .retryInFreshTurn:
                                    continuation.yield(StreamingGroundedRetryHint.sentinel)
                                    recoveryOrdinal += 1
                                    round -= 1
                                    continue
                                case .finishWithText(let text):
                                    if let exhausted = exhaustedRecoveryError(text) { throw exhausted }
                                    let tail = IntelTerminalRecovery.appendedText(text, afterVisible: roundVisibleText())
                                    responseText += tail
                                    continuation.yield(tail)
                                    NSLog("[CloudChatEngine] Codex stream ended without an answer; showed the fallback")
                                    yieldUsageIfRequested()
                                    logInference()
                                    continuation.finish()
                                    return
                                }
                                if interactiveChatRun, !request.isToolFreeWrapUp,
                                    let notice = grounded.finalAnswerNotice(
                                        visibleText: roundVisibleText(), configToolOffered: configToolOffered())
                                {
                                    // Not replayed: the answer stays out of the
                                    // next request, the notice rides on it.
                                    pendingHarnessNotices = [notice]
                                    continuation.yield(StreamingGroundedRetryHint.sentinel)
                                    round -= 1
                                    continue
                                }
                                NSLog("[CloudChatEngine] Codex stream finished — \(totalChunks) chunks, \(round) round(s)")
                                yieldUsageIfRequested()
                                logInference()
                                continuation.finish()
                                return
                            }

                            // Upstream `resolveAccumulatedToolCall` at `response.completed`
                            // (#3266): a call whose arguments are not valid JSON is
                            // quarantined (never run, never put in history); the round is
                            // re-asked twice, uncharged, then reported. Same as the
                            // chat-completions path below.
                            if let cut = finalized.completion.toolCalls.first(where: {
                                IntelTransportRetry.argumentsAreMalformed($0.arguments)
                            }) {
                                NSLog("[CloudChatEngine] Discarding malformed Responses tool call '\(cut.name)' (\(cut.arguments.utf8.count) bytes)")
                                continuation.yield(StreamingToolHint.encode(""))
                                if mayRetryTransient() {
                                    transientRetries += 1
                                    pendingHarnessNotices = roundNotices
                                    round -= 1
                                    continue
                                }
                                throw CloudChatError.truncatedToolCall(toolName: cut.name, finishMarker: "response.completed")
                            }
                            // The registry is main-actor bound: take its MCP name index
                            // once per round, then resolve names synchronously.
                            let exposedNameIndex = await ToolRegistry.shared.mcpExposedNameIndex()
                            // Intel desktop subagent step: hand the proposed
                            // calls back instead of running them.
                            if request.stopAtToolCalls {
                                continuation.yield(
                                    StreamingToolHint.encodeProposed(
                                        finalized.completion.toolCalls.map {
                                            .init(
                                                callId: $0.callID,
                                                name: Self.resolvedOfferedToolName($0.name, offered: activeTools, exposedNameIndex: exposedNameIndex),
                                                arguments: $0.arguments)
                                        }))
                                yieldUsageIfRequested()
                                logInference()
                                continuation.finish()
                                return
                            }
                            // Upstream Classic (stage 5c row 30): a malformed repeat of a
                            // desktop subagent call that just succeeded finishes with the
                            // prior summary instead of running a second automation. Chat
                            // runs only (upstream needs the surface's text hook).
                            if interactiveChatRun, !request.isToolFreeWrapUp,
                                finalized.completion.toolCalls.count == 1,
                                let only = finalized.completion.toolCalls.first,
                                let summary = AgentToolLoop.completedDesktopSummaryBeforeMalformedRepeat(
                                    toolName: Self.resolvedOfferedToolName(only.name, offered: activeTools, exposedNameIndex: exposedNameIndex),
                                    argumentsJSON: only.arguments, state: taskState)
                            {
                                let tail = IntelTerminalRecovery.appendedText(summary, afterVisible: roundVisibleText())
                                responseText += tail
                                continuation.yield(tail)
                                NSLog("[CloudChatEngine] Desktop summary substituted for a malformed repeat")
                                yieldUsageIfRequested()
                                logInference()
                                continuation.finish()
                                return
                            }
                            toolWorkThisRun = true
                            terminalRecovery.noteToolRound()

                            var results: [IntelCodexResponsesToolResult] = []
                            var resultImages: [Data] = []
                            var runEndedByTool = false
                            var roundDataMovement: [Bool] = []
                            var roundOutcomes: [IntelToolOutcome] = []
                            var rejectedInBatch = false  // Classic: a refusal skips the rest of the batch
                            // Upstream Classic `runBatchInParallel` (stage 5c row 17);
                            // see the chat-completions branch below for the shape.
                            let batchMode = AgentToolLoop.batchMode(
                                forToolNames: finalized.completion.toolCalls.map {
                                    Self.resolvedOfferedToolName($0.name, offered: activeTools, exposedNameIndex: exposedNameIndex)
                                })
                            struct ToolSlot {
                                var call: IntelCodexResponsesToolCall
                                var result: String
                                var wasHeld = false
                                var wasDeduped = false
                                var needsExecution = false
                            }
                            var slots: [ToolSlot] = []
                            let loadBufferForRun = loadBuffer
                            let modelForRun = resolvedModel
                            let requestForRun = request
                            let runTool: @Sendable (IntelBatchCall, [Tool]?) async throws -> String = {
                                batchCall, offeredTools in
                                // Tools that bind UI to their call (`speak`)
                                // read the call id from the task-local.
                                try await Self.withSubagentScope(model: modelForRun, request: requestForRun) {
                                    try await ChatExecutionContext.$currentToolCallId.withValue(batchCall.callId) {
                                        try await CapabilityLoadBuffer.$current.withValue(loadBufferForRun) {
                                            // #3336: retain oversized results only when `file_read` can page them.
                                            try await ChatExecutionContext.$retainsOversizedToolResults.withValue(
                                                ChatExecutionContext.offersFileRead(offeredTools)
                                            ) {
                                              try await ChatExecutionContext.$offeredToolNames.withValue(
                                                ChatExecutionContext.offeredNames(offeredTools)
                                              ) {
                                                // See the chat-completions branch below.
                                                await IntelSecretPromptIntercept.resolving(
                                                    toolName: batchCall.toolName,
                                                    result: try await ToolRegistry.shared.execute(
                                                        name: batchCall.toolName,
                                                        argumentsJSON: batchCall.jsonArguments
                                                    ))
                                            }
                                              }
                                        }
                                    }
                                }
                            }
                            // Report one finished call (always in model order).
                            func settle(_ slot: ToolSlot, isolation: isolated (any Actor)? = #isolation) async {
                                let call = slot.call
                                let result = await Self.processedShareArtifactResult(
                                    name: call.name, result: slot.result)
                                continuation.yield(
                                    StreamingToolHint.encodeDone(
                                        callId: call.callID,
                                        name: call.name,
                                        arguments: call.arguments,
                                        result: result
                                    )
                                )
                                if let adopted = await Self.adoptingLoadedTools(from: loadBuffer, into: activeTools) {
                                    activeTools = adopted
                                    liveToolSpecs = Self.encodeTools(adopted, stripRestrictedTopLevelKeys: toolSchemaStrict)
                                }
                                insightToolCalls.append(
                                    ToolCallLog(
                                        name: call.name,
                                        arguments: call.arguments,
                                        result: result,
                                        isError: result.hasPrefix("⛔️"),
                                        approvalSkip: ToolApprovalAudit.peek(callId: call.callID)
                                    )
                                )
                                // #2936 on the Responses / Codex wire too (stage 4 left
                                // this branch): the card and task state keep the full
                                // `spawn_result`; the model reads the compact form.
                                let wireResult = await IntelSpawnResultWire.modelVisible(
                                    name: call.name, result: result, modelID: resolvedModel)
                                results.append(.init(callID: call.callID, output: wireResult))
                                roundOutcomes.append(
                                    IntelToolOutcome(
                                        toolName: call.name, argumentsJSON: call.arguments, result: result,
                                        wasDeduped: slot.wasDeduped, wasError: ToolEnvelope.isError(result)))
                                taskState.record(name: call.name, argsJSON: call.arguments, result: result)
                                grounded.record(toolName: call.name, argumentsJSON: call.arguments, result: result)
                                roundDataMovement.append(
                                    AgentToolLoop.isSuccessfulDataMovement(
                                        name: call.name, argumentsJSON: call.arguments, result: result,
                                        wasHeld: slot.wasHeld))
                                if ChatExecutionContext.toolResultImagesEnabled {
                                    resultImages += ToolResultMediaBridge.attachments(toolName: call.name, result: result)
                                        .loadImages()
                                }
                                if AgentLoopRunEnd.endsRun(toolName: call.name, result: result) {
                                    runEndedByTool = true
                                }
                            }
                            for rawCall in finalized.completion.toolCalls {
                                try Task.checkCancellation()
                                let call = IntelCodexResponsesToolCall(
                                    callID: rawCall.callID,
                                    name: Self.resolvedOfferedToolName(rawCall.name, offered: activeTools, exposedNameIndex: exposedNameIndex),
                                    // Privacy Filter: run the tool on the real value.
                                    arguments: await IntelPrivacyWire.unscrubArguments(
                                        rawCall.arguments, map: privacyMap)
                                )
                                // Upstream's scope gate (IntelToolScopeGate.swift).
                                let isOffered = activeTools?.contains(where: { $0.function.name == call.name }) == true
                                if request.reportsToolStarts, isOffered, !rejectedInBatch {
                                    continuation.yield(
                                        StreamingToolHint.encodeStarted(
                                            callId: call.callID, name: call.name, arguments: call.arguments))
                                }
                                var result = ""
                                var wasHeld = false
                                var wasDeduped = false
                                var needsExecution = false
                                if rejectedInBatch {
                                    result = Self.skippedAfterRejectionResult(toolName: call.name)
                                } else if !isOffered {
                                    NSLog("[CloudChatEngine] refusing '\(call.name)': not offered in this request")
                                    let offered = activeTools
                                    result = await MainActor.run {
                                        IntelToolScopeGate.envelope(
                                            forUnofferedCall: call.name, offered: offered,
                                            agentId: ChatExecutionContext.currentAgentId)
                                    }
                                } else if let violation = forcedToolGate.violationEnvelope(calledTool: call.name) {
                                    result = violation
                                } else if let harness = Self.harnessOutcome(
                                    taskState, name: call.name, arguments: call.arguments,
                                    notices: &pendingHarnessNotices)
                                {
                                    result = harness.result
                                    wasHeld = true
                                    wasDeduped = harness.wasDeduped
                                } else {
                                    // Upstream checks arguments before its permission gate: a call
                                    // that cannot run is never put in front of the user. Treated
                                    // as Auto here; `execute` returns the `invalid_args` envelope.
                                    let preflightRejected = await ToolRegistry.shared.preflightRejection(
                                        name: call.name, argumentsJSON: call.arguments) != nil
                                    // #3434: the registry's policy composed with the calling custom agent's
                                    // Tool Approvals, bounded by `ToolApprovalSafety` (never spend, secrets,
                                    // config, network, Computer Use, delegation, send/delete, destructive MCP).
                                    let approvalGate = await ToolApprovalGate.decide(
                                        toolName: call.name, argumentsJSON: call.arguments, preflightRejected: preflightRejected)
                                    let policy = approvalGate.policy
                                    let ownsApproval = await ToolRegistry.shared.handlesOwnApproval(for: call.name)
                                    let approved: Bool
                                    switch policy {
                                    case .deny: approved = false
                                    case .auto:
                                        approved = true
                                        ToolApprovalAudit.record(
                                            await approvalGate.policySkipReason, callId: call.callID)
                                    case .ask:
                                        if ownsApproval {
                                            approved = true
                                            break
                                        }
                                        // Upstream: a caller with no approval UI (external MCP / HTTP,
                                        // a remote dispatch) is refused instead of shown a card nobody
                                        // there can answer. The owner's paired phone can: its run falls
                                        // through to the card, which `GET /approvals` relays to it.
                                        if ChatExecutionContext.approvalCardUnanswerable {
                                            approved = false
                                            break
                                        }
                                        // Upstream #2241: the global auto-allow switch
                                        // replaces the card, except for per-call tools; #3434: so does the
                                        // agent's Never Ask, for ordinary tools only.
                                        if let skip = await approvalGate.cardSkipReason() {
                                            ToolApprovalAudit.record(skip, callId: call.callID)
                                            approved = true
                                            break
                                        }
                                        // Owner policy: no auto-allow, so an unattended run has no one to ask.
                                        if ChatExecutionContext.isUnattendedDispatch {
                                            approved = false
                                            break
                                        }
                                        let description = activeTools?.first(where: { $0.function.name == call.name })?.function.description ?? ""
                                        // Upstream #2734 / run lease: the card names where the call
                                        // runs and offers "Allow for This Task" (not for per-call tools).
                                        let perCallOnly = await ToolRegistry.shared.requiresApprovalEveryCall(
                                            call.name, argumentsJSON: call.arguments)
                                        if !perCallOnly, permissionRunScope.allows(call.name) {
                                            approved = true
                                            break
                                        }
                                        let outcome = await ToolPermissionPromptService.requestApprovalOutcome(
                                            toolName: call.name,
                                            description: description,
                                            argumentsJSON: call.arguments,
                                            knowledgeWritePreview: await ToolRegistry.shared.knowledgeWritePreview(
                                                for: call.name, argumentsJSON: call.arguments),
                                            perCallApprovalOnly: perCallOnly,
                                            executionSurface: await ToolRegistry.shared.executionSurface(
                                                for: call.name, argumentsJSON: call.arguments),
                                            ordinaryToolCall: approvalGate.isOrdinaryToolCall,
                                            agentChoice: approvalGate.agentChoice,
                                            revalidate: await approvalGate.revalidation(callId: call.callID)
                                        )
                                        switch outcome {
                                        case .denied:
                                            approved = false
                                        case .allowOnce, .alwaysAllow:
                                            approved = true
                                        case .allowForRun:
                                            if !perCallOnly { permissionRunScope.allow(call.name) }
                                            approved = true
                                        }
                                    }
                                    if !approved {
                                        rejectedInBatch = true
                                        let reason = policy == .deny
                                            ? "blocked by your tool permissions (Deny)"
                                            : Self.unapprovedReason
                                        result = "⛔️ “\(call.name)” was not run — \(reason)."
                                    } else if batchMode != .inline {
                                        // Approved: runs with the rest of the batch below.
                                        needsExecution = true
                                    } else {
                                        // Upstream #2656: the tool's wall time, so a
                                        // late return shows in the run log.
                                        let toolStart = Date()
                                        // Stop may have landed during the gate.
                                        try Task.checkCancellation()
                                        do {
                                            result = try await runTool(
                                                IntelBatchCall(
                                                    callId: call.callID, toolName: call.name,
                                                    jsonArguments: call.arguments),
                                                activeTools)
                                            NSLog("[CloudChatEngine] tool '\(call.name)' finished in \(String(format: "%.1f", Date().timeIntervalSince(toolStart)))s (result \(result.count) chars)")
                                        } catch {
                                            NSLog("[CloudChatEngine] tool '\(call.name)' THREW after \(String(format: "%.1f", Date().timeIntervalSince(toolStart)))s: \(error.localizedDescription)")
                                            result = ToolEnvelope.fromError(error, tool: call.name)
                                        }
                                    }
                                }
                                let slot = ToolSlot(
                                    call: call, result: result, wasHeld: wasHeld, wasDeduped: wasDeduped,
                                    needsExecution: needsExecution)
                                if batchMode == .inline {
                                    await settle(slot)
                                } else {
                                    slots.append(slot)
                                }
                            }
                            if batchMode != .inline {
                                let runnable = slots.indices.filter { slots[$0].needsExecution }
                                if !runnable.isEmpty {
                                    NSLog("[CloudChatEngine] executing \(runnable.count) approved call(s)\(batchMode == .parallel ? " in parallel" : " in order"): \(runnable.map { slots[$0].call.name }.joined(separator: ", "))")
                                    let offeredForBatch = activeTools
                                    let executions = await AgentToolLoop.runBatchInParallel(
                                        runnable.map {
                                            IntelBatchCall(
                                                callId: slots[$0].call.callID, toolName: slots[$0].call.name,
                                                jsonArguments: slots[$0].call.arguments)
                                        },
                                        serial: batchMode == .serial
                                    ) { batchCall in try await runTool(batchCall, offeredForBatch) }
                                    for (index, execution) in zip(runnable, executions) {
                                        slots[index].result = execution.result
                                    }
                                }
                                for slot in slots { await settle(slot) }
                                // A Stop during the batch: every call has its result
                                // card; the run ends here.
                                try Task.checkCancellation()
                            }
                            // `complete` / `clarify` / `prompt_working_folder`
                            // end the run: the chat reacts to their result
                            // cards instead of asking the model again.
                            if runEndedByTool {
                                NSLog("[CloudChatEngine] Run ended by an agent-loop tool")
                                logInference()
                                continuation.finish()
                                return
                            }
                            if endRunAfterToolStop(roundOutcomes) { return }
                            codexReplayItems.append(
                                contentsOf: try finalized.completion.replayInputItems(toolResults: results)
                            )
                            refundDataMovementRound(roundDataMovement)
                            if let bias = taskState.nextStepBias() {
                                Self.stageBiasNotice(bias, into: &pendingHarnessNotices)
                                stagedBias = bias
                            }
                            if interactiveChatRun,
                                let notice = grounded.toolTurnNotice(narration: roundVisibleText()),
                                !pendingHarnessNotices.contains(notice)
                            {
                                pendingHarnessNotices.append(notice)
                            }
                            // Responses tool outputs are text-only: hoist the
                            // round's tool images into one user item (upstream
                            // `hoistingToolImagesToUserMessages`).
                            if !resultImages.isEmpty {
                                codexReplayItems.append([
                                    "type": "message",
                                    "role": "user",
                                    "content": [["type": "input_text", "text": ToolResultMediaBridge.hoistedImageIntro]]
                                        + resultImages.suffix(ToolResultMediaBridge.maxLiveImages).map {
                                            ["type": "input_image", "image_url": MessageContentPart.imageDataURL($0)]
                                        },
                                ])
                            }
                            continue
                        }

                        // Native wires (Anthropic) arrive as their own events;
                        // translate each raw line into OpenAI chunk lines so the
                        // loop below stays the one parser. Insights keeps the raw
                        // provider bytes.
                        var anthropicTranslator: IntelAnthropicSSETranslator? =
                            endpoint.usesAnthropicWire ? IntelAnthropicSSETranslator() : nil
                        var geminiTranslator: IntelGeminiSSETranslator? =
                            endpoint.usesGeminiWire
                            ? IntelGeminiSSETranslator(wholeBody: endpoint.usesGeminiImageGeneration) : nil
                        do {  // upstream transient retry (row 11); not re-indented, to keep the diff small
                        // Upstream #3266: the compiled `OpenAICompatibleStreamFramer`
                        // turns bytes into event payloads (`data:` without a space,
                        // CR / CRLF; Router also raw JSON lines and split `data:`
                        // lines). Native wires translate line by line.
                        let framing: OpenAICompatibleStreamFramer.Options =
                            endpoint.isOsaurusRouter ? .routerCompatible : .strict
                        let translate: ((String) throws -> [String])? =
                            anthropicTranslator != nil
                            ? { try anthropicTranslator!.translate($0) }
                            : geminiTranslator != nil ? { try geminiTranslator!.translate($0) } : nil
                        let events = IntelSSEEventSequence(
                            base: asyncBytes, options: framing,
                            onLine: { wireProbe.appendResponseChunk($0) }, translate: translate)
                        lineLoop: for try await dataStr in events {
                            try Task.checkCancellation()
                                if dataStr.trimmingCharacters(in: .whitespacesAndNewlines) == "[DONE]" {
                                    sawDone = true
                                    break lineLoop
                                }

                                // Router-compatible: one JSON payload split across several
                                // `data:` lines is retried with the framing CR/LF removed.
                                var chunkData = dataStr.data(using: .utf8) ?? Data()
                                var parsedJSON = try? JSONSerialization.jsonObject(with: chunkData) as? [String: Any]
                                if parsedJSON == nil,
                                    let repaired = OpenAICompatibleStreamFramer.repairedSplitDataJSONPayload(
                                        chunkData, options: framing)
                                {
                                    chunkData = repaired
                                    parsedJSON = try? JSONSerialization.jsonObject(with: repaired) as? [String: Any]
                                }
                                guard let json = parsedJSON
                                else {
                                    // Shape only — never log payload bytes; SSE frames carry
                                    // the user's conversation content.
                                    NSLog(
                                        "[CloudChatEngine] Skipped unparseable SSE frame (\(dataStr.utf8.count) bytes)"
                                    )
                                    continue
                                }

                                // Upstream `tryDecodeStreamError`: an error frame inside
                                // a 200 stream fails the turn with its message; it must
                                // not become an empty round that is retried (and billed).
                                if let streamError = Self.tryDecodeStreamError(
                                    json, isOsaurusRouter: endpoint.isOsaurusRouter)
                                {
                                    NSLog("[CloudChatEngine] In-stream error frame")
                                    throw CloudChatError.streamErrorFrame(streamError)
                                }

                                // DeepSeek's final usage chunk (from stream_options) carries
                                // the prompt-cache split. Log it so cache hit/miss is
                                // measurable per request in Console.app.
                                if let usage = json["usage"] as? [String: Any] {
                                    promptTokens = usage["prompt_tokens"] as? Int ?? promptTokens
                                    completionTokens = usage["completion_tokens"] as? Int ?? completionTokens
                                    roundPromptTokens = usage["prompt_tokens"] as? Int ?? roundPromptTokens
                                    roundCompletionTokens = usage["completion_tokens"] as? Int ?? roundCompletionTokens
                                    if let details = usage["prompt_tokens_details"] as? [String: Any],
                                        let cached = details["cached_tokens"] as? Int
                                    {
                                        roundCachedTokens = cached
                                    }
                                    let hit = usage["prompt_cache_hit_tokens"] as? Int ?? -1
                                    let miss = usage["prompt_cache_miss_tokens"] as? Int ?? -1
                                    let promptTok = usage["prompt_tokens"] as? Int ?? -1
                                    NSLog(
                                        "[CloudChatEngine] CACHE prompt=\(promptTok) hit=\(hit) miss=\(miss) round=\(round)"
                                    )
                                }

                                // Router billing summary (`{"osaurus": {…}}`): update
                                // the balance and hand the charge to the chat as a
                                // hidden hint (upstream). Router endpoints only.
                                if endpoint.isOsaurusRouter,
                                    let summary = Self.routerSummary(fromFrame: json, data: chunkData)
                                {
                                    routerSummarySeen = true
                                    Self.routerAccountHooks.noteSummary(summary)
                                    var billingSummary = RouterBillingSummary(summary)
                                    if billingSummary.requestId == nil {
                                        billingSummary.requestId = routerRequestKey
                                    }
                                    continuation.yield(StreamingBillingHint.encode(billingSummary))
                                    continue
                                }

                                if let reason = (json["choices"] as? [[String: Any]])?.first?["finish_reason"] as? String {
                                    roundFinishReason = reason
                                    loggedFinishReason = Self.insightsFinishReason(wire: reason)
                                    finishNote?.reason = reason
                                }
                                guard let choices = json["choices"] as? [[String: Any]],
                                    let delta = choices.first?["delta"] as? [String: Any]
                                else {
                                    // Expected for usage-only frames; also the shape the
                                    // Osaurus Router's billing-summary frame arrives in.
                                    // Log top-level keys only — never the payload.
                                    NSLog(
                                        "[CloudChatEngine] Non-delta SSE frame keys=\(json.keys.sorted().joined(separator: ","))"
                                    )
                                    continue
                                }

                                if let block = delta["anthropic_thinking_block"] as? [String: Any] {
                                    roundThinkingBlocks.append(block)
                                    if let value = IntelAnthropicMessagesAdapter.jsonValue(ofThinkingBlock: block) {
                                        continuation.yield(StreamingAnthropicThinkingHint.encode(value))
                                    }
                                }
                                var reasoningDelta = (delta["reasoning_content"] as? String) ?? ""
                                var contentDelta = ""
                                if let text = delta["content"] as? String {
                                    contentDelta = text
                                } else if let chunks = IntelReasoningWire.structuredContent(delta["content"]) {
                                    // Row 23 (upstream `DeltaContent`): Mistral reasoning
                                    // models stream `content` as thinking / text chunks.
                                    reasoningDelta += chunks.thinking
                                    contentDelta = chunks.visible
                                }
                                // Reasoning first (it precedes the answer), then the
                                // answer, split when this provider inlines `<think>`.
                                var segments: [InlineThinkSplitter.Segment] = []
                                if !reasoningDelta.isEmpty { segments.append(.reasoning(reasoningDelta)) }
                                if !contentDelta.isEmpty {
                                    if thinkSplitter != nil {
                                        segments += thinkSplitter!.process(contentDelta)
                                    } else {
                                        segments.append(.content(contentDelta))
                                    }
                                }
                                for segment in segments {
                                    switch segment {
                                    case .reasoning(let reasoning):
                                        if reasoning.isEmpty { continue }
                                        totalChunks += 1
                                        noteReasoning(reasoning)
                                        continuation.yield(StreamingReasoningHint.encode(reasoning))
                                    case .content(let rawContent):
                                        let content = stopSequences.apply(rawContent)
                                        if !content.isEmpty {
                                            totalChunks += 1
                                            assistantContent += content
                                            responseText += content
                                            continuation.yield(content)
                                        }
                                    }
                                }
                                // Accumulate streamed tool calls (M12 Gap 3).
                                if let tcs = delta["tool_calls"] as? [[String: Any]], !stopSequences.hit {
                                    for tc in tcs {
                                        let callId = (tc["id"] as? String).flatMap { $0.isEmpty ? nil : $0 }
                                        let namesCall =
                                            ((tc["function"] as? [String: Any])?["name"] as? String)?.isEmpty == false
                                        let idx = slotResolver.resolve(
                                            explicitIndex: tc["index"] as? Int, callId: callId,
                                            startsCall: namesCall, accumulatedSlots: Set(partials.keys))
                                        var partial = partials[idx] ?? PartialToolCall()
                                        if let id = tc["id"] as? String, !id.isEmpty { partial.id = id }
                                    if let signature = tc[IntelGeminiAdapter.thoughtSignatureKey] as? String {
                                        partial.thoughtSignature = signature
                                    }
                                        if let fn = tc["function"] as? [String: Any] {
                                            // Set once (upstream #3266): a server that repeats the name per chunk
                                            // must not produce `file_writefile_write`.
                                            if let n = fn["name"] as? String, !n.isEmpty, partial.name.isEmpty { partial.name = n }
                                            // Surface the tool name once, BEFORE
                                            // streaming args, so the call card
                                            // appears immediately and the query
                                            // fills into it live (mirrors upstream:
                                            // card-with-query first, result later).
                                            if !partial.name.isEmpty, !announcedNames.contains(idx) {
                                                // A further call of this round: drop the previous
                                                // call's argument preview, or the card reads `{…}{…}`.
                                                if !announcedNames.isEmpty {
                                                    continuation.yield(StreamingToolHint.encode(""))
                                                }
                                                announcedNames.insert(idx)
                                                continuation.yield(StreamingToolHint.encode(partial.name))
                                            }
                                            if let a = fn["arguments"] as? String, !a.isEmpty {
                                                partial.arguments += a
                                                // Stream the args into the pending
                                                // card so the user sees the query
                                                // build up — not just a bare name.
                                                // Never for `sandbox_secret_set`: a model that
                                                // sent a secret `value` must not stream it into
                                                // the card or the saved chat (the prompt is the
                                                // only way a secret is entered).
                                                if !SecretArgumentScrubber.isSecretSetToolName(partial.name) {
                                                    continuation.yield(StreamingToolHint.encodeArgs(a))
                                                }
                                            }
                                        }
                                        partials[idx] = partial
                                    }
                                }
                        }
                        // Drain the think splitter's tail (a partial tag that never
                        // completed, or an unclosed `<think>` block), upstream.
                        if thinkSplitter != nil {
                            for segment in thinkSplitter!.flush() {
                                switch segment {
                                case .reasoning(let text):
                                    if !text.isEmpty {
                                        totalChunks += 1
                                        noteReasoning(text)
                                        continuation.yield(StreamingReasoningHint.encode(text))
                                    }
                                case .content(let text):
                                    let content = stopSequences.apply(text)
                                    if !content.isEmpty {
                                        totalChunks += 1
                                        assistantContent += content
                                        responseText += content
                                        continuation.yield(content)
                                    }
                                }
                            }
                        }
                        } catch let error as URLError
                            where IntelTransportRetry.isTransientStreamDrop(error) && mayRetryTransient()
                        {
                            // The link dropped before anything was shown (possibly while
                            // a tool call's arguments were streaming): ask again, uncharged.
                            // A Router retry re-sends the same `idempotency_key`.
                            transientRetries += 1
                            NSLog("[CloudChatEngine] Transient stream drop (retry \(transientRetries)/\(IntelTransportRetry.maxTransientRetries)): \(error.code.rawValue)")
                            continuation.yield(StreamingToolHint.encode(""))
                            pendingHarnessNotices = roundNotices
                            round -= 1
                            continue
                        }

                        // Row 25 (upstream `dispatchFinal` fallback): a model with no
                        // tool-call template (llama.cpp and friends) prints the call
                        // as JSON in its text. When tools were offered and none was
                        // streamed, detect it and run it as a call.
                        if partials.isEmpty, !stopSequences.hit, roundFinishReason != "length",
                            !request.isToolFreeWrapUp, !(liveToolSpecs?.isEmpty ?? true),
                            !assistantContent.isEmpty, let offered = activeTools, !offered.isEmpty,
                            let (name, args) = RemoteToolDetection.detectInlineToolCall(
                                in: assistantContent, tools: offered)
                        {
                            NSLog("[CloudChatEngine] Fallback: detected inline tool call '\(name)' in text")
                            partials[0] = PartialToolCall(id: Self.mintCallId(), name: name, arguments: args)
                        }
                        if !partials.isEmpty, loggedFinishReason == .stop {
                            loggedFinishReason = .toolCalls
                        }

                        // Upstream #2108: the output cap ended the round while
                        // tool arguments were still streaming. Running the call
                        // would hand the tool truncated (or empty) arguments.
                        if roundFinishReason == "length", !partials.isEmpty {
                            // Upstream `.truncatedToolCall`: the chat retries once
                            // with a smaller-chunks notice, then ends honestly.
                            // Upstream's HTTP / plugin loops have no truncated-call
                            // retry: a cut call is a `length` stop, an error.
                            if agentRunRecovery {
                                throw AgentRunRecoveryExhausted(message: AgentToolLoop.lengthExhaustedFallback)
                            }
                            if interactiveChatRun, !request.isToolFreeWrapUp {
                                let named = partials.sorted { $0.key < $1.key }.map(\.value.name).first { !$0.isEmpty }
                                let characters = partials.values.reduce(0) { $0 + $1.arguments.count }
                                // Drop the half-built tool card from the screen.
                                continuation.yield(StreamingToolHint.encode(""))
                                switch terminalRecovery.action(
                                    for: .truncatedToolCall(toolName: named, argumentCharacters: characters),
                                    completedToolWork: toolWorkThisRun)
                                {
                                case .retry(let notice):
                                    pendingHarnessNotices = [notice]
                                    round -= 1
                                    continue
                                case .finishWithText(let text):
                                    if let exhausted = exhaustedRecoveryError(text) { throw exhausted }
                                    let tail = IntelTerminalRecovery.appendedText(text, afterVisible: assistantContent)
                                    responseText += tail
                                    continuation.yield(tail)
                                    NSLog("[CloudChatEngine] Tool call cut by the output limit twice; showed the fallback")
                                    yieldUsageIfRequested()
                                    logInference()
                                    continuation.finish()
                                    return
                                case .finish, .retryInFreshTurn, .retryKeepingText, .wrapUp:
                                    break
                                }
                            }
                            throw EngineError(
                                message: Self.outputLimitToolCallMessage(partials.values.map {
                                    (name: $0.name, argumentBytes: $0.arguments.utf8.count)
                                }))
                        }

                        // #3842, upstream `validateToolCallJSON(emptyArgsAreComplete:)`: a
                        // declared end with no argument text is a no-argument call; without
                        // one the stream was cut before the arguments, and nothing runs.
                        let declaredEnd = sawDone || roundFinishReason != nil
                        var cutBeforeArguments: Set<Int> = []
                        for (slot, call) in partials {
                            if call.arguments.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                                if declaredEnd {
                                    partials[slot]?.arguments = "{}"
                                } else {
                                    cutBeforeArguments.insert(slot)
                                }
                            } else if let single = IntelTransportRetry.collapsedDuplicateArguments(call.arguments) {
                                partials[slot]?.arguments = single
                            }
                        }

                        // Upstream `RemoteProviderService.resolveAccumulatedToolCall`: a call
                        // whose arguments are not valid JSON was cut off mid-stream. It is
                        // quarantined (never run, never put in history); the chat re-asks the
                        // round twice, uncharged, while nothing was shown, then reports it.
                        if let cut = partials.sorted(by: { $0.key < $1.key }).first(where: {
                            cutBeforeArguments.contains($0.key)
                                || IntelTransportRetry.argumentsAreMalformed($0.value.arguments)
                        })?.value
                        {
                            NSLog("[CloudChatEngine] Discarding truncated tool call '\(cut.name)' (\(cut.arguments.utf8.count) bytes)")
                            continuation.yield(StreamingToolHint.encode(""))
                            if mayRetryTransient() {
                                transientRetries += 1
                                NSLog("[CloudChatEngine] Transient truncated call (retry \(transientRetries)/\(IntelTransportRetry.maxTransientRetries))")
                                pendingHarnessNotices = roundNotices
                                round -= 1
                                continue
                            }
                            if (IntelTransportRetry.concatenatedObjects(cut.arguments)?.count ?? 0) > 1 {
                                throw CloudChatError.concatenatedToolArguments(toolName: cut.name)
                            }
                            throw CloudChatError.truncatedToolCall(
                                toolName: cut.name, finishMarker: roundFinishReason ?? "none")
                        }
                        transientRetries = 0

                        // No tools requested this round → the assistant's final
                        // answer has streamed; we're done.
                        if partials.isEmpty {
                            switch await terminalAction(
                                visible: assistantContent, finishReason: roundFinishReason,
                                toolsOffered: !(liveToolSpecs?.isEmpty ?? true),
                                exposed: Set(activeTools?.map { $0.function.name } ?? [])) {
                            case .finish:
                                break
                            case .retry(let notice):
                                // Nothing streamed, so the retry continues
                                // the same reply.
                                pendingHarnessNotices = [notice]
                                round -= 1
                                continue
                            case .retryKeepingText(let notice):
                                keepRoundTextInHistory(assistantContent)
                                pendingHarnessNotices = [notice]
                                round -= 1
                                continue
                            case .wrapUp(let notice):
                                continuation.yield(StreamingRunEndHint.encodeWrapUp(notice: notice))
                                NSLog("[CloudChatEngine] Round ended on announcements; status step follows")
                                yieldUsageIfRequested()
                                logInference()
                                continuation.finish()
                                return
                            case .retryInFreshTurn:
                                // The reasoning-only attempt stays on screen
                                // but out of the next request (upstream
                                // `prepareIncompleteReasoningContinuation`).
                                continuation.yield(StreamingGroundedRetryHint.sentinel)
                                recoveryOrdinal += 1
                                round -= 1
                                continue
                            case .finishWithText(let text):
                                if let exhausted = exhaustedRecoveryError(text) { throw exhausted }
                                let tail = IntelTerminalRecovery.appendedText(text, afterVisible: assistantContent)
                                responseText += tail
                                continuation.yield(tail)
                                NSLog("[CloudChatEngine] Round ended without an answer (finish=\(roundFinishReason ?? "nil")); showed the fallback")
                                yieldUsageIfRequested()
                                logInference()
                                continuation.finish()
                                return
                            }
                            // Upstream's grounded-claim checks: an answer
                            // claiming a write / change / read nothing
                            // grounded stays visible, never enters the next
                            // request, and is regenerated once with the
                            // factual notice (bounded per run).
                            if interactiveChatRun, !request.isToolFreeWrapUp,
                                let notice = grounded.finalAnswerNotice(
                                    visibleText: assistantContent, configToolOffered: configToolOffered())
                            {
                                pendingHarnessNotices = [notice]
                                continuation.yield(StreamingGroundedRetryHint.sentinel)
                                round -= 1
                                continue
                            }
                            NSLog("[CloudChatEngine] Stream finished — \(totalChunks) chunks, \(round) round(s), no tool calls")
                            yieldUsageIfRequested()
                            logInference()
                            continuation.finish()
                            return
                        }

                        // Echo the assistant's tool-call message into the
                        // continuation context.
                        let exposedNameIndex = await ToolRegistry.shared.mcpExposedNameIndex()
                        var orderedCalls = partials.sorted { $0.key < $1.key }.map { entry in
                            var call = entry.value
                            call.name = Self.resolvedOfferedToolName(
                                call.name, offered: activeTools, exposedNameIndex: exposedNameIndex)
                            // Recording view: every later use of the call (result card,
                            // history, model re-feed, Insights, logs) sees the scrubbed
                            // arguments; `sandbox_secret_set` ignores `value` anyway.
                            call.arguments = SecretArgumentScrubber.recordedArguments(
                                toolName: call.name, argumentsJSON: call.arguments)
                            return call
                        }
                        // Upstream Classic `uniquelyIdentifiedInvocations`: unique ids per round.
                        let uniqueIds = Self.uniquelyIdentifiedCallIds(orderedCalls.map(\.id))
                        for index in orderedCalls.indices { orderedCalls[index].id = uniqueIds[index] }
                        // Privacy Filter: the model saw `[PHONE_1]`; the tool
                        // must run on the real value. The next round scrubs the
                        // echoed arguments again.
                        if privacyMap != nil {
                            for index in orderedCalls.indices {
                                orderedCalls[index].arguments = await IntelPrivacyWire.unscrubArguments(
                                    orderedCalls[index].arguments, map: privacyMap)
                            }
                        }
                        // Intel desktop subagent step: hand the proposed calls
                        // back instead of running them.
                        if request.stopAtToolCalls {
                            continuation.yield(
                                StreamingToolHint.encodeProposed(
                                    orderedCalls.map {
                                        .init(callId: $0.id, name: $0.name, arguments: $0.arguments)
                                    }))
                            yieldUsageIfRequested()
                            logInference()
                            continuation.finish()
                            return
                        }
                        // Upstream Classic (stage 5c row 30): see the Codex branch.
                        if interactiveChatRun, !request.isToolFreeWrapUp, orderedCalls.count == 1,
                            let only = orderedCalls.first,
                            let summary = AgentToolLoop.completedDesktopSummaryBeforeMalformedRepeat(
                                toolName: only.name, argumentsJSON: only.arguments, state: taskState)
                        {
                            let tail = IntelTerminalRecovery.appendedText(summary, afterVisible: assistantContent)
                            responseText += tail
                            continuation.yield(tail)
                            NSLog("[CloudChatEngine] Desktop summary substituted for a malformed repeat")
                            yieldUsageIfRequested()
                            logInference()
                            continuation.finish()
                            return
                        }
                        toolWorkThisRun = true
                        terminalRecovery.noteToolRound()
                        var echoedAssistant: [String: Any] = [
                            "role": "assistant",
                            "content": assistantContent,
                            "tool_calls": orderedCalls.map { call -> [String: Any] in
                                var echoed: [String: Any] = [
                                    "id": call.id,
                                    "type": "function",
                                    "function": ["name": call.name, "arguments": call.arguments],
                                ]
                                if let signature = call.thoughtSignature {
                                    echoed[IntelGeminiAdapter.thoughtSignatureKey] = signature
                                }
                                return echoed
                            },
                        ]
                        if !roundThinkingBlocks.isEmpty {
                            echoedAssistant["anthropic_thinking_blocks"] = roundThinkingBlocks
                        }
                        // The round's own reasoning goes back with its tool calls
                        // per the provider's outbound policy (DeepSeek's thinking
                        // mode needs it on the follow-up request).
                        echoedAssistant = reasoningWire.applyingOutbound(
                            reasoning: roundReasoning.isEmpty ? nil : roundReasoning, to: echoedAssistant)
                        wireMessages.append(echoedAssistant)

                        // Execute each tool, surface the result card, and feed
                        // the result back as a tool message.
                        var runEndedByTool = false
                        var roundDataMovement: [Bool] = []
                        var roundOutcomes: [IntelToolOutcome] = []
                        var rejectedInBatch = false  // Classic: a refusal skips the rest of the batch
                        // Upstream Classic `runBatchInParallel` (stage 5c row 17):
                        // approvals resolve serially in model order first, then
                        // the approved calls run concurrently (same-path
                        // `file_write` / `file_edit` calls one after another) and
                        // the results are reported in call order. A round with a
                        // single call, or one that loads tools (`capabilities`),
                        // keeps the one-by-one flow so a later call can use them.
                        let batchMode = AgentToolLoop.batchMode(forToolNames: orderedCalls.map(\.name))
                        struct ToolSlot {
                            var call: PartialToolCall
                            var result: String
                            var wasHeld = false
                            var wasDeduped = false
                            var needsExecution = false
                            var started = Date()
                            var durationMs: Double?
                        }
                        var slots: [ToolSlot] = []
                        let loadBufferForRun = loadBuffer
                        let modelForRun = resolvedModel
                        let requestForRun = request
                        let runTool: @Sendable (IntelBatchCall, [Tool]?) async throws -> String = {
                            batchCall, offeredTools in
                            try await Self.withSubagentScope(model: modelForRun, request: requestForRun) {
                                try await ChatExecutionContext.$currentToolCallId.withValue(batchCall.callId) {
                                    try await CapabilityLoadBuffer.$current.withValue(loadBufferForRun) {
                                        // #3336: retain oversized results only when `file_read` can page them.
                                        try await ChatExecutionContext.$retainsOversizedToolResults.withValue(
                                            ChatExecutionContext.offersFileRead(offeredTools)
                                        ) {
                                          try await ChatExecutionContext.$offeredToolNames.withValue(
                                            ChatExecutionContext.offeredNames(offeredTools)
                                          ) {
                                            // `sandbox_secret_set`'s prompt marker becomes the secure
                                            // dialog's answer here (IntelSecretPromptIntercept).
                                            await IntelSecretPromptIntercept.resolving(
                                                toolName: batchCall.toolName,
                                                result: try await ToolRegistry.shared.execute(
                                                    name: batchCall.toolName,
                                                    argumentsJSON: batchCall.jsonArguments
                                                ))
                                        }
                                          }
                                    }
                                }
                            }
                        }
                        // Report one finished call: result card, loaded tools,
                        // wire message, task state (always in model order).
                        func settle(_ slot: ToolSlot, isolation: isolated (any Actor)? = #isolation) async {
                            let call = slot.call
                            let callId = call.id
                            let result = await Self.processedShareArtifactResult(
                                name: call.name, result: slot.result)
                            continuation.yield(
                                StreamingToolHint.encodeDone(
                                    callId: callId,
                                    name: call.name,
                                    arguments: call.arguments,
                                    result: result
                                )
                            )
                            if let adopted = await Self.adoptingLoadedTools(from: loadBuffer, into: activeTools) {
                                activeTools = adopted
                                liveToolSpecs = Self.encodeTools(adopted, stripRestrictedTopLevelKeys: toolSchemaStrict)
                            }
                            insightToolCalls.append(
                                ToolCallLog(
                                    name: call.name,
                                    arguments: call.arguments,
                                    result: result,
                                    durationMs: slot.durationMs ?? Date().timeIntervalSince(slot.started) * 1_000,
                                    isError: result.hasPrefix("⛔️"),
                                    approvalSkip: ToolApprovalAudit.peek(callId: callId)
                                )
                            )
                            // Images a tool staged (`file_read` on a picture) ride
                            // with its result when the model takes images (upstream
                            // `ToolResultMediaBridge`).
                            // #2936: the card and task state keep the full `spawn_result`;
                            // the model reads the compact form (`IntelSpawnResultWire`).
                            let wireResult = await IntelSpawnResultWire.modelVisible(
                                name: call.name, result: result, modelID: resolvedModel)
                            wireMessages.append(
                                IntelToolImageWire.toolMessage(
                                    callId: callId, toolName: call.name,
                                    result: wireResult,
                                    imagesEnabled: ChatExecutionContext.toolResultImagesEnabled))
                            roundOutcomes.append(
                                IntelToolOutcome(
                                    toolName: call.name, argumentsJSON: call.arguments, result: result,
                                    wasDeduped: slot.wasDeduped, wasError: ToolEnvelope.isError(result)))
                            taskState.record(name: call.name, argsJSON: call.arguments, result: result)
                            grounded.record(toolName: call.name, argumentsJSON: call.arguments, result: result)
                            roundDataMovement.append(
                                AgentToolLoop.isSuccessfulDataMovement(
                                    name: call.name, argumentsJSON: call.arguments, result: result,
                                    wasHeld: slot.wasHeld))
                            if AgentLoopRunEnd.endsRun(toolName: call.name, result: result) {
                                runEndedByTool = true
                            }
                        }
                        for call in orderedCalls {
                            try Task.checkCancellation()
                            let callId = call.id
                            // Upstream's scope gate (IntelToolScopeGate.swift): a
                            // tool this request didn't offer is never run; the
                            // model gets a `tool_not_found` envelope and the run
                            // goes on (it used to end the turn).
                            let isOffered = activeTools?.contains(where: { $0.function.name == call.name }) == true
                            if request.reportsToolStarts, isOffered, !rejectedInBatch {
                                continuation.yield(
                                    StreamingToolHint.encodeStarted(
                                        callId: callId, name: call.name, arguments: call.arguments))
                            }
                            var result = ""
                            var wasHeld = false
                            var wasDeduped = false
                            var needsExecution = false
                            let toolStart = Date()

                            if rejectedInBatch {
                                result = Self.skippedAfterRejectionResult(toolName: call.name)
                            } else if !isOffered {
                                NSLog("[CloudChatEngine] refusing '\(call.name)': not offered in this request")
                                let offered = activeTools
                                result = await MainActor.run {
                                    IntelToolScopeGate.envelope(
                                        forUnofferedCall: call.name, offered: offered,
                                        agentId: ChatExecutionContext.currentAgentId)
                                }
                            } else if let violation = forcedToolGate.violationEnvelope(calledTool: call.name) {
                                result = violation
                            } else if let harness = Self.harnessOutcome(
                                taskState, name: call.name, arguments: call.arguments,
                                notices: &pendingHarnessNotices)
                            {
                                result = harness.result
                                wasHeld = true
                                wasDeduped = harness.wasDeduped
                            } else {
                                // Enforce the user's per-tool permission policy
                                // (Tools / Permissions tab). Deny blocks the tool;
                                // Ask shows a confirmation before running; Auto runs.
                                // Upstream checks arguments before its permission gate (see
                                // the batch path above).
                                let preflightRejected = await ToolRegistry.shared.preflightRejection(
                                    name: call.name, argumentsJSON: call.arguments) != nil
                                // #3434: the registry's policy composed with the calling custom agent's
                                // Tool Approvals, bounded by `ToolApprovalSafety` (never spend, secrets,
                                // config, network, Computer Use, delegation, send/delete, destructive MCP).
                                let approvalGate = await ToolApprovalGate.decide(
                                    toolName: call.name, argumentsJSON: call.arguments, preflightRejected: preflightRejected)
                                let policy = approvalGate.policy
                                let ownsApproval = await ToolRegistry.shared.handlesOwnApproval(for: call.name)
                                let approved: Bool
                                switch policy {
                                case .deny:
                                    approved = false
                                case .auto:
                                    approved = true
                                    ToolApprovalAudit.record(
                                        await approvalGate.policySkipReason, callId: callId)
                                case .ask:
                                    if ownsApproval {
                                        approved = true
                                        break
                                    }
                                    // Upstream: a caller with no approval UI (external MCP / HTTP,
                                    // a remote dispatch) is refused instead of shown a card nobody
                                    // there can answer. The owner's paired phone can: its run falls
                                    // through to the card, which `GET /approvals` relays to it.
                                    if ChatExecutionContext.approvalCardUnanswerable {
                                        approved = false
                                        break
                                    }
                                    // Upstream #2241: the global auto-allow switch
                                    // replaces the card, except for per-call tools; #3434: so does the
                                    // agent's Never Ask, for ordinary tools only.
                                    if let skip = await approvalGate.cardSkipReason() {
                                        ToolApprovalAudit.record(skip, callId: callId)
                                        approved = true
                                        break
                                    }
                                    // Owner policy: no auto-allow, so an unattended run has no one to ask.
                                    if ChatExecutionContext.isUnattendedDispatch {
                                        approved = false
                                        break
                                    }
                                    // Real upstream permission card (ToolPermissionView via
                                    // ToolPermissionPromptService) — Allow / Deny / Always Allow.
                                    // "Always Allow" persists the policy internally.
                                    let toolDescription =
                                        activeTools?
                                        .first(where: { $0.function.name == call.name })?
                                        .function.description ?? ""
                                    // Upstream #2734 / run lease: the card names where the call
                                    // runs and offers "Allow for This Task" (not for per-call tools).
                                    let perCallOnly = await ToolRegistry.shared.requiresApprovalEveryCall(
                                        call.name, argumentsJSON: call.arguments)
                                    if !perCallOnly, permissionRunScope.allows(call.name) {
                                        approved = true
                                        break
                                    }
                                    let outcome = await ToolPermissionPromptService.requestApprovalOutcome(
                                        toolName: call.name,
                                        description: toolDescription,
                                        argumentsJSON: call.arguments,
                                        knowledgeWritePreview: await ToolRegistry.shared.knowledgeWritePreview(
                                            for: call.name, argumentsJSON: call.arguments),
                                        perCallApprovalOnly: perCallOnly,
                                        executionSurface: await ToolRegistry.shared.executionSurface(
                                            for: call.name, argumentsJSON: call.arguments),
                                        ordinaryToolCall: approvalGate.isOrdinaryToolCall,
                                        agentChoice: approvalGate.agentChoice,
                                        revalidate: await approvalGate.revalidation(callId: callId)
                                    )
                                    switch outcome {
                                    case .denied:
                                        approved = false
                                    case .allowOnce, .alwaysAllow:
                                        approved = true
                                    case .allowForRun:
                                        if !perCallOnly { permissionRunScope.allow(call.name) }
                                        approved = true
                                    }
                                }

                                if !approved {
                                    rejectedInBatch = true
                                    let reason =
                                        policy == .deny
                                        ? "blocked by your tool permissions (Deny)"
                                        : Self.unapprovedReason
                                    NSLog("[CloudChatEngine] tool '\(call.name)' not run — \(reason)")
                                    result = "⛔️ “\(call.name)” was not run — \(reason)."
                                } else if batchMode != .inline {
                                    // Approved: runs with the rest of the batch below.
                                    needsExecution = true
                                } else {
                                    NSLog("[CloudChatEngine] executing tool '\(call.name)' args=\(call.arguments.prefix(200))")
                                    // Stop may have landed during the gate.
                                    try Task.checkCancellation()
                                    do {
                                        result = try await runTool(
                                            IntelBatchCall(callId: callId, toolName: call.name, jsonArguments: call.arguments),
                                            activeTools)
                                        NSLog("[CloudChatEngine] tool '\(call.name)' finished in \(String(format: "%.1f", Date().timeIntervalSince(toolStart)))s (result \(result.count) chars)")
                                    } catch {
                                        NSLog("[CloudChatEngine] tool '\(call.name)' THREW after \(String(format: "%.1f", Date().timeIntervalSince(toolStart)))s: \(error.localizedDescription)")
                                        result = ToolEnvelope.fromError(error, tool: call.name)
                                    }
                                }
                            }
                            let slot = ToolSlot(
                                call: call, result: result, wasHeld: wasHeld, wasDeduped: wasDeduped,
                                needsExecution: needsExecution, started: toolStart)
                            if batchMode == .inline {
                                await settle(slot)
                            } else {
                                slots.append(slot)
                            }
                        }
                        if batchMode != .inline {
                            let runnable = slots.indices.filter { slots[$0].needsExecution }
                            if !runnable.isEmpty {
                                NSLog("[CloudChatEngine] executing \(runnable.count) approved call(s)\(batchMode == .parallel ? " in parallel" : " in order"): \(runnable.map { slots[$0].call.name }.joined(separator: ", "))")
                                let offeredForBatch = activeTools
                                let executions = await AgentToolLoop.runBatchInParallel(
                                    runnable.map {
                                        IntelBatchCall(
                                            callId: slots[$0].call.id, toolName: slots[$0].call.name,
                                            jsonArguments: slots[$0].call.arguments)
                                    },
                                    serial: batchMode == .serial
                                ) { batchCall in try await runTool(batchCall, offeredForBatch) }
                                for (index, execution) in zip(runnable, executions) {
                                    slots[index].result = execution.result
                                    slots[index].durationMs = execution.durationMs
                                }
                            }
                            for slot in slots { await settle(slot) }
                            // A Stop during the batch: every call has its result
                            // card; the run ends here.
                            try Task.checkCancellation()
                        }
                        refundDataMovementRound(roundDataMovement)
                        if let bias = taskState.nextStepBias() {
                            Self.stageBiasNotice(bias, into: &pendingHarnessNotices)
                            stagedBias = bias
                        }
                        // Upstream's file side-effect advisory: narration
                        // claiming a write this round's calls never made.
                        if interactiveChatRun,
                            let notice = grounded.toolTurnNotice(narration: assistantContent),
                            !pendingHarnessNotices.contains(notice)
                        {
                            pendingHarnessNotices.append(notice)
                        }
                        // `complete` / `clarify` / `prompt_working_folder` end
                        // the run after this round: every call in the round
                        // has its result card, and the chat reacts to them.
                        if runEndedByTool {
                            NSLog("[CloudChatEngine] Run ended by an agent-loop tool")
                            logInference()
                            continuation.finish()
                            return
                        }
                        if endRunAfterToolStop(roundOutcomes) { return }
                        // Loop: send the continuation request with tool results.
                    }

                    NSLog("[CloudChatEngine] Tool loop hit max rounds (\(maxToolRounds))")
                    let error = ToolRoundLimitReached(rounds: maxToolRounds)
                    logInference(error: error)
                    continuation.finish(throwing: error)
                } catch {
                    NSLog("[CloudChatEngine] Stream error: \(error.localizedDescription)")
                    logInference(error: error)
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { @Sendable _ in task.cancel() }
        }
        // Inbound: placeholders in the reply (and its reasoning) become the
        // user's values again; hint sentinels pass through. Identity when the
        // filter did not run.
        return PrivacyFilterPipeline.wrapInboundStream(stream, map: privacyMap)
    }

    func completeChat(request: ChatCompletionRequest) async throws -> ChatCompletionResponse {
        let resolvedModel = request.model ?? model
        guard let endpoint = try await resolveEndpoint(forModel: resolvedModel) else {
            throw EngineError(
                message:
                    "No endpoint for model \"\(resolvedModel)\". Add a provider (and key, if it needs one) in Settings → Providers, or set the DEEPSEEK_API_KEY env var."
            )
        }
        try checkRouterSpendAuthorization(endpoint)

        // Native wires answer one-shots through the streaming path (their
        // non-streaming bodies are not chat-completions JSON). So do the
        // Router, Osaurus and Codex providers (upstream
        // `oneShotRequiresStreaming`): the Router's billing summary frame only
        // arrives on a stream, and `streamChat` carries the stable
        // `idempotency_key` and the connect retry.
        let oneShotStreams =
            endpoint.provider.map {
                Self.oneShotRequiresStreaming(providerType: $0.providerType, authType: $0.authType)
            } ?? false
        if oneShotStreams || endpoint.usesResponsesWire || endpoint.usesAnthropicWire || endpoint.usesGeminiWire {
            let finishNote = StreamFinishNote()
            // The chat-completions one-shot below sends `temperature`; keep it
            // here too (titles, summaries, delegated agents).
            var request = request
            if request.callerSampling == nil, request.explicitSampling == nil, let temperature = request.temperature {
                request.callerSampling = ChatExplicitSampling(temperature: temperature)
            }
            let stream = try await streamChat(request: request, finishNote: finishNote)
            // Visible text only: reasoning, billing and tool hints are
            // sentinels and never become content.
            var content = ""
            for try await delta in stream where !StreamingToolHint.isSentinel(delta) {
                content += delta
            }
            // A cut or filtered reply says so (compaction and titles refuse
            // it); every other ending reads "stop", as before.
            let wireFinish = finishNote.reason
            let finishReason =
                IntelContextCompaction.isTruncated(finishReason: wireFinish)
                ? "length" : wireFinish == "content_filter" ? "content_filter" : "stop"
            return ChatCompletionResponse(
                id: "codex-\(UUID().uuidString)",
                object: "chat.completion",
                created: Int(Date().timeIntervalSince1970),
                model: resolvedModel,
                choices: [
                    .init(
                        index: 0,
                        message: .init(
                            role: "assistant", content: content,
                            tool_calls: nil, reasoning_content: nil
                        ),
                        finish_reason: finishReason
                    )
                ],
                usage: nil
            )
        }

        // Privacy Filter (`W-privacy-filter` stage 3): the plain one-shot path
        // (titles, follow-ups, memory, compaction) is scrubbed like a chat
        // send; the reply is restored below. Off: unchanged.
        let privacy = try await privacyPreflight(request: request, providerId: endpoint.provider?.id)
        let request = privacy.request
        let privacyMap = privacy.map

        var urlRequest = URLRequest(url: URL(string: endpoint.url)!)
        urlRequest.httpMethod = "POST"
        for (k, v) in addingOpenCodeSession(
            try await requestHeaders(for: endpoint), endpoint: endpoint, sessionKey: request.session_id)
        where IntelProviderDiscoveryExtras.isSafeHeader(name: k, value: v) { urlRequest.setValue(v, forHTTPHeaderField: k) }
        urlRequest.timeoutInterval = Self.requestTimeout(for: endpoint.provider)

        var body: [String: Any] = [
            "model": endpoint.modelId,
            "messages": request.messages.map { msg -> [String: Any] in
                var m: [String: Any] = ["role": msg.role]
                if let content = msg.content { m["content"] = content }
                return m
            },
            "stream": false,
        ]
        // Honor max_tokens + temperature, and apply reasoning control. Without
        // this a reasoning core model could spend the whole budget on
        // reasoning_content and return empty content — which is exactly why
        // model-generated chat titles came back blank. With no modelOptions,
        // applyReasoningMode disables thinking (fast, deterministic for titles).
        if let maxTokens = Self.streamMaxTokens(
            requested: request.max_tokens, isOsaurusRouter: endpoint.isOsaurusRouter,
            providerType: endpoint.provider?.providerType)
        {
            body["max_tokens"] = maxTokens
        }
        // OpenAI reasoning models (o-series, gpt-5*, gpt-6*) reject
        // `temperature`; upstream strips it on the same predicate.
        if let temperature = request.temperature, !Self.rejectsSamplingTemperature(modelId: endpoint.modelId) {
            body["temperature"] = temperature
        }
        if let format = try IntelStructuredOutput.wireFormat(
            request.response_format, providerType: endpoint.provider?.providerType,
            host: URL(string: endpoint.url)?.host ?? "", modelId: endpoint.modelId,
            providerLabel: endpoint.providerLabel)
        {
            body["response_format"] = format
        }
        applyReasoningMode(request, endpoint: endpoint, into: &body)
        Self.applyVeniceParameters(request.modelOptions, host: URL(string: endpoint.url)?.host ?? "", into: &body)
        Self.applyPromptCacheRouting(provider: endpoint.provider, sessionId: request.session_id, into: &body)

        // CANONICAL (sorted-key) serialization — bare JSONSerialization emits
        // keys in hash order, which differs across app launches (and can differ
        // per nested dict), changing the request bytes for a logically-identical
        // conversation. DeepSeek's prompt cache only matches a BYTE-identical
        // prefix, so non-canonical bytes meant every request missed the cache and
        // re-billed the whole history. Matches upstream's osaurusCanonical wire
        // contract (JSONDeterminism.swift). (Renée, 2026-06-13 — 11M cache miss.)
        urlRequest.httpBody = try JSONSerialization.data(
            withJSONObject: body, options: .osaurusCanonical)
        // Authored tool property order (upstream `ToolWirePropertyOrder`,
        // applied by RemoteProviderService right before send): constrained
        // decoders can only emit keys in declared order, so `file_edit`'s
        // `old_string` must precede `new_string`. Before any Router signing.
        urlRequest.httpBody = urlRequest.httpBody.map { ToolWirePropertyOrder.apply(to: $0) }
        // Osaurus Router: EIP-191 wallet-sign the request body.
        if endpoint.isOsaurusRouter {
            try await Self.signRouterRequest(&urlRequest)
        }

        // Insights: one row per one-shot request (titles, follow-ups, memory,
        // compaction, delegation…), as upstream's `CoreModelService` logs
        // them. Captured before the await; task-locals are the caller's.
        let activity = OneShotActivity(
            source: Self.loggedSource(default: source),
            turnId: Self.loggedTurnId,
            parentTurnId: Self.activityParentTurnId,
            agentId: ChatExecutionContext.currentAgentId,
            sessionId: ChatExecutionContext.currentSessionId.flatMap(UUID.init(uuidString:)),
            model: resolvedModel,
            path: Self.loggedPath(endpointURL: endpoint.url),
            connection: RequestConnectionInfo(
                providerId: endpoint.provider?.id,
                remoteEndpoint: endpoint.url,
                transport: .direct,
                mode: .remoteInference
            ),
            request: request,
            wireRequestBody: urlRequest.httpBody
        )

        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await transportSession(for: endpoint.provider).data(for: urlRequest)
        } catch {
            activity.finish(response: nil, wireResponse: nil, error: error)
            throw error
        }
        let statusCode = (response as? HTTPURLResponse)?.statusCode ?? 0
        if !(200...299).contains(statusCode) {
            // Upstream: 429 / 503 + Retry-After read as a rate limit.
            if let http = response as? HTTPURLResponse,
                let rateLimited = IntelTransportRetry.rateLimited(from: http)
            {
                activity.finish(response: nil, wireResponse: data, error: rateLimited)
                throw rateLimited
            }
            let message = extractAPIErrorMessage(String(data: data, encoding: .utf8) ?? "")
            NSLog("[CloudChatEngine] completeChat HTTP \(statusCode) error body: \(message)")
            Self.noteRejectedAPIKey(endpoint.provider, status: statusCode, message: message)
            let error = CloudChatError.httpError(
                provider: endpoint.providerLabel, status: statusCode, message: message)
            activity.finish(response: nil, wireResponse: data, error: error)
            throw error
        }
        do {
            let decoded = try Self.decodeCompletionResponse(data)
            activity.finish(response: decoded, wireResponse: data, error: nil)
            return await decoded.restoringPlaceholders(map: privacyMap)
        } catch DecodingError.dataCorrupted(let context)
            where context.debugDescription == "Completion SSE reached its output-token limit before assistant text" {
            let error = CloudChatError.outputLimit(
                provider: endpoint.providerLabel,
                diagnostic: Self.safeResponseDiagnostic(data)
            )
            activity.finish(response: nil, wireResponse: data, error: error)
            throw error
        } catch {
            let wrapped = CloudChatError.responseDecoding(
                provider: endpoint.providerLabel,
                message: error.localizedDescription,
                diagnostic: Self.safeResponseDiagnostic(data)
            )
            activity.finish(response: nil, wireResponse: data, error: wrapped)
            throw wrapped
        }
    }

    /// The facts a `completeChat` row needs, captured before the request.
    private struct OneShotActivity: Sendable {
        let source: RequestSource
        let turnId: UUID?
        let parentTurnId: UUID?
        let agentId: UUID?
        let sessionId: UUID?
        let model: String
        let path: String
        let connection: RequestConnectionInfo
        let request: ChatCompletionRequest
        let wireRequestBody: Data?
        let started = Date()

        func finish(response: ChatCompletionResponse?, wireResponse: Data?, error: Error?) {
            let text = response?.choices.first?.message?.content
            InsightsService.logInference(
                source: source,
                turnId: turnId,
                parentTurnId: parentTurnId,
                model: model,
                inputTokens: response?.usage?.prompt_tokens ?? ChatEngine.estimatedInputTokens(request),
                outputTokens: response?.usage?.completion_tokens ?? ((text?.count ?? 0) / 4),
                inputTokenSource: response?.usage?.prompt_tokens == nil ? .estimated : .reported,
                outputTokenSource: response?.usage?.completion_tokens == nil ? .estimated : .reported,
                durationMs: Date().timeIntervalSince(started) * 1_000,
                temperature: request.temperature.map(Float.init),
                maxTokens: request.max_tokens,  // upstream #3308: nil when the request set no limit
                finishReason: error == nil
                    ? ChatEngine.insightsFinishReason(
                        wire: response?.choices.first?.finish_reason,
                        hasToolCalls: response?.choices.first?.message?.tool_calls?.isEmpty == false)
                    : .error,
                errorMessage: error?.localizedDescription,
                requestBody: ChatEngine.serializeRequestForInsights(request),
                responseBody: text,
                wireRequestBody: wireRequestBody,
                wireResponseBody: wireResponse,
                connection: connection,
                path: path,
                agentId: agentId,
                sessionId: sessionId
            )
        }
    }

    /// Decode a nominally non-streaming completion. Some managed Router models
    /// ignore `"stream": false` and still return an SSE body. Accept that wire
    /// format by folding its text deltas into the same response shape used by
    /// Memory, titles, and bounded delegation. A malformed or textless stream
    /// remains a visible failure; it must never become an empty successful
    /// distillation.
    nonisolated static func decodeCompletionResponse(_ data: Data) throws -> ChatCompletionResponse {
        if let response = try? JSONDecoder().decode(ChatCompletionResponse.self, from: data) {
            return response
        }

        let raw = String(decoding: data, as: UTF8.self)
        let lines = raw.split(whereSeparator: \Character.isNewline)
        guard lines.contains(where: { $0.trimmingCharacters(in: .whitespaces).hasPrefix("data:") }) else {
            return try JSONDecoder().decode(ChatCompletionResponse.self, from: data)
        }

        var id: String?
        var object: String?
        var created: Int?
        var model: String?
        var role: String?
        var content = ""
        var reasoning = ""
        var finishReason: String?
        var usage: ChatCompletionResponse.Usage?
        var sawChoice = false

        for rawLine in lines {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            guard line.hasPrefix("data:") else { continue }
            let payload = line.dropFirst(5).trimmingCharacters(in: .whitespaces)
            guard payload != "[DONE]", !payload.isEmpty else { continue }
            guard let frameData = payload.data(using: .utf8),
                  let frame = try JSONSerialization.jsonObject(with: frameData) as? [String: Any]
            else {
                throw DecodingError.dataCorrupted(.init(
                    codingPath: [],
                    debugDescription: "Invalid JSON in completion SSE frame"
                ))
            }

            id = frame["id"] as? String ?? id
            object = frame["object"] as? String ?? object
            created = frame["created"] as? Int ?? created
            model = frame["model"] as? String ?? model
            if let rawUsage = frame["usage"] as? [String: Any] {
                usage = .init(
                    prompt_tokens: rawUsage["prompt_tokens"] as? Int,
                    completion_tokens: rawUsage["completion_tokens"] as? Int,
                    total_tokens: rawUsage["total_tokens"] as? Int
                )
            }

            guard let choice = (frame["choices"] as? [[String: Any]])?.first else { continue }
            sawChoice = true
            finishReason = choice["finish_reason"] as? String ?? finishReason
            let message = choice["delta"] as? [String: Any]
                ?? choice["message"] as? [String: Any]
                ?? [:]
            role = message["role"] as? String ?? role
            if let text = try completionText(from: message["content"]) {
                content += text
            }
            if let text = message["reasoning_content"] as? String {
                reasoning += text
            }
        }

        guard sawChoice, !content.isEmpty else {
            throw DecodingError.dataCorrupted(.init(
                codingPath: [],
                debugDescription: finishReason == "length"
                    ? "Completion SSE reached its output-token limit before assistant text"
                    : "Completion SSE contained no assistant text"
            ))
        }
        return ChatCompletionResponse(
            id: id,
            object: object,
            created: created,
            model: model,
            choices: [.init(
                index: 0,
                message: .init(
                    role: role ?? "assistant",
                    content: content,
                    tool_calls: nil,
                    reasoning_content: reasoning.isEmpty ? nil : reasoning
                ),
                finish_reason: finishReason
            )],
            usage: usage
        )
    }

    /// An MCP server's own descriptions name its tools canonically (`abc`),
    /// while Intel offers them prefixed (`xyz_abc`). When the model follows
    /// the server's documented workflow, map the canonical name to the one
    /// OFFERED tool publishing it (upstream `fb2efe4db`). Only offered tools
    /// can match, so the not-offered rejection, permission policy, and
    /// approval prompt all still run — on the resolved name. A name that is
    /// itself offered, or ambiguous across offered providers, is unchanged.
    ///
    /// `exposedNameIndex` is `ToolRegistry.mcpExposedNameIndex()`: the registry
    /// is main-actor bound, so callers take it once per round.
    nonisolated static func resolvedOfferedToolName(
        _ name: String, offered: [Tool]?, exposedNameIndex: [String: [String]]
    ) -> String {
        guard let offered, !offered.contains(where: { $0.function.name == name }) else { return name }
        let offeredNames = Set(offered.map(\.function.name))
        let candidates = (exposedNameIndex[name] ?? [])
            .filter { offeredNames.contains($0) }
        return candidates.count == 1 ? candidates[0] : name
    }

    /// Convenience that fetches the index itself (tests, one-off callers).
    nonisolated static func resolvedOfferedToolName(_ name: String, offered: [Tool]?) async -> String {
        resolvedOfferedToolName(
            name, offered: offered, exposedNameIndex: await ToolRegistry.shared.mcpExposedNameIndex())
    }

    nonisolated static func rejectsSamplingTemperature(modelId: String) -> Bool {
        OpenAIGPT6ReasoningProfile.matches(modelId: modelId)
            || OpenAIReasoningProfile.matches(modelId: modelId)
    }

    // MARK: Prompt-cache routing (upstream 9b3336d68)

    /// Whether a provider accepts `prompt_cache_key`. Allowlisted only:
    /// third-party OpenAI-compatible gateways can reject unknown fields.
    /// The Router forwards the key to keyed upstream caches; genuine OpenAI
    /// hosts, Azure, and OpenRouter accept it directly.
    /// The Osaurus Router's billing summary frame (`{"osaurus": {…}}`), or
    /// nil for any other SSE frame. The cheap key check keeps ordinary
    /// chunks from paying for a failed decode (upstream).
    nonisolated static func routerSummary(
        fromFrame json: [String: Any], data: Data
    ) -> OsaurusRouterSummaryEvent.Summary? {
        guard json["osaurus"] != nil,
            let event = try? JSONDecoder().decode(OsaurusRouterSummaryEvent.self, from: data)
        else { return nil }
        return event.osaurus
    }

    nonisolated static func supportsPromptCacheKey(providerType: RemoteProviderType, host: String) -> Bool {
        switch providerType {
        case .osaurusRouter, .azureOpenAI:
            return true
        case .openaiLegacy, .openResponses:
            let normalizedHost = host.lowercased()
            return normalizedHost == "api.openai.com" || normalizedHost.hasSuffix(".openai.com")
                || isOpenRouterHost(normalizedHost)
        case .anthropic, .gemini, .openAICodex, .osaurus:
            return false
        }
    }

    /// OpenAI rejects a longer `prompt_cache_key` with HTTP 400 (upstream #3627).
    nonisolated static let promptCacheKeyMaxLength = 64

    /// Stable per conversation so every turn and tool round of one chat hits
    /// the same upstream cache shard. OpenAI caps the key at
    /// `promptCacheKeyMaxLength` characters and the Osaurus Router accepts
    /// only `[A-Za-z0-9._:-]`. A chat UUID fits as `osaurus-session-<uuid>`;
    /// composite worker ids (`handoff-configurator_handoff-<uuid>`,
    /// `spawn-<uuid>-<uuid>`, or a client-supplied `session_id`) do not, so
    /// they send a digest of the id instead (upstream #3627).
    nonisolated static func promptCacheKey(forSession sessionId: String) -> String {
        let key = "osaurus-session-\(sessionId)"
        if isValidPromptCacheKey(key) { return key }
        return "osaurus-session-" + promptCacheKeyDigest(sessionId)
    }

    /// Codex's `prompt_cache_key` is the bare session id, as codex-rs sends
    /// it, under the same length and charset limits as `promptCacheKey`.
    nonisolated static func codexPromptCacheKey(forSession sessionId: String) -> String {
        isValidPromptCacheKey(sessionId) ? sessionId : promptCacheKey(forSession: sessionId)
    }

    nonisolated static func isValidPromptCacheKey(_ key: String) -> Bool {
        guard !key.isEmpty, key.utf8.count <= promptCacheKeyMaxLength else { return false }
        return key.utf8.allSatisfy { byte in
            switch byte {
            case UInt8(ascii: "A") ... UInt8(ascii: "Z"), UInt8(ascii: "a") ... UInt8(ascii: "z"),
                UInt8(ascii: "0") ... UInt8(ascii: "9"), UInt8(ascii: "."), UInt8(ascii: ":"), UInt8(ascii: "-"):
                return true
            default:
                return false
            }
        }
    }

    /// First 32 hex characters of SHA-256(`sessionId`).
    private nonisolated static func promptCacheKeyDigest(_ sessionId: String) -> String {
        let hex = SHA256.hash(data: Data(sessionId.utf8)).map { String(format: "%02x", $0) }.joined()
        return String(hex.prefix(32))
    }

    /// OpenCode-hosted endpoints (`opencode.ai` and subdomains), any provider
    /// type (upstream `isOpenCodeHost`, row 30).
    nonisolated static func isOpenCodeHost(_ host: String) -> Bool {
        let normalizedHost = host.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
        return normalizedHost == "opencode.ai" || normalizedHost.hasSuffix(".opencode.ai")
    }

    /// Session affinity header OpenCode Zen / Go require (HTTP 400 without it;
    /// upstream `opencodeSessionHeaders`).
    nonisolated static func opencodeSessionHeaders(sessionId: String) -> [String: String] {
        ["x-opencode-session": sessionId]
    }

    /// Adds `x-opencode-session` for OpenCode hosts: a stable per-conversation
    /// id (the same UUIDv7 map Codex affinity uses; a fresh id for a request
    /// with no conversation). A user-supplied header of that name wins,
    /// case-insensitively (upstream `buildURLRequest`).
    private func addingOpenCodeSession(
        _ headers: [String: String], endpoint: ResolvedEndpoint, sessionKey: String?
    ) -> [String: String] {
        guard let host = endpoint.provider?.host ?? URL(string: endpoint.url)?.host, Self.isOpenCodeHost(host),
            !headers.keys.contains(where: { $0.caseInsensitiveCompare("x-opencode-session") == .orderedSame })
        else { return headers }
        return headers.merging(
            Self.opencodeSessionHeaders(sessionId: codexResponsesLiteSessionId(for: sessionKey))
        ) { existing, _ in existing }
    }

    nonisolated static func isOpenRouterHost(_ host: String) -> Bool {
        let normalizedHost = host.lowercased()
        return normalizedHost == OpenRouterOAuthService.Attribution.host
            || normalizedHost.hasSuffix("." + OpenRouterOAuthService.Attribution.host)
    }

    /// Adds the session cache key (allowlisted providers) and OpenRouter's
    /// `session_id` sticky routing. No field is added without a chat id, so
    /// one-off requests (titles, Memory) stay byte-identical to before.
    nonisolated static func applyPromptCacheRouting(
        provider: RemoteProvider?,
        sessionId: String?,
        into body: inout [String: Any]
    ) {
        guard let provider, let sessionId, !sessionId.isEmpty else { return }
        if supportsPromptCacheKey(providerType: provider.providerType, host: provider.host) {
            body["prompt_cache_key"] = promptCacheKey(forSession: sessionId)
        }
        if provider.providerType == .openaiLegacy, isOpenRouterHost(provider.host) {
            body["session_id"] = sessionId
        }
    }

    /// The request's tools plus anything `capabilities` loaded during the
    /// last call, or nil when nothing was loaded
    /// (docs/TOOL_DISCOVERY_INTEL.md).
    nonisolated static func adoptingLoadedTools(
        from buffer: CapabilityLoadBuffer, into tools: [Tool]?
    ) async -> [Tool]? {
        let names = await buffer.drain()
        guard !names.isEmpty else { return nil }
        var current = tools ?? []
        for spec in CapabilityLoadBuffer.validSpecs(await ToolRegistry.shared.openAISpecs(named: names))
        where !current.contains(where: { $0.function.name == spec.function.name }) {
            current.append(spec)
        }
        return current
    }


    private nonisolated static func completionText(from value: Any?) throws -> String? {
        if value == nil || value is NSNull { return nil }
        if let text = value as? String { return text }
        guard let parts = value as? [[String: Any]] else {
            throw DecodingError.dataCorrupted(.init(
                codingPath: [],
                debugDescription: "Completion content was neither text nor text parts"
            ))
        }
        return try parts.map { part in
            guard part["type"] as? String == "text", let text = part["text"] as? String else {
                throw DecodingError.dataCorrupted(.init(
                    codingPath: [],
                    debugDescription: "Only text content parts are supported in completion SSE"
                ))
            }
            return text
        }.joined()
    }

    /// Retain enough raw response data to diagnose an envelope mismatch while
    /// preventing credentials or an unbounded payload from entering the local
    /// Memory processing log.
    nonisolated static func safeResponseDiagnostic(_ data: Data) -> String {
        let raw = String(decoding: data, as: UTF8.self)
        let sseLines = raw.split(whereSeparator: \.isNewline).map {
            $0.trimmingCharacters(in: .whitespaces)
        }.filter { $0.hasPrefix("data:") }
        if !sseLines.isEmpty {
            var frames = 0
            var choices = 0
            var invalid = 0
            var deltaKeys = Set<String>()
            var contentKinds = Set<String>()
            var finishReasons = Set<String>()
            var unknownDeltaKeys = 0
            let knownKeys: Set<String> = ["role", "content", "reasoning_content", "tool_calls", "function_call", "refusal"]
            for line in sseLines {
                let payload = line.dropFirst(5).trimmingCharacters(in: .whitespaces)
                guard payload != "[DONE]", !payload.isEmpty else { continue }
                frames += 1
                guard let frameData = payload.data(using: .utf8),
                      let frame = try? JSONSerialization.jsonObject(with: frameData) as? [String: Any]
                else {
                    invalid += 1
                    continue
                }
                guard let choice = (frame["choices"] as? [[String: Any]])?.first else { continue }
                choices += 1
                if let reason = choice["finish_reason"] as? String {
                    finishReasons.insert(["stop", "length", "tool_calls", "content_filter"].contains(reason) ? reason : "other")
                }
                let delta = choice["delta"] as? [String: Any] ?? choice["message"] as? [String: Any] ?? [:]
                for key in delta.keys {
                    if knownKeys.contains(key) { deltaKeys.insert(key) }
                    else { unknownDeltaKeys += 1 }
                }
                if let content = delta["content"] {
                    if content is String { contentKinds.insert("string") }
                    else if content is [[String: Any]] { contentKinds.insert("parts") }
                    else if content is NSNull { contentKinds.insert("null") }
                    else { contentKinds.insert("other") }
                }
            }
            return "SSE shape: frames=\(frames), choices=\(choices), invalidFrames=\(invalid), deltaKeys=\(deltaKeys.sorted()), unknownDeltaKeys=\(unknownDeltaKeys), contentKinds=\(contentKinds.sorted()), finishReasons=\(finishReasons.sorted())"
        }
        let redacted = InsightsService.redactCredentials(raw)
        let limit = 4_096
        guard redacted.count > limit else { return redacted }
        return String(redacted.prefix(limit)) + "…[truncated]"
    }

    struct EngineError: LocalizedError {
        let message: String
        /// The status the API answers with, when not upstream's 503 / 404
        /// default (the Router spend gate's 403).
        var httpStatus: Int? = nil
        var errorDescription: String? { message }
        /// The model has no endpoint (upstream answers that 404 on the API).
        var isUnknownModel: Bool { message.hasPrefix("No endpoint for model") }

        /// Upstream `EngineError.Kind.routerSpendNotAuthorized`.
        static let routerSpendNotAuthorized = EngineError(
            message:
                "This model routes through the Osaurus Router and spends account credits. Include a valid Osaurus access key (Authorization: Bearer <key>), or enable 'Allow local API access without a key' for the Router in Osaurus Credits settings.",
            httpStatus: 403
        )
    }

    // MARK: - Osaurus Router spend gate (upstream)

    /// Pure decision core for the Router credit-spend gate (upstream).
    ///
    /// Osaurus Router requests are signed with the user's master key and
    /// spend real credits, while the loopback HTTP API is deliberately
    /// unauthenticated. Without this gate any local process could silently
    /// drain the user's Router balance. Policy: HTTP-origin requests may
    /// route to the Router only when the caller proved possession of a valid
    /// access key, or the user explicitly opted in to key-less loopback
    /// spend. App-internal sources are not affected.
    static func routerSpendAuthorizationError(
        serviceIsOsaurusRouter: Bool,
        source: InferenceSource,
        callerHasVerifiedAccessKey: Bool,
        allowsUnkeyedLoopbackSpend: Bool
    ) -> EngineError? {
        guard serviceIsOsaurusRouter, source == .httpAPI else { return nil }
        if callerHasVerifiedAccessKey || allowsUnkeyedLoopbackSpend { return nil }
        return .routerSpendNotAuthorized
    }

    /// Enforce the Router spend gate for a resolved endpoint, in the caller's
    /// task so the `HTTPCallerContext` bound by `HTTPHandler.runRequestTask`
    /// is visible (upstream). Intel difference: only inside an HTTP request.
    /// Intel's in-app background work (memory distillation, compaction,
    /// delegation, plugins) builds `ChatEngine(model:)` with the default
    /// `.httpAPI` source, which upstream routes through its own engine; with
    /// no HTTP caller bound it is the app's own work and is never gated.
    private func checkRouterSpendAuthorization(_ endpoint: ResolvedEndpoint) throws {
        guard let caller = HTTPCallerContext.current else { return }
        if let error = Self.routerSpendAuthorizationError(
            serviceIsOsaurusRouter: endpoint.isOsaurusRouter,
            source: source,
            callerHasVerifiedAccessKey: caller.hasVerifiedAccessKey,
            allowsUnkeyedLoopbackSpend: OsaurusRouter.allowsUnkeyedLoopbackSpend
        ) {
            throw error
        }
    }

    /// The run used every tool round it was allowed without a final answer.
    /// The chat shows the message; `/agents/{id}/run` streams upstream's
    /// iteration-cap notice instead.
    /// Headless runs only (`ChatExecutionContext.agentRunRecovery`): the
    /// empty-turn (after tool work), output-limit, truncated-call or
    /// reasoning-only recovery ran out. `message` is upstream's fallback text.
    struct AgentRunRecoveryExhausted: LocalizedError {
        let message: String
        var errorDescription: String? { message }

        enum Kind: Equatable { case emptyAfterToolWork, outputLimit, incompleteReasoning }
        var kind: Kind {
            switch message {
            case AgentToolLoop.emptyToolTaskFallback: return .emptyAfterToolWork
            case AgentToolLoop.incompleteReasoningFallback: return .incompleteReasoning
            default: return .outputLimit
            }
        }
    }

    struct ToolRoundLimitReached: LocalizedError {
        let rounds: Int
        var errorDescription: String? { "Tool-call limit reached before the response completed." }
    }
}

#endif
