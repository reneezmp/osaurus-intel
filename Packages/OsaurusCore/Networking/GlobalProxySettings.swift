//
//  GlobalProxySettings.swift
//  osaurus
//

import Foundation
import os

/// Disk-backed resolver for the global proxy endpoint that can be used from
/// background services without crossing the `@MainActor` settings store.
public enum GlobalProxySettings {
    private struct SharedSessionState {
        let proxyKey: String
        let session: URLSession
    }

    /// Cached one-shot session + the proxy key it was built for. Guarded so
    /// concurrent callers can't race two sessions into the box.
    private static let sharedSessionBox = OSAllocatedUnfairLock<SharedSessionState?>(initialState: nil)
    private static let retiredSessionGrace: TimeInterval = 60

    /// A process-wide `URLSession` for one-shot request/response calls
    /// (upstream). Reusing one session avoids leaking a fresh, never
    /// invalidated `URLSession` per call; it is rebuilt (and the old one
    /// drained) only when the global proxy endpoint changes. Only for
    /// delegate-less, transient work. On Intel only `MarkdownImageView` uses
    /// it so far; other `makeSession().data(…)` callers still build their own.
    public static func sharedSession() -> URLSession {
        let key = currentProxyCacheKey()
        return sharedSessionBox.withLock { state in
            if let state, state.proxyKey == key {
                return state.session
            }
            // Proxy changed (or first use): build a new session bound to the
            // current endpoint and drain the old one later. A caller that was
            // handed the old session moments ago has not created its task
            // yet, and a task on an invalidated session raises an exception.
            if let retired = state?.session {
                DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + retiredSessionGrace) {
                    retired.finishTasksAndInvalidate()
                }
            }
            let session = makeSession()
            state = SharedSessionState(proxyKey: key, session: session)
            return session
        }
    }

    /// Read the persisted server configuration and return the validated proxy
    /// endpoint. Invalid or missing values fail closed to normal networking so
    /// a stale config file cannot break all outbound traffic.
    public static func currentConfiguration() -> GlobalProxyConfiguration? {
        configuration(from: diskBackedServerConfiguration())
    }

    /// Cache key for sessions that are built once and reused (upstream; on
    /// Intel only `MCPOAuthHTTPTransport.noRedirectSession()` caches, because
    /// its session carries a delegate and a fresh one per call would leak).
    static func currentProxyCacheKey() -> String {
        diskBackedServerConfiguration()?.globalProxyURL?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    }

    /// Human-readable state for settings and provider diagnostics. Unlike
    /// `currentConfiguration()`, this distinguishes "not configured" from
    /// "configured but invalid and therefore ignored."
    public static func currentDiagnostic() -> GlobalProxyDiagnosticState {
        diagnostic(from: diskBackedServerConfiguration())
    }

    /// Shape a copied session configuration with the current proxy endpoint.
    public static func makeConfiguration(
        base: URLSessionConfiguration = .default
    ) -> URLSessionConfiguration {
        GlobalProxyURLSessionFactory.makeConfiguration(
            base: base,
            proxy: currentConfiguration()
        )
    }

    /// Build a URLSession that honors the global proxy endpoint while leaving
    /// the caller's delegate and TLS policy untouched.
    public static func makeSession(
        base: URLSessionConfiguration = .default,
        delegate: URLSessionDelegate? = nil,
        delegateQueue: OperationQueue? = nil
    ) -> URLSession {
        GlobalProxyURLSessionFactory.makeSession(
            base: base,
            proxy: currentConfiguration(),
            delegate: delegate,
            delegateQueue: delegateQueue
        )
    }

    /// Testable adapter from persisted settings to proxy configuration. This
    /// stays separate from disk I/O so validation can be pinned without
    /// mutating process-global storage roots.
    static func configuration(from serverConfiguration: ServerConfiguration?) -> GlobalProxyConfiguration? {
        guard
            let rawURL = serverConfiguration?.globalProxyURL?.trimmingCharacters(in: .whitespacesAndNewlines),
            !rawURL.isEmpty
        else {
            return nil
        }
        return try? GlobalProxyConfiguration(urlString: rawURL)
    }

    /// Testable adapter from persisted settings to a copyable diagnostic row.
    public static func diagnostic(from serverConfiguration: ServerConfiguration?) -> GlobalProxyDiagnosticState {
        guard
            let rawURL = serverConfiguration?.globalProxyURL?.trimmingCharacters(in: .whitespacesAndNewlines),
            !rawURL.isEmpty
        else {
            return .disabled
        }

        do {
            let proxy = try GlobalProxyConfiguration(urlString: rawURL)
            return .active(proxy.redactedDescription)
        } catch {
            let reason =
                (error as? LocalizedError)?.errorDescription
                ?? "Proxy URL could not be validated."
            return .invalid(reason)
        }
    }

    /// Network services are frequently initialized off the main actor, while
    /// `ServerConfigurationStore` is main-actor isolated because it is also
    /// used by SwiftUI state. Reading the same JSON file directly keeps
    /// session construction synchronous and side-effect free.
    /// Resolved config-file URL, memoized because `resolvePath` performs two
    /// `fileExists` stats per call and this function runs on hot paths
    /// (session builds, tunnel connects). Legacy-vs-new resolution is a
    /// one-time migration decision per storage root, so the memo is keyed on
    /// the un-resolved path — cheap pure path math — which also keeps tests
    /// honest when they repoint `OsaurusPaths.overrideRoot` between runs.
    private static let resolvedConfigURLLock = NSLock()
    private nonisolated(unsafe) static var resolvedConfigURLCache: (key: String, path: String)?

    static func diskBackedServerConfiguration() -> ServerConfiguration? {
        let newPath = OsaurusPaths.serverConfigFile()
        resolvedConfigURLLock.lock()
        let resolvedPath: String
        if let cached = resolvedConfigURLCache, cached.key == newPath.path {
            resolvedPath = cached.path
        } else {
            let resolved = OsaurusPaths.resolvePath(
                new: newPath,
                legacy: "ServerConfiguration.json"
            )
            resolvedConfigURLCache = (key: newPath.path, path: resolved.path)
            resolvedPath = resolved.path
        }
        resolvedConfigURLLock.unlock()
        // A FRESH URL per lookup is load-bearing: Foundation caches resource
        // values per URL instance, so statting a memoized URL can return a
        // stale modification date and pin the decoded-config cache to an old
        // file — observed as proxy changes never being picked up.
        let url = URL(fileURLWithPath: resolvedPath)
        // Only the mtime is needed for cache validation. `attributesOfItem`
        // builds the full attribute dictionary, whose owner/group-name fields
        // resolve through an opendirectoryd XPC round-trip (getgrgid_r) that
        // has hung the main thread at launch. `resourceValues` stats the file
        // without that lookup.
        let modified =
            (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?
            .contentModificationDate
        configCacheLock.lock()
        defer { configCacheLock.unlock() }
        if let state = configCache, state.path == url.path, state.modified == modified {
            return state.configuration
        }
        var configuration: ServerConfiguration?
        if let data = try? Data(contentsOf: url) {
            configuration = try? JSONDecoder().decode(ServerConfiguration.self, from: data)
        }
        configCache = ConfigCacheState(path: url.path, modified: modified, configuration: configuration)
        return configuration
    }

    private struct ConfigCacheState {
        let path: String
        let modified: Date?
        let configuration: ServerConfiguration?
    }

    /// Decoded-config cache validated by the file's modification date
    /// (upstream #1920). Every proxy lookup used to re-read and re-decode
    /// server.json, and lookups run on the main thread (settings views,
    /// session builds), where the read is an observed hang under disk
    /// pressure. A single stat per call replaces the read and decode; an edit
    /// still applies at once because the mtime changes.
    private static let configCacheLock = NSLock()
    private nonisolated(unsafe) static var configCache: ConfigCacheState?
}

/// Safe, display-oriented summary of the persisted global proxy setting.
public enum GlobalProxyDiagnosticState: Equatable, Sendable {
    case disabled
    case active(String)
    case invalid(String)
}
