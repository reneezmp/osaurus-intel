import Foundation
import Testing

@testable import OsaurusCore

/// The 2026-11-28 crash: tools registering on other threads while the list was
/// being sorted. The registry is `@MainActor` now (2026-12-02), so every call
/// from these tasks hops to the main actor; the test keeps guarding that
/// concurrent callers neither crash nor leave stale entries behind.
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
                    for name in names { await ToolRegistry.shared.register(StubTool(name: name)) }
                    await ToolRegistry.shared.unregister(names: names)
                }
            }
            for _ in 0 ..< 3 {
                group.addTask {
                    for _ in 0 ..< 300 { _ = await ToolRegistry.shared.listTools() }
                }
            }
        }
        await ToolRegistry.shared.unregister(names: names)
        #expect(!(await ToolRegistry.shared.listTools()).contains { $0.name.hasPrefix("zz_race_stub_") })
    }
}
