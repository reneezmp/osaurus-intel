//
//  IntelImageTool.swift
//  osaurus
//
//  Intel's `image` tool (`W-media-generation`). Upstream's `ImageTool`
//  (NativeImageTools.swift) generates or edits with local MLX bundles and
//  with cloud models through `ImageSubagentKind`; Intel runs the cloud
//  branch of that kind (`Subagent/Kinds/ImageSubagentKind.swift`, stage 6
//  of W-subagents), so this tool runs with the agent's Osaurus Cloud or Venice
//  image model. Upstream's schema minus the local controls (sampler, adapters,
//  batches, previews), which upstream rejects for remote models anyway. It
//  keeps `source_paths` (edit) and `background`/`task`/`thinking_level`: a
//  model that can't honour them gets an error before any billing, instead of
//  a fresh unrelated image (Rosy 92, AH and BB; upstream only sends them to
//  a Gemini provider, which Intel has no media client for).
//

import Foundation

final class ImageTool: OsaurusTool, @unchecked Sendable {
    let name = "image"

    static let toolDescription =
        "Create or edit an image with the user's configured image model. To create, call with a "
        + "`prompt`. To edit an existing image, also pass `source_paths` (one to four local image "
        + "paths from prior results or attachments): that switches the tool into edit mode. The "
        + "result is shown to the user automatically; do NOT call share_artifact on it."

    var description: String { Self.toolDescription }
    var bypassRegistryTimeout: Bool { true }

    let parameters: JSONValue? = .object([
        "type": .string("object"),
        "additionalProperties": .bool(false),
        "properties": .object([
            "prompt": .object([
                "type": .string("string"),
                "description": .string(
                    "What to create, or, when `source_paths` is set, how to transform the source image(s)."),
            ]),
            "source_paths": .object([
                "type": .string("array"),
                "items": .object(["type": .string("string")]),
                "description": .string(
                    "Optional ordered local source image paths from prior results or attachments. "
                        + "Providing this switches the tool into EDIT mode; omit it to generate a new image."),
            ]),
            "model": .object([
                "type": .string("string"),
                "description": .string("Optional configured image model id. Omit to use the default."),
            ]),
            "negative_prompt": .object([
                "type": .string("string"),
                "description": .string("Optional negative prompt."),
            ]),
            "width": .object(["type": .string("integer"), "description": .string("Optional width in pixels.")]),
            "height": .object(["type": .string("integer"), "description": .string("Optional height in pixels.")]),
            "aspect_ratio": .object([
                "type": .string("string"),
                "description": .string("Optional aspect ratio for remote image models (e.g. \"1:1\", \"16:9\")."),
            ]),
            "resolution": .object([
                "type": .string("string"),
                "description": .string("Optional output resolution tier for remote image models (e.g. \"1K\", \"2K\")."),
            ]),
            "background": .object([
                "type": .string("string"),
                "enum": .array([.string("auto"), .string("opaque"), .string("transparent")]),
                "description": .string("Optional background mode for remote image models that support transparency."),
            ]),
            "task": .object([
                "type": .string("string"),
                "enum": .array([.string("generate"), .string("upscale"), .string("svg_layering")]),
                "description": .string("Optional remote image task mode (standard generate, upscale, or layered svg_layering)."),
            ]),
            "thinking_level": .object([
                "type": .string("string"),
                "enum": .array([.string("minimal"), .string("medium"), .string("high")]),
                "description": .string("Optional reasoning effort for remote image models that support thinking."),
            ]),
            "steps": .object(["type": .string("integer"), "description": .string("Optional denoise step count.")]),
            "guidance": .object(["type": .string("number"), "description": .string("Optional guidance scale.")]),
            "seed": .object(["type": .string("integer"), "description": .string("Optional deterministic seed.")]),
        ]),
        "required": .array([.string("prompt")]),
    ])

    init() {}

    func execute(argumentsJSON: String) async throws -> String {
        let argsReq = requireArgumentsDictionary(argumentsJSON, tool: name)
        guard case .value(let args) = argsReq else { return argsReq.failureEnvelope ?? "" }
        let promptReq = requireString(args, "prompt", expected: "non-empty image prompt", tool: name)
        guard case .value(let prompt) = promptReq else { return promptReq.failureEnvelope ?? "" }

        // The switch, model, billing approval and the coordinator call run in
        // `ImageSubagentKind` on the shared subagent host (W-subagents stage 6).
        let params = ImageJobParams(
            prompt: prompt,
            sourcePaths: ArgumentCoercion.stringArray(args["source_paths"])?
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty } ?? [],
            model: IntelMediaToolSupport.optionalString(args["model"]),
            negativePrompt: IntelMediaToolSupport.optionalString(args["negative_prompt"]),
            width: ArgumentCoercion.int(args["width"]),
            height: ArgumentCoercion.int(args["height"]),
            aspectRatio: IntelMediaToolSupport.optionalString(args["aspect_ratio"]),
            resolution: IntelMediaToolSupport.optionalString(args["resolution"]),
            background: IntelMediaToolSupport.optionalString(args["background"]),
            task: IntelMediaToolSupport.optionalString(args["task"]),
            thinkingLevel: IntelMediaToolSupport.optionalString(args["thinking_level"]),
            steps: ArgumentCoercion.int(args["steps"]),
            guidance: IntelMediaToolSupport.optionalDouble(args["guidance"]),
            seed: ArgumentCoercion.int(args["seed"])
        )
        return await SubagentSession.run(
            ImageSubagentKind(params: params, argumentsJSON: argumentsJSON), tool: name)
    }
}
