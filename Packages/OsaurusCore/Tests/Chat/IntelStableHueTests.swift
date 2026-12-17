import Foundation
import Testing

@testable import OsaurusCore

struct IntelStableHueTests {
    @Test func hueIsFixedForAGivenId() {
        // Pinned values: a change here means every avatar changes colour.
        #expect(StableHue.hash("") == 0xcbf2_9ce4_8422_2325)
        #expect(StableHue.hash("a") == 0xaf63_dc4c_8601_ec8c)
        #expect(StableHue.hue(for: "a") == Double(0xaf63_dc4c_8601_ec8c as UInt64 % 360) / 360.0)
    }

    @Test func hueStaysInRangeAndDiffersByInput() {
        let ids = (0 ..< 50).map { _ in UUID().uuidString }
        for id in ids { #expect((0.0 ..< 1.0).contains(StableHue.hue(for: id))) }
        #expect(Set(ids.map { StableHue.hue(for: $0) }).count > 10)
    }

    @Test func avatarSourcesNoLongerUseHashValue() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        for path in ["Views/Chat/ChatSessionSidebar.swift", "Views/Agent/AgentsView.swift"] {
            let source = try String(contentsOf: root.appendingPathComponent(path), encoding: .utf8)
            #expect(source.contains("StableHue.hue"), "\(path)")
        }
    }
}
