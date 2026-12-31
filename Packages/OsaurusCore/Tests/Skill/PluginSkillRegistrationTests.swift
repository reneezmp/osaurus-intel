//
//  PluginSkillRegistrationTests.swift
//  osaurusTests
//
//  Upstream #3969: a plugin's skill is registered once, not on every launch,
//  and never overwrites the user's own skill of the same name.
//

import Foundation
import Testing

@testable import OsaurusCore

@Suite(.serialized)
struct PluginSkillRegistrationTests {
    private static let plugin = "osaurus.fetch"

    /// A plugin's `SKILL.md` without an id, as each launch parses it.
    private static func parsedSkill(_ body: String = "Fetch pages.") throws -> Skill {
        var skill = try Skill.parseAnyFormat(
            from: "---\nname: osaurus-fetch\ndescription: Fetch pages\n---\n\n\(body)\n")
        skill.pluginId = plugin
        return skill
    }

    private static func folders() throws -> [String] {
        try FileManager.default.contentsOfDirectory(atPath: OsaurusPaths.skills().path)
            .filter { $0.hasPrefix("osaurus-fetch") }.sorted()
    }

    private static func installed() async -> [Skill] {
        await SkillStore.loadAll().filter { $0.pluginId == plugin }
    }

    @Test @MainActor
    func keepsItsIdAndFolderAcrossLaunches() async throws {
        try await Self.withTempSkillStorage {
            await SkillManager.shared.registerPluginSkill(try Self.parsedSkill())
            let first = try #require(await Self.installed().first)
            await SkillManager.shared.registerPluginSkill(try Self.parsedSkill("Fetch pages faster."))
            let skills = await Self.installed()
            #expect(skills.map(\.id) == [first.id])
            #expect(skills.first?.instructions.contains("faster") == true)
            #expect(try Self.folders() == ["osaurus-fetch"])
        }
    }

    @Test @MainActor
    func extraCopiesAreRemoved() async throws {
        try await Self.withTempSkillStorage {
            let original = try Self.parsedSkill()
            for skill in [original, try Self.parsedSkill(), try Self.parsedSkill()] {
                await SkillStore.save(skill)
            }
            #expect(try Self.folders() == ["osaurus-fetch", "osaurus-fetch-2", "osaurus-fetch-3"])
            await SkillManager.shared.registerPluginSkill(try Self.parsedSkill())
            #expect(await Self.installed().map(\.id) == [original.id])
            #expect(try Self.folders() == ["osaurus-fetch"])
        }
    }

    @Test @MainActor
    func yourOwnSkillWithTheSameNameIsLeftAlone() async throws {
        try await Self.withTempSkillStorage {
            let mine = await SkillManager.shared.create(name: "osaurus-fetch", instructions: "Mine.")
            await SkillManager.shared.registerPluginSkill(try Self.parsedSkill())
            await SkillManager.shared.registerPluginSkill(try Self.parsedSkill())
            #expect(await SkillStore.load(id: mine.id)?.instructions.contains("Mine.") == true)
            #expect(await Self.installed().count == 1)
            #expect(try Self.folders() == ["osaurus-fetch", "osaurus-fetch-2"])
        }
    }

    private static func withTempSkillStorage(_ body: @MainActor @Sendable () async throws -> Void) async throws {
        try await StoragePathsTestLock.shared.run {
            let root = FileManager.default.temporaryDirectory.appendingPathComponent(
                "osaurus-plugin-skill-\(UUID().uuidString)")
            let previousRoot = OsaurusPaths.overrideRoot
            try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
            OsaurusPaths.overrideRoot = root
            defer {
                OsaurusPaths.overrideRoot = previousRoot
                try? FileManager.default.removeItem(at: root)
            }
            try await body()
        }
    }
}
