//
//  ImageSubagentKind.swift
//  OsaurusCore — Subagent framework
//
//  The `image` kind (upstream `ImageSubagentKind`), cloud branch only
//  (W-subagents stage 6, W-media-generation). It serves the single `image`
//  tool through the shared host (`SubagentSession`): the live feed row with
//  Stop, the recursion guard, telemetry and the compact result.
//
//  What runs on Intel: generation with an Osaurus Cloud or Venice image
//  model, through `MediaGenerationCoordinator` (upstream's cloud branch).
//  What does not (Incompatible, needs Apple Silicon): upstream's local MLX
//  branch (`NativeImageJobCoordinator`, residency handoff, step/ETA job
//  progress, image editing from `source_paths`, batches, samplers, adapters).
//  `ImageTool` has no such arguments on Intel.
//
//  Edit and background (Rosy 92, AH and BB): `source_paths`, `background`,
//  `task` and `thinking_level` are upstream's `image` arguments (#3703). They
//  go into the request and onto the approval card, and a model that cannot
//  honour them (its catalog constraints don't declare edit/background, or it
//  is an Osaurus Cloud model, whose image endpoint has no field for them) is
//  refused BEFORE the approval card and any billing. Without this the tool
//  ignored them and billed a fresh, unrelated image.
//
//  Spend gates (unchanged from Intel's tool before the kind): the agent's
//  image switch, an explicit or configured model that must still exist
//  (never another billable model), the agent's Deny, and a billing approval
//  card before every image. Unlike upstream's local branch there is no
//  `autoApproveToolPrompts` and no Always Allow: a remote image always asks.
//

import Foundation

/// Parsed, validated `image` tool arguments (cloud generation).
struct ImageJobParams: Sendable {
    var prompt: String
    /// `source_paths` present selects edit mode, as upstream.
    var sourcePaths: [String] = []
    var model: String?
    var negativePrompt: String?
    var width: Int?
    var height: Int?
    var aspectRatio: String?
    var resolution: String?
    var background: String?
    var task: String?
    var thinkingLevel: String?
    var steps: Int?
    var guidance: Double?
    var seed: Int?

    var isEdit: Bool { !sourcePaths.isEmpty }
}

final class ImageSubagentKind: SubagentKind, @unchecked Sendable {
    let capability = SubagentCapabilityRegistry.image

    private let params: ImageJobParams
    private let argumentsJSON: String
    private let chatSessionId: String?
    private let services: IntelMediaKindServices
    private var selectedModel: MediaModelInfo?

    /// `chatSessionId` is the chat the tool call came from, read before the
    /// host binds its scope; nil outside a chat (no artifact card then).
    init(
        params: ImageJobParams,
        argumentsJSON: String,
        chatSessionId: String? = ChatExecutionContext.currentSessionId,
        services: IntelMediaKindServices = .live
    ) {
        self.params = params
        self.argumentsJSON = argumentsJSON
        self.chatSessionId = chatSessionId
        self.services = services
    }

    var feedTitle: String {
        let trimmed = params.prompt.trimmingCharacters(in: .whitespacesAndNewlines)
        let body = trimmed.count > 72 ? String(trimmed.prefix(72)) + "…" : trimmed
        return body.isEmpty ? "image" : "image: \(body)"
    }

    // MARK: - Model resolution (before any spend)

    func resolveModel(_ scope: SubagentScope) async throws -> ResolvedModel {
        let agent = await services.agentSettings(scope.agentId, true, false)
        guard agent.enabled else {
            throw SubagentError.unavailable(
                "Image generation is not enabled for this agent (Agents → Abilities → Images & Video)."
            )
        }
        let candidates = await services.imageCandidates()
        guard
            let model = IntelMediaToolSupport.resolve(
                requested: params.model, configured: agent.target, candidates: candidates)
        else {
            throw SubagentError.unavailable(
                params.model == nil
                    ? "No image generation model is available. Connect a Venice provider or sign in to Osaurus Cloud."
                    : "No configured image model matches '\(params.model ?? "")'."
            )
        }
        // Local models are MLX: not on Intel (upstream's local branch).
        guard model.target.backend != .local else {
            throw SubagentError.unavailable(MediaGenerationCoordinator.intelLocalUnsupported)
        }
        try validateEditAndOptions(model)
        selectedModel = model
        return ResolvedModel(name: model.displayName, id: model.id, isLocal: false)
    }

