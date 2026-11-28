//
//  AppleToolOutputSchemaTests.swift
//  OsaurusCoreTests — AppleApps
//
//  Every Apple tool declares the shape of its `result` (#3366). Upstream's
//  half of `ToolOutputSchemaCoverageTests`; the workflow half has no Intel
//  counterpart. No Apple app or permission is touched.
//

import Foundation
import Testing

@testable import OsaurusCore

@Suite("Apple tool output schemas")
struct AppleToolOutputSchemaTests {
    @Test func appleSchemaTableMatchesTheAppleToolNames() {
        let declared = AppleApp.allCases.reduce(into: Set<String>()) { $0.formUnion($1.toolNames) }
        #expect(Set(AppleToolOutputSchemas.byTool.keys) == declared)
    }

    @Test func everyAppleToolPublishesAnOpenObjectSchema() {
        let tools = AppleAppToolCatalog.makeTools()
        #expect(!tools.isEmpty)
        for tool in tools {
            guard case .object(let schema)? = tool.outputSchema else {
                Issue.record("no output schema: \(tool.name)")
                continue
            }
            #expect(schema["type"] == .string("object"), "\(tool.name): result is an object")
            #expect(schema["additionalProperties"] != .bool(false), "\(tool.name): extra fields allowed")
        }
    }
}
