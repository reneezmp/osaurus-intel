//
//  MailReadPrivacyTests.swift
//  osaurus / PrivacyFilter Tests
//
//  Ported from upstream #3791 (Intel: the mail tool does not exist here, so
//  the long mail body is a plain message field). Covers whole-field scanning
//  across the old 8,000-character cut and nested PII inside a skipped URL.
//

import Foundation
import Testing

@testable import OsaurusCore

@Suite("Mail read privacy", .serialized)
@MainActor
struct MailReadPrivacyTests {
    private let link = "https://x.example/unsub?email=jane@acme.com"

    private func sandbox() async -> PrivacyStoreSandboxGuard {
        let guard_ = await acquirePrivacyStoreSandbox("MailReadPrivacy")
        var config = PrivacyFilterConfiguration()
        config.enabled = true
        config.aiDetectionEnabled = false
        PrivacyFilterStore.save(config)
        return guard_
    }

    /// A field whose "jane@acme.com" starts so that the old fixed cut fell
    /// just after the "@": neither fragment was an email on its own.
    private func boundaryBody(earlier: String) throws -> String {
        let prefix = "From: \(earlier) "
        let padding = 8_000 - prefix.count - " jane@".count
        let body = prefix + String(repeating: "x", count: padding) + " jane@acme.com end"
        try #require(body.prefix(8_000).hasSuffix(" jane@"))
        return body
    }

    private func send(_ body: String, sid: String = UUID().uuidString) async throws -> [ChatMessage] {
        let (out, _) = try await PrivacyFilterPipeline.applyOutbound(
            messages: [ChatMessage(role: "user", content: body)],
            sessionId: sid, providerId: UUID(), reviewMode: .autoScrub)
        return out
    }

    @Test func scrubbableFieldsAreNotChunked() {
        let body = String(repeating: "a ", count: 20_000)
        #expect([ChatMessage(role: "user", content: body)].scrubbableTexts() == [body])
    }

    @Test func emailAtOldCutIsRedacted() async throws {
        let guard_ = await sandbox()
        defer { guard_.release() }
        let out = try await send(try boundaryBody(earlier: "newsletter-editor@example.com"))
        #expect(out.last?.content?.filter { $0 == "@" }.count == 0)
    }

    @Test func emailStraddlingShiftedCutIsRedacted() async throws {
        let guard_ = await sandbox()
        defer { guard_.release() }
        let out = try await send(try boundaryBody(earlier: "a@acme.com"))
        #expect(out.last?.content?.filter { $0 == "@" }.count == 0)
    }

    @Test func detectNestedEmailInsideURL() {
        let plain = RegexEntityDetector.detect(in: link, ruleset: .allBuiltins())
        #expect(plain.map(\.category) == [.url])
        let nested = RegexEntityDetector.detect(in: link, ruleset: .allBuiltins(), includingNested: true)
        #expect(Set(nested.map(\.category)) == [.url, .email])
    }

    @Test func urlPatternConsumesWholePlaceholder() {
        let text = "https://x.example/unsub?email=[EMAIL_1]&b=2 done"
        let urls = RegexEntityDetector.detect(in: text, ruleset: .allBuiltins()).filter { $0.category == .url }
        #expect(urls.map(\.original) == ["https://x.example/unsub?email=[EMAIL_1]&b=2"])
    }

    @Test func leakCheckSeesNestedEvenWhenOuterIsIgnored() {
        let counts = PrivacyFilterPipeline.scanForLeaks(
            in: [ChatMessage(role: "tool", content: link)], ruleset: .allBuiltins(), ignoreOriginals: [link])
        #expect(counts == [.email: 1])
    }

    @Test func skippedURLStillReviewsNestedEmailAndRespectsSessionSkip() async throws {
        let guard_ = await acquirePrivacyStoreSandbox("MailReadPrivacy-skip")
        defer { guard_.release() }
        var config = PrivacyFilterConfiguration()
        config.enabled = true
        config.aiDetectionEnabled = false
        config.alwaysApproveByDefault = false
        PrivacyFilterStore.save(config)

        let sid = UUID().uuidString
        var sheets = 0
        let token = PrivacyReviewService.shared.registerPresenter { state in
            sheets += 1
            #expect(state.entities.contains { $0.category == .email })
            for entity in state.entities where entity.category == .url {
                state.setApproval(entity, to: false)
            }
            state.confirm()
        }
        defer { PrivacyReviewService.shared.unregisterPresenter(token) }
        let messages = [ChatMessage(role: "user", content: link)]
        for _ in 0 ..< 2 {
            let (out, _) = try await PrivacyFilterPipeline.applyOutbound(
                messages: messages, sessionId: sid, providerId: UUID(), requestSource: .chatUI)
            #expect(out.last?.content?.contains("unsub?email=[EMAIL_") == true)
            #expect(out.last?.content?.contains("jane@acme.com") == false)
        }
        #expect(sheets == 1)
    }

    @Test func randomLongFieldsAgreeWithLeakScan() async throws {
        let guard_ = await sandbox()
        defer { guard_.release() }
        var seed: UInt64 = 0xCB42
        func next(_ bound: Int) -> Int {
            seed = seed &* 6364136223846793005 &+ 1
            return Int((seed >> 32) % UInt64(bound))
        }
        for iteration in 0 ..< 12 {
            let cap = 8_000
            var text = ""
            var expected = Set<String>()
            for window in 1 ... (2 + next(3)) {
                let address = "contact\(window)@example.org"
                expected.insert(address)
                let end = window * cap
                let offset = window.isMultiple(of: 2) ? end - 100 - next(7_600) : end - 1 - next(address.count - 1)
                let filler = ["abc ", "邮件 ", "note\n", "🌳 "][next(4)]
                text += String(repeating: filler, count: (offset - text.count - 1) / filler.count)
                text += String(repeating: " ", count: offset - text.count) + address + " "
            }
            let messages = [ChatMessage(role: "user", content: text)]
            let counts = PrivacyFilterPipeline.scanForLeaks(in: messages, ruleset: .allBuiltins())
            #expect(counts == [.email: expected.count], "iteration \(iteration)")
            let (out, map) = try await PrivacyFilterPipeline.applyOutbound(
                messages: messages, sessionId: UUID().uuidString, providerId: UUID(), reviewMode: .autoScrub)
            let detected = await map?.snapshot().map(\.1) ?? []
            #expect(Set(detected) == expected, "iteration \(iteration)")
            #expect(out.last?.content?.filter { $0 == "@" }.count == 0)
            #expect(PrivacyFilterPipeline.scanForLeaks(in: out, ruleset: .allBuiltins()).isEmpty)
        }
    }
}
