//
//  ChatLessonsInvite.swift
//  osaurus
//
//  The one newcomer entry point besides Help ▸ Lessons…: a quiet line under
//  the chat empty state's greeting for someone who just finished
//  onboarding and has not opened a lesson yet. Upstream shows a welcome on
//  Home (#3650); Intel has no Home, so this stands in. It never appears for
//  an existing install (`noteFreshInstall` runs only when onboarding
//  completes on a fresh install), never opens the window by itself, and
//  the x puts it away for good.
//
//  A view of its own, so the empty state and the composer observe nothing
//  new.
//

import SwiftUI

struct ChatLessonsInvite: View {
    @Environment(\.theme) private var theme
    @ObservedObject private var store = LessonProgressStore.shared

    var body: some View {
        if store.isNewcomer {
            HStack(spacing: 4) {
                Button {
                    LessonRunner.shared.openWindow()
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "graduationcap")
                            .font(.system(size: 12))
                        Text(localized: "New to Osaurus? Take a short lesson.")
                            .font(theme.font(size: CGFloat(theme.captionSize) + 1, weight: .medium))
                    }
                    .foregroundColor(theme.accentColor)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .pointingHandCursor()
                Button {
                    store.update { $0.freshInstall = false }
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 9, weight: .semibold))
                        .foregroundColor(theme.tertiaryText)
                        .padding(4)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .pointingHandCursor()
                .localizedHelp("Hide this")
            }
            .padding(.top, 2)
        }
    }
}
