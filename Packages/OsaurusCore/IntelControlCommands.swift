//
//  IntelControlCommands.swift
//  osaurus
//
//  The running app's side of `osaurus tools …` and `osaurus ui`, which arrive
//  as distributed notifications (upstream
//  `AppDelegate.setupControlNotifications`; its observers were never brought
//  to Intel, so a plugin changed from Terminal needed an app restart).
//
//  `control.serve` and `control.stop` are left out on purpose: Intel's server
//  is up for as long as the app runs, and any program on this Mac can post
//  these notifications, so they must not change the port or Expose to Network.
//

import Foundation

@MainActor
final class IntelControlCommands: NSObject {
    static let shared = IntelControlCommands()

    enum Command: String, CaseIterable, Sendable {
        case ui = "com.dinoki.osaurus.control.ui"
        case toolsReload = "com.dinoki.osaurus.control.toolsReload"
    }

    private var installed = false

    /// Called once at launch.
    func install() {
        guard !installed else { return }
        installed = true
        for command in Command.allCases {
            DistributedNotificationCenter.default().addObserver(
                self, selector: #selector(received(_:)), name: Notification.Name(command.rawValue), object: nil)
        }
    }

    @objc nonisolated private func received(_ note: Notification) {
        guard let command = Command(rawValue: note.name.rawValue) else { return }
        Task { @MainActor in
            switch command {
            case .ui: AppDelegate.shared?.showPopover()
            case .toolsReload: await PluginRepositoryService.shared.reloadAfterCommandLineChange()
            }
        }
    }
}