    /// Upstream's `validateRemoteParameters` (edit needs a model that declares
    /// it, within its source limit) plus the options the model's wire can't
    /// carry. Runs before the approval card: nothing is billed on a refusal.
    private func validateEditAndOptions(_ model: MediaModelInfo) throws {
        let constraints = model.constraints
        let normalizedTask = params.task?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if params.isEdit {
            let allowsSources =
                constraints.supportsImageEdit || (normalizedTask == "upscale" && constraints.supportsUpscale)
            if !allowsSources {
                throw SubagentError.unavailable(
                    "The selected remote image model (\(model.displayName)) does not support editing, so no "
                        + "image was generated. Tell the user the edit isn't available instead of generating a new image.")
            }
            if let maxSources = constraints.maxSourceImages, params.sourcePaths.count > maxSources {
                throw SubagentError.invalidArgs(
                    message: "source_paths exceeds the selected model's limit of \(maxSources) images",
                    field: "source_paths")
            }
        }
        if model.target.backend == .osaurusCloud,
            let reason = OsaurusCloudMediaClient.unsupportedCloudFields(
                hasSourceImages: params.isEdit, task: params.task, background: params.background)
        {
            throw SubagentError.unavailable(
                reason + " No image was generated. Tell the user instead of generating a different image.")
        }
        // The model often passes only a prompt ("make the apple green"), so
        // the fields above are empty; the wording still names an edit or a
        // transparent background Osaurus Cloud can't honour (Rosy 93, BX).
        if model.target.backend == .osaurusCloud,
            let reason = OsaurusCloudMediaClient.unsupportedCloudPrompt(params.prompt)
        {
            throw SubagentError.unavailable(
                reason + " No image was generated. Tell the user instead of generating a different image.")
        }
    }

    // MARK: - Permission

    func permission(_ scope: SubagentScope, _ resolved: ResolvedModel) async -> SubagentDecision {
        guard let model = selectedModel else {
            return .denied("The selected image model is no longer available.")
        }
        let agent = await services.agentSettings(scope.agentId, true, false)
        // Upstream: a remote image is billable, so it always asks unless the
        // agent's policy is Deny.
        guard agent.permission != .deny else {
            return .denied("Remote image generation is denied by this agent's permission settings.")
        }
        var approvalValues: [String: Any] = [
            "resolved_model": model.displayName,
            "backend": IntelMediaToolSupport.backendDescription(model),
            "billing_notice": "This image is generated by a billable remote provider.",
        ]
        // The card lists what the request really carries (upstream #3703).
        let constraints = model.constraints
        if let background = params.background ?? constraints.defaultBackground {
            approvalValues["background"] = background
        }
        if let task = params.task { approvalValues["task"] = task }
        if let thinking = params.thinkingLevel ?? constraints.defaultThinkingLevel {
            approvalValues["thinking_level"] = thinking
        }
        if params.isEdit {
            approvalValues["source_count"] = params.sourcePaths.count
            approvalValues["source_paths"] = params.sourcePaths
        }
        if let privacy = model.privacy { approvalValues["privacy"] = privacy }
        if let minimum = model.pricing?.minimumUSD { approvalValues["estimated_minimum_usd"] = minimum }
        let approved = await services.requestApproval(
            "image",
            "Generate a billable remote image. The provider, privacy policy, and estimated "
                + "minimum price are shown in this approval.",
            SubagentApprovalArguments.enrichedJSON(from: argumentsJSON, values: approvalValues)
        )
        return approved ? .allow : .userDenied("User denied billable remote image generation.")
    }

    // MARK: - Run

