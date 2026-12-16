import Foundation
import Testing

@testable import OsaurusCore

// Port of upstream #3704 (Max Steps per Run). Intel's Browser Use kind has no
// `done` tool or `visited` list, so its result helpers are `partialResult` /
// `BrowserStepLog` instead of upstream's `result(... partial:)`.
@Suite("Max Steps per Run")
struct DelegatedStepLimitTests {

    // MARK: - Limit

    @Test func userLimitIsTheDefaultAndTheCeiling() {
        #expect(DelegatedStepLimit.defaultValue == 50)
        #expect(DelegatedStepLimit.effective(requested: nil, userLimit: 120) == 120)
        #expect(DelegatedStepLimit.effective(requested: 30, userLimit: 120) == 30)
        #expect(DelegatedStepLimit.effective(requested: 500, userLimit: 120) == 120)
        #expect(DelegatedStepLimit.effective(requested: 0, userLimit: 120) == 1)
        #expect(DelegatedStepLimit.effective(requested: nil, userLimit: 5_000) == 300)
        #expect(DelegatedStepLimit.effective(requested: nil, userLimit: 1) == 10)
    }

    @Test func oldConfigFilesDecodeToTheDefault() throws {
        let policy = try JSONDecoder().decode(
            AutonomyPolicy.self,
            from: Data(#"{"globalPreset":"balanced"}"#.utf8)
        )
        #expect(policy.maxStepsPerRun == DelegatedStepLimit.defaultValue)

        let browser = try JSONDecoder().decode(
            BrowserConfiguration.self,
            from: Data(#"{"pluginProfilesMigrated":true}"#.utf8)
        )
        #expect(browser.maxStepsPerRun == DelegatedStepLimit.defaultValue)
        #expect(browser.pluginProfilesMigrated)
    }

    @Test func storedLimitsRoundTripAndClamp() throws {
        let policy = try JSONDecoder().decode(
            AutonomyPolicy.self,
            from: JSONEncoder().encode(AutonomyPolicy(maxStepsPerRun: 180))
        )
        #expect(policy.maxStepsPerRun == 180)
        let tooHigh = try JSONDecoder().decode(AutonomyPolicy.self, from: Data(#"{"maxStepsPerRun":9000}"#.utf8))
        #expect(tooHigh.maxStepsPerRun == 300)

        let browser = try JSONDecoder().decode(
            BrowserConfiguration.self,
            from: JSONEncoder().encode(BrowserConfiguration(maxStepsPerRun: 70))
        )
        #expect(browser.maxStepsPerRun == 70)
    }

    @Test func browserWallClockGrowsWithTheStepCap() {
        #expect(BrowserUseKind.wallClockSeconds(maxSteps: 40) == 900)
        #expect(BrowserUseKind.wallClockSeconds(maxSteps: 200) == 4_000)
    }

    // MARK: - Computer Use result mapping

    private func progress() -> ComputerUseProgress {
        var progress = ComputerUseProgress()
        progress.record(step: 1, label: "Open Mail", check: .notChecked)
        progress.record(step: 2, label: "Click mark 4", check: .changed)
        progress.record(step: 3, label: "Type \"hello\" into mark 7", check: .noVisibleChange)
        progress.app = "Mail"
        progress.window = "New Message"
        return progress
    }

    private func result(_ outcome: RunOutcome, steps: Int) -> ComputerUseRunResult {
        var metrics = ComputerUseRunMetrics()
        metrics.steps = steps
        return ComputerUseRunResult(outcome: outcome, metrics: metrics, progress: progress())
    }

    @Test func stepCapReturnsAPartialResultToContinueFrom() throws {
        let mapped = try ComputerUseKind.mapOutcome(result(.stepCapReached, steps: 50), model: "m", maxSteps: 50)
        #expect(mapped.payload["partial"] as? Bool == true)
        #expect(mapped.payload["success"] as? Bool == false)
        #expect(mapped.payload["steps"] as? Int == 50)
        #expect(mapped.payload["max_steps"] as? Int == 50)
        #expect(mapped.payload["current_app"] as? String == "Mail")
        #expect(mapped.payload["current_window"] as? String == "New Message")
        let completed = try #require(mapped.payload["completed"] as? [String])
        #expect(
            completed == [
                "Step 1: Open Mail",
                "Step 2: Click mark 4",
                "Step 3: Type \"hello\" into mark 7 (no visible change)",
            ]
        )
        #expect(mapped.payload["next"] as? String == ComputerUseKind.continueInstruction)
        let summary = try #require(mapped.payload["summary"] as? String)
        #expect(summary.hasPrefix("Stopped after all 50 steps without finishing."))
        #expect(summary.contains("Ended in: Mail — New Message"))
    }

    @Test func timeLimitIsAlsoContinuable() throws {
        let mapped = try ComputerUseKind.mapOutcome(
            result(.deadEnd(reason: RunOutcome.timeLimitReason), steps: 31),
            model: "m",
            maxSteps: 80
        )
        #expect(mapped.payload["partial"] as? Bool == true)
        let summary = try #require(mapped.payload["summary"] as? String)
        #expect(summary.hasPrefix("Stopped at the time limit after 31 of 80 steps"))
    }

    @Test func doneCarriesTheLimitAndOtherDeadEndsStayFailures() throws {
        let done = try ComputerUseKind.mapOutcome(result(.done(summary: "ok"), steps: 4), model: "m", maxSteps: 50)
        #expect(done.payload["max_steps"] as? Int == 50)
        #expect(done.payload["partial"] == nil)
        #expect(!RunOutcome.deadEnd(reason: "Could not resolve the target.").isBudgetExhausted)
        #expect(!RunOutcome.gaveUp(reason: "x").isBudgetExhausted)
    }

    @Test func otherFailuresCarryTheProgressInTheirMessage() {
        do {
            _ = try ComputerUseKind.mapOutcome(
                result(.gaveUp(reason: "No To field"), steps: 3),
                model: "m",
                maxSteps: 50
            )
            Issue.record("gaveUp must stay a failure")
        } catch let SubagentError.executionFailed(message, retryable) {
            #expect(!retryable)
            #expect(message.hasPrefix("Gave up: No To field"))
            #expect(message.contains("Progress before stopping:\nActions taken:\n- Step 1: Open Mail"))
        } catch {
            Issue.record("expected executionFailed, got \(error)")
        }
    }

    @Test func progressListsOnlyTheNewestActions() {
        var progress = ComputerUseProgress()
        for step in 1 ... 25 { progress.record(step: step, label: "Click \(step)", check: .failed) }
        let lines = progress.lines()
        #expect(lines.count == 21)
        #expect(lines.first == "(5 earlier actions not listed)")
        #expect(lines.last == "Step 25: Click 25 (failed)")
    }

    @Test func budgetNoticeOnlyNearTheCap() {
        #expect(ComputerUseLoop.stepBudgetNotice(remaining: 4, maxSteps: 50) == nil)
        #expect(ComputerUseLoop.stepBudgetNotice(remaining: 0, maxSteps: 50) == nil)
        #expect(ComputerUseLoop.stepBudgetNotice(remaining: 3, maxSteps: 50)?.contains("3 of 50 remaining") == true)
    }

    // MARK: - Browser Use

    @Test func browserCapFallsBackToTheStepLog() {
        let log = BrowserStepLog()
        log.record(step: log.increment(), label: "browser_navigate https://example.com", success: true)
        log.record(step: log.increment(), label: "browser_do e5", success: false)
        let steps = log.report()
        #expect(
            steps == [
                "Step 1: browser_navigate https://example.com",
                "Step 2: browser_do e5 (failed)",
            ]
        )
        #expect(BrowserUseKind.capProgress(digest: "Found two of three.", steps: steps) == "Found two of three.")
        #expect(BrowserUseKind.capProgress(digest: "", steps: steps) == "\n- " + steps.joined(separator: "\n- "))
        #expect(BrowserUseKind.capProgress(digest: "", steps: []) == nil)
    }

    @Test func browserStepLogListsOnlyTheNewestSteps() {
        let log = BrowserStepLog()
        for _ in 1 ... 25 { log.record(step: log.increment(), label: "x", success: true) }
        let report = log.report()
        #expect(report.count == 21)
        #expect(report.first == "(5 earlier steps not listed)")
    }

    @Test func browserTimeLimitKeepsTheStepLog() throws {
        let steps = ["Step 1: browser_navigate https://example.com"]
        let summary = try #require(BrowserUseKind.timeLimitSummary(iterations: 6, maxSteps: 40, steps: steps))
        #expect(summary.hasPrefix("Stopped at the time limit after 6 of 40 steps without finishing."))
        #expect(summary.contains(steps[0]))
        #expect(BrowserUseKind.timeLimitSummary(iterations: 1, maxSteps: 40, steps: []) == nil)
    }

    @Test func browserPartialResultTellsTheParentToContinue() {
        let partial = BrowserUseKind.partialResult(
            model: "m",
            summary: "Stopped",
            steps: 50,
            maxSteps: 50,
            completed: ["Step 1: browser_navigate https://example.com"]
        )
        #expect(partial.payload["partial"] as? Bool == true)
        #expect(partial.payload["success"] as? Bool == false)
        #expect(partial.payload["max_steps"] as? Int == 50)
        #expect(partial.payload["completed"] as? [String] == ["Step 1: browser_navigate https://example.com"])
        #expect(partial.payload["next"] as? String == BrowserUseKind.continueInstruction)
        #expect(partial.payload["content_origin"] as? String == "web_content_untrusted")
    }
}
