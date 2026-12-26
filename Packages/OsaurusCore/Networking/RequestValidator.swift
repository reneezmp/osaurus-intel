//
//  RequestValidator.swift
//  OsaurusCore
//
//  Pure helper for accepting/rejecting sampler params before they reach
//  the chat engine. Lives in OsaurusCore at module level (not on
//  HTTPHandler) so external packages — notably OsaurusEvalsKit — can
//  exercise it as a regression suite without taking a dependency on
//  the NIO ChannelHandler. The HTTP layer wraps this helper to keep the
//  reject-with-400 logic in one place.
//

import Foundation

public enum RequestValidator {

    /// A `json_schema` request must name its schema and give one (upstream).
    static func responseFormatReason(_ format: ResponseFormat?) -> String? {
        guard let format, format.type == "json_schema" else { return nil }
        guard let payload = format.json_schema else {
            return "response_format.json_schema is required for json_schema output."
        }
        let allowed = CharacterSet(
            charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789_-")
        guard (1 ... 64).contains(payload.name.utf8.count),
            payload.name.unicodeScalars.allSatisfy(allowed.contains)
        else { return "response_format.json_schema.name must be 1-64 letters, digits, '_' or '-'." }
        guard case .object = payload.schema else {
            return "response_format.json_schema.schema must be a JSON object."
        }
        return nil
    }

    /// Reasons we reject a `ChatCompletionRequest` (or its primitive
    /// equivalents) outright with HTTP 400. We only flag the cases our
    /// docs declare unsupported (`n>1`, unknown `response_format` types,
    /// etc.) — any field we silently ignored historically continues to
    /// be ignored here so we don't regress on existing clients.
    ///
    /// Returns `nil` when the request is acceptable; otherwise a
    /// human-readable explanation suitable for the 400 body.
    public static func unsupportedSamplerReason(
        n: Int?,
        responseFormatType: String?,
        logprobs: Bool? = nil,
        topLogprobs: Int? = nil
    ) -> String? {
        if let n, n > 1 {
            return "Parameter 'n' > 1 is not supported. Submit one request per completion."
        }
        if let type = responseFormatType {
            switch type {
            case "json_object", "json_schema", "text":
                break  // supported / no-op
            default:
                return
                    "response_format type '\(type)' is not supported. Use 'json_object' or 'json_schema'."
            }
        }
        // Neither local MLX decode nor the remote provider proxy surfaces
        // token log-probabilities; reject explicitly instead of returning a
        // response that silently lacks the requested field.
        if logprobs == true {
            return "Parameter 'logprobs' is not supported."
        }
        if let topLogprobs, topLogprobs > 0 {
            return "Parameter 'top_logprobs' is not supported."
        }
        return nil
    }
}
