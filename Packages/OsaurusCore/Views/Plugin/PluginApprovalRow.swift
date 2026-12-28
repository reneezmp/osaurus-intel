//
//  PluginApprovalRow.swift
//  osaurus
//
//  "Approval Required" with its Approve button. Release builds hold back a
//  plugin until the user approves the installed version
//  (docs/RELEASE_BUILD_INTEL.md). Shown on the plugin's card, its page and
//  the agent's plugin tab, so a waiting plugin never reads as broken.
//

import SwiftUI

struct PluginApprovalRow: View {
    let pluginId: String
    var onApproved: () -> Void = {}

    @Environment(\.theme) private var theme
    @State private var working = false
    @State private var errorMessage: String?

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: "lock.shield.fill")
                .font(.system(size: 20))
                .foregroundColor(theme.warningColor)

            VStack(alignment: .leading, spacing: 2) {
                Text("Approval Required", bundle: .module)
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundColor(theme.primaryText)
                Group {
                    if let errorMessage {
                        Text(verbatim: errorMessage)
                    } else {
                        Text("This plugin needs your approval before it can load.", bundle: .module)
                    }
                }
                .font(.system(size: 12))
                .foregroundColor(theme.secondaryText)
                .fixedSize(horizontal: false, vertical: true)
            }

            Spacer(minLength: 8)

            Button(action: approve) {
                HStack(spacing: 4) {
                    Image(systemName: "checkmark.shield.fill").font(.system(size: 10))
                    Text("Approve", bundle: .module).font(.system(size: 12, weight: .semibold))
                }
                .fixedSize()
                .foregroundColor(theme.action.primary.default.foreground)
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .background(RoundedRectangle(cornerRadius: 6).fill(theme.action.primary.default.background))
            }
            .buttonStyle(PlainButtonStyle())
            .disabled(working)
        }
    }

    private func approve() {
        working = true
        Task {
            defer { working = false }
            do {
                try PluginManager.shared.grantConsent(pluginId: pluginId)
                await PluginManager.shared.loadAll()
                onApproved()
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }
}
