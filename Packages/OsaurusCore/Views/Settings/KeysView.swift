//
//  KeysView.swift
//  osaurus
//
//  Management → Keys (`W-keys-credentials` slice 1). Upstream 1.x has one
//  Keys page over a unified credential store with a migration. This is the
//  Intel adaptation without the migration: a single list over the stores
//  that already hold each key. Every row says what it is and where it is
//  used and whether a value is stored. Show and Copy (slice 2, step 1) read
//  the value only after Touch ID or the login password (`CredentialReveal`).
//  Replace and Remove call the same store the owning settings page uses, and
//  also ask for the owner first.
//

import SwiftUI

// MARK: - View model

@MainActor
final class KeysViewModel: ObservableObject {
    @Published private(set) var rows: [KeyRow] = []
    @Published private(set) var isLoading = false
    /// Set when the last Replace/Remove/Show/Copy did not go through.
    @Published var lastError: String?
    /// Values currently shown, by row id. Cleared again after `remaskAfter`
    /// and whenever the page goes away.
    @Published private(set) var revealed: [String: String] = [:]
    /// The kill switch for the unified credentials store (slice 2).
    @Published private(set) var usesUnifiedStore = UnifiedCredentials.userPreference

    private let snapshot: @MainActor () -> KeysSnapshot
    private let reader: KeysStatusReader
    private let writer: KeysWriter
    private let warmUp: () -> Void
    private let valueReader: KeysValueReader
    private let confirmOwner: @MainActor (String) async -> Bool
    private let authenticate: @MainActor (String) async -> Bool
    private let pasteboard: CredentialPasteboard?
    private let remaskAfter: Duration
    private let clipboardClearAfter: Duration
    private var remaskTasks: [String: Task<Void, Never>] = [:]

    init(
        snapshot: @escaping @MainActor () -> KeysSnapshot = { KeysSnapshot.live() },
        reader: KeysStatusReader = LiveKeysStatusReader(),
        writer: KeysWriter = LiveKeysWriter(),
        warmUp: @escaping () -> Void = { AgentSecretsKeychain.prewarmAccounts() },
        valueReader: KeysValueReader = LiveKeysValueReader(),
        confirmOwner: @escaping @MainActor (String) async -> Bool = { await CredentialReveal.confirmOwner(reason: $0) },
        authenticate: @escaping @MainActor (String) async -> Bool = { await CredentialReveal.authenticate(reason: $0) },
        pasteboard: CredentialPasteboard? = nil,
        remaskAfter: Duration = CredentialReveal.remaskAfter,
        clipboardClearAfter: Duration = CredentialReveal.clipboardClearAfter
    ) {
        self.warmUp = warmUp
        self.snapshot = snapshot
        self.reader = reader
        self.writer = writer
        self.valueReader = valueReader
        self.confirmOwner = confirmOwner
        self.authenticate = authenticate
        self.pasteboard = pasteboard
        self.remaskAfter = remaskAfter
        self.clipboardClearAfter = clipboardClearAfter
    }

    /// Reads one value after the owner approved. Nil when refused or empty.
    private func loadValue(_ row: KeyRow) async -> String? {
        guard row.ref.canReveal else { return nil }
        guard await authenticate(L("Show or copy a saved key")) else {
            lastError = L("Osaurus could not confirm it is you, so the key was not shown.")
            return nil
        }
        let valueReader = valueReader
        let ref = row.ref
        let value = await Task.detached(priority: .userInitiated) { valueReader.value(of: ref) }.value
        if value == nil { lastError = L("This key has no value Osaurus can read right now.") }
        return value
    }

    /// Show: reveals the value in the row for `remaskAfter`.
    func show(_ row: KeyRow) async {
        lastError = nil
        guard let value = await loadValue(row) else { return }
        revealed[row.id] = value
        remaskTasks[row.id]?.cancel()
        let id = row.id
        let delay = remaskAfter
        remaskTasks[id] = Task { [weak self] in
            try? await Task.sleep(for: delay)
            guard !Task.isCancelled else { return }
            self?.hide(id: id)
        }
    }

