//
//  FileHistoryRetentionSection.swift
//  osaurus
//
//  Settings card for how long per-chat file change history (the snapshots
//  behind Revert / `file_undo`) is kept. Lives on Privacy → Storage.
//

import SwiftUI

struct FileHistoryRetentionSection: View {
    @ObservedObject private var themeManager = ThemeManager.shared
    private var theme: ThemeProtocol { themeManager.currentTheme }

    @State private var retention: FileHistoryRetention = ChatConfigurationStore.load().fileHistoryRetention
    @State private var storedBytes: Int64?
    @State private var isClearing = false

    static let ageChoices: [Int?] = [nil, 90, 30]
    /// Decimal gigabytes so the menu reads "20 GB", matching how the size
    /// formatter (and Finder) label bytes — `20 << 30` renders as "21.47 GB".
    static let gigabyte: Int64 = 1_000_000_000
    static let sizeChoices: [Int64?] = [nil, 20 * gigabyte, 5 * gigabyte, 1 * gigabyte]

    var body: some View {
        SettingsSection(title: "File History", icon: "clock.arrow.circlepath") {
            VStack(alignment: .leading, spacing: 16) {
                Text(
                    "Every file an agent creates, edits, or deletes is snapshotted so it can be reverted from the chat's File Changes panel. Older history can be cleared automatically; history you remove can no longer be reverted.",
                    bundle: .module
                )
                .font(.system(size: 12))
                .foregroundColor(theme.secondaryText)
                .fixedSize(horizontal: false, vertical: true)

                Text(
                    "Host folders over 256 MB are never mirrored whole; only the files an agent touches are snapshotted.",
                    bundle: .module
                )
                .font(.system(size: 12))
                .foregroundColor(theme.secondaryText)
                .fixedSize(horizontal: false, vertical: true)

                // Themed switch inside `SettingsToggle` (native switches fade on
                // Ventura when the window is inactive).
                SettingsToggle(
                    title: "Save File History",
                    description:
                        "Turn off to stop snapshotting agent file changes and remove cached folder shadows.",
                    anchorId: "storage.fileHistory.enabled",
                    isOn: enabledBinding
                )

                if retention.enabled {
                    SettingsField(
                        label: "Keep File History",
                        hint: "Deleting a chat always deletes its file history.",
                        anchorId: "storage.fileHistory.retention"
                    ) {
                        ThemedMenuPicker(
                            selection: ageBinding,
                            options: Self.ageChoices.map { (value: $0, title: Self.ageLabel($0)) }
                        )
                        .frame(maxWidth: 260, alignment: .leading)
                    }

                    SettingsField(
                        label: "File History Size Limit",
                        hint: usageHint,
                        anchorId: "storage.fileHistory.sizeLimit"
                    ) {
                        ThemedMenuPicker(
                            selection: sizeBinding,
                            options: Self.sizeChoices.map { (value: $0, title: Self.sizeLabel($0)) }
                        )
                        .frame(maxWidth: 260, alignment: .leading)
                    }
                }

                if let storedBytes, storedBytes > 0 {
                    HStack {
                        Button(action: clearHistory) {
                            HStack(spacing: 6) {
                                Image(systemName: "trash")
                                    .font(.system(size: 11))
                                Text(isClearing ? "Clearing..." : "Clear History", bundle: .module)
                                    .font(.system(size: 12, weight: .medium))
                            }
                        }
                        .buttonStyle(SettingsButtonStyle(isDestructive: true))
                        .disabled(isClearing)
                        Spacer(minLength: 0)
                    }
                }
            }
        }
        .task { await refreshUsage() }
        .onReceive(NotificationCenter.default.publisher(for: .fileChangesDidChange)) { _ in
            Task { await refreshUsage() }
        }
    }

    private var usageHint: String {
        let base = L("Past the limit, the oldest changes are cleared first; the most recent change is always kept.")
        guard let storedBytes else { return base }
        let used = ByteCountFormatter.string(fromByteCount: storedBytes, countStyle: .file)
        return base + " " + L("Currently using \(used).")
    }

    private var enabledBinding: Binding<Bool> {
        Binding(
            get: { retention.enabled },
            set: { retention.enabled = $0; save() }
        )
    }

    private func clearHistory() {
        guard !isClearing else { return }
        isClearing = true
        Task {
            _ = await FileChangeJournal.shared.clearAllHistory()
            await refreshUsage()
            isClearing = false
        }
    }

    private var ageBinding: Binding<Int?> {
        Binding(
            get: { retention.maxAgeDays },
            set: { retention.maxAgeDays = $0; save() }
        )
    }

    private var sizeBinding: Binding<Int64?> {
        Binding(
            get: { retention.maxBytes },
            set: { retention.maxBytes = $0; save() }
        )
    }

    private func save() {
        // Intel: `ChatConfiguration` is a class (the shared instance), so
        // the binding is `let`; upstream mutates a value copy.
        let config = ChatConfigurationStore.load()
        config.fileHistoryRetention = retention
        ChatConfigurationStore.save(config)
        let policy = retention
        Task {
            await FileChangeJournal.shared.performMaintenance(policy)
            await refreshUsage()
        }
    }

    private func refreshUsage() async {
        storedBytes = await FileChangeJournal.shared.storedBytes()
    }

    static func ageLabel(_ days: Int?) -> String {
        guard let days else { return L("Until the chat is deleted") }
        return L("For \(days) days")
    }

    static func sizeLabel(_ bytes: Int64?) -> String {
        guard let bytes else { return L("No limit") }
        return ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
    }
}
