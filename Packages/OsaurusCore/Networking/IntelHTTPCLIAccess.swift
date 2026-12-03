//
//  IntelHTTPCLIAccess.swift
//  osaurus
//
//  `POST /cli/access` (upstream #3517): the `osaurus` command-line tool asks
//  the owner for a token. The request is held open while the Allow / Don't
//  Allow prompt is up. The token it gets is a freshly minted `osc_` value
//  (`CLIAccessStore`), never an access key, and the request is answered only
//  for a caller on this Mac's loopback with no browser `Origin`.
//

import Foundation
import NIOCore
import NIOHTTP1

extension HTTPHandler {
    private struct CLIAccessRequestBody: Decodable {
        let command: String?
    }

    /// How long the Allow / Don't Allow prompt stays up.
    static let cliAccessPromptTimeout: TimeInterval = 120

    /// 200 `{"token"}` on Allow, 403 `cli_access_denied` on Don't Allow, 408
    /// when nobody answered, 409 while another prompt is open, 429 during the
    /// cooldown after a denial, 403 `cli_access_local_only` for anything but
    /// a local, non-browser caller (also the relay and the Secure Channel).
    func serveCLIAccess(context: ChannelHandlerContext, head: HTTPRequestHead) {
        func refuse(_ status: HTTPResponseStatus, _ code: String, _ message: String) {
            sendResponse(
                context: context, status: status, headers: jsonHeaders(),
                body: Self.jsonObjectString(["error": code, "message": message]))
        }
        // `Sec-Fetch-Site` is Intel's addition: only browsers send it, so a
        // rebound page that somehow dropped `Origin` is still refused.
        guard !requestIsSecureChannel, isPhysicalLoopbackConnection(context),
            head.headers.first(name: "Origin") == nil,
            head.headers.first(name: "Sec-Fetch-Site") == nil
        else {
            refuse(
                .forbidden, "cli_access_local_only",
                "Only the osaurus command-line tool on this Mac can ask for access.")
            return
        }
        if hasCLIAccessGrant {
            sendResponse(
                context: context, status: .ok, headers: jsonHeaders(),
                body: #"{"ok":true,"already_approved":true}"#)
            return
        }
        let label = CLIAccessStore.sanitizedLabel(
            (try? JSONDecoder().decode(CLIAccessRequestBody.self, from: requestBodyData()))?.command ?? "")
        let store = cliAccessStore
        switch store.beginPrompt() {
        case .promptAlreadyOpen:
            refuse(.conflict, "cli_access_prompt_open", "An approval prompt is already open in Osaurus.")
            return
        case .coolingDown(let retryAfter):
            refuse(
                .tooManyRequests, "cli_access_cooldown",
                "Access was just denied. Try again in \(Int(retryAfter)) seconds.")
            return
        case .open:
            break
        }
        let prompter = cliAccessPrompter
        let eventLoop = context.eventLoop
        let connected = clientConnectedProbe
        runRequestTask {
            let outcome = await prompter.ask(label, Self.cliAccessPromptTimeout) { !connected() }
            store.endPrompt(denied: outcome == .denied)
            let status: HTTPResponseStatus
            let body: String
            switch outcome {
            case .allowed:
                let token = store.mint(label: label)
                status = .ok
                body = Self.jsonObjectString(["ok": true, "token": token])
            case .denied:
                status = .forbidden
                body = Self.jsonObjectString([
                    "error": "cli_access_denied", "message": "Access was denied in Osaurus.",
                ])
            case .closed:
                status = .requestTimeout
                body = Self.jsonObjectString([
                    "error": "cli_access_timeout", "message": "Nobody answered the approval prompt in Osaurus.",
                ])
            }
            self.respondOnLoop(eventLoop, status: status, headers: self.jsonHeaders(), body: body)
        }
    }
}
