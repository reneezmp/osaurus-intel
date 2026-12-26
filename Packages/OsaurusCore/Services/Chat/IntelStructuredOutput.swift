//
//  IntelStructuredOutput.swift
//  osaurus
//
//  `response_format` on the way to a provider. `json_schema` is forwarded to
//  the wires that enforce a schema and refused with a 400 elsewhere, never
//  dropped. Upstream classifies the same in `StructuredOutputCapability` and
//  maps it in `RemoteProviderService`, neither of which Intel compiles.
//

import Foundation

enum IntelStructuredOutput {
    /// The `response_format` to put in a chat-completions body before the
    /// provider adapter maps it (Responses `text.format`, Gemini
    /// `responseJsonSchema`, Anthropic `output_config.format`). Nil sends
    /// nothing. `providerType` is nil for the built-in DeepSeek path.
    static func wireFormat(
        _ format: ResponseFormat?, providerType: RemoteProviderType?, host: String, modelId: String,
        providerLabel: String
    ) throws -> [String: Any]? {
        guard let format else { return nil }
        switch format.type {
        case "json_object":
            // Anthropic has no schema-free mode; Codex gets none either.
            if providerType == .anthropic || providerType == .openAICodex { return nil }
            return ["type": "json_object"]
        case "json_schema":
            let refused =
                providerType == .osaurus || providerType == nil || host.lowercased() == "api.deepseek.com"
                || (providerType == .gemini && IntelGeminiAdapter.isImageCapableModel(modelId))
            guard !refused, let spec = format.json_schema else {
                throw ChatEngine.EngineError(
                    message:
                        "Structured output (json_schema) is not supported by \(providerLabel) with model '\(modelId)'. Use 'json_object', or choose another model.",
                    httpStatus: 400)
            }
            var schema: [String: Any] = [
                "name": spec.name,
                "schema": try JSONSerialization.jsonObject(
                    with: JSONEncoder().encode(spec.schema), options: .fragmentsAllowed),
            ]
            if let description = spec.description { schema["description"] = description }
            if let strict = spec.strict { schema["strict"] = strict }
            return ["type": "json_schema", "json_schema": schema]
        default:
            return nil
        }
    }
}
