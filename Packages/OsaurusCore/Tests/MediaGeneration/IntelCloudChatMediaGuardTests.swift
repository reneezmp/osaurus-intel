//
//  IntelCloudChatMediaGuardTests.swift
//  osaurus
//
//  Rosy build 93, item BX (money): with an Osaurus Cloud image model chosen as
//  the chat model, (a) a prompt asking for a transparent background was not
//  refused and (b) "Edit the previous image..." after one approved generation
//  ran without a fresh card, ignored the first image and was billed again.
//  Batch 1 only guarded the `image` tool; the chat path
//  (`ChatSession.runRemoteImageGeneration`) sends the typed prompt alone, so
//  neither request ever reached `unsupportedCloudFields`.
//
//  Pinned here, with a capturing transport (no network, no spending):
//  - Osaurus Cloud refuses edits and transparent backgrounds on the chat path
//    BEFORE the approval card and the coordinator call;
//  - every chat-path generation asks again, whatever grant exists (the card
//    is upstream's, grant buttons included).
//

import Foundation
import Testing

@testable import OsaurusCore

private final class Capture: @unchecked Sendable {
    private let lock = NSLock()
    private var _approvals: [String] = []
    private var _requests: [MediaImageGenerationRequest] = []
    var approvals: [String] { lock.withLock { _approvals } }
    var requests: [MediaImageGenerationRequest] { lock.withLock { _requests } }
    func approval(_ json: String) { lock.withLock { _approvals.append(json) } }
    func request(_ r: MediaImageGenerationRequest) { lock.withLock { _requests.append(r) } }
}

private func services(_ capture: Capture, approve: Bool = true) -> ChatMediaServices {
    ChatMediaServices(
        requestApproval: { _, _, json in
            capture.approval(json)
            return approve
        },
        generateImage: { request in
            capture.request(request)
            // Stop before any file work; the request itself is what we assert.
            throw MediaGenerationError.invalidResponse
        }
    )
}

private func model(_ backend: MediaGenerationBackend) -> MediaModelInfo {
    MediaModelInfo(
        target: MediaModelTarget(backend: backend, modelID: "gemini-nano-banana-3"),
        displayName: "Nano Banana 3", providerName: "Osaurus Cloud", kind: .image,
        constraints: MediaModelConstraints(), offline: false)
}

@Suite(.serialized)
@MainActor
struct IntelCloudChatMediaGuardTests {
    private func run(
        _ prompt: String, backend: MediaGenerationBackend = .osaurusCloud,
        settings: ImageComposerSettings = ImageComposerSettings(), capture: Capture,
        approve: Bool = true
    ) async throws -> String {
        try await ChatHistoryTestStorage.run {
            let session = ChatSession()
            session.mediaServices = services(capture, approve: approve)
            let turn = ChatTurn(role: .assistant, content: "")
            await session.runRemoteImageGeneration(
                prompt: prompt, attachments: [], settings: settings, model: model(backend),
                into: turn, runId: UUID())
            return turn.content
        }
    }

    @Test func transparentBackgroundInThePromptIsRefusedBeforeCardAndBilling() async throws {
        for prompt in [
            "A red apple on a table with a transparent background",
            "red apple, background transparent",
            "an apple, no background",
            "a transparent PNG of an apple",
        ] {
            let capture = Capture()
            let shown = try await run(prompt, capture: capture)
            #expect(capture.approvals.isEmpty, "no card for: \(prompt)")
            #expect(capture.requests.isEmpty, "no billing for: \(prompt)")
            #expect(shown.contains("nothing was billed"))
            #expect(shown.contains("transparent background"))
        }
    }

    @Test func editingThePreviousImageIsRefusedBeforeCardAndBilling() async throws {
        for prompt in [
            "Edit the previous image: make the apple green, keep everything else the same",
            "make the last image brighter",
            "change the picture so the apple is green",
            "same image but green",
        ] {
            let capture = Capture()
            let shown = try await run(prompt, capture: capture)
            #expect(capture.approvals.isEmpty, "no card for: \(prompt)")
            #expect(capture.requests.isEmpty, "no billing for: \(prompt)")
            #expect(shown.contains("previous image can't be edited"))
        }
    }

    @Test func plainPromptsAreNotRefusedAndEachOneAsksAgain() async throws {
        let capture = Capture()
        _ = try await run("A red apple on a wooden table", capture: capture)
        _ = try await run("A green apple on a wooden table", capture: capture)
        // Two generations, two cards: the first Allow covers nothing else.
        #expect(capture.approvals.count == 2)
        #expect(capture.requests.count == 2)
        #expect(capture.requests.map(\.prompt) == ["A red apple on a wooden table", "A green apple on a wooden table"])
        #expect(capture.requests.allSatisfy { $0.sourceImages.isEmpty && $0.background == nil })
    }

    @Test func aDeniedCardNeverBills() async throws {
        let capture = Capture()
        let shown = try await run("A red apple", capture: capture, approve: false)
        #expect(capture.approvals.count == 1)
        #expect(capture.requests.isEmpty)
        #expect(shown.contains("cancelled before billing"))
    }

