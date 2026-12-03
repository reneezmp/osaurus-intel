// Copyright © 2026 osaurus.

import Foundation
import LocalAuthentication
import Testing

@testable import OsaurusCore

/// Show and Copy on the Keys page ask for Touch ID or the password first.
/// Every test uses a stub `LAContext` and a fake pasteboard: nothing here
/// reaches `NSPasteboard.general`, the real Keychain or a real prompt.
@Suite("Credential reveal", .serialized)
@MainActor
struct CredentialRevealTests {
    @Test("a refused prompt reveals nothing; one approval covers the next minute")
    func promptGatesReads() async {
        CredentialReveal._resetForTesting()
        defer { CredentialReveal._resetForTesting() }

        let refused = StubContext(allows: false)
        CredentialReveal.makeContext = { refused }
        #expect(await CredentialReveal.read(reason: "show") { "secret" } == nil)
        #expect(refused.prompts == 1)

        let approved = StubContext(allows: true)
        CredentialReveal.makeContext = { approved }
        #expect(await CredentialReveal.read(reason: "show") { "secret" } == "secret")
        #expect(await CredentialReveal.read(reason: "show") { "secret" } == "secret")
        #expect(approved.prompts == 1)
    }

    @Test("no Touch ID or password available reveals nothing")
    func unavailablePolicy() async {
        CredentialReveal._resetForTesting()
        defer { CredentialReveal._resetForTesting() }
        let unavailable = StubContext(allows: true, canEvaluate: false)
        CredentialReveal.makeContext = { unavailable }
        #expect(await CredentialReveal.read(reason: "show") { "secret" } == nil)
        #expect(unavailable.prompts == 0)
    }

    @Test("an account action asks first, and passes only on a Mac with no password")
    func confirmOwner() async {
        CredentialReveal._resetForTesting()
        defer { CredentialReveal._resetForTesting() }
        let refused = StubContext(allows: false)
        CredentialReveal.makeContext = { refused }
        #expect(await CredentialReveal.confirmOwner(reason: "sign out") == false)
        #expect(refused.prompts == 1)

        let noPassword = StubContext(allows: false, canEvaluate: false, unavailable: .passcodeNotSet)
        CredentialReveal.makeContext = { noPassword }
        #expect(await CredentialReveal.confirmOwner(reason: "sign out"))
        #expect(noPassword.prompts == 0)

        let lockedOut = StubContext(allows: false, canEvaluate: false, unavailable: .biometryLockout)
        CredentialReveal.makeContext = { lockedOut }
        #expect(await CredentialReveal.confirmOwner(reason: "sign out") == false)
    }

    @Test("a test process with no stub never reaches a real prompt")
    func defaultContextRefusesInTests() async {
        CredentialReveal._resetForTesting()
        defer { CredentialReveal._resetForTesting() }
        // Only meaningful under the gate, which sets the keychain switch.
        guard KeychainQueryHelpers.disablesKeychainForProcess else { return }
        #expect(await CredentialReveal.authenticate(reason: "x") == false)
        #expect(await CredentialReveal.confirmOwner(reason: "x") == false)
    }

    @Test("copy goes to the injected pasteboard and clears itself if untouched")
    func copyClearsAfterDelay() async throws {
        let board = FakePasteboard()
        CredentialReveal.copy("secret", to: board, clearAfter: .milliseconds(50))
        #expect(board.contents == "secret")
        #expect(board.wroteForThisHostOnly)
        try await Task.sleep(for: .milliseconds(300))
        #expect(board.contents == nil)
    }

    @Test("copy leaves the clipboard alone when something else was copied meanwhile")
    func copyKeepsNewerContents() async throws {
        let board = FakePasteboard()
        CredentialReveal.copy("secret", to: board, clearAfter: .milliseconds(100))
        board.simulateOtherCopy("something else")
        try await Task.sleep(for: .milliseconds(350))
        #expect(board.contents == "something else")
    }

    @Test("constants match upstream")
    func constants() {
        #expect(CredentialReveal.authenticationWindow == 60)
        #expect(CredentialReveal.remaskAfter == .seconds(10))
        #expect(CredentialReveal.clipboardClearAfter == .seconds(60))
    }
}

// MARK: - Keys page: Show, Copy, Replace, Remove

@Suite("Keys page reveal", .serialized)
@MainActor
struct KeysRevealViewModelTests {
    private let providerId = UUID()

    private func makeModel(
        values: [KeyRef: String], allow: Bool = true, board: FakePasteboard = FakePasteboard(),
        remask: Duration = .seconds(10), writer: KeysWriter? = nil, confirm: Bool = true
    ) -> (KeysViewModel, KeysRevealFakeReader, FakePasteboard) {
        let reader = KeysRevealFakeReader(values)
        let snapshot = KeysSnapshot(
            remoteProviders: [.init(id: providerId, name: "Acme", authType: .apiKey)])
        let model = KeysViewModel(
            snapshot: { snapshot }, reader: reader, writer: writer ?? NoopWriter(), warmUp: {},
            valueReader: reader, confirmOwner: { _ in confirm }, authenticate: { _ in allow }, pasteboard: board,
            remaskAfter: remask, clipboardClearAfter: .seconds(60))
        return (model, reader, board)
    }

