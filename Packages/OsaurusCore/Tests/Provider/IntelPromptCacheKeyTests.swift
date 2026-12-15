//
//  IntelPromptCacheKeyTests.swift
//  OsaurusCoreTests
//
//  Upstream #3627: `prompt_cache_key` stays within OpenAI's 64-character
//  limit and the Router's `[A-Za-z0-9._:-]` charset. A long or off-charset
//  session id (worker ids, a client-supplied `session_id`) sends a digest;
//  a chat UUID keeps its key. The Codex payload gets the same guard.
//

import Foundation
import Testing

@testable import OsaurusCore

struct IntelPromptCacheKeyTests {
    private static let allowed = CharacterSet(
        charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789.:-")

    private static func expectWireSafe(_ key: String, _ comment: Comment? = nil) {
        #expect(!key.isEmpty, comment)
        #expect(key.count <= 64, comment)
        #expect(key.unicodeScalars.allSatisfy { allowed.contains($0) }, comment)
    }

    @Test func chatUUIDKeepsItsReadableKey() {
        let id = "6F9619FF-8B86-D011-B42D-00C04FC964FF"
        #expect(ChatEngine.promptCacheKey(forSession: id) == "osaurus-session-" + id)
        Self.expectWireSafe(ChatEngine.promptCacheKey(forSession: id))
    }

    @Test func handoffSessionIdHashesToAStableValidKey() {
        // 65 characters with `_`: with the prefix it is 81, which OpenAI 400s.
        let id = "handoff-configurator_handoff-6F9619FF-8B86-D011-B42D-00C04FC964FF"
        let key = ChatEngine.promptCacheKey(forSession: id)
        Self.expectWireSafe(key)
        #expect(key.hasPrefix("osaurus-session-"))
        #expect(key.count == "osaurus-session-".count + 32)
        #expect(ChatEngine.promptCacheKey(forSession: id) == key)
    }

    @Test func distinctLongSessionIdsGetDistinctKeys() {
        let a = ChatEngine.promptCacheKey(
            forSession: "spawn-6F9619FF-8B86-D011-B42D-00C04FC964FF-0A1B2C3D-4E5F-6071-8293-A4B5C6D7E8F9")
        let b = ChatEngine.promptCacheKey(
            forSession: "spawn-6F9619FF-8B86-D011-B42D-00C04FC964FF-0A1B2C3D-4E5F-6071-8293-A4B5C6D7E8FA")
        Self.expectWireSafe(a)
        Self.expectWireSafe(b)
        #expect(a != b)
    }

    @Test func limitAndCharsetBoundaries() {
        // At the limit: 16-char prefix + 48-char id = 64, sent unchanged.
        let atLimit = String(repeating: "a", count: 48)
        #expect(ChatEngine.promptCacheKey(forSession: atLimit) == "osaurus-session-" + atLimit)
        let overLimit = ChatEngine.promptCacheKey(forSession: atLimit + "a")
        Self.expectWireSafe(overLimit)
        #expect(overLimit != "osaurus-session-" + atLimit + "a")
        // Short but outside the Router's charset.
        let underscored = ChatEngine.promptCacheKey(forSession: "eval_run")
        Self.expectWireSafe(underscored)
        #expect(underscored != "osaurus-session-eval_run")
        let spaced = ChatEngine.promptCacheKey(forSession: "a b/ü")
        Self.expectWireSafe(spaced)
        // An empty id still yields a valid key.
        Self.expectWireSafe(ChatEngine.promptCacheKey(forSession: ""))
    }

    @Test func codexPayloadNeverCarriesAnOverlongPromptCacheKey() throws {
        // Codex sends its UUIDv7 session id bare, as codex-rs does.
        let uuid = "019f4860-9ca3-7000-81e9-08939c58b0fa"
        let messages: [[String: Any]] = [["role": "user", "content": "Hi"]]
        let plain = try IntelCodexResponsesAdapter.makeRequest(
            chatCompletions: ["model": "gpt-5.5", "messages": messages], codexSessionId: uuid)
        #expect(plain["prompt_cache_key"] as? String == uuid)

        for sessionId in [
            "handoff-configurator_handoff-6F9619FF-8B86-D011-B42D-00C04FC964FF",
            "spawn-6F9619FF-8B86-D011-B42D-00C04FC964FF-0A1B2C3D-4E5F-6071-8293-A4B5C6D7E8F9",
        ] {
            let normal = try IntelCodexResponsesAdapter.makeRequest(
                chatCompletions: ["model": "gpt-5.5", "messages": messages], codexSessionId: sessionId)
            let lite = try IntelCodexResponsesAdapter.makeRequest(
                chatCompletions: ["model": "gpt-5.6-luna", "messages": messages],
                responsesLiteSessionId: sessionId)
            for payload in [normal, lite] {
                let key = try #require(payload["prompt_cache_key"] as? String)
                Self.expectWireSafe(key, Comment(rawValue: sessionId))
                #expect(key == ChatEngine.promptCacheKey(forSession: sessionId))
            }
        }
    }
}
