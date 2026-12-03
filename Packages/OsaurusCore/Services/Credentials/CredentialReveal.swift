//
//  CredentialReveal.swift
//  osaurus
//
//  "Show" and "Copy" on the Keys page (`W-keys-credentials` slice 2, step 1;
//  upstream `CredentialReveal`, incl. #3399's `confirmOwner`). Reading a value
//  for a person to see asks for Touch ID or the login password first; runtime
//  reads (MCP, plugins, agents) never go through here and never prompt.
//
//  Intel differences: the pasteboard goes through `CredentialPasteboard` so
//  tests never touch `NSPasteboard.general`, and the default LocalAuthentication
//  context refuses inside a test process (`OSAURUS_DISABLE_KEYCHAIN_FOR_TESTS`)
//  unless a test installs its own stub through `makeContext`.
//

import AppKit
import Foundation
import LocalAuthentication

/// The clipboard, as far as Copy needs it.
@MainActor
public protocol CredentialPasteboard: AnyObject {
    var changeCount: Int { get }
    /// Puts `value` on the clipboard for this Mac only (no Universal Clipboard).
    func write(_ value: String)
    func clear()
}

/// The real pasteboard. Only the app itself constructs this.
@MainActor
final class SystemCredentialPasteboard: CredentialPasteboard {
    private let pasteboard: NSPasteboard
    init(_ pasteboard: NSPasteboard = .general) { self.pasteboard = pasteboard }
    var changeCount: Int { pasteboard.changeCount }
    func write(_ value: String) {
        pasteboard.prepareForNewContents(with: .currentHostOnly)
        pasteboard.setString(value, forType: .string)
    }
    func clear() { pasteboard.clearContents() }
}

@MainActor
enum CredentialReveal {
    /// How long one successful prompt covers further Show / Copy clicks.
    static let authenticationWindow: TimeInterval = 60
    /// A shown value is masked again after this long.
    static let remaskAfter: Duration = .seconds(10)
    /// A copied value is cleared from the clipboard after this long, unless
    /// something else was copied in the meantime.
    static let clipboardClearAfter: Duration = .seconds(60)

    private static var authenticatedAt: Date?
    private static var usesDefaultContext = true

    /// Test seam for the Touch ID / password prompt.
    static var makeContext: () -> LAContext = { LAContext() } {
        didSet { usesDefaultContext = false }
    }

    /// Test seam for the clipboard. Created on first use so a test process
    /// that installs its own never constructs the real one.
    private static var installedPasteboard: CredentialPasteboard?
    static var pasteboard: CredentialPasteboard {
        get {
            if let installedPasteboard { return installedPasteboard }
            let real = SystemCredentialPasteboard()
            installedPasteboard = real
            return real
        }
        set { installedPasteboard = newValue }
    }

    /// A test process with no stub installed must never reach a real prompt.
    private static var refusesRealPrompt: Bool {
        usesDefaultContext && KeychainQueryHelpers.disablesKeychainForProcess
    }

    static func authenticate(reason: String) async -> Bool {
        if let authenticatedAt, Date().timeIntervalSince(authenticatedAt) < authenticationWindow { return true }
        guard !refusesRealPrompt else { return false }
        let context = makeContext()
        var error: NSError?
        guard context.canEvaluatePolicy(.deviceOwnerAuthentication, error: &error) else { return false }
        do {
            let ok = try await context.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: reason)
            if ok { authenticatedAt = Date() }
            return ok
        } catch {
            return false
        }
    }

    /// Like `authenticate`, for account actions (Replace, Remove) that must
    /// stay possible on a Mac with no login password or Touch ID: there it
    /// passes (`passcodeNotSet`), upstream #3399.
    static func confirmOwner(reason: String) async -> Bool {
        guard !refusesRealPrompt else { return false }
        var error: NSError?
        guard makeContext().canEvaluatePolicy(.deviceOwnerAuthentication, error: &error) else {
            return error?.domain == LAErrorDomain && error?.code == LAError.Code.passcodeNotSet.rawValue
        }
        return await authenticate(reason: reason)
    }

    /// Authenticates, then reads the value off the main actor.
    static func read(reason: String, _ load: @escaping @Sendable () -> String?) async -> String? {
        guard await authenticate(reason: reason) else { return nil }
        return await Task.detached(priority: .userInitiated) { load() }.value
    }

    /// Copies without offering the value to other devices (Universal Clipboard),
    /// then clears the clipboard after `clearAfter` if it still holds our value.
    static func copy(
        _ value: String, to board: CredentialPasteboard? = nil, clearAfter: Duration = clipboardClearAfter
    ) {
        let board = board ?? pasteboard
        board.write(value)
        let changeCount = board.changeCount
        Task { @MainActor in
            try? await Task.sleep(for: clearAfter)
            if board.changeCount == changeCount { board.clear() }
        }
    }

    static func _resetForTesting() {
        authenticatedAt = nil
        makeContext = { LAContext() }
        usesDefaultContext = true
        installedPasteboard = nil
    }
}
