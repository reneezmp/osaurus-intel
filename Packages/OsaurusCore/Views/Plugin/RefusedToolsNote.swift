//
//  RefusedToolsNote.swift
//  osaurus
//
//  Intel: says which of a plugin's or MCP provider's tools were not loaded
//  because Osaurus has a tool with that name. Draws nothing for an empty list.
//

#if OSAURUS_INTEL

    import SwiftUI

    struct RefusedToolsNote: View {
        let names: [String]

        @Environment(\.theme) private var theme

        var body: some View {
            if !names.isEmpty {
                HStack(alignment: .top, spacing: 8) {
                    Image(systemName: "info.circle.fill")
                        .font(.system(size: 13))
                        .foregroundColor(theme.warningColor)
                    Text(message)
                        .font(.system(size: 12))
                        .foregroundColor(theme.secondaryText)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                }
                .padding(10)
                .background(RoundedRectangle(cornerRadius: 8).fill(theme.warningColor.opacity(0.08)))
            }
        }

        private var message: String {
            let list = names.joined(separator: ", ")
            return names.count == 1
                ? L("Not loaded: \(list). Osaurus already has a tool with this name.")
                : L("Not loaded: \(list). Osaurus already has tools with these names.")
        }
    }

#endif
