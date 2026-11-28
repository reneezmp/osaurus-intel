import Foundation
import Testing

@testable import OsaurusCore

/// The 2026-11-28 crash: tools registering on other threads while the list was
/// being sorted.
@Suite("Intel tool registry concurrency", .serialized)
struct IntelToolRegistryConcurrencyTests {
    private struct StubTool: OsaurusTool {
        let name: String
        var description: String { "stress stub" }
        var parameters: JSONValue? { nil }
        func execute(argumentsJSON: String) async throws -> String { "" }
    }

    @Test("Listing while tools register and unregister doesn't crash")
    func listWhileRegistering() async {
        let names = (0 ..< 40).map { "zz_race_stub_\($0)" }
        await withTaskGroup(of: Void.self) { group in
            group.addTask {
                for _ in 0 ..< 60 {
                    for name in names { ToolRegistry.shared.register(StubTool(name: name)) }
                    ToolRegistry.shared.unregister(names: names)
                }
            }
            for _ in 0 ..< 3 {
                group.addTask {
                    for _ in 0 ..< 300 { _ = ToolRegistry.shared.listTools() }
                }
            }
        }
        ToolRegistry.shared.unregister(names: names)
        #expect(!ToolRegistry.shared.listTools().contains { $0.name.hasPrefix("zz_race_stub_") })
    }
}
