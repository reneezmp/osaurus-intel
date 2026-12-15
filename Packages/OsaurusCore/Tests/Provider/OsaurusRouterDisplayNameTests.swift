//
//  OsaurusRouterDisplayNameTests.swift
//  osaurusTests
//
//  Port of upstream #3778 test (Intel's router discovery has no
//  `decodeOsaurusRouterModelsDiscovery`, so the models are decoded directly).
//

import Foundation
import Testing

@testable import OsaurusCore

struct OsaurusRouterDisplayNameTests {
    /// The router's `display_name` is the picker name; a blank one falls back
    /// to the id like a router that predates the field.
    @Test func routerModelDisplayName_prefersRouterName() throws {
        let data = Data(
            """
            {"data":[
              {"id":"claude-opus-5-5","display_name":"Claude Opus 5.5","provider":"anthropic","context_length":1000000,"input_micro_per_mtok":"4600000","output_micro_per_mtok":"23000000","input_display":"$4.60/M","output_display":"$23.00/M","stale":false},
              {"id":"bare-model","display_name":"  ","provider":"venice","context_length":8192,"input_micro_per_mtok":"1","output_micro_per_mtok":"1","input_display":"","output_display":"","stale":false},
              {"id":"old-router-model","provider":"venice","context_length":8192,"input_micro_per_mtok":"1","output_micro_per_mtok":"1","input_display":"","output_display":"","stale":false}
            ]}
            """.utf8
        )
        let models = try JSONDecoder().decode(OsaurusRouterModelListResponse.self, from: data).data
        let catalog = Dictionary(uniqueKeysWithValues: models.map { ($0.id, $0) })
        let item = { (id: String) in
            ModelPickerItem.fromOsaurusRouterModel(
                id: "osaurus/\(id)",
                providerName: "Osaurus",
                providerId: UUID(),
                metadata: catalog[id]!
            )
        }
        #expect(catalog["claude-opus-5-5"]?.displayName == "Claude Opus 5.5")
        #expect(item("claude-opus-5-5").displayName == "Claude Opus 5.5")
        #expect(item("claude-opus-5-5").id == "osaurus/claude-opus-5-5")
        #expect(item("bare-model").displayName == "bare-model")
        #expect(item("old-router-model").displayName == "old-router-model")
    }
}
