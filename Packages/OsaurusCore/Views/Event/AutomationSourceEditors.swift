//
//  AutomationSourceEditors.swift
//  osaurus
//
//  The "When" part of the automation editor, one editor per kind of trigger.
//

import AppKit
import SwiftUI
import UniformTypeIdentifiers

struct AutomationSourceEditor: View {
    @Environment(\.theme) private var theme
    @Binding var draft: AutomationDraft

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            switch draft.kind {
            case .schedule:
                ScheduleFrequencyEditor(draft: $draft.schedule)
            case .folder:
                folder
            case .rss:
                feed
            case .runFailed:
                hint(L("Runs when another automation fails. It never reacts to its own failures."))
            case .app:
                appEvents
            case .macApp:
                macApp
            }
        }
    }

    private func hint(_ text: String) -> some View {
        Text(verbatim: text)
            .font(.system(size: 11))
            .foregroundColor(theme.tertiaryText)
            .fixedSize(horizontal: false, vertical: true)
    }

    private func labelled<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(verbatim: title)
                .font(.system(size: 11, weight: .medium))
                .foregroundColor(theme.secondaryText)
            content()
        }
    }

    private func toggle(_ title: String, isOn: Binding<Bool>) -> some View {
        Toggle(isOn: isOn) {
            Text(verbatim: title)
                .font(.system(size: 12))
                .foregroundColor(theme.primaryText)
        }
        .toggleStyle(ThemedCheckboxToggleStyle())
    }

    private func membership<Value: Hashable>(_ value: Value, in set: Binding<Set<Value>>) -> Binding<Bool> {
        Binding(
            get: { set.wrappedValue.contains(value) },
            set: { on in
                if on { set.wrappedValue.insert(value) } else { set.wrappedValue.remove(value) }
            })
    }

    // MARK: Folder

    @ViewBuilder private var folder: some View {
        AutomationFolderField(
            path: $draft.folder.path, bookmark: $draft.folder.bookmark,
            accessibilityName: L("Choose the folder to watch"),
            placeholder: L("No folder selected"), panelTitle: L("Choose a Folder to Watch"))
        toggle(L("Include subfolders"), isOn: $draft.folder.recursive)
        labelled(L("Responsiveness")) {
            ThemedMenuPicker(
                selection: $draft.folder.responsiveness,
                options: Responsiveness.allCases.map { ($0, $0.displayName) },
                width: 220)
        }
        hint(draft.folder.responsiveness.displayDescription)
    }

    // MARK: Feed

    @ViewBuilder private var feed: some View {
        labelled(L("Feed address")) {
            AutomationTextField(
                label: L("Feed address"), placeholder: "https://example.com/feed.xml", text: $draft.feed.url,
                icon: "dot.radiowaves.up.forward")
        }
        Stepper(value: $draft.feed.pollMinutes, in: 1...1440, step: 1) {
            Text(verbatim: String(format: L("Check every %d minutes"), draft.feed.pollMinutes))
                .font(.system(size: 12))
                .foregroundColor(theme.primaryText)
        }
        .fixedSize()
        labelled(L("After Osaurus was closed")) {
            ThemedMenuPicker(
                selection: $draft.feed.catchUp,
                options: SourceCatchUpPolicy.allCases.map { ($0, $0.displayName) },
                width: 260)
        }
        Stepper(value: $draft.feed.maxItems, in: RSSSourceConfig.maxItemsPerTickRange) {
            Text(verbatim: String(format: L("At most %d new items per check"), draft.feed.maxItems))
                .font(.system(size: 12))
                .foregroundColor(theme.primaryText)
        }
        .fixedSize()
    }

    // MARK: Osaurus events

    @ViewBuilder private var appEvents: some View {
        ForEach(AppEventReason.allCases) { reason in
            toggle(reason.displayName, isOn: membership(reason, in: $draft.reasons))
        }
    }

    // MARK: Mac app

    @ViewBuilder private var macApp: some View {
        HStack(spacing: 12) {
            Image(systemName: draft.macApp.bundleID.isEmpty ? "app.dashed" : "app.fill")
                .font(.system(size: 16))
                .foregroundColor(theme.accentColor)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: draft.macApp.bundleID.isEmpty ? L("No app chosen") : draft.macApp.name)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundColor(theme.primaryText)
                if !draft.macApp.bundleID.isEmpty {
                    Text(verbatim: draft.macApp.bundleID)
                        .font(.system(size: 10))
                        .foregroundColor(theme.tertiaryText)
                }
            }
            Spacer()
            Button(action: chooseApp) {
                Text("Choose App", bundle: .module)
            }
            .buttonStyle(AutomationSecondaryButtonStyle())
        }
        .padding(10)
        .settingsControlSurface(theme)
        ForEach(MacAppEvent.allCases, id: \.self) { event in
            toggle(event.displayName, isOn: membership(event, in: $draft.macApp.events))
        }
    }

    private func chooseApp() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.allowedContentTypes = [.application]
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        panel.title = L("Choose the App to Watch")
        panel.prompt = L("Select")
        Task { @MainActor in
            guard await panel.beginModal() == .OK, let url = panel.url,
                let bundleID = Bundle(url: url)?.bundleIdentifier
            else { return }
            draft.macApp.bundleID = bundleID
            draft.macApp.name = url.deletingPathExtension().lastPathComponent
        }
    }
}
