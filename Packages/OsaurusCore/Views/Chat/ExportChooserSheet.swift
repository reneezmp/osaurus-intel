//
//  ExportChooserSheet.swift
//  osaurus
//
//  Two-page chooser presented as themed-alert custom content. Page 1
//  selects the export format; page 2 surfaces opt-in timing and content toggles
//  (defaults remembered across exports via UserDefaults).
//

import SwiftUI

struct ExportChooserSheet: View {
    let session: ChatSessionData
    /// Invoked when the user taps Export on page 2. The caller is
    /// responsible for dismissing the alert and running the export.
    let onExport: (ChatSessionSidebar.ExportFormat, ChatExportOptions) -> Void

    @Environment(\.theme) private var theme
    @State private var page: Page = .format
    @State private var direction: SlideDirection = .forward
    @State private var selectedFormat: ChatSessionSidebar.ExportFormat?
    @State private var options: ChatExportOptions = ChatExportOptions.loadLast()
    @State private var hydrated: ChatSessionExportCoordinator.ExportAvailability?

    private enum Page { case format, options }
    private enum SlideDirection { case forward, backward }

    private let contentWidth: CGFloat = 372
    private var pageHeight: CGFloat { page == .format ? 260 : 380 }

    /// Disable the timing toggles if no turn carries timing data so users
    /// aren't tricked into selecting flags that would produce nothing.
    private var hasTimingData: Bool {
        session.hasAnyTimingData || hydrated?.timing == true
    }

    private var hasThinking: Bool {
        session.hasAnyThinking || hydrated?.thinking == true
    }

    var body: some View {
        ZStack {
            pageBody
                .id(page)
                .transition(slideTransition)
        }
        .frame(width: contentWidth, height: pageHeight, alignment: .top)
        .task(id: session.id) {
            hydrated = nil
            let available = await ChatSessionExportCoordinator.exportAvailability(metadataSession: session)
            guard !Task.isCancelled else { return }
            hydrated = available
        }
    }

    @ViewBuilder
    private var pageBody: some View {
        switch page {
        case .format: formatPage
        case .options: optionsPage
        }
    }

    private func navigate(to next: Page, direction: SlideDirection) {
        self.direction = direction
        withAnimation(.spring(response: 0.5, dampingFraction: 0.85)) {
            page = next
        }
    }

    private var slideTransition: AnyTransition {
        let dx: CGFloat = 32
        let inOffset = direction == .forward ? dx : -dx
        let outOffset = direction == .forward ? -dx : dx
        return .asymmetric(
            insertion: .offset(x: inOffset).combined(with: .opacity),
            removal: .offset(x: outOffset).combined(with: .opacity)
        )
    }

    // MARK: - Page 1: format

    private var formatPage: some View {
        VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 8) {
                Text("Choose a format to export this conversation.", bundle: .module)
                    .font(.system(size: 13))
                    .foregroundColor(theme.secondaryText)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: .infinity)
                    .padding(.bottom, 4)

