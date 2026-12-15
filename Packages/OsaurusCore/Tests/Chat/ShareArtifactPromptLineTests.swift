//
//  ShareArtifactPromptLineTests.swift
//  OsaurusCoreTests
//
//  Upstream #3741 prompt lines: deliver files with `share_artifact` rather
//  than markdown links to local paths. The line rides on the `share_artifact`
//  bullet of the agent-loop guidance, so it appears only when that tool is
//  offered.
//

import Foundation
import Testing

@testable import OsaurusCore

struct ShareArtifactPromptLineTests {
    @Test func agentLoopGuidanceTellsTheModelToShareInsteadOfLinkingLocalPaths() {
        #expect(
            SystemPromptTemplates.agentLoopGuidance.contains(
                "Deliver files with `share_artifact` rather than writing markdown links to local paths."))
        #expect(
            SystemPromptTemplates.agentLoopGuidanceCompact.contains(
                "Deliver files via `share_artifact`, not local markdown links."))
        #expect(SystemPromptTemplates.folderShareArtifactLine.contains("instead of writing markdown links to local paths"))
        #expect(SystemPromptTemplates.folderArtifactReminder.contains("Do not write markdown links to local file paths."))
    }

    @Test func theLineIsDroppedWhenShareArtifactIsNotOffered() {
        for compact in [false, true] {
            let without = SystemPromptTemplates.agentLoopGuidance(compact: compact, includeShareArtifact: false)
            #expect(!without.contains("share_artifact"))
            #expect(!without.contains("markdown links"))
            let with = SystemPromptTemplates.agentLoopGuidance(compact: compact, includeShareArtifact: true)
            #expect(with.contains("markdown links"))
        }
    }

    @Test func theComposerAddsTheGuidanceOnlyWithShareArtifactInTheSchema() {
        func guidance(_ tools: Set<String>) -> String? {
            IntelPromptDiscipline.sections(modelId: nil, toolNames: tools, toolsOff: false)
                .first { $0.id == "agentLoopGuidance" }?.text
        }
        #expect(guidance(["todo", "share_artifact"])?.contains("markdown links") == true)
        #expect(guidance(["todo"])?.contains("markdown links") == false)
        #expect(guidance(["file_read"]) == nil)
    }
}
