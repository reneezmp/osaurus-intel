//
//  IntelImageEditBackgroundTests.swift
//  osaurus
//
//  Rosy build 92, items AH ("edit the previous image" produced an unrelated
//  image, no input image on the approval card) and BB (Background =
//  Transparent had no effect, no background on the approval card), both via
//  Osaurus Cloud with Nano Banana 3. Findings these tests pin:
//
//  - The cloud request body (`POST /v1/media/images/generations`) has NO field
//    for an input image or a background, in Intel and in upstream's final
//    `CloudImageGenerationBody`; only upstream's Gemini client sends them.
//    The captured plain request shows the exact keys.
//  - Intel's `image` tool used to have no `source_paths`/`background` at all,
//    so the model's edit became a plain, billed generation.
//  - Now an edit or a non-auto background is carried into the request and onto
//    the approval card, or refused BEFORE the card and any billing when the
//    model can't honour it (Osaurus Cloud always, others unless their catalog
//    declares it). No real network, keychain or `~/.osaurus`.
//

import Foundation
import Testing

@testable import OsaurusCore

private final class Log: @unchecked Sendable {
    private let lock = NSLock()
    private var _images: [MediaImageGenerationRequest] = []
    private var _approvals: [String] = []
    var images: [MediaImageGenerationRequest] { lock.withLock { _images } }
    var approvals: [String] { lock.withLock { _approvals } }
    func image(_ r: MediaImageGenerationRequest) { lock.withLock { _images.append(r) } }
    func approval(_ a: String) { lock.withLock { _approvals.append(a) } }
}

private func services(
    _ log: Log, models: [MediaModelInfo], approve: Bool = true
) -> IntelMediaKindServices {
    IntelMediaKindServices(
        agentSettings: { agentId, _, _ in
            IntelMediaToolSupport.AgentMediaSettings(
                agentId: agentId, enabled: true, target: nil, permission: .ask)
        },
        imageCandidates: { models },
        videoCandidates: { [] },
        generateImage: { request in
            log.image(request)
            return [
                GeneratedMedia(
                    url: URL(fileURLWithPath: "/tmp/osaurus-fake-\(UUID().uuidString).png"),
                    mimeType: "image/png", modelID: "m", kind: .image)
            ]
        },
        quoteVideo: { _ in MediaVideoQuote(usd: 0) },
        generateVideo: { _, _, _, _ in throw CancellationError() },
        requestApproval: { _, _, args in
            log.approval(args)
            return approve
        },
        promote: { _, _, _ in nil }
    )
}

private func model(
    backend: MediaGenerationBackend, constraints: MediaModelConstraints
) -> MediaModelInfo {
    MediaModelInfo(
        target: MediaModelTarget(backend: backend, modelID: "gemini-nano-banana-3"),
        displayName: "Nano Banana 3", providerName: "Provider", kind: .image,
        constraints: constraints, offline: false)
}

private let capable = MediaModelConstraints(
    backgrounds: ["auto", "opaque", "transparent"], tasks: ["generate", "upscale", "svg_layering"],
    supportsImageEdit: true, maxSourceImages: 14)

private func sourceFile() throws -> URL {
    let url = FileManager.default.temporaryDirectory
        .appendingPathComponent("osaurus-edit-src-\(UUID().uuidString).png")
    try Data([0x89, 0x50, 0x4E, 0x47, 1, 2, 3]).write(to: url)
    return url
}

private func run(_ params: ImageJobParams, args: String, services: IntelMediaKindServices) async -> String {
    await SubagentSession.run(
        ImageSubagentKind(params: params, argumentsJSON: args, chatSessionId: nil, services: services),
        tool: "image")
}

@Suite("Image edit and background (Rosy 92 AH, BB)", .serialized)
struct IntelImageEditBackgroundTests {

    // MARK: The tool offers the arguments

    @Test func toolSchemaOffersEditAndBackground() {
        guard case .object(let schema) = ImageTool().parameters,
            case .object(let props)? = schema["properties"]
        else {
            Issue.record("schema is not an object")
            return
        }
        for key in ["source_paths", "background", "task", "thinking_level", "aspect_ratio", "resolution"] {
            #expect(props[key] != nil, "missing \(key)")
        }
        #expect(ImageTool.toolDescription.contains("source_paths"))
    }

    // MARK: Edit: carried and listed, or refused before billing

