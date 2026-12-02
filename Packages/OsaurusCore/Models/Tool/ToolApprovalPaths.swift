//
//  ToolApprovalPaths.swift
//  osaurus
//
//  Upstream 1.x #3409: the approval sheet lists each path a call touches in
//  full and says where it lives (Osaurus's own data, the agent's working
//  folder, or somewhere else on this Mac). Intel has no workflow runs, so
//  this is the part of that change that applies to chat tool calls: a pure
//  reader of the call's JSON arguments, unit tested with explicit roots so
//  no test touches the real Osaurus data folder.
//

import Foundation

struct ToolApprovalPaths: Equatable, Sendable {

    /// Where a path on this Mac sits for the call being approved.
    enum Origin: Equatable, Sendable {
        /// Inside the Osaurus data folder (`~/.osaurus`).
        case osaurusData
        /// Inside the working folder of the chat the call runs in.
        case workingFolder
        /// In neither: another place on this Mac.
        case outside

        var isOsaurusManaged: Bool { self == .osaurusData }

        var tag: String {
            switch self {
            case .osaurusData: return L("Osaurus data")
            case .workingFolder: return L("Working folder")
            case .outside: return L("Outside the working folder")
            }
        }

        var explanation: String {
            switch self {
            case .osaurusData: return L("Inside the folder Osaurus keeps its own data in.")
            case .workingFolder: return L("Inside the working folder chosen for this chat.")
            case .outside: return L("Not inside this chat's working folder or Osaurus's data folder.")
            }
        }
    }

    struct Entry: Equatable, Identifiable, Sendable {
        /// The argument it came from (`path`, `destination`, ...).
        let role: String
        /// Absolute, `..` and `.` resolved.
        let url: URL
        let origin: Origin
        /// Home folder shown as `~`.
        let displayPath: String

        var id: String { role + "\u{0}" + url.path }
    }

    let entries: [Entry]

    /// Argument names that carry a file or folder path for the built-in file,
    /// shell-adjacent and git tools. Anything else is left in the JSON block.
    static let pathKeys: [String] = [
        "path", "file_path", "filepath", "file", "directory", "dir", "folder", "cwd",
        "working_directory", "source", "src", "from", "destination", "dest", "to",
        "new_path", "old_path", "output_path", "target",
    ]

    /// At most this many entries, so a hostile argument list cannot grow the card.
    static let maxEntries = 6

    static func make(
        argumentsJSON: String,
        folderRoot: URL?,
        osaurusRoot: URL,
        home: URL = FileManager.default.homeDirectoryForCurrentUser
    ) -> ToolApprovalPaths {
        guard let data = argumentsJSON.data(using: .utf8),
            let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        else { return ToolApprovalPaths(entries: []) }

        var entries: [Entry] = []
        var seen = Set<String>()
        for key in pathKeys {
            guard entries.count < maxEntries, let raw = object[key] as? String else { continue }
            let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty, trimmed.count <= 4096, !trimmed.contains("\u{0}") else { continue }
            guard let url = resolve(trimmed, folderRoot: folderRoot, home: home) else { continue }
            guard seen.insert(url.path).inserted else { continue }
            entries.append(
                Entry(
                    role: key, url: url,
                    origin: origin(of: url, folderRoot: folderRoot, osaurusRoot: osaurusRoot),
                    displayPath: abbreviate(url.path, home: home)))
        }
        return ToolApprovalPaths(entries: entries)
    }

    /// Absolute paths and `~` resolve as written; a relative path resolves
    /// against the working folder and is dropped when the chat has none.
    static func resolve(_ raw: String, folderRoot: URL?, home: URL) -> URL? {
        let base: URL
        if raw == "~" || raw.hasPrefix("~/") {
            let rest = raw == "~" ? "" : String(raw.dropFirst(2))
            base = rest.isEmpty ? home : home.appendingPathComponent(rest)
        } else if raw.hasPrefix("/") {
            base = URL(fileURLWithPath: raw)
        } else if let folderRoot {
            base = folderRoot.appendingPathComponent(raw)
        } else {
            return nil
        }
        return canonical(base)
    }

    static func origin(of url: URL, folderRoot: URL?, osaurusRoot: URL) -> Origin {
        // Osaurus data wins when the working folder happens to sit inside it,
        // so the tag never understates what the path is.
        if contains(canonical(osaurusRoot), url) { return .osaurusData }
        if let folderRoot, contains(canonical(folderRoot), url) { return .workingFolder }
        return .outside
    }

    /// `..` and `.` resolved, and existing symlinks followed (a link inside the
    /// working folder that points out of it is reported as outside).
    ///
    /// A file that does not exist yet (a write) still follows a symlinked
    /// directory above it: the deepest existing ancestor is resolved and the
    /// remaining components are appended.
    private static func canonical(_ url: URL) -> URL {
        let standard = url.standardizedFileURL
        var existing = standard
        var rest: [String] = []
        while !FileManager.default.fileExists(atPath: existing.path), existing.pathComponents.count > 1 {
            rest.insert(existing.lastPathComponent, at: 0)
            existing = existing.deletingLastPathComponent()
        }
        var resolved = existing.resolvingSymlinksInPath()
        for component in rest { resolved.appendPathComponent(component) }
        return resolved
    }

    private static func contains(_ root: URL, _ url: URL) -> Bool {
        let rootPath = root.path.hasSuffix("/") ? root.path : root.path + "/"
        return url.path == root.path || url.path.hasPrefix(rootPath)
    }

    private static func abbreviate(_ path: String, home: URL) -> String {
        let homePath = home.standardizedFileURL.path
        if path == homePath { return "~" }
        if path.hasPrefix(homePath + "/") { return "~" + path.dropFirst(homePath.count) }
        return path
    }
}
