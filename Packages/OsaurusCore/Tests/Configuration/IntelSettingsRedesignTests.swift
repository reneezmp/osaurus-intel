//
//  IntelSettingsRedesignTests.swift
//  OsaurusCoreTests
//
//  Upstream #2950 Settings redesign on Intel (docs/SETTINGS_REDESIGN_INTEL.md).
//

import Foundation
import Testing

@testable import OsaurusCore

@Suite("Intel Settings redesign (#2950)")
struct IntelSettingsRedesignTests {
    private static let viewsRoot = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent()  // Configuration
        .deletingLastPathComponent()  // Tests
        .deletingLastPathComponent()  // OsaurusCore
        .appendingPathComponent("Views")

    @Test func generalGroupHasConversationAndNoStorageTab() {
        let general = ManagementSection.general.tabs
        // Approvals leads the group (`W-attention-center`); Settings and Conversation follow.
        #expect(general.first == .approvals)
        #expect(general.dropFirst().first == .settings)
        #expect(general.dropFirst(2).first == .chat)
        #expect(!general.contains(.storage))
        #expect(ManagementTab.chat.label == L("Conversation"))
    }

    /// Upstream Classic lists Sandbox with the developer tools; only Local
    /// Models is unavailable on Intel.
    @Test func sandboxSitsWithDeveloperTools() {
        // Tasks leads the developer tools (`W-task-queue`), as upstream 1.x.
        #expect(ManagementSection.developerTools.tabs == [.tasks, .server, .sandbox, .insights])
        #expect(ManagementSection.unavailable.tabs == [.models])
        #expect(ManagementTab.sandbox.isAvailableOnIntel)
        #expect(SettingsSearchIndex.search("sandbox").contains { $0.id == "sandbox.overview" })
    }

    /// The Claude Code sign-in sheet (Agents > Runtimes since stage 5) paints the theme's surface behind its
    /// theme-coloured title.
    @Test func claudeCodeSheetHasAThemedBackground() throws {
        let source = try String(
            contentsOf: Self.viewsRoot.appendingPathComponent("Settings/AgentRuntimesView.swift"),
            encoding: .utf8)
        let start = try #require(source.range(of: ".sheet(item: $signInRuntime)"))
        let sheet = source[start.lowerBound...].prefix(700)
        #expect(sheet.contains(".background(themeManager.currentTheme.primaryBackground)"))
    }

    /// The Commands page's New / Edit used to open an "Apple Silicon only"
    /// placeholder; step 5 ported upstream's real editor sheet.
    @Test func slashCommandEditorIsTheRealSheet() throws {
        let source = try String(
            contentsOf: Self.viewsRoot.appendingPathComponent("SlashCommand/SlashCommandEditorSheet.swift"),
            encoding: .utf8)
        #expect(!source.contains("AppleSiliconOnlyTab"))
        // The hint is a themed placeholder (Ventura hides the native one).
        #expect(source.contains("Text(verbatim: L(\"/command-name\"))"))
    }

    @Test func voiceTabsResolveTitlesAndOldNames() {
        #expect(VoiceTab.resolved(from: "Transcription") == .transcription)
        #expect(VoiceTab.resolved(from: "Speech To Text") == .speechToText)
        #expect(VoiceTab.resolved(from: "chat voice") == .speechToText)
        #expect(VoiceTab.resolved(from: "wake word") == .vadMode)
        #expect(VoiceTab.resolved(from: "VAD Mode") == .vadMode)
        #expect(VoiceTab.resolved(from: "recognition") == .models)
        #expect(VoiceTab.models.title == L("Recognition"))
        #expect(VoiceTab.resolved(from: "nonsense") == nil)
    }

    /// Conversation writes only its own fields: the General page's hotkey
    /// and Core Model share the same `ChatConfiguration` and must survive.
    @Test func conversationSaveLeavesGeneralFieldsAlone() {
        let chat = ChatConfiguration()
        chat.coreModelProvider = "provider"
        chat.coreModelName = "core"
        chat.defaultModel = "chat-model"
        let form = ChatSettingsView.SaveableFormState(
            systemPrompt: "Be brief.",
            temperature: " 2.5 ",
            maxTokens: "",
            contextLength: "100",
            topP: "0.9",
            maxToolAttempts: "999",
            clipboard: false,
            autoTitles: false,
            followUps: true,
            backfillDescriptions: true,
            memoryEnabled: true
        )
        ChatSettingsView.apply(form, to: chat)

        #expect(chat.coreModelProvider == "provider")
        #expect(chat.coreModelName == "core")
        #expect(chat.defaultModel == "chat-model")
        #expect(chat.systemPrompt == "Be brief.")
        #expect(chat.temperature == 2)  // clamped
        #expect(chat.maxTokens == nil)  // blank = default
        #expect(chat.contextLength == 2048)  // clamped up
        #expect(chat.topPOverride == 0.9)
        #expect(chat.maxToolAttempts == 200)  // clamped to the #3625 ceiling
        #expect(chat.enableClipboardMonitoring == false)
        #expect(chat.autoGenerateChatTitles == false)
        #expect(chat.backfillAgentDescriptions == true)
    }

    @Test func advancedAnchorsCoverTheirSearchEntries() {
        for entry in SettingsSearchIndex.entries where entry.section == "Advanced" {
            switch entry.tab {
            case .settings: #expect(ConfigurationView.advancedAnchorIds.contains(entry.id))
            case .chat: #expect(ChatSettingsView.advancedAnchorIds.contains(entry.id))
            default: break
            }
        }
        #expect(TTSModeSettingsTab.advancedAnchorIds.contains("voice.tts.engine"))
    }

    /// `W-settings-ventura-gaps`: a spacer-like `Color.clear.frame(width:)` with
    /// no height is vertically greedy and made the non-destructive Folder
    /// Tool Permission rows tall on Ventura. Settings rows must pin its height.
    @Test func settingsRowsHaveNoVerticallyGreedyClearSpacer() throws {
        let source = try String(
            contentsOf: Self.viewsRoot.appendingPathComponent("Settings/ChatSettingsView.swift"),
            encoding: .utf8)
        #expect(!source.contains("Color.clear.frame(width: 16)\n"))
        #expect(source.contains("Color.clear.frame(width: 16, height: 1)"))
    }
}