    @Test func otherProvidersKeepTheirOwnRules() {
        let venice = model(.remoteProvider(UUID()))
        #expect(
            ChatSession.mediaChatRefusal(
                prompt: "apple, transparent background", settings: ImageComposerSettings(), model: venice,
                hasSourceImages: false) == nil)
        #expect(
            ChatSession.mediaChatRefusal(
                prompt: "a glass of water", settings: ImageComposerSettings(), model: model(.osaurusCloud),
                hasSourceImages: false) == nil)
    }

    /// Upstream's card offers Allow, Allow for This Task and Always Allow, and
    /// a grant behaves as upstream's: it is returned as such (Always Allow
    /// sets the `image` tool's policy). It never skips the billing prompt,
    /// which every chat and tool call asks again (see the tests above and
    /// `liveBillingCardAlwaysShowsDespiteAnyGrant`).
    @Test func aBillingCardKeepsUpstreamsGrantOutcomes() async throws {
        try await ChatHistoryTestStorage.run {
            ToolPermissionPromptService.resetForTesting()
            defer { ToolPermissionPromptService.resetForTesting() }
            defer { ToolRegistry.shared.clearPolicy(for: "image") }
            let expected: [(ToolPermissionPromptService.PromptResolution, ToolPermissionPromptService.ApprovalOutcome)] =
                [(.alwaysAllow, .alwaysAllow), (.allowForRun, .allowForRun), (.allowOnce, .allowOnce)]
            for (resolution, outcome) in expected {
                let ids = IDBox()
                let task = ToolPermissionPromptService.$presentationOverrideForTests.withValue({ id, _, _ in
                    ids.set(id)
                }) {
                    Task { @MainActor in
                        await ToolPermissionPromptService.requestApprovalOutcome(
                            toolName: "image", description: "Generate", argumentsJSON: "{}")
                    }
                }
                for _ in 0 ..< 400 where ids.value == nil { try? await Task.sleep(for: .milliseconds(5)) }
                guard let id = ids.value else { Issue.record("card not presented"); return }
                ToolPermissionPromptService.resolveForTesting(id: id, outcome: resolution)
                #expect(await task.value == outcome)
            }
        }
    }
}

// MARK: - The model's `image` tool (the path Rosy's unguarded edit most likely took)

private func toolServices(_ capture: Capture, models: [MediaModelInfo]) -> IntelMediaKindServices {
    IntelMediaKindServices(
        agentSettings: { agentId, _, _ in
            IntelMediaToolSupport.AgentMediaSettings(agentId: agentId, enabled: true, target: nil, permission: .ask)
        },
        imageCandidates: { models },
        videoCandidates: { [] },
        generateImage: { request in
            capture.request(request)
            return []
        },
        quoteVideo: { _ in MediaVideoQuote(usd: 0) },
        generateVideo: { _, _, _, _ in throw CancellationError() },
        requestApproval: { _, _, json in
            capture.approval(json)
            return true
        },
        promote: { _, _, _ in nil }
    )
}

@Suite(.serialized)
@MainActor
struct IntelCloudImageToolGuardTests {
    @Test func promptOnlyEditOrTransparentIsRefusedOnCloudBeforeCardAndBilling() async {
        for prompt in [
            "Edit the previous image: make the apple green, keep everything else the same",
            "a red apple with a transparent background",
        ] {
            let capture = Capture()
            let params = ImageJobParams(prompt: prompt)  // no source_paths, no background
            let result = await SubagentSession.run(
                ImageSubagentKind(
                    params: params, argumentsJSON: "{\"prompt\":\"x\"}", chatSessionId: nil,
                    services: toolServices(capture, models: [model(.osaurusCloud)])),
                tool: "image")
            #expect(!ToolEnvelope.isSuccess(result), "\(prompt)")
            #expect(capture.approvals.isEmpty && capture.requests.isEmpty, "\(prompt)")
        }
    }

    @Test func aPlainPromptStillReachesTheCard() async {
        let capture = Capture()
        let result = await SubagentSession.run(
            ImageSubagentKind(
                params: ImageJobParams(prompt: "a red apple"), argumentsJSON: "{\"prompt\":\"a red apple\"}",
                chatSessionId: nil, services: toolServices(capture, models: [model(.osaurusCloud)])),
            tool: "image")
        _ = result
        #expect(capture.approvals.count == 1)
    }

    /// The live card for a billed generation shows every time, whatever
    /// grant exists: a persisted Always Allow for `image` (earlier builds), and
    /// a task lease.
    @Test func liveBillingCardAlwaysShowsDespiteAnyGrant() async throws {
        try await ChatHistoryTestStorage.run {
            ToolPermissionPromptService.resetForTesting()
            defer { ToolPermissionPromptService.resetForTesting() }
            ToolRegistry.shared.setPolicy(.auto, for: "image")  // temp root only
            defer { ToolRegistry.shared.clearPolicy(for: "image") }
            let lease = ToolPermissionRunScope()
            lease.allow("image")
            let ids = IDBox()
            for round in 1 ... 2 {
                let task = ToolPermissionPromptService.$presentationOverrideForTests.withValue({ id, _, _ in
                    ids.set(id)
                }) {
                    Task { @MainActor in
                        await ChatExecutionContext.$toolPermissionRunScope.withValue(lease) {
                            await IntelMediaKindServices.live.requestApproval("image", "Generate", "{}")
                        }
                    }
                }
                for _ in 0 ..< 400 where ids.count < round { try? await Task.sleep(for: .milliseconds(5)) }
                #expect(ids.count == round, "card must be shown in round \(round)")
                guard let id = ids.value else { return }
                ToolPermissionPromptService.resolveForTesting(id: id, outcome: .alwaysAllow)
                #expect(await task.value == true)
            }
        }
    }
}

private final class IDBox: @unchecked Sendable {
    private let lock = NSLock()
    private var _value: UUID?
    private var _count = 0
    var value: UUID? { lock.withLock { _value } }
    var count: Int { lock.withLock { _count } }
    func set(_ id: UUID) { lock.withLock { _value = id; _count += 1 } }
}
