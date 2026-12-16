//
//  WrappedSeasonTests.swift
//  osaurusTests
//
//  Wrapped season and eligibility on Intel: the season override is an explicit
//  opt-in (never `#if DEBUG`, since Rosy's builds are Debug builds), the
//  release threshold applies unless it is set, and the Wrapped files stay
//  local and out of the composer.
//

import Foundation
import Testing

@testable import OsaurusCore

struct WrappedSeasonTests {
    private static let key = WrappedSeason.forceSeasonKey

    @Test func eligibilityUsesReleaseThresholdUnlessForced() {
        var stats = WrappedStats(year: 2026)
        stats.activeDays = 1
        #expect(!stats.isEligible(forced: false))
        #expect(stats.isEligible(forced: true))
        stats.activeDays = WrappedStats.minimumActiveDays - 1
        #expect(!stats.isEligible(forced: false))
        stats.activeDays = WrappedStats.minimumActiveDays
        #expect(stats.isEligible(forced: false))
        stats.activeDays = 0
        #expect(!stats.isEligible(forced: true))
    }

    @Test func minimumIsThirtyActiveDays() {
        #expect(WrappedStats.minimumActiveDays == 30)
    }

    @Test func forceSeasonNeedsExplicitOptIn() throws {
        let suite = "osaurus.test.wrapped.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        #expect(!WrappedSeason.isForced(environment: [:], defaults: defaults))
        #expect(!WrappedSeason.isForced(environment: [Self.key: "0"], defaults: defaults))
        #expect(WrappedSeason.isForced(environment: [Self.key: "1"], defaults: defaults))
        // `register` is in memory only: nothing is written to disk.
        defaults.register(defaults: [Self.key: true])
        #expect(WrappedSeason.isForced(environment: [:], defaults: defaults))
    }

    @Test func seasonRunsDecemberFirstToJanuarySecond() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        func at(_ y: Int, _ m: Int, _ d: Int) -> Date {
            calendar.date(from: DateComponents(year: y, month: m, day: d, hour: 12))!
        }
        #expect(!WrappedSeason.contains(at(2026, 11, 30), calendar: calendar))
        #expect(WrappedSeason.contains(at(2026, 12, 1), calendar: calendar))
        #expect(WrappedSeason.contains(at(2027, 1, 2), calendar: calendar))
        #expect(!WrappedSeason.contains(at(2027, 1, 3), calendar: calendar))
        #expect(!WrappedSeason.contains(at(2026, 6, 15), calendar: calendar))
        #expect(WrappedSeason.reviewYear(now: at(2027, 1, 2), calendar: calendar) == 2026)
        #expect(WrappedSeason.reviewYear(now: at(2026, 12, 20), calendar: calendar) == 2026)
    }

    // MARK: - Source guards

    private static func packageRoot() -> URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()  // Wrapped/
            .deletingLastPathComponent()  // Tests/
            .deletingLastPathComponent()  // OsaurusCore/
    }

    private static func source(_ path: String) throws -> String {
        try String(contentsOf: packageRoot().appendingPathComponent(path), encoding: .utf8)
    }

    private static func wrappedViewSources() throws -> [(String, String)] {
        let dir = packageRoot().appendingPathComponent("Views/Wrapped")
        let names = try FileManager.default.contentsOfDirectory(atPath: dir.path).filter { $0.hasSuffix(".swift") }
        return try names.map { ($0, try source("Views/Wrapped/\($0)")) }
    }

    @Test func wrappedSourcesHaveNoDebugOverrideNetworkOrPasteboard() throws {
        var files = try Self.wrappedViewSources()
        files.append(("WrappedStatsService.swift", try Self.source("Services/Wrapped/WrappedStatsService.swift")))
        #expect(files.count >= 8)
        for (name, text) in files {
            #expect(!text.contains("#if DEBUG"), "\(name) must not key the season off DEBUG")
            #expect(!text.contains("URLSession"), "\(name) must not use the network")
            #expect(!text.contains("NSPasteboard"), "\(name) must not write the pasteboard")
            #expect(!text.contains("NSSharingService"), "\(name) must not hand the card to a share sheet")
            #expect(!text.contains("onKeyPress"), "\(name) must not use macOS 14 onKeyPress")
        }
    }

    @Test func windowForwardsToSeasonAndComposerIsUntouched() throws {
        let view = try Self.source("Views/Wrapped/WrappedView.swift")
        #expect(view.contains("WrappedSeason.isInSeason"))
        #expect(view.contains("WrappedSeason.reviewYear()"))
        let card = try Self.source("Views/Chat/FloatingInputCard.swift")
        #expect(!card.contains("Wrapped"))
    }

    @Test func entryPointsAreGatedBySeason() throws {
        let empty = try Self.source("Views/Chat/ChatEmptyState.swift")
        #expect(empty.contains("if WrappedSeason.isInSeason"))
        #expect(empty.contains("WrappedChatSnowfall("))
        let coordinator = try Self.source("Views/Wrapped/WrappedSnowCoordinator.swift")
        #expect(coordinator.contains("NSApp.isActive"))
        let snow = try Self.source("Views/Wrapped/WrappedChatSnowfall.swift")
        #expect(snow.contains("accessibilityReduceMotion"))
    }
}
