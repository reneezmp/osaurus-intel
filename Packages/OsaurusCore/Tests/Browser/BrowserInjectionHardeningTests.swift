//
//  BrowserInjectionHardeningTests.swift
//  OsaurusCore — Native Browser Use
//
//  Upstream #3600 (security slice): a model-supplied `ref` must be `E` + digits
//  before it can reach `evaluateJavaScript`, and every interpolated string is
//  encoded as a JS string literal. Pure checks (no WebKit): the validator, the
//  encoder round-tripped through JavaScriptCore, and the tool boundary refusing
//  malformed refs before the gate or the page is touched.
//

import Foundation
import JavaScriptCore
import Testing

@testable import OsaurusCore

@Suite struct BrowserInjectionHardeningTests {

    static let injectionStrings: [String] = [
        "E1');alert(1);//",
        "E1')+(function(){window.pwned=1})()+('",
        "\"; window.pwned=1; \"",
        "'; window.pwned=1; '",
        "</script><script>window.pwned=1</script>",
        "line1\nline2\r\nline3\ttab",
        "back\\slash and \\' quote",
        "sep\u{2028}ara\u{2029}tors",
        "`${window.pwned=1}`",
        "emoji 😀 and nul \u{0}",
        "",
    ]

    @Test func refValidatorAcceptsOnlyEPlusDigits() {
        for ok in ["E1", "E12", "E0", "E1234"] { #expect(browserIsValidRef(ok), "\(ok)") }
        for bad in [
            "", "E", "e1", "E-1", "E1 ", " E1", "E1a", "E1');alert(1);//", "E1\n", "EE1", "1",
            "E١٢", "E1234567890123", "E1'", "E1\"",
        ] {
            #expect(!browserIsValidRef(bad), "\(bad.debugDescription) must be rejected")
        }
    }

    @Test func jsLiteralRoundTripsThroughJavaScriptCore() throws {
        let context = try #require(JSContext())
        for input in Self.injectionStrings {
            context.evaluateScript("var pwned = undefined;")
            let literal = browserJSLiteral(input)
            // As a whole expression the literal must evaluate to exactly the input.
            let value = context.evaluateScript("(function(){ return \(literal); })()")
            #expect(value?.toString() == input, "round trip failed for \(input.debugDescription)")
            // And as an argument position: nothing else may execute.
            _ = context.evaluateScript("(function(x){ return x; })(\(literal))")
            #expect(context.evaluateScript("typeof pwned")?.toString() == "undefined")
            #expect(context.exception == nil)
        }
    }

    @Test func jsLiteralEscapesJSLineSeparators() {
        let literal = browserJSLiteral("a\u{2028}b\u{2029}c")
        #expect(!literal.contains("\u{2028}"))
        #expect(!literal.contains("\u{2029}"))
        #expect(literal.contains("\\u2028"))
    }

    @MainActor
    @Test func toolBoundaryRefusesMalformedRefsBeforeAnythingRuns() async {
        let confirmations = ConfirmCounter()
        let executor = BrowserToolExecutor(
            agentId: UUID(),
            toolCallId: "inj-\(UUID().uuidString)",
            gate: BrowserGate(policy: .defaultPolicy),
            confirm: { _ in
                confirmations.count += 1
                return true
            }
        )
        let bad = "E1');window.pwned=1;//"
        let badJSON = Self.json(["ref": bad])
        for tool in ["browser_click", "browser_type", "browser_select", "browser_hover", "browser_scroll"] {
            let out = await executor.execute(name: tool, argumentsJSON: badJSON)
            #expect(out.contains("Invalid ref"), "\(tool): \(out)")
        }
        // Inside browser_do the bad step is refused before any step runs.
        let batch: [String: Any] = [
            "actions": [
                ["action": "scroll", "direction": "down"],
                ["action": "click", "ref": bad],
            ]
        ]
        let out = await executor.execute(name: "browser_do", argumentsJSON: Self.json(batch))
        #expect(out.contains("Invalid ref"), "\(out)")
        #expect(out.contains("Action 1"), "\(out)")
        #expect(confirmations.count == 0)
    }

    private static func json(_ object: Any) -> String {
        guard let data = try? JSONSerialization.data(withJSONObject: object),
            let text = String(data: data, encoding: .utf8)
        else { return "{}" }
        return text
    }

    @MainActor
    private final class ConfirmCounter {
        var count = 0
    }
}
