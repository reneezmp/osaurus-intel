//
//  ShellXcodeSandboxConfigTests.swift
//  OsaurusCoreTests
//
//  Upstream #3684 (via #3752): `xcodebuild` inside `shell_run` gets an
//  auto-generated `XCODE_XCCONFIG_FILE` that turns off Xcode's nested
//  sandboxes (macOS refuses nested `sandbox_apply`). The outer Seatbelt
//  profile must stay exactly as tight as before.
//

import Foundation
import Testing

@testable import OsaurusCore

struct ShellXcodeSandboxConfigTests {

    @Test func xcconfigDisablesNestedSandboxesAndLivesInTheTempDirectory() throws {
        let path = try #require(ShellSandboxProfile.ensureXcodeSandboxConfigFile())
        let contents = try String(contentsOfFile: path, encoding: .utf8)
        #expect(contents.contains("OTHER_SWIFT_FLAGS = $(inherited) -disable-sandbox"))
        #expect(contents.contains("ENABLE_USER_SCRIPT_SANDBOXING = NO"))
        #expect(contents.contains("CLANG_MODULE_CACHE_PATH = "))

        // Inside the one temp directory the profile already lets a command write.
        let tmp = ShellSandboxProfile.realPath(of: NSTemporaryDirectory())
        #expect(ShellSandboxProfile.realPath(of: path).hasPrefix(tmp))
        #expect(contents.contains(tmp + "/osaurus-clang-module-cache") || contents.contains("osaurus-clang-module-cache"))

        // Idempotent: a second call reuses the same file and path.
        #expect(ShellSandboxProfile.ensureXcodeSandboxConfigFile() == path)
    }

    @Test func outerWriteConfinementIsUnchanged() {
        let profile = ShellSandboxProfile.profile(writableRootRealPath: "/Users/me/project")
        // Same four writable subpaths as before (root, temp dir, /private/tmp, /private/var/tmp).
        let subpaths = profile.components(separatedBy: "(subpath \"").count - 1
        let tmp = ShellSandboxProfile.realPath(of: NSTemporaryDirectory())
        #expect(subpaths == (tmp.isEmpty ? 3 : 4))
        #expect(profile.contains("(deny file-write*)"))
        #expect(!profile.contains("xcconfig"))
        #expect(!profile.contains("DerivedData"))
        #expect(!profile.contains("(allow file-write* (subpath \"/Users\")"))
    }

    @Test func nestedSandboxHintsNameTheRightFix() {
        let xcodeHint = nestedSandboxToolchainHint(
            command: "xcodebuild -scheme MyApp build", exitCode: 65, stdout: "",
            stderr: "sandbox-exec: sandbox_apply: Operation not permitted\n'swift-plugin-server' produced malformed response")
        #expect(xcodeHint?.contains("-disable-sandbox") == true)
        #expect(xcodeHint?.contains("ENABLE_USER_SCRIPT_SANDBOXING=NO") == true)

        let swiftHint = nestedSandboxToolchainHint(
            command: "swift test", exitCode: 1, stdout: "",
            stderr: "sandbox-exec: sandbox_apply: Operation not permitted")
        #expect(swiftHint?.contains("--disable-sandbox -Xswiftc -disable-sandbox") == true)

        let derivedData = nestedSandboxToolchainHint(
            command: "xcodebuild -project App.xcodeproj -target App build", exitCode: 65, stdout: "",
            stderr: "Failed to create workspace arena at '/Users/me/Library/Developer/Xcode/DerivedData/App': Operation not permitted")
        #expect(derivedData?.contains("-derivedDataPath") == true)

        #expect(nestedSandboxToolchainHint(command: "xcodebuild build", exitCode: 0, stdout: "", stderr: "swift-plugin-server") == nil)
        #expect(nestedSandboxToolchainHint(command: "ls", exitCode: 1, stdout: "", stderr: "No such file") == nil)
        // Wired into the shared diagnostics.
        let warnings = diagnosticWarnings(
            command: "xcodebuild build", exitCode: 65, stdout: "", stderr: "sandbox_apply: Operation not permitted")
        #expect(warnings.contains { $0.contains("-disable-sandbox") })
    }
}
