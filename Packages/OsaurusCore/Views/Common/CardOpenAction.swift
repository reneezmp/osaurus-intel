//
//  CardOpenAction.swift
//  osaurus
//
//  A card that opens something when clicked and has controls of its own
//  inside. As one big `Button`, assistive apps saw a single element and could
//  not reach the menu or buttons inside it. Here the card is a group: its
//  controls stay separate and the title is the button that opens it.
//

import SwiftUI

extension View {
    /// Opens on a click anywhere outside the card's own controls.
    func opensCard(_ action: @escaping () -> Void) -> some View {
        contentShape(Rectangle())
            .onTapGesture(perform: action)
            .accessibilityElement(children: .contain)
    }

    /// Marks the card's title as the button that opens it.
    func cardTitleButton(_ action: @escaping () -> Void) -> some View {
        accessibilityAddTraits(.isButton)
            .accessibilityAction(.default, action)
    }
}
