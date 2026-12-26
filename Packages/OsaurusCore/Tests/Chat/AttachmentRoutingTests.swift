//
//  AttachmentRoutingTests.swift
//  osaurusTests
//
//  Which files the composer attaches (#3826): text files with any extension,
//  never binaries, and no model blame for an unsupported type.
//

import Foundation
import Testing
import UniformTypeIdentifiers

@testable import OsaurusCore

@MainActor
struct AttachmentRoutingTests {
    private func file(_ name: String, _ data: Data) throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString)-\(name)")
        try data.write(to: url)
        return url
    }

    private func route(
        _ url: URL, _ capabilities: ModelMediaCapabilities.Capabilities = .textOnly
    ) -> FloatingInputCard.AttachmentRoutingDecision {
        FloatingInputCard.attachmentRoutingDecision(for: url, capabilities: capabilities)
    }

    @Test func textFilesWithUnknownOrMissingExtensionsAreDocuments() throws {
        for name in ["flow.drawio", "Makefile", "schema.graphql", "server.pem", "id_rsa"] {
            let url = try file(name, Data("plain text\n".utf8))
            defer { try? FileManager.default.removeItem(at: url) }
            #expect(route(url) == .document, "\(name)")
            #expect(route(url, .imageOnly) == .document, "\(name)")
        }
    }

    @Test func binariesAreRejectedByTypeNotByModel() throws {
        let url = try file("payload.mybin", Data([0x00, 0x01, 0xFF, 0xFE, 0x42]))
        defer { try? FileManager.default.removeItem(at: url) }
        guard case .reject(_, let message) = route(url, .imageOnly) else {
            Issue.record("binary must be rejected")
            return
        }
        #expect(message == FloatingInputCard.unsupportedFileTypeRejectionMessage(extension: "mybin"))
    }

    @Test func pickerOffersEveryFileLikeDragAndDrop() {
        #expect(FloatingInputCard.pickerAllowedTypes.isEmpty)
        #expect(FloatingInputCard.dropAcceptedTypes(for: .textOnly).contains(.fileURL))
    }
}
