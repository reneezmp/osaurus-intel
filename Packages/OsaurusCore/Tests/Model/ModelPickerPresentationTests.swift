//
//  ModelPickerPresentationTests.swift
//  osaurusTests
//
//  Upstream #3748: picker presentation state lives in an observed
//  `ModelPickerPresentation`, so opening, measuring and refreshing the model
//  picker re-renders only the model chip, not the whole composer (a 2017
//  Core m3 pays for every composer body pass).
//

import Combine
import Foundation
import Testing

@testable import OsaurusCore

@MainActor
struct ModelPickerPresentationTests {
    private static func cardSource() throws -> String {
        let url = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Views/Chat/FloatingInputCard.swift")
        return try String(contentsOf: url, encoding: .utf8)
    }

    @Test func snapshotAndResizePublishOnlyOnChange() {
        let presentation = ModelPickerPresentation()
        var publications = 0
        let subscription = presentation.objectWillChange.sink { _ in publications += 1 }
        defer { subscription.cancel() }

        let items = [ModelPickerItem(id: "fixture/a", displayName: "A", source: .local)]
        presentation.snapshot(items)
        presentation.snapshot(items)
        #expect(publications == 1)
        presentation.resize(CGSize(width: 500, height: 300))
        presentation.resize(CGSize(width: 500, height: 300))
        #expect(publications == 2)
        presentation.isPresented = true
        #expect(publications == 3)
    }

    @Test func composerHoldsPickerStateWithoutObservingIt() throws {
        let source = try Self.cardSource()
        // The card holds the presentation as plain @State (a reference, never
        // observed) and only the scope observes it.
        #expect(source.contains("@State private var modelPicker = ModelPickerPresentation()"))
        #expect(source.contains("ModelPickerObservationScope(presentation: modelPicker)"))
        // The old per-card picker state and the card-level favorites observer
        // are gone: each would re-evaluate the whole composer.
        #expect(!source.contains("@State private var showModelPicker"))
        #expect(!source.contains("@State private var cachedPickerItems"))
        #expect(!source.contains("@State private var modelPickerCardSize"))
        #expect(!source.contains("@ObservedObject private var chatModelFavorites"))
        // A closed card must not compose the options column.
        #expect(source.contains("optionsControl: isPickerOpen ? modelPickerOptionsControl : nil"))
    }
}
