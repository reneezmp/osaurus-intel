//
//  KeyboardShortcutsView.swift
//  osaurus
//
//  Help ▸ Keyboard Shortcuts and /help: every app command with its keys,
//  read from `AppShortcut`, plus the keys a field or the window handles.
//
//  Intel fork: ported from upstream #3597, drawn with the same look as the
//  Acknowledgements window (upstream's settings-kit header and rows are not
//  in Intel's design system).
//

import AppKit
import SwiftUI

struct KeyboardShortcutsView: View {
    @ObservedObject private var themeManager = ThemeManager.shared
    private var theme: ThemeProtocol { themeManager.currentTheme }

    @AppStorage(NewChatShortcutSetting.defaultsKey)
    private var cmdNStartsNewChat: Bool = NewChatShortcutSetting.defaultValue
    @State private var query = ""
    @FocusState private var isSearchFocused: Bool

    struct Row: Identifiable, Equatable {
        let id: String
        let title: String
        let keys: String
    }

    struct Group: Identifiable, Equatable {
        let id: String
        let title: String
        let rows: [Row]
    }

    /// The window's sections for a query, in display order: the message
    /// field's keys, then each command category. Pure, so the tests can
    /// check that every catalog command with keys is listed.
    static func groups(cmdNStartsNewChat: Bool, query: String) -> [Group] {
        var groups: [Group] = []
        let messageField = KeyboardShortcutReference.all.filter { $0.section == .messageField }
        groups.append(
            Group(
                id: KeyboardShortcutReference.Section.messageField.rawValue,
                title: KeyboardShortcutReference.Section.messageField.title,
                rows: messageField.map { Row(id: $0.id, title: $0.title, keys: $0.keys) }
            )
        )
        for category in AppShortcut.Category.allCases {
            var rows = AppShortcut.allCases
                .filter { $0.category == category }
                .compactMap { command -> Row? in
                    guard let keys = command.displayString(cmdNStartsNewChat: cmdNStartsNewChat) else {
                        return nil
                    }
                    return Row(id: command.id, title: command.title, keys: keys)
                }
            if category == .tabs {
                rows += KeyboardShortcutReference.all
                    .filter { $0.section == .tabs }
                    .map { Row(id: $0.id, title: $0.title, keys: $0.keys) }
            }
            groups.append(Group(id: category.id, title: category.title, rows: rows))
        }
        let needle = query.trimmingCharacters(in: .whitespaces)
        guard !needle.isEmpty else { return groups }
        return groups.compactMap { group in
            let rows = group.rows.filter {
                $0.title.localizedCaseInsensitiveContains(needle) || $0.keys.contains(needle)
            }
            return rows.isEmpty ? nil : Group(id: group.id, title: group.title, rows: rows)
        }
    }

    var body: some View {
        let groups = Self.groups(cmdNStartsNewChat: cmdNStartsNewChat, query: query)
        VStack(spacing: 0) {
            headerView

            if groups.isEmpty {
                VStack {
                    Spacer()
                    Image(systemName: "keyboard")
                        .font(.system(size: 36))
                        .foregroundColor(theme.tertiaryText)
                    Text("No matching shortcuts", bundle: .module)
                        .font(.system(size: 14, weight: .medium))
                        .foregroundColor(theme.secondaryText)
                        .padding(.top, 8)
                    Spacer()
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 20) {
                        ForEach(groups) { group in
                            groupView(group)
                        }
                    }
                    .padding(24)
                }
            }
        }
        .frame(minWidth: 560, idealWidth: 600, minHeight: 420, idealHeight: 640)
        .background(theme.primaryBackground)
        .environment(\.theme, themeManager.currentTheme)
        .onAppear { isSearchFocused = true }
    }

    // MARK: - Header

    private var headerView: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 4) {
                Text(verbatim: AppShortcut.keyboardShortcuts.title)
                    .font(.system(size: 28, weight: .bold, design: .rounded))
                    .foregroundColor(theme.primaryText)

                Text("Every shortcut is also in the menu bar.", bundle: .module)
                    .font(.system(size: 14))
                    .foregroundColor(theme.secondaryText)
            }

            SidebarSearchField(
                text: $query,
                placeholder: "Search shortcuts",
                isFocused: $isSearchFocused
            )
        }
        .padding(.horizontal, 24)
        .padding(.top, 24)
        .padding(.bottom, 16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(theme.secondaryBackground)
    }

    // MARK: - Sections

    private func groupView(_ group: Group) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(verbatim: group.title)
                .font(.system(size: 13, weight: .semibold))
                .foregroundColor(theme.secondaryText)

            VStack(spacing: 0) {
                ForEach(Array(group.rows.enumerated()), id: \.element.id) { index, row in
                    if index > 0 {
                        Divider().opacity(0.5)
                    }
                    HStack(spacing: 12) {
                        Text(verbatim: row.title)
                            .font(.system(size: 13))
                            .foregroundColor(theme.primaryText)
                        Spacer(minLength: 12)
                        Text(verbatim: row.keys)
                            .font(.system(size: 12, weight: .medium, design: .monospaced))
                            .foregroundColor(theme.secondaryText)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3)
                            .background(
                                RoundedRectangle(cornerRadius: 6)
                                    .fill(theme.tertiaryBackground)
                            )
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 9)
                }
            }
            .background(
                RoundedRectangle(cornerRadius: 10)
                    .fill(theme.secondaryBackground)
            )
        }
    }
}