    @Test func editCarriesSourceImageAndListsItOnTheApprovalCard() async throws {
        let file = try sourceFile()
        defer { try? FileManager.default.removeItem(at: file) }
        let log = Log()
        let link = file.absoluteString  // a file:// link, as the chat saves it
        let params = ImageJobParams(prompt: "make the apple green", sourcePaths: [link])
        let result = await run(
            params, args: #"{"prompt":"make the apple green","source_paths":["\#(link)"]}"#,
            services: services(log, models: [model(backend: .remoteProvider(UUID()), constraints: capable)]))
        #expect(ToolEnvelope.isSuccess(result))
        #expect(log.images.count == 1)
        #expect(log.images.first?.sourceImages.count == 1)
        #expect(log.images.first?.sourceImages.first?.data == (try Data(contentsOf: file)))
        #expect(result.contains("\"mode\":\"edit\""))
        #expect(log.approvals.count == 1)
        #expect(log.approvals[0].contains("source_paths"))
        #expect(log.approvals[0].contains("\"source_count\":1"))
    }

    @Test func editWithAModelThatDoesNotDeclareEditingIsRefusedBeforeTheCardAndBilling() async throws {
        let file = try sourceFile()
        defer { try? FileManager.default.removeItem(at: file) }
        let log = Log()
        let params = ImageJobParams(prompt: "make the apple green", sourcePaths: [file.path])
        let result = await run(
            params, args: #"{"prompt":"x","source_paths":["\#(file.path)"]}"#,
            services: services(
                log, models: [model(backend: .remoteProvider(UUID()), constraints: MediaModelConstraints())]))
        #expect(!ToolEnvelope.isSuccess(result))
        #expect(result.contains("does not support editing"))
        #expect(log.approvals.isEmpty)
        #expect(log.images.isEmpty)
    }

    @Test func editOnOsaurusCloudIsRefusedEvenIfTheCatalogDeclaresIt() async throws {
        let file = try sourceFile()
        defer { try? FileManager.default.removeItem(at: file) }
        let log = Log()
        let params = ImageJobParams(prompt: "make the apple green", sourcePaths: [file.path])
        let result = await run(
            params, args: #"{"prompt":"x","source_paths":["\#(file.path)"]}"#,
            services: services(log, models: [model(backend: .osaurusCloud, constraints: capable)]))
        #expect(!ToolEnvelope.isSuccess(result))
        #expect(result.contains("Osaurus Cloud"))
        #expect(log.approvals.isEmpty)
        #expect(log.images.isEmpty)
    }

    @Test func missingSourceFileIsAnInvalidArgumentAfterNothingWasBilled() async {
        let log = Log()
        let missing = "/tmp/osaurus-does-not-exist-\(UUID().uuidString).png"
        let params = ImageJobParams(prompt: "x", sourcePaths: [missing])
        let result = await run(
            params, args: #"{"prompt":"x","source_paths":["\#(missing)"]}"#,
            services: services(log, models: [model(backend: .remoteProvider(UUID()), constraints: capable)]))
        #expect(!ToolEnvelope.isSuccess(result))
        #expect(log.images.isEmpty)
    }

    // MARK: Background

    @Test func transparentBackgroundIsInTheRequestAndOnTheCard() async {
        let log = Log()
        let params = ImageJobParams(prompt: "a logo", background: "transparent")
        let result = await run(
            params, args: #"{"prompt":"a logo","background":"transparent"}"#,
            services: services(log, models: [model(backend: .remoteProvider(UUID()), constraints: capable)]))
        #expect(ToolEnvelope.isSuccess(result))
        #expect(log.images.first?.background == "transparent")
        #expect(log.approvals.first?.contains("\"background\":\"transparent\"") == true)
    }

    @Test func transparentBackgroundOnOsaurusCloudIsRefusedBeforeTheCard() async {
        let log = Log()
        let params = ImageJobParams(prompt: "a logo", background: "transparent")
        let result = await run(
            params, args: #"{"prompt":"a logo","background":"transparent"}"#,
            services: services(log, models: [model(backend: .osaurusCloud, constraints: capable)]))
        #expect(!ToolEnvelope.isSuccess(result))
        #expect(result.contains("transparent"))
        #expect(log.approvals.isEmpty)
        #expect(log.images.isEmpty)
    }

    @Test func autoBackgroundStillGeneratesOnOsaurusCloud() async {
        let log = Log()
        let params = ImageJobParams(prompt: "an apple", background: "auto")
        let result = await run(
            params, args: #"{"prompt":"an apple","background":"auto"}"#,
            services: services(log, models: [model(backend: .osaurusCloud, constraints: capable)]))
        #expect(ToolEnvelope.isSuccess(result))
        #expect(log.images.count == 1)
    }

    // MARK: The captured Osaurus Cloud request

