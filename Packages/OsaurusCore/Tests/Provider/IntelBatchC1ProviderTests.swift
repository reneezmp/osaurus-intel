//
//  IntelBatchC1ProviderTests.swift
//  osaurusTests
//
//  1.x upstream Batch C1 (docs/UPSTREAM_AUDIT_1X_2026-12-02.md): provider
//  half. Everything here is pure; no test touches the network.
//

import Foundation
import Testing

@testable import OsaurusCore

struct IntelBatchC1ProviderTests {
    // MARK: - #3438 Ollama thinking off via reasoning_effort

    @Test func ollamaReasoningOffUsesReasoningEffortNone() {
        typealias E = ChatEngine
        // Default port, any host.
        #expect(
            E.reasoningOffForm(providerType: .openaiLegacy, host: "127.0.0.1", isOsaurusRouter: false, port: 11434)
                == .reasoningEffortNone)
        // Hosted Ollama.
        #expect(
            E.reasoningOffForm(providerType: .openaiLegacy, host: "ollama.com", isOsaurusRouter: false, port: nil)
                == .reasoningEffortNone)
        // Other self-hosted servers keep chat_template_kwargs.
        #expect(
            E.reasoningOffForm(providerType: .openaiLegacy, host: "127.0.0.1", isOsaurusRouter: false, port: 1234)
                == .templateKwargs)
        #expect(
            E.reasoningOffForm(providerType: .openaiLegacy, host: "gpu-box.local", isOsaurusRouter: false)
                == .templateKwargs)
        // Strict hosted schemas still get nothing, even on 11434.
        #expect(
            E.reasoningOffForm(providerType: .openaiLegacy, host: "api.openai.com", isOsaurusRouter: false, port: 11434)
                == .none)
    }

    @Test func ollamaDetectionMatchesUpstream() {
        #expect(ChatEngine.isOllama(host: "localhost", port: 11434))
        #expect(ChatEngine.isOllama(host: "My-OLLAMA-box", port: 8080))
        #expect(!ChatEngine.isOllama(host: "localhost", port: 8080))
        #expect(!ChatEngine.isOllama(host: "localhost", port: nil))
    }
}
