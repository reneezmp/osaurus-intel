//
//  SettingsSearchResultsView.swift
//  osaurus
//
//  Cross-tab results for the settings sidebar search (upstream #49). Replaces
//  the tab content while the search field has a query, listing matching
//  settings from every tab grouped by tab. Selecting a result navigates to its
//  tab and, for General-page settings, scrolls to and glows the control.
//

import SwiftUI

struct SettingsSearchResultsView: View {
    let query: String
    let onSelect: (SettingsSearchEntry) -> Void

    @Environment(\.theme) private var theme

    private typealias TabGroup = (tab: ManagementTab, entries: [SettingsSearchEntry])

    /// Results grouped by tab, tabs ordered by their first (best-ranked) hit.
    private func grouped(_ results: [SettingsSearchEntry]) -> [TabGroup] {
        var order: [ManagementTab] = []
        var byTab: [ManagementTab: [SettingsSearchEntry]] = [:]
        for entry in results {
            if byTab[entry.tab] == nil { order.append(entry.tab) }
            byTab[entry.tab, default: []].append(entry)
        }
        return order.map { ($0, byTab[$0] ?? []) }
    }

    var body: some View {
        // The ranked search includes a typo pass (upstream #3366), so it runs
        // once per render, not once per use.
        let results = SettingsSearchIndex.search(query)
        return VStack(alignment: .leading, spacing: 0) {
            header(count: results.count)
            if results.isEmpty {
                emptyState
            } else {
                resultsList(grouped(results))
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private func header(count: Int) -> some View {
        ManagerHeaderIdentity(
            title: "Search Results",
            subtitle: count == 1
                ? L("1 setting matches \"\(query)\"")
                : L("\(count) settings match \"\(query)\""),
            count: nil)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, MainPageLayout.pageInset)
            .padding(.top, 28)
            .padding(.bottom, 16)
            .settingsPageColumn()
    }

    private func resultsList(_ groups: [TabGroup]) -> some View {
        ScrollView {
            // Lazy and flat: one letter matches most settings, and building
            // every row at once held up the typing on Rosy (2026-12-27).
            LazyVStack(alignment: .leading, spacing: 6) {
                ForEach(groups, id: \.tab) { group in
                    groupHeader(group.tab)
                        .padding(.top, group.tab == groups.first?.tab ? 0 : 14)
                    ForEach(group.entries) { entry in
                        resultRow(entry)
                    }
                }
            }
            .padding(.horizontal, MainPageLayout.pageInset)
            .padding(.bottom, 24)
            .settingsPageColumn()
        }
    }

    private func groupHeader(_ tab: ManagementTab) -> some View {
        HStack(spacing: 6) {
            Image(systemName: tab.icon)
                .font(.system(size: 12, weight: .medium))
                .foregroundColor(theme.accentColor)
            Text(tab.label)
                .font(.system(size: 12, weight: .medium))
                .foregroundColor(theme.secondaryText)
        }
        .padding(.bottom, 2)
    }

    private func resultRow(_ entry: SettingsSearchEntry) -> some View {
        Button {
            onSelect(entry)
        } label: {
            HStack(spacing: 8) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(LocalizedStringKey(entry.title), bundle: .module)
                        .font(.system(size: 13, weight: .medium))
                        .foregroundColor(theme.primaryText)
                    if !entry.section.isEmpty {
                        Text(LocalizedStringKey(entry.section), bundle: .module)
                            .font(.system(size: 11))
                            .foregroundColor(theme.tertiaryText)
                    }
                    if let note = entry.disambiguation {
                        Text(LocalizedStringKey(note), bundle: .module)
                            .font(.system(size: 11))
                            .foregroundColor(theme.tertiaryText)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                Spacer(minLength: 8)
                Image(systemName: "chevron.right")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundColor(theme.tertiaryText)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .settingsCardSurface(theme)
            .contentShape(RoundedRectangle(cornerRadius: 10))
        }
        .buttonStyle(.plain)
        .pointingHandCursor()
    }

    private var emptyState: some View {
        VStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 26))
                .foregroundColor(theme.tertiaryText)
            Text("No settings match \"\(query)\"", bundle: .module)
                .font(.system(size: 14, weight: .medium))
                .foregroundColor(theme.secondaryText)
                .multilineTextAlignment(.center)
            Text("Try a different term, like \u{201C}hotkey\u{201D} or \u{201C}spelling\u{201D}.", bundle: .module)
                .font(.system(size: 12))
                .foregroundColor(theme.tertiaryText)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(24)
    }
}