    /// Turns the unified store on or off. Off only stops reading it; nothing
    /// is deleted. On starts the copy-only import.
    func setUsesUnifiedStore(_ on: Bool) {
        UnifiedCredentials.userPreference = on
        usesUnifiedStore = on
        if on { CredentialMigration.scheduleRun() }
        Task { await reload() }
    }

    func hide(id: String) {
        remaskTasks[id]?.cancel()
        remaskTasks[id] = nil
        revealed[id] = nil
    }

    func hideAll() {
        for task in remaskTasks.values { task.cancel() }
        remaskTasks = [:]
        revealed = [:]
    }

    /// Copy: clipboard for this Mac only, cleared after `clipboardClearAfter`
    /// if nothing else was copied meanwhile.
    func copy(_ row: KeyRow) async {
        lastError = nil
        guard let value = await loadValue(row) else { return }
        CredentialReveal.copy(value, to: pasteboard, clearAfter: clipboardClearAfter)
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
        guard await confirmOwner(L("Replace a saved key")) else {
            lastError = L("Osaurus could not confirm it is you, so the key was not changed.")
            return false
        }
        let ok = writer.replace(row.ref, with: trimmed)
        if ok { hide(id: row.id) }
        lastError = ok ? nil : L("The key could not be saved. Try again from its settings page.")
        await reload()
        return ok
    }

    @discardableResult
    func remove(_ row: KeyRow) async -> Bool {
        guard await confirmOwner(L("Remove a saved key")) else {
            lastError = L("Osaurus could not confirm it is you, so the key was not removed.")
            return false
        }
        hide(id: row.id)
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
                        "Keys stay where they are saved. This page lists them, shows whether each one is set, and lets you show, copy, replace or remove it. Showing or copying a value asks for Touch ID or your password first. A shown value hides again after 10 seconds, and a copied one is cleared from the clipboard after 60 seconds.",
                        bundle: .module
                    )
                    .font(.system(size: 12))
                    .foregroundColor(theme.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)

                    VStack(alignment: .leading, spacing: 4) {
                        Toggle(
                            isOn: Binding(
                                get: { model.usesUnifiedStore }, set: { model.setUsesUnifiedStore($0) })
                        ) {
                            Text("Keep MCP, plugin and agent keys in one store", bundle: .module)
                                .font(.system(size: 12, weight: .medium))
                                .foregroundColor(theme.primaryText)
                        }
                        Text(
                            "Copies those keys into a single Keys store the first time, without changing the original items. Turn it off to read only the original items again; values you changed while it was on stay in the store until you turn it back on.",
                            bundle: .module
                        )
                        .font(.system(size: 11))
                        .foregroundColor(theme.tertiaryText)
                        .fixedSize(horizontal: false, vertical: true)
                    }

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
        .onDisappear { model.hideAll() }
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
            if let value = model.revealed[row.id] {
                Text(value)
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundColor(theme.primaryText)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .textSelection(.enabled)
                    .frame(maxWidth: 220, alignment: .trailing)
            }
            statusBadge(row.status)
            if row.ref.canReveal && row.status == .set {
                Button {
                    if model.revealed[row.id] != nil {
                        model.hide(id: row.id)
                    } else {
                        Task { await model.show(row) }
                    }
                } label: {
                    Text(LocalizedStringKey(model.revealed[row.id] != nil ? "Hide" : "Show"), bundle: .module)
                }
                .buttonStyle(.plain)
                .foregroundColor(theme.secondaryText)
                .font(.system(size: 12, weight: .medium))
                Button {
                    Task { await model.copy(row) }
                } label: {
                    Text("Copy", bundle: .module)
                }
                .buttonStyle(.plain)
                .foregroundColor(theme.secondaryText)
                .font(.system(size: 12, weight: .medium))
            }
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