    @Test func cloudRequestBodyHasNoInputImageOrBackgroundField() async throws {
        let captured = CloudCapture()
        CloudCaptureProtocol.capture = captured
        defer { CloudCaptureProtocol.capture = nil }
        let (coordinator, jobs) = try await Self.cloudCoordinator()
        defer { try? FileManager.default.removeItem(at: jobs) }

        // Plain generation: the request that reaches the wire.
        let plain = MediaImageGenerationRequest(
            target: MediaModelTarget(backend: .osaurusCloud, modelID: "gemini-nano-banana-3"),
            prompt: "an apple", negativePrompt: nil, width: nil, height: nil,
            aspectRatio: "1:1", resolution: "1K", quality: nil, steps: nil, guidance: nil,
            seed: nil, count: 1, format: .png)
        _ = try? await coordinator.generateImage(plain)
        let body = try #require(captured.bodies.first)
        let keys = Set(try #require(try JSONSerialization.jsonObject(with: body) as? [String: Any]).keys)
        #expect(
            keys.isSubset(of: [
                "idempotency_key", "model", "prompt", "aspect_ratio", "resolution", "count", "format",
            ]))
        #expect(!keys.contains("background"))
        #expect(!keys.contains("image") && !keys.contains("images") && !keys.contains("image_url"))
        #expect(!keys.contains("source_images") && !keys.contains("input_images"))

        // Edit or transparent: refused client-side, no second request.
        var edit = plain
        edit.sourceImages = [MediaSourceImage(data: Data([1, 2, 3]), mimeType: "image/png")]
        await #expect(throws: MediaGenerationError.self) { _ = try await coordinator.generateImage(edit) }
        var transparent = plain
        transparent.background = "transparent"
        await #expect(throws: MediaGenerationError.self) {
            _ = try await coordinator.generateImage(transparent)
        }
        #expect(captured.bodies.count == 1)
    }

    private static func cloudCoordinator() async throws -> (MediaGenerationCoordinator, URL) {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [CloudCaptureProtocol.self]
        let client = OsaurusRouterAPIClient(
            baseURL: URL(string: "https://router.test")!,
            session: URLSession(configuration: config),
            authOverride: { request, _ in request.setValue("0xabc", forHTTPHeaderField: "x-wallet-address") })
        let jobs = FileManager.default.temporaryDirectory
            .appendingPathComponent("osaurus-edit-bg-\(UUID().uuidString).json")
        let coordinator = MediaGenerationCoordinator(
            jobs: MediaJobStore(fileURL: jobs), cloud: OsaurusCloudMediaClient(router: client),
            isRouterEnabled: { true })
        await coordinator.refreshCloudCatalog()
        return (coordinator, jobs)
    }
}

private final class CloudCapture: @unchecked Sendable {
    private let lock = NSLock()
    private var _bodies: [Data] = []
    var bodies: [Data] { lock.withLock { _bodies } }
    func add(_ data: Data) { lock.withLock { _bodies.append(data) } }
}

private final class CloudCaptureProtocol: URLProtocol {
    nonisolated(unsafe) static var capture: CloudCapture?

    // The catalog declares edit + transparent support, so only the client's
    // own guard (not the coordinator's catalog check) can stop them.
    private static let catalog = #"""
        {"version":"1","models":[{"id":"gemini-nano-banana-3","display_name":"Nano Banana 3",
         "operation":"image","offline":false,
         "constraints":{"aspect_ratios":["1:1"],"resolutions":["1K"],
           "backgrounds":["auto","opaque","transparent"],"supports_image_edit":true,"max_source_images":14}}]}
        """#

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        let path = request.url?.path ?? ""
        var data = Data(Self.catalog.utf8)
        if path.hasSuffix("/images/generations") {
            Self.capture?.add(Self.bodyData(request))
            // No image back: the request is captured and nothing is written.
            data = Data(#"{"images":[],"billing":{"exact_cost_micro_usd":"0","usage_id":"u"}}"#.utf8)
        }
        let response = HTTPURLResponse(
            url: request.url!, statusCode: 200, httpVersion: "HTTP/1.1",
            headerFields: ["content-type": "application/json"])!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: data)
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}

    private static func bodyData(_ request: URLRequest) -> Data {
        if let body = request.httpBody { return body }
        guard let stream = request.httpBodyStream else { return Data() }
        stream.open()
        defer { stream.close() }
        var out = Data()
        var buffer = [UInt8](repeating: 0, count: 4096)
        while stream.hasBytesAvailable {
            let n = stream.read(&buffer, maxLength: buffer.count)
            if n <= 0 { break }
            out.append(buffer, count: n)
        }
        return out
    }
}
