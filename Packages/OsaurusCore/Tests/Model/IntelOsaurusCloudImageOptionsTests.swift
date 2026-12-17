import Foundation
import Testing

@testable import OsaurusCore

struct IntelOsaurusCloudImageOptionsTests {
    private let nanoBanana3 = "osaurus/gemini-nano-banana-3"

    @Test func cloudRouteHidesBackgroundAndInputImageModes() {
        let direct = ModelProfileRegistry.options(for: nanoBanana3, viaOsaurusCloud: false).map(\.id)
        #expect(direct.contains("imageBackground"))
        #expect(direct.contains("imageTask"))

        let cloud = ModelProfileRegistry.options(for: nanoBanana3, viaOsaurusCloud: true).map(\.id)
        #expect(!cloud.contains("imageBackground"))
        #expect(!cloud.contains("imageTask"))
        // What the request can carry stays.
        #expect(cloud.contains("aspectRatio"))
        #expect(cloud.contains("imageSize"))
    }

    @Test func nonCloudRouteIsUnchanged() {
        let plain = ModelProfileRegistry.options(for: nanoBanana3).map(\.id)
        #expect(ModelProfileRegistry.options(for: nanoBanana3, viaOsaurusCloud: false).map(\.id) == plain)
    }

    @Test func cardPassesTheRouterCheck() throws {
        let url = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Views/Chat/FloatingInputCard.swift")
        let source = try String(contentsOf: url, encoding: .utf8)
        #expect(source.contains("viaOsaurusCloud: IntelCodexCLIModels.isOsaurusRouterModel(model)"))
    }
}

struct IntelModelDisplayNameTests {
    @Test func prefersTheItemsDisplayName() {
        let items = [ModelPickerItem(id: "osaurus/deepseek-v4-1-flash", displayName: "DeepSeek V4.1 Flash", source: .local)]
        #expect(FloatingInputCard.modelDisplayName("osaurus/deepseek-v4-1-flash", in: items) == "DeepSeek V4.1 Flash")
    }

    @Test func fallsBackToTheIdWithoutItsProviderPrefix() {
        #expect(FloatingInputCard.modelDisplayName("osaurus/deepseek-v4-1-flash", in: []) == "deepseek-v4-1-flash")
        #expect(FloatingInputCard.modelDisplayName("plain", in: []) == "plain")
    }
}