                formatRow(.markdown, icon: "doc.text", label: "Markdown")
                formatRow(.pdf, icon: "doc.richtext", label: "PDF")
                formatRow(.zip, icon: "doc.zipper", label: "Zip Bundle")
            }

            Spacer(minLength: 0)

            HStack {
                Spacer()
                actionButton(
                    label: "Next",
                    isPrimary: true,
                    isDisabled: selectedFormat == nil
                ) {
                    navigate(to: .options, direction: .forward)
                }
            }
        }
        .frame(width: contentWidth, height: pageHeight)
    }

    private func formatRow(_ format: ChatSessionSidebar.ExportFormat, icon: String, label: LocalizedStringKey)
        -> some View
    {
        let isSelected = selectedFormat == format
        return Button {
            selectedFormat = format
        } label: {
            HStack(spacing: 10) {
                Image(systemName: icon)
                    .font(.system(size: 14))
                    .foregroundColor(isSelected ? theme.accentColor : theme.secondaryText)
                    .frame(width: 18)
                Text(label, bundle: .module)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundColor(theme.primaryText)
                Spacer()
                if isSelected {
                    Image(systemName: "checkmark")
                        .font(.system(size: 11, weight: .bold))
                        .foregroundColor(theme.accentColor)
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(isSelected ? theme.accentColor.opacity(0.12) : theme.tertiaryBackground.opacity(0.4))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .stroke(isSelected ? theme.accentColor.opacity(0.5) : theme.cardBorder, lineWidth: 1)
            )
        }
        .buttonStyle(PlainButtonStyle())
    }

    // MARK: - Page 2: options

    private var optionsPage: some View {
        VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 10) {
                groupCaption("Timing")
                toggleRow("Timestamps", binding: $options.includeTimestamps, isEnabled: hasTimingData)
                toggleRow("Deltas", binding: $options.includeDeltas, isEnabled: hasTimingData)
                toggleRow("Token usage", binding: $options.includeTokenUsage, isEnabled: hasTimingData)
                if !hasTimingData, hydrated == nil {
                    ProgressView().controlSize(.small)
                } else if !hasTimingData {
                    footnote("No timing data captured for this conversation.")
                }

                groupCaption("Content")
                    .padding(.top, 6)
                toggleRow("Thinking", binding: $options.includeThinking, isEnabled: hasThinking)
                if !hasThinking, hydrated != nil {
                    footnote("No thinking captured for this conversation.")
                }
                toggleRow("Diagnostics", binding: $options.includeDiagnostics, isEnabled: true)
            }

            Spacer(minLength: 0)

            HStack {
                actionButton(label: "Back", isPrimary: false, isDisabled: false) {
                    navigate(to: .format, direction: .backward)
                }

                Spacer()

                actionButton(
                    label: "Export",
                    isPrimary: true,
                    isDisabled: selectedFormat == nil
                ) {
                    options.saveAsLast()
                    if let selectedFormat {
                        onExport(selectedFormat, options)
                    }
                }
            }
        }
        .frame(width: contentWidth, height: pageHeight)
    }

    private func groupCaption(_ label: LocalizedStringKey) -> some View {
        Text(label, bundle: .module)
            .font(.system(size: 12, weight: .semibold))
            .foregroundColor(theme.secondaryText)
    }

    private func footnote(_ text: LocalizedStringKey) -> some View {
        Text(text, bundle: .module)
            .font(.system(size: 11))
            .foregroundColor(theme.tertiaryText)
            .padding(.top, 2)
    }

    private func toggleRow(_ label: LocalizedStringKey, binding: Binding<Bool>, isEnabled: Bool) -> some View {
        HStack {
            Text(label, bundle: .module)
                .font(.system(size: 13))
                .foregroundColor(isEnabled ? theme.primaryText : theme.tertiaryText)
            Spacer()
            Toggle("", isOn: binding)
                .labelsHidden()
                .toggleStyle(ThemedSwitchToggleStyle(hidesLabel: true))
                .disabled(!isEnabled)
        }
    }

    // MARK: - Shared button styling

    /// Capsule-style button used for both Next/Export (primary, accent-
    /// filled) and Back (secondary, neutral fill). Keeps the two nav
    /// buttons visually consistent — same shape, same padding, only the
    /// fill / text color differ.
    private func actionButton(
        label: LocalizedStringKey,
        isPrimary: Bool,
        isDisabled: Bool,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Text(label, bundle: .module)
                .font(.system(size: 13, weight: .semibold))
                .foregroundColor(actionTextColor(isPrimary: isPrimary, isDisabled: isDisabled))
                .padding(.horizontal, 18)
                .padding(.vertical, 8)
                .background(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(actionBackground(isPrimary: isPrimary, isDisabled: isDisabled))
                )
        }
        .buttonStyle(PlainButtonStyle())
        .disabled(isDisabled)
    }

    private func actionTextColor(isPrimary: Bool, isDisabled: Bool) -> Color {
        if isDisabled { return theme.tertiaryText }
        if isPrimary { return theme.action.primary.default.foreground }
        return theme.primaryText
    }

    private func actionBackground(isPrimary: Bool, isDisabled: Bool) -> Color {
        if isDisabled { return theme.tertiaryBackground.opacity(0.5) }
        if isPrimary { return theme.action.primary.default.background }
        return theme.tertiaryBackground.opacity(0.8)
    }
}
