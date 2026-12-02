//
//  KeysView.swift
//  osaurus
//
//  Management → Keys (`W-keys-credentials` slice 1). Upstream 1.x has one
//  Keys page over a unified credential store with a migration. This is the
//  Intel adaptation without the migration: a single list over the stores
//  that already hold each key. Every row says what it is and where it is
//  used and whether a value is stored. It never shows or copies a value.
//  Replace and Remove call the same store the owning settings page uses.
//

import SwiftUI

// MARK: - View model

@MainActor
final class KeysViewModel: ObservableObject {
    @Published private(set) var rows: [KeyRow] = []
    @Published private(set) var isLoading = false
    /// Set when the last Replace/Remove did not go through.
    @Published var lastError: String?

    private let snapshot: @MainActor () -> KeysSnapshot
    private let reader: KeysStatusReader
    private let writer: KeysWriter
    private let warmUp: () -> Void

    init(
        snapshot: @escaping @MainActor () -> KeysSnapshot = { KeysSnapshot.live() },
        reader: KeysStatusReader = LiveKeysStatusReader(),
        writer: KeysWriter = LiveKeysWriter(),
        warmUp: @escaping () -> Void = { AgentSecretsKeychain.prewarmAccounts() }
    ) {
        self.warmUp = warmUp
        self.snapshot = snapshot
        self.reader = reader
        self.writer = writer
    }

    /// First load. Agent secret names come from a memo that starts cold and
    /// is filled in the background (it never blocks on the Keychain), so the
    /// list is read once to start the fill and once more after a moment.
    func initialLoad() async {
        warmUp()
        await reload()
        try? await Task.sleep(nanoseconds: 1_500_000_000)
        await reload()
    }

    /// Rebuilds the list. Keychain presence reads run off the main actor.
    func reload() async {
        isLoading = true
        let snap = snapshot()
        let reader = reader
        rows = await Task.detached(priority: .userInitiated) {
            KeysInventory.rows(snapshot: snap, reader: reader)
        }.value
        isLoading = false
    }

    /// Saves a pasted value through the owning store. Empty input is
    /// rejected (use Remove).
    @discardableResult
    func replace(_ row: KeyRow, with value: String) async -> Bool {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, row.ref.canReplace else { return false }
        let ok = writer.replace(row.ref, with: trimmed)
        lastError = ok ? nil : L("The key could not be saved. Try again from its settings page.")
        await reload()
        return ok
    }

    @discardableResult
    func remove(_ row: KeyRow) async -> Bool {
        let ok = writer.remove(row.ref)
        lastError = ok ? nil : L("The key could not be removed. Try again from its settings page.")
        await reload()
        return ok
    }

    /// Opens the settings page that owns `row`.
    func openSettings(for row: KeyRow) {
        let state = ManagementStateManager.shared
        if let id = row.destination.mcpProviderId { state.pendingMCPProviderEditId = id }
        if let id = row.destination.pluginId { state.pendingPluginDetailId = id }
        state.selectedTab = row.destination.tab
    }
}

// MARK: - View

struct KeysView: View {
    @ObservedObject private var themeManager = ThemeManager.shared
    private var theme: ThemeProtocol { themeManager.currentTheme }

    @StateObject private var model = KeysViewModel()
    @State private var hasAppeared = false
    @State private var replacing: KeyRow?
    @State private var removing: KeyRow?

