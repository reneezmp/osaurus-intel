//
//  AgentDetailTabRouteTests.swift
//  OsaurusCoreTests
//
//  Guardrails for agent detail deep-link routing after the database
//  consolidation: the five legacy per-surface tab raws (home / schema /
//  data / views / activity) must keep resolving into the Database
//  workspace with the right section, canonical tab raws must pass
//  through unchanged, and unknown values must be rejected rather than
//  silently landing somewhere.
//

import Foundation
import Testing

@testable import OsaurusCore

struct AgentDetailTabRouteTests {

    @Test func legacyDatabaseRawsMapToWorkspaceSections() {
        let expectations: [(raw: String, section: AgentDatabaseSection)] = [
            ("home", .overview),
            ("schema", .tables),
            ("data", .tables),
            ("views", .savedViews),
            ("activity", .history),
        ]
        for (raw, section) in expectations {
            let route = AgentDetailTabRoute.resolve(raw)
            #expect(route?.tabRawValue == "database", "\(raw) should land on the Database tab")
            #expect(route?.databaseSection == section, "\(raw) should open the \(section) section")
        }
    }

    @Test func canonicalRawsPassThroughWithoutSection() {
        for raw in AgentDetailTabRoute.canonicalTabRawValues {
            let route = AgentDetailTabRoute.resolve(raw)
            #expect(route?.tabRawValue == raw)
            #expect(route?.databaseSection == nil, "\(raw) should not force a database section")
        }
    }

    @Test func unknownRawsAreRejected() {
        #expect(AgentDetailTabRoute.resolve("") == nil)
        #expect(AgentDetailTabRoute.resolve("nonsense") == nil)
        // Legacy names are consumed by the mapping above, so they must not
        // appear in the canonical set (that would shadow the section routing).
        for legacy in ["home", "schema", "data", "views", "activity"] {
            #expect(!AgentDetailTabRoute.canonicalTabRawValues.contains(legacy))
        }
    }

    @Test func databaseIsACanonicalTab() {
        // The consolidated workspace itself must be directly addressable so
        // new callers (agent cards, Configure shortcut) can deep-link to it.
        let route = AgentDetailTabRoute.resolve("database")
        #expect(route == AgentDetailTabRoute(tabRawValue: "database"))
    }

    @Test func abilitiesOverviewIsACanonicalTab() {
        // The Abilities overview (capability cards + startup-context
        // estimate) must be directly addressable for deep links.
        let route = AgentDetailTabRoute.resolve("abilities")
        #expect(route == AgentDetailTabRoute(tabRawValue: "abilities"))
        #expect(route?.databaseSection == nil)
    }

    @Test func channelsIsACanonicalTab() {
        // The per-agent Channels tab (Connections group: replies summary +
        // new-message destinations) must be directly addressable so
        // channel surfaces can deep-link an agent's messaging settings.
        let route = AgentDetailTabRoute.resolve("channels")
        #expect(route == AgentDetailTabRoute(tabRawValue: "channels"))
        #expect(route?.databaseSection == nil)
    }

    @Test func advancedIsACanonicalTab() {
        // Upstream #3697 Advanced tab (Generation Overrides, Danger Zone).
        #expect(AgentDetailTabRoute.resolve("advanced") == AgentDetailTabRoute(tabRawValue: "advanced"))
    }

    @Test func retiredAppearanceTabOpensGeneral() {
        // Older saved links to the Appearance tab resolve to General.
        #expect(!AgentDetailTabRoute.canonicalTabRawValues.contains("customization"))
        #expect(AgentDetailTabRoute.resolve("customization") == AgentDetailTabRoute(tabRawValue: "configure"))
        #expect(AgentDetailTabRoute.resolve("customization")?.databaseSection == nil)
    }

    @Test func everySavedRawStillResolves() {
        let saved = [
            "abilities", "configure", "capabilities", "subagents", "customization", "network",
            "connections", "channels", "sandbox", "automation", "memory", "database",
            "home", "schema", "data", "views", "activity",
        ]
        for raw in saved { #expect(AgentDetailTabRoute.resolve(raw) != nil, "\(raw) must still resolve") }
    }

    @Test func advancedSettingsLandingMatchesOnlyAdvancedAnchors() {
        for anchor in ["agents.generation.overrides", "agents.generation.temperature", "agents.deleteData", "agents.delete"] {
            #expect(AgentAdvancedSettingsLanding.matches(anchor))
        }
        for anchor: String? in [nil, "", "agents.configure", "agents.runtime", "agents.model.locked", "settings.chat.topP"] {
            #expect(!AgentAdvancedSettingsLanding.matches(anchor))
        }
    }

    @Test func advancedSearchEntriesAreIndexed() {
        let ids = Set(SettingsSearchIndex.entries.map(\.id))
        for id in ["agents.generation.overrides", "agents.deleteData", "agents.delete"] {
            #expect(ids.contains(id))
            #expect(AgentAdvancedSettingsLanding.matches(id))
        }
    }
}