    func run(
        _ scope: SubagentScope,
        _ resolved: ResolvedModel,
        feed: SubagentFeed,
        interrupt: InterruptToken
    ) async throws -> SubagentResult {
        guard let model = selectedModel else {
            throw SubagentError.executionFailed(
                message: "The image model expired before execution.", retryable: true)
        }
        feed.emitPhase(params.isEdit ? "editing" : "generating", detail: resolved.name)

        // Upstream's remote request: catalog sizes win over pixel sizes, and
        // one image per call (the transcript shows one artifact per call;
        // never bill for hidden variants).
        let constraints = model.constraints
        let usesPixelDimensions = constraints.aspectRatios.isEmpty && constraints.resolutions.isEmpty
        let sourceImages: [MediaSourceImage]
        do {
            sourceImages =
                params.isEdit
                ? try Self.loadSourceImages(paths: params.sourcePaths, maxCount: constraints.maxSourceImages ?? 4)
                : []
        } catch let inputError as ImageSourceInputError {
            throw SubagentError.invalidArgs(
                message: inputError.description, field: "source_paths",
                expected: "existing local image files under 80 MB each")
        }
        let request = MediaImageGenerationRequest(
            target: model.target,
            prompt: params.prompt,
            negativePrompt: params.negativePrompt,
            width: usesPixelDimensions ? params.width.map(IntelMediaToolSupport.clampedDimension) : nil,
            height: usesPixelDimensions ? params.height.map(IntelMediaToolSupport.clampedDimension) : nil,
            aspectRatio: params.aspectRatio ?? constraints.defaultAspectRatio ?? constraints.aspectRatios.first,
            resolution: params.resolution ?? constraints.defaultResolution ?? constraints.resolutions.first,
            quality: constraints.defaultQuality ?? constraints.qualities.first,
            background: params.background ?? constraints.defaultBackground,
            task: params.task,
            thinkingLevel: params.thinkingLevel ?? constraints.defaultThinkingLevel,
            sourceImages: sourceImages,
            steps: params.steps.map { min(50, max(1, $0)) },
            guidance: params.guidance.map { min(20, max(0, $0)) },
            seed: params.seed.flatMap { $0 >= 0 ? $0 : nil },
            count: 1,
            format: .png
        )
        let generate = services.generateImage
        let generated: [GeneratedMedia]
        do {
            generated = try await IntelMediaToolSupport.cancellingOnInterrupt(interrupt) {
                try await generate(request)
            }
        } catch is CancellationError {
            if interrupt.isInterrupted { throw SubagentError.userDenied("User cancelled image generation.") }
            throw CancellationError()
        } catch let error as MediaGenerationError {
            throw SubagentError.executionFailed(
                message: error.localizedDescription, retryable: Self.isRetryable(error))
        } catch {
            throw SubagentError.executionFailed(message: error.localizedDescription, retryable: false)
        }
        guard let first = generated.first else {
            throw SubagentError.executionFailed(
                message: MediaGenerationError.invalidResponse.localizedDescription, retryable: false)
        }
        var payload: [String: Any] = [
            "kind": "generated_media_job",
            "media_type": "image",
            "mode": params.isEdit ? "edit" : "generate",
            "job_id": first.url.deletingPathExtension().lastPathComponent,
            "model": first.modelID,
            "status": "completed",
            "already_displayed": true,
            "display_note": "The image is already shown to the user; do NOT call share_artifact for it.",
            "images": generated.map { ["path": $0.url.path, "url": $0.url.absoluteString] },
        ]
        if let settledCostUSD = first.settledCostUSD {
            payload["settled_cost_usd"] = settledCostUSD
        }
        if let card = await services.promote(
            first, "Image generation result from \(model.displayName)", chatSessionId)
        {
            payload["text"] = card
        }
        return SubagentResult(
            payload: payload, summary: "\(params.isEdit ? "Edited" : "Generated") 1 image with \(resolved.name).")
    }

    // MARK: - Source image loading (edit; upstream `loadSourceImages`)

    static func loadSourceImages(paths: [String], maxCount: Int = 4) throws -> [MediaSourceImage] {
        let trimmed = paths.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        guard !trimmed.isEmpty, trimmed.count <= max(1, maxCount) else {
            throw ImageSourceInputError.invalidSourceCount
        }
        return try trimmed.map { path in
            let url = Self.fileURL(path)
            guard ["png", "jpg", "jpeg", "webp", "heic"].contains(url.pathExtension.lowercased()) else {
                throw ImageSourceInputError.unsupportedExtension(path)
            }
            let values: URLResourceValues
            do {
                values = try url.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey])
            } catch {
                throw ImageSourceInputError.notAFile(path)
            }
            guard values.isRegularFile == true else { throw ImageSourceInputError.notAFile(path) }
            if let size = values.fileSize, size > 80 * 1024 * 1024 { throw ImageSourceInputError.fileTooLarge(path) }
            let data = try Data(contentsOf: url)
            let format = (try? MediaFileValidation.detectImageFormat(data)) ?? .png
            return MediaSourceImage(data: data, mimeType: "image/\(format.rawValue)")
        }
    }

    /// A `file://` link (the chat's saved generated image) or a plain path.
    static func fileURL(_ path: String) -> URL {
        if let url = URL(string: path), url.isFileURL { return url }
        return URL(fileURLWithPath: path)
    }

    private static func isRetryable(_ error: MediaGenerationError) -> Bool {
        switch error {
        case .transport, .queuedJobContinues: return true
        default: return false
        }
    }
}

enum ImageSourceInputError: Error, CustomStringConvertible {
    case invalidSourceCount
    case unsupportedExtension(String)
    case notAFile(String)
    case fileTooLarge(String)

    var description: String {
        switch self {
        case .invalidSourceCount: return "source_paths must contain one to four image paths"
        case .unsupportedExtension(let path): return "unsupported source image extension: \(path)"
        case .notAFile(let path): return "source image path is not a regular file: \(path)"
        case .fileTooLarge(let path): return "source image exceeds 80 MB limit: \(path)"
        }
    }
}