    var body: some View {
        VStack(spacing: 0) {
            ManagerHeaderWithActions(
                title: L("Keys"),
                subtitle: L("Every API key and sign-in Osaurus keeps, in one list")
            ) {
                HeaderSecondaryButton("Refresh", icon: "arrow.clockwise") {
                    Task { await model.reload() }
                }
                .localizedHelp("Refresh the list")
            }
            .managerHeaderEntrance(hasAppeared: hasAppeared)

            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    Text(
                        "Keys stay where they are saved. This page only lists them, shows whether each one is set, and lets you replace or remove it. It never shows or copies a value.",
                        bundle: .module
                    )
                    .font(.system(size: 12))
                    .foregroundColor(theme.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)

                    if let error = model.lastError {
                        Text(error)
                            .font(.system(size: 12, weight: .medium))
                            .foregroundColor(theme.errorColor)
                    }

                    if model.rows.isEmpty {
                        Text(
                            LocalizedStringKey(
                                model.isLoading
                                    ? "Loading keys…"
                                    : "No keys to show yet. Keys appear here once you add a cloud model, tool, plugin or agent that uses one."),
                            bundle: .module
                        )
                        .font(.system(size: 12))
                        .foregroundColor(theme.tertiaryText)
                    }

                    ForEach(KeyGroup.allCases, id: \.rawValue) { group in
                        let groupRows = model.rows.filter { $0.group == group }
                        if !groupRows.isEmpty {
                            SettingsSection(title: group.title, icon: "key.fill") {
                                ForEach(groupRows) { row in
                                    keyRow(row)
                                }
                            }
                        }
                    }
                }
                .padding(.horizontal, 24)
                .padding(.vertical, 24)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .opacity(hasAppeared ? 1 : 0)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(theme.primaryBackground)
        .environment(\.theme, themeManager.currentTheme)
        .task {
            withAnimation(.easeOut(duration: 0.25).delay(0.05)) { hasAppeared = true }
            await model.initialLoad()
        }
        .sheet(item: $replacing) { row in
            ReplaceKeySheet(row: row) { value in
                let ok = await model.replace(row, with: value)
                if ok { replacing = nil }
                return ok
            } onCancel: {
                replacing = nil
            }
            .intelSheetChrome()
        }
        .alert(
            Text("Remove this key?", bundle: .module),
            isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } }),
            presenting: removing
        ) { row in
            Button(role: .destructive) {
                removing = nil
                Task { await model.remove(row) }
            } label: {
                Text("Remove", bundle: .module)
            }
            Button(role: .cancel) {
                removing = nil
            } label: {
                Text("Cancel", bundle: .module)
            }
        } message: { row in
            if row.ref.canReplace {
                Text(
                    "\(row.name) will stop working until you add a key again.",
                    bundle: .module
                )
            } else {
                Text(
                    "\(row.name) will be signed out. You can sign in again on its settings page.",
                    bundle: .module
                )
            }
        }
    }

    private func keyRow(_ row: KeyRow) -> some View {
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(row.name)
                        .font(.system(size: 13, weight: .medium))
                        .foregroundColor(theme.primaryText)
                        .lineLimit(1)
                    Text(row.kind.title)
                        .font(.system(size: 10, weight: .medium))
                        .foregroundColor(theme.secondaryText)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(Capsule().fill(theme.tertiaryBackground))
                    if row.isRequired {
                        Text("Required", bundle: .module)
                            .font(.system(size: 10, weight: .medium))
                            .foregroundColor(theme.warningColor)
                    }
                }
                Text(row.usedIn)
                    .font(.system(size: 11))
                    .foregroundColor(theme.tertiaryText)
                    .lineLimit(1)
            }
            Spacer(minLength: 8)
            statusBadge(row.status)
            if row.ref.canReplace {
                Button {
                    replacing = row
                } label: {
                    Text(LocalizedStringKey(row.status == .set ? "Replace" : "Set"), bundle: .module)
                }
                .buttonStyle(.plain)
                .foregroundColor(theme.accentColor)
                .font(.system(size: 12, weight: .medium))
            }
            if row.status != .missing {
                Button {
                    removing = row
                } label: {
                    Text("Remove", bundle: .module)
                }
                .buttonStyle(.plain)
                .foregroundColor(theme.errorColor)
                .font(.system(size: 12, weight: .medium))
            }
            Button {
                model.openSettings(for: row)
            } label: {
                Text("Open Settings", bundle: .module)
            }
            .buttonStyle(.plain)
            .foregroundColor(theme.secondaryText)
            .font(.system(size: 12, weight: .medium))
        }
        .padding(.vertical, 4)
    }

    private func statusBadge(_ status: KeyStatus) -> some View {
        let (label, color): (String, Color) =
            switch status {
            case .set: (L("Set"), theme.successColor)
            case .missing: (L("Not set"), theme.tertiaryText)
            case .unknown: (L("Unknown"), theme.warningColor)
            }
        return Text(label)
            .font(.system(size: 11, weight: .medium))
            .foregroundColor(color)
    }
}

// MARK: - Replace sheet

private struct ReplaceKeySheet: View {
    @ObservedObject private var themeManager = ThemeManager.shared
    private var theme: ThemeProtocol { themeManager.currentTheme }

    let row: KeyRow
    /// Returns true when the value was stored.
    let onSave: (String) async -> Bool
    let onCancel: () -> Void

    @State private var value = ""
    @State private var saving = false
    @State private var failed = false

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(row.name)
                .font(.system(size: 15, weight: .semibold))
                .foregroundColor(theme.primaryText)
            Text("Paste the new value. It is saved where this key already lives and is never shown again.", bundle: .module)
                .font(.system(size: 12))
                .foregroundColor(theme.secondaryText)
                .fixedSize(horizontal: false, vertical: true)

            SecureField("", text: $value)
                .textFieldStyle(.plain)
                .font(.system(size: 13, design: .monospaced))
                .foregroundColor(theme.primaryText)
                .padding(10)
                .background(RoundedRectangle(cornerRadius: 8).fill(theme.tertiaryBackground))

            if failed {
                Text("The key could not be saved.", bundle: .module)
                    .font(.system(size: 12))
                    .foregroundColor(theme.errorColor)
            }

            HStack {
                Spacer()
                Button(action: onCancel) { Text("Cancel", bundle: .module) }
                    .buttonStyle(.plain)
                    .foregroundColor(theme.secondaryText)
                Button {
                    saving = true
                    Task {
                        let ok = await onSave(value)
                        saving = false
                        failed = !ok
                        if ok { value = "" }
                    }
                } label: {
                    Text("Save", bundle: .module)
                }
                .buttonStyle(.plain)
                .foregroundColor(theme.accentColor)
                .font(.system(size: 13, weight: .semibold))
                .disabled(saving || value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .padding(20)
        .frame(width: 420)
        .background(theme.primaryBackground)
    }
}
