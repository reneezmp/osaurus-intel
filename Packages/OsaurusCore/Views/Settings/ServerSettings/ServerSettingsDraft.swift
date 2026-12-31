//
//  ServerSettingsDraft.swift
//  osaurus
//
//  The Network & Access edits that are not saved yet, kept outside the page:
//  a settings search or another tab takes the page off screen, and its
//  `@State` with it. Leaving the page with edits asks what to do with them,
//  because "I turned network access off" must not quietly mean "it's still on".
//

import Combine
import SwiftUI

@MainActor
final class ServerSettingsDraft: ObservableObject {
    static let shared = ServerSettingsDraft(server: .shared)

    @Published var value: ServerConfiguration
    /// The saved settings the draft was last compared with.
    @Published private(set) var saved: ServerConfiguration

    private let server: ServerController
    private var subscription: AnyCancellable?

    init(server: ServerController) {
        self.server = server
        value = server.configuration
        saved = server.configuration
        // An untouched setting follows a change made elsewhere.
        subscription = server.$configuration.dropFirst().sink { [weak self] new in
            MainActor.assumeIsolated {
                guard let self, new != self.saved else { return }
                self.value = ServerSettingsDraftRules.rebased(self.value, from: self.saved, to: new)
                self.saved = new
            }
        }
    }

    var hasUnsavedChanges: Bool { ServerSettingsDraftRules.hasUnsavedChanges(value, saved: saved) }
    var unsavedTabs: Set<ServerNetworkTab> { ServerSettingsDraftRules.unsavedTabs(value, saved: saved) }

    func save() async {
        server.configuration = ServerSettingsDraftRules.applying(value, to: server.configuration)
        await server.restartServer()
    }

    func discard() { value = saved }

    // MARK: Leaving

    /// Asks about unsaved edits after the person left the page. `stay` brings
    /// them back; `then` runs once the edits are saved or discarded. Returns
    /// false when there is nothing to ask.
    @discardableResult
    func askBeforeLeaving(
        windowId: UUID, stay: @escaping @MainActor () -> Void = {}, then: @escaping @MainActor () -> Void = {}
    ) -> Bool {
        guard hasUnsavedChanges else { return false }
        let id = UUID()
        let scope = ThemedAlertScope.chat(windowId)
        ThemedAlertCenter.shared.present(
            ThemedAlertRequest(
                id: id,
                title: L("Save your Server changes?"),
                message: L(
                    "You changed Network & Access but didn't save. Until you save, the server keeps its old settings, including who can connect. Saving restarts the server."
                ),
                buttons: [
                    .cancel(L("Go Back"), action: stay),
                    .destructive(L("Discard")) { [self] in
                        discard()
                        then()
                    },
                    .primary(L("Save")) { [self] in
                        Task {
                            await save()
                            then()
                        }
                    },
                ],
                onDismiss: { ThemedAlertCenter.shared.dismiss(scope: scope, id: id) }
            ),
            scope: scope
        )
        return true
    }

    /// Back to the edits, on the tab that has them.
    static func reopenPage() {
        let state = ManagementStateManager.shared
        let tab = ServerNetworkTab.allCases.first { shared.unsavedTabs.contains($0) } ?? .connection
        state.serverSectionRequest = tab.rawValue
        state.selectedTab = .server
        ChatWindowManager.shared.showSettings()
    }
}
