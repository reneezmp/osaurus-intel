//
//  ModelSearchablePicker.swift
//  osaurus
//
//  A model chosen in a settings form (upstream 1.x `ModelSearchablePicker`):
//  the stored model as a field, a searchable list behind it with the unset
//  choice on top. A stored model that is no longer offered shows as
//  "(unavailable)" in the warning tone and stays stored.
//
//  Intel: upstream builds this on its design system's
//  `SettingsSearchablePicker`; here the list is Intel's `ModelPickerView`
//  popover, which draws correctly on Ventura.
//

import SwiftUI

struct ModelSearchablePicker: View {
    /// What the field shows.
    struct FieldState: Equatable {
        let text: String
        let isUnavailable: Bool
    }

    /// The models on offer.
    let items: [ModelPickerItem]
    /// The stored choice by picker id; nil is the unset choice.
    @Binding var selection: String?
    /// The stored model's name, for when no provider offers it.
    var storedName: String? = nil
    /// The nil choice ("Use chat model (default)"). Already localized.
    let noneTitle: String
    /// False until the model list has loaded, so a stored model isn't called
    /// unavailable before anything could be listed.
    let catalogLoaded: Bool
    /// The setting's name, for VoiceOver. Already localized.
    let accessibilityName: String

    @ObservedObject private var themeManager = ThemeManager.shared
    private var theme: ThemeProtocol { themeManager.currentTheme }
    @State private var isPresented = false

    static func fieldState(
        selection: String?, storedName: String?, items: [ModelPickerItem], noneTitle: String, catalogLoaded: Bool
    ) -> FieldState {
        guard let selection else { return FieldState(text: noneTitle, isUnavailable: false) }
        if let item = items.first(where: { $0.id == selection }) {
            return FieldState(text: item.displayName, isUnavailable: false)
        }
        let name = storedName ?? selection
        guard catalogLoaded else { return FieldState(text: name, isUnavailable: false) }
        return FieldState(text: L("\(name) (unavailable)"), isUnavailable: true)
    }

    var body: some View {
        let state = Self.fieldState(
            selection: selection, storedName: storedName, items: items, noneTitle: noneTitle,
            catalogLoaded: catalogLoaded)
        return Button {
            isPresented.toggle()
        } label: {
            HStack(spacing: 8) {
                Image(systemName: state.isUnavailable ? "exclamationmark.triangle.fill" : "cube")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundColor(
                        state.isUnavailable
                            ? theme.warningColor : (selection == nil ? theme.tertiaryText : theme.accentColor))
                Text(verbatim: state.text)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundColor(
                        state.isUnavailable
                            ? theme.warningColor : (selection == nil ? theme.secondaryText : theme.primaryText))
                    .lineLimit(1)
                    .truncationMode(.middle)
                Spacer(minLength: 4)
                Image(systemName: "chevron.up.chevron.down")
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundColor(theme.tertiaryText)
            }
            .padding(.horizontal, 10)
            .frame(width: 250, height: 30)
            .background(
                RoundedRectangle(cornerRadius: 8)
                    .fill(theme.inputBackground)
                    .overlay(RoundedRectangle(cornerRadius: 8).stroke(theme.inputBorder, lineWidth: 1))
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(state.text)
        .accessibilityLabel(Text(verbatim: accessibilityName))
        .accessibilityValue(Text(verbatim: state.text))
        .popover(isPresented: $isPresented, arrowEdge: .bottom) {
            VStack(spacing: 0) {
                noneRow
                Divider()
                ModelPickerView(
                    options: items,
                    selectedModel: $selection,
                    agentId: nil,
                    onDismiss: { isPresented = false }
                )
            }
            .background(theme.primaryBackground)
            .environment(\.theme, theme)
        }
    }

    private var noneRow: some View {
        Button {
            selection = nil
            isPresented = false
        } label: {
            HStack(spacing: 8) {
                Image(systemName: selection == nil ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 14))
                    .foregroundColor(selection == nil ? theme.accentColor : theme.secondaryText.opacity(0.5))
                    .frame(width: 18)
                Text(verbatim: noneTitle)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundColor(theme.primaryText)
                    .lineLimit(1)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .frame(width: 380, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}
