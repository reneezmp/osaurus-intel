//
//  LocalAPIKeyPolicy.swift
//  osaurus
//
//  Host-side, user-level switch: must callers on this Mac present an access
//  key to reach the routes that read chats, drive agents, run tools, or
//  rewrite configuration?
//
//  Off (the default) keeps today's contract: loopback callers are trusted
//  without a key. On, every route except inference, model lists and a few
//  diagnostics (`isOpenLocalRoute`) requires a valid access key (or an
//  approved CLI token, or a harness token where it already applies) even
//  from 127.0.0.1. Browser requests to those routes, and to the media routes
//  that can spend money, are refused either way unless their `Origin` is
//  listed by name in Allowed Origins (CORS).
//
//  The app's own in-process clients (App Intents via `OsaurusLocalClient`)
//  hold no access key; they present `appSessionToken`, a per-launch secret
//  that never leaves this process, and keep today's loopback behavior.
//

import Foundation
import NIOHTTP1
import SwiftUI

enum LocalAPIKeyPolicy {
    /// UserDefaults key. Absent = off, so every existing install upgrading to
    /// this build keeps key-less local access until the owner opts in.
    nonisolated static let defaultsKey = "ai.osaurus.server.requireLocalAccessKey"

    nonisolated static let appTokenHeaderName = "X-Osaurus-App-Token"

    /// Accepted only over a physical loopback connection.
    nonisolated static let appSessionToken: String = {
        var generator = SystemRandomNumberGenerator()
        return (0 ..< 32).map { _ in String(format: "%02x", UInt8.random(in: .min ... .max, using: &generator)) }
            .joined()
    }()

    nonisolated static func isAppSessionToken(_ presented: String?) -> Bool {
        guard let presented else { return false }
        let lhs = Array(presented.utf8)
        let rhs = Array(appSessionToken.utf8)
        guard lhs.count == rhs.count else { return false }
        var diff: UInt8 = 0
        for index in lhs.indices { diff |= lhs[index] ^ rhs[index] }
        return diff == 0
    }

    // MARK: - Route policy (upstream #3851, default-deny)

    private nonisolated static let openReads: Set<String> = [
        "/", "/health",
        "/models", "/tags", "/systemone/models",
        "/images/models", "/videos/models",
        "/credits/balance",
        "/admin/cache-stats", "/admin/generation-settings",
    ]

    private nonisolated static let openWrites: Set<String> = [
        "/show",
        "/chat/completions", "/completions", "/generate", "/chat", "/messages", "/responses",
        "/embeddings", "/embed", "/audio/transcriptions", "/systemone",
        "/images/generations", "/images/edits", "/images/upscale", "/images/cancel",
        "/videos/generations", "/videos/quote", "/videos/cancel",
    ]

    /// Routes that authenticate the caller themselves (pairing, the Secure
    /// Channel handshake, the CLI approval) or show nothing private. The
    /// access gate never asks them for a key.
    nonisolated static let publicPaths: Set<String> = [
        "/", "/health", "/pair", "/pair/hello", "/pair/challenge", "/pair/code", "/pair/confirm", "/pair-invite",
        "/secure/session", "/cli/access",
    ]

    /// Whether a caller on this Mac may always reach `path` (normalized: the
    /// `/v1` and `/api` prefixes already stripped) without a key: inference,
    /// model lists and a few diagnostics. A route not listed here is
    /// protected, including any route added later. Intel keeps `/mcp/health`
    /// protected, as before; upstream opens it.
    nonisolated static func isOpenLocalRoute(method: HTTPMethod, path: String) -> Bool {
        switch method {
        case .GET, .HEAD:
            return openReads.contains(path) || (path.hasPrefix("/videos/jobs/") && path.count > "/videos/jobs/".count)
        case .POST:
            return openWrites.contains(path)
        default:
            return false
        }
    }

    /// Plugin routes run their own per-route auth.
    private nonisolated static func authenticatesItself(_ path: String) -> Bool {
        publicPaths.contains(path) || path.hasPrefix("/plugins/")
    }

    /// The routes the switch protects: everything that isn't open and doesn't
    /// authenticate its caller itself.
    nonisolated static func isProtectedRoute(method: HTTPMethod, path: String) -> Bool {
        !authenticatesItself(path) && !isOpenLocalRoute(method: method, path: path)
    }

    /// Intel (owner decision 2026-11-26): routes that refuse browser callers
    /// (an unlisted `Origin`, `Sec-Fetch-Site` cross-site / same-site, a
    /// non-loopback `Host`) whatever the access-key switch says, and never
    /// carry `Access-Control-Allow-Origin: *`. The protected routes, plus the
    /// media writes: they can spend money, and a page could otherwise set
    /// `allow_remote_media_spend` itself.
    nonisolated static func isBrowserGuardedRoute(method: HTTPMethod, path: String) -> Bool {
        isProtectedRoute(method: method, path: path)
            || (method == .POST && (path.hasPrefix("/images/") || path.hasPrefix("/videos/")))
    }

    /// A browser origin is admitted to a protected route only when Allowed
    /// Origins names it verbatim; a `*` wildcard does not count.
    nonisolated static func isExplicitlyAllowedOrigin(_ origin: String, allowedOrigins: [String]) -> Bool {
        origin != "*" && allowedOrigins.contains(origin)
    }

    /// Live read — UserDefaults is thread-safe, so the NIO request gate can
    /// consult this per request without a server restart after a toggle.
    nonisolated static func isEnabled(defaults: UserDefaults = .standard) -> Bool {
        defaults.bool(forKey: defaultsKey)
    }

    nonisolated static func setEnabled(_ enabled: Bool, defaults: UserDefaults = .standard) {
        if enabled {
            defaults.set(true, forKey: defaultsKey)
        } else {
            defaults.removeObject(forKey: defaultsKey)
        }
    }

    /// The Settings row's binding (Intel): writes the live switch at once and
    /// mirrors the value into the view's own state.
    static func binding(
        defaults: UserDefaults = .standard,
        get: @escaping () -> Bool,
        set: @escaping (Bool) -> Void
    ) -> Binding<Bool> {
        Binding(
            get: get,
            set: { newValue in
                setEnabled(newValue, defaults: defaults)
                set(newValue)
            }
        )
    }
}
