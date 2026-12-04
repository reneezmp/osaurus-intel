import Foundation
import Testing

@testable import OsaurusCore

/// Rosy build 84: the plan review cut `generation_settings` off at 80
/// characters before the changed key showed. The plan now lists each key.
@MainActor
struct IntelGenerationSettingsPlanTextTests {

    private func lines(
        _ desired: ConfigField<AgentGenerationSettings>, current: AgentGenerationSettings?
    ) -> [String] {
        var changes: [String] = []
        ConfigPlanner.diffGenerationSettings(desired, current: current, into: &changes)
        return changes
    }

    @Test func newCapShowsAsOneReadableLine() {
        let out = lines(.value(AgentGenerationSettings(contextLengthCap: 4096)), current: nil)
        #expect(out == ["generation_settings.context_length_cap: (unset) -> 4096"])
    }

    @Test func onlyChangedKeysAreListed() {
        let current = AgentGenerationSettings(topK: 40, enableThinking: true)
        let desired = AgentGenerationSettings(topK: 40, enableThinking: false, contextLengthCap: 8192)
        let out = lines(.value(desired), current: current)
        #expect(
            out == [
                "generation_settings.context_length_cap: (unset) -> 8192",
                "generation_settings.enable_thinking: true -> false",
            ])
    }

    @Test func keyMissingFromDocumentShowsCleared() {
        let out = lines(
            .value(AgentGenerationSettings(topK: 20)),
            current: AgentGenerationSettings(topK: 20, seed: 7))
        #expect(out == ["generation_settings.seed: 7 -> (cleared)"])
    }

    @Test func nullClearsEveryKeyAndAbsentOrSameChangesNothing() {
        let current = AgentGenerationSettings(stop: ["END"])
        #expect(lines(.null, current: current) == [#"generation_settings.stop: ["END"] -> (cleared)"#])
        #expect(lines(.absent, current: current).isEmpty)
        #expect(lines(.value(current), current: current).isEmpty)
    }
}
