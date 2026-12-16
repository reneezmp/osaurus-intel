//
//  ImageGalleryItemTests.swift
//  osaurusTests
//
//  The full-size image viewer steps through a message's or composer's
//  attachments with the arrow keys (upstream #3775). Only images have a
//  preview, so the gallery must skip every other kind and keep the
//  attachment order. Stepping wraps; arrow keys must not be stolen from a
//  text field or an IME composition.
//

import AppKit
import Foundation
import Testing

@testable import OsaurusCore

struct ImageGalleryItemTests {

    @Test func galleryKeepsImagesInOrderAndSkipsFilesWithoutAPreview() {
        let first = Attachment.image(Data([0x01]))
        let second = Attachment.image(Data([0x02]))
        let third = Attachment.image(Data([0x03]))
        let attachments = [
            first,
            .document(filename: "notes.md", content: "# Notes", fileSize: 7),
            second,
            .audio(Data([0x10]), format: "wav"),
            .pastedContent("pasted text"),
            .video(Data([0x20]), filename: "clip.mov"),
            third,
        ]

        let items = ImageGalleryItem.items(from: attachments)

        #expect(items.map(\.id) == [first, second, third].map(\.id.uuidString))
        #expect(items.map { $0.loadData() } == [Data([0x01]), Data([0x02]), Data([0x03])])
    }

    @Test func galleryIsEmptyWithoutImages() {
        let attachments: [OsaurusCore.Attachment] = [
            .document(filename: "a.txt", content: "a", fileSize: 1),
            .pastedContent("b"),
        ]
        #expect(ImageGalleryItem.items(from: attachments).isEmpty)
    }

    @Test func steppingWrapsAtBothEnds() {
        #expect(ImageGalleryNavigation.step(0, by: -1, count: 3) == 2)
        #expect(ImageGalleryNavigation.step(2, by: 1, count: 3) == 0)
        #expect(ImageGalleryNavigation.step(1, by: 1, count: 3) == 2)
        #expect(ImageGalleryNavigation.step(0, by: 1, count: 0) == 0)
    }

    @Test func arrowKeysMapToStepsOnlyWhenSafe() {
        func offset(
            _ code: UInt16,
            _ mods: NSEvent.ModifierFlags = [],
            count: Int = 3,
            text: Bool = false,
            composing: Bool = false
        ) -> Int? {
            ImageGalleryNavigation.offset(
                keyCode: code,
                modifiers: mods,
                count: count,
                textInputActive: text,
                composing: composing
            )
        }
        #expect(offset(123) == -1)
        #expect(offset(124) == 1)
        #expect(offset(126) == nil)  // up arrow
        #expect(offset(123, [.numericPad, .function]) == -1)  // arrows carry these flags
        #expect(offset(123, .command) == nil)
        #expect(offset(124, .shift) == nil)
        #expect(offset(124, count: 1) == nil)  // a single image does not step
        #expect(offset(124, text: true) == nil)  // a text field keeps its caret keys
        #expect(offset(124, composing: true) == nil)  // IME candidate selection
    }
}
