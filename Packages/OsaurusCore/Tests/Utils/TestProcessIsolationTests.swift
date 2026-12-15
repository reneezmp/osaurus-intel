//
//  TestProcessIsolationTests.swift
//  OsaurusCoreTests
//
//  A test process never reaches the developer's real `~/.osaurus` or login
//  Keychain, even when it sets neither OSAURUS_TEST_ROOT nor
//  OSAURUS_DISABLE_KEYCHAIN_FOR_TESTS (upstream #3769, adapted for Intel).
//
//  Nothing here points a root at `~/.osaurus` or sets an opt-in variable:
//  the guards are exercised against a temporary folder registered as real
//  data, so a regression opens a scratch directory and not the user's.
//

import Foundation
import OsaurusRepository
import Testing

@testable import OsaurusCore

@Suite("Test processes stay off real data and the Keychain", .serialized)
struct TestProcessIsolationTests {

    @Test("This run is detected as a test process with nothing opted in")
    func detectsTestProcess() {
        #expect(TestProcessIsolation.isTestProcess)
        #expect(OsaurusPaths.isTestProcess)
        #expect(TestProcessIsolation.isolatesRealRoot)
        #expect(TestProcessIsolation.disablesKeychain)
    }

    @Test("The plugin root and the Spaces directory resolve away from the real data")
    func pluginRootAndSpacesAreTemporary() {
        #expect(!TestProcessIsolation.isRealData(TestProcessIsolation.temporaryRoot))
        #expect(!TestProcessIsolation.isRealData(TestProcessIsolation.temporarySpacesDirectory))
        if SpaceRegistry.overrideDirectory == nil {
            #expect(SpaceRegistry.directory() == TestProcessIsolation.temporarySpacesDirectory)
        }
        if ToolsPaths.overrideRoot == nil, ProcessInfo.processInfo.environment["OSAURUS_TEST_ROOT"] == nil {
            #expect(ToolsPaths.root() == TestProcessIsolation.temporaryRoot)
        }
        #expect(!TestProcessIsolation.isRealData(OsaurusPaths.root()))
    }

    @Test("~/.osaurus, its children and the Spaces folders count as real data")
    func realDataCoversHomeFolders() {
        let home = FileManager.default.homeDirectoryForCurrentUser
        let root = home.appendingPathComponent(".osaurus", isDirectory: true)
        #expect(TestProcessIsolation.isRealData(root))
        #expect(TestProcessIsolation.isRealData(root.appendingPathComponent("config/tools.json")))
        #expect(TestProcessIsolation.isRealData(home.appendingPathComponent(".Osaurus/config/tools.json")))
        #expect(TestProcessIsolation.isRealData(home.appendingPathComponent(".osaurus-spaces/x/data")))
        #expect(!TestProcessIsolation.isRealData(home.appendingPathComponent(".osaurus-other")))
        #expect(!TestProcessIsolation.isRealData(home))
        #expect(throws: RealDataAccessRefused.self) {
            try TestProcessIsolation.refuseRealData(root.appendingPathComponent("sync", isDirectory: true))
        }
    }

    @Test("Keychain access is off by default in a test process")
    func keychainDisabledByDefault() {
        #expect(TestProcessIsolation.disablesKeychain)
        #expect(StorageKeyManager.disablesKeychainForProcess)
        #expect(KeychainQueryHelpers.disablesKeychainForProcess)
    }

    // MARK: - Store guards

    @Test("The SQLite opener refuses a database in the real data")
    func sqliteOpenRefusesRealRoot() async throws {
        try await withFakeRealRoot { root in
            let file = root.appendingPathComponent("memory.sqlite")
            #expect(throws: EncryptedSQLiteError.self) {
                _ = try EncryptedSQLiteOpener.open(path: file.path, key: nil)
            }
            #expect(!FileManager.default.fileExists(atPath: file.path))
        }
    }

    @Test("Config writes into the real data are dropped and reported")
    func configWriteRefusesRealRoot() async throws {
        try await withFakeRealRoot { root in
            let file = root.appendingPathComponent("tools.json")
            let refused = RefusalFlag()
            ConfigDiskWriter.write(Data("{}".utf8), to: file, synchronous: true) { error in
                if error is RealDataAccessRefused { refused.set() }
            }
            #expect(refused.isSet)
            #expect(!FileManager.default.fileExists(atPath: file.path))
        }
    }

    /// Registers a fresh temporary folder as real data for the guards.
    private func withFakeRealRoot(_ body: @Sendable (URL) async throws -> Void) async throws {
        try await StoragePathsTestLock.shared.run {
            let root = FileManager.default.temporaryDirectory
                .appendingPathComponent("osaurus-fake-real-\(UUID().uuidString)", isDirectory: true)
            try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
            let previousExtra = TestProcessIsolation.additionalRealDataDirectoriesForTesting
            TestProcessIsolation.additionalRealDataDirectoriesForTesting = previousExtra + [root]
            defer {
                TestProcessIsolation.additionalRealDataDirectoriesForTesting = previousExtra
                try? FileManager.default.removeItem(at: root)
            }
            try await body(root)
        }
    }
}

private final class RefusalFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var value = false
    func set() { lock.withLock { value = true } }
    var isSet: Bool { lock.withLock { value } }
}
