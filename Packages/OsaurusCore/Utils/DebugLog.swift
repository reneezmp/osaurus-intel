//
//  DebugLog.swift
//  osaurus
//
//  Lightweight file-based debug logger. Works from any isolation context.
//
//  Intel: off unless the app is launched with `OSAURUS_DEBUG_LOG=1`. The log
//  can hold whole chat prompts and dictated text, and upstream's version wrote
//  it on every run, readable by every account on the Mac (docs/RELEASE_BUILD_INTEL.md).
//

import Foundation

enum DebugLogFile {
    static let defaultPath = "/tmp/osaurus_debug.log"

    /// Read once per launch.
    static let isEnabled = isEnabled(environment: ProcessInfo.processInfo.environment)

    static func isEnabled(environment: [String: String]) -> Bool {
        environment["OSAURUS_DEBUG_LOG"] == "1"
    }

    /// Appends to the log, creating it readable by the owner only. Refuses a
    /// symbolic link: `/tmp` is shared, so another account could plant one.
    static func append(_ data: Data, to path: String = defaultPath) {
        let fd = open(path, O_WRONLY | O_APPEND | O_CREAT | O_NOFOLLOW, 0o600)
        guard fd >= 0 else { return }
        let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        // Narrows a file an older version left readable by everyone.
        guard fchmod(fd, 0o600) == 0 else { return }
        try? handle.write(contentsOf: data)
    }

    /// Deletes the logs that versions up to 1.0.66 left behind. Only a regular
    /// file owned by this account goes; anything else at the path is left.
    static func removeLeftovers(
        paths: [String] = [defaultPath, "/tmp/osaurus_chat_perf.log", "/tmp/osaurus_ttft_trace.log"]
    ) {
        for path in paths {
            var info = stat()
            guard lstat(path, &info) == 0, info.st_mode & S_IFMT == S_IFREG, info.st_uid == getuid()
            else { continue }
            unlink(path)
        }
    }
}

/// Serial queue that owns every debug-log disk write, so callers never block on
/// disk and lines keep their order.
private let debugLogQueue = DispatchQueue(label: "com.osaurus.debuglog", qos: .utility)

/// Writes a timestamped line to `/tmp/osaurus_debug.log` when the log is on.
/// The message is only built then. Safe to call from any actor or thread.
@inline(__always)
func debugLog(_ msg: @autoclosure () -> String) {
    guard DebugLogFile.isEnabled else { return }
    let line = "[\(Date())] \(msg())\n"
    debugLogQueue.async { DebugLogFile.append(Data(line.utf8)) }
}