    @Test("Show reveals after approval and masks again")
    func showAndRemask() async throws {
        let ref = KeyRef.remoteAPIKey(providerId: providerId)
        let (model, _, _) = makeModel(values: [ref: "sk-visible"], remask: .milliseconds(80))
        await model.reload()
        let row = try #require(model.rows.first)
        await model.show(row)
        #expect(model.revealed[row.id] == "sk-visible")
        try await Task.sleep(for: .milliseconds(400))
        #expect(model.revealed[row.id] == nil)
    }

    @Test("a refused prompt shows nothing and copies nothing")
    func refusedShowsNothing() async throws {
        let ref = KeyRef.remoteAPIKey(providerId: providerId)
        let (model, reader, board) = makeModel(values: [ref: "sk-hidden"], allow: false)
        await model.reload()
        let row = try #require(model.rows.first)
        await model.show(row)
        await model.copy(row)
        #expect(model.revealed.isEmpty)
        #expect(board.contents == nil)
        #expect(reader.valueReads == 0)
        #expect(model.lastError != nil)
    }

    @Test("Copy puts the value on the injected pasteboard only")
    func copyUsesInjectedBoard() async throws {
        let ref = KeyRef.remoteAPIKey(providerId: providerId)
        let (model, _, board) = makeModel(values: [ref: "sk-copy"])
        await model.reload()
        let row = try #require(model.rows.first)
        await model.copy(row)
        #expect(board.contents == "sk-copy")
        #expect(model.revealed.isEmpty)
    }

    @Test("sign-ins have nothing to show")
    func signInsAreNotRevealable() {
        #expect(!KeyRef.remoteSignIn(providerId: UUID()).canReveal)
        #expect(!KeyRef.mcpSignIn(providerId: UUID()).canReveal)
        #expect(KeyRef.github.canReveal)
        #expect(KeyRef.mcpEnv(providerId: UUID(), name: "X").canReveal)
    }

    @Test("Replace and Remove ask the owner first and do nothing when refused")
    func replaceRemoveNeedOwner() async throws {
        let ref = KeyRef.remoteAPIKey(providerId: providerId)
        let writer = CountingWriter()
        let (model, _, _) = makeModel(values: [ref: "sk-old"], writer: writer, confirm: false)
        await model.reload()
        let row = try #require(model.rows.first)
        #expect(await model.replace(row, with: "sk-new") == false)
        #expect(await model.remove(row) == false)
        #expect(writer.calls == 0)
        #expect(model.lastError != nil)
    }

    @Test("hideAll clears every shown value")
    func hideAllClears() async throws {
        let ref = KeyRef.remoteAPIKey(providerId: providerId)
        let (model, _, _) = makeModel(values: [ref: "sk-visible"])
        await model.reload()
        let row = try #require(model.rows.first)
        await model.show(row)
        model.hideAll()
        #expect(model.revealed.isEmpty)
    }
}

// MARK: - Fakes

@MainActor
final class FakePasteboard: CredentialPasteboard {
    private(set) var contents: String?
    private(set) var changeCount = 0
    private(set) var wroteForThisHostOnly = false

    func write(_ value: String) {
        contents = value
        changeCount += 1
        wroteForThisHostOnly = true
    }

    func clear() {
        contents = nil
        changeCount += 1
    }

    func simulateOtherCopy(_ value: String) {
        contents = value
        changeCount += 1
    }
}

private final class KeysRevealFakeReader: KeysStatusReader, KeysValueReader, @unchecked Sendable {
    private let lock = NSLock()
    private let values: [KeyRef: String]
    private var reads = 0
    init(_ values: [KeyRef: String]) { self.values = values }
    var valueReads: Int { lock.withLock { reads } }
    func status(of ref: KeyRef) -> KeyStatus { values[ref] == nil ? .missing : .set }
    func agentSecretNames(agentId: UUID) -> [String] { [] }
    func value(of ref: KeyRef) -> String? {
        lock.withLock { reads += 1 }
        return values[ref]
    }
}

@MainActor
private struct NoopWriter: KeysWriter {
    func replace(_ ref: KeyRef, with value: String) -> Bool { true }
    func remove(_ ref: KeyRef) -> Bool { true }
}

@MainActor
private final class CountingWriter: KeysWriter {
    var calls = 0
    func replace(_ ref: KeyRef, with value: String) -> Bool {
        calls += 1
        return true
    }
    func remove(_ ref: KeyRef) -> Bool {
        calls += 1
        return true
    }
}

private final class StubContext: LAContext {
    let allows: Bool
    let canEvaluate: Bool
    let unavailable: LAError.Code?
    private(set) var prompts = 0

    init(allows: Bool, canEvaluate: Bool = true, unavailable: LAError.Code? = nil) {
        self.allows = allows
        self.canEvaluate = canEvaluate
        self.unavailable = unavailable
        super.init()
    }

    override func canEvaluatePolicy(_ policy: LAPolicy, error: NSErrorPointer) -> Bool {
        if !canEvaluate, let unavailable {
            error?.pointee = NSError(domain: LAErrorDomain, code: unavailable.rawValue)
        }
        return canEvaluate
    }

    override func evaluatePolicy(
        _ policy: LAPolicy, localizedReason: String, reply: @escaping (Bool, Error?) -> Void
    ) {
        prompts += 1
        reply(allows, allows ? nil : LAError(.userCancel))
    }
}
