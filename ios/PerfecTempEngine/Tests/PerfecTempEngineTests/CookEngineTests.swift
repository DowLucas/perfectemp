import XCTest
@testable import PerfecTempEngine

final class CookEngineTests: XCTestCase {

    // MARK: - Helpers

    private func steakConfig(doneness: String = "medium_rare", method: CookMethod = .pan) -> CookConfig {
        let profile = MeatProfiles.get("beef_steak")!
        let d = profile.doneness.first { $0.id == doneness }!
        return CookConfig(profile: profile, doneness: d, thicknessM: 0.035, cookMethod: method)
    }

    private func chickenJuicyConfig() -> CookConfig {
        let profile = MeatProfiles.get("chicken_breast")!
        let d = profile.doneness.first { $0.id == "juicy_60" }!
        return CookConfig(profile: profile, doneness: d, thicknessM: 0.035, cookMethod: .sousVide)
    }

    // MARK: - Profiles loaded

    func testAllProfilesHavePathogensResolvable() {
        for profile in MeatProfiles.all {
            for pid in profile.pathogenIds {
                XCTAssertNotNil(Pathogens.get(pid), "Missing pathogen: \(pid) for \(profile.id)")
            }
        }
    }

    func testProfileCount() {
        XCTAssertEqual(MeatProfiles.all.count, 12)
    }

    func testEveryProfileHasValidDefaultDoneness() {
        for profile in MeatProfiles.all {
            let found = profile.doneness.contains { $0.id == profile.defaultDonenessId }
            XCTAssertTrue(found, "\(profile.id) defaultDonenessId \(profile.defaultDonenessId) missing from doneness list")
        }
    }

    // MARK: - EMA convergence

    func testEmaFilterConvergesOnSteadyInput() {
        let engine = CookEngine(config: steakConfig())
        var frame: CookFrame!
        for i in 0..<60 {
            frame = engine.ingest(tS: Double(i), probeC: 50.0)
        }
        XCTAssertEqual(frame.filteredC, 50.0, accuracy: 0.01)
    }

    // MARK: - Plausibility gate

    func testPlausibilityGateRejectsHugeJump() {
        let engine = CookEngine(config: steakConfig())
        // Warm up on 40°C
        for i in 0..<20 { _ = engine.ingest(tS: Double(i), probeC: 40.0) }
        // Then a physically impossible spike
        let frame = engine.ingest(tS: 21, probeC: 200.0)
        // Filtered should not jump anywhere near 200
        XCTAssertLessThan(frame.filteredC, 45.0)
    }

    func testProbeSuspectWarningAfterThreeRejections() {
        let engine = CookEngine(config: steakConfig())
        for i in 0..<10 { _ = engine.ingest(tS: Double(i), probeC: 40.0) }
        var last: CookFrame!
        for i in 0..<3 {
            last = engine.ingest(tS: Double(11 + i), probeC: 200.0)
        }
        XCTAssertTrue(last.warnings.contains("probe_suspect"))
    }

    func testProbeSuspectReseedsAfterThirdRejection() {
        // engine.md §5.1: after 3 consecutive gate violations, assume the
        // probe moved — reseed the filter and resume tracking the new value.
        let engine = CookEngine(config: steakConfig())
        for i in 0..<10 { _ = engine.ingest(tS: Double(i), probeC: 40.0) }
        // 3 rejections at 80 (impossible jump from 40).
        var frame: CookFrame!
        for i in 0..<3 {
            frame = engine.ingest(tS: Double(11 + i), probeC: 80.0)
        }
        // Third sample: warning is up, but filter has reseeded to 80.
        XCTAssertTrue(frame.warnings.contains("probe_suspect"))
        XCTAssertEqual(frame.filteredC, 80.0, accuracy: 0.01)
        // Next sample also at 80 — should not be rejected (baseline is now 80).
        let after = engine.ingest(tS: 15, probeC: 80.0)
        XCTAssertEqual(after.filteredC, 80.0, accuracy: 0.01)
    }

    func testProbeSuspectWarningPersistsForVisibilityWindow() {
        let engine = CookEngine(config: steakConfig())
        for i in 0..<10 { _ = engine.ingest(tS: Double(i), probeC: 40.0) }
        for i in 0..<3 { _ = engine.ingest(tS: Double(11 + i), probeC: 80.0) }
        // 5 seconds later: warning still present.
        let f5 = engine.ingest(tS: 18, probeC: 80.0)
        XCTAssertTrue(f5.warnings.contains("probe_suspect"))
        // 20 seconds past reseed: warning has cleared.
        let f20 = engine.ingest(tS: 33, probeC: 80.0)
        XCTAssertFalse(f20.warnings.contains("probe_suspect"))
    }

    // MARK: - Safety integrator

    func testSafetyBelowThresholdAccumulatesNothing() {
        let engine = CookEngine(config: chickenJuicyConfig())
        var frame: CookFrame!
        for i in 0..<60 {
            frame = engine.ingest(tS: Double(i), probeC: 40.0)
        }
        for entry in frame.safety {
            XCTAssertEqual(entry.logReductionAccumulated, 0, accuracy: 1e-9)
        }
    }

    func testSalmonellaReductionAt60CClosesOver35Minutes() {
        // engine.md §8 — 60°C hold ≈ 35 min for 7-log Salmonella reduction.
        let engine = CookEngine(config: chickenJuicyConfig())
        // Slow ramp (0.1°C/s) keeps EMA lag under plausibility-gate margin.
        var t = 0.0
        var probe = 10.0
        while probe < 60.0 {
            _ = engine.ingest(tS: t, probeC: probe)
            t += 1; probe += 0.1
        }
        // Long settle so filter fully catches 60°C hold.
        for _ in 0..<300 { _ = engine.ingest(tS: t, probeC: 60.0); t += 1 }
        var last: CookFrame!
        for _ in 0..<(40 * 60) {
            last = engine.ingest(tS: t, probeC: 60.0)
            t += 1
        }
        let salmo = last.safety.first { $0.pathogenId == "salmonella_chicken" }!
        XCTAssertGreaterThanOrEqual(salmo.logReductionAccumulated, 7.0)
        XCTAssertTrue(salmo.binding)
        XCTAssertTrue(salmo.satisfied)
    }

    // MARK: - Poultry binding blocks pull_now until integral closes

    func testPoultryAtTargetTempDoesNotPullUntilSafetyCloses() {
        let engine = CookEngine(config: chickenJuicyConfig())
        // Ramp up quickly to 60°C target
        for i in 0..<20 { _ = engine.ingest(tS: Double(i), probeC: 30 + Double(i) * 1.5) }
        // At 2 minutes of hold, safety not yet closed → must not be pull_now
        var frame: CookFrame!
        for i in 0..<120 { frame = engine.ingest(tS: Double(20 + i), probeC: 60.0) }
        XCTAssertNotEqual(frame.state, .pullNow, "Cannot pull before 7-log reduction")
    }

    // MARK: - Whole muscle surface credit

    func testWholeMuscleSurfaceCreditAfter60s() {
        let engine = CookEngine(config: steakConfig())
        // Cook past 60s of cook time
        for i in 0..<90 { _ = engine.ingest(tS: Double(i), probeC: 40.0) }
        let frame = engine.ingest(tS: 91, probeC: 40.0)
        XCTAssertTrue(frame.safety.allSatisfy { $0.surfaceCredited })
        XCTAssertTrue(frame.allSafetySatisfied)
    }

    // MARK: - Carryover

    func testPasteurizationHoldPullEqualsTarget() {
        // Chicken breast in an oven — binding pathogen integral means we hold
        // at target, not pull early. Pull must equal target regardless of method.
        let profile = MeatProfiles.get("chicken_breast")!
        let d = profile.doneness.first { $0.id == "juicy_60" }!
        let config = CookConfig(profile: profile, doneness: d, thicknessM: 0.035, cookMethod: .oven)
        let engine = CookEngine(config: config)
        for i in 0..<10 { _ = engine.ingest(tS: Double(i), probeC: 25.0) }
        let frame = engine.ingest(tS: 11, probeC: 25.0)
        XCTAssertEqual(frame.pullCoreC, frame.targetCoreC, accuracy: 1e-9)
    }

    func testSousVideHasZeroCarryoverPullEqualsTarget() {
        let engine = CookEngine(config: steakConfig(doneness: "medium_rare", method: .sousVide))
        for i in 0..<10 { _ = engine.ingest(tS: Double(i), probeC: 30.0) }
        let frame = engine.ingest(tS: 11, probeC: 30.0)
        XCTAssertEqual(frame.pullCoreC, frame.targetCoreC, accuracy: 1e-9)
    }

    func testGrilledSteakHasPositiveCarryover() {
        let engine = CookEngine(config: steakConfig(doneness: "medium_rare", method: .grill))
        for i in 0..<10 { _ = engine.ingest(tS: Double(i), probeC: 40.0) }
        let frame = engine.ingest(tS: 11, probeC: 40.0)
        XCTAssertLessThan(frame.pullCoreC, frame.targetCoreC)
        XCTAssertGreaterThan(frame.targetCoreC - frame.pullCoreC, 0.5)
    }

    // MARK: - ETA

    func testEtaNilWhenRateBelowThreshold() {
        let engine = CookEngine(config: steakConfig())
        for i in 0..<30 { _ = engine.ingest(tS: Double(i), probeC: 40.0) }
        let frame = engine.ingest(tS: 31, probeC: 40.0)
        XCTAssertNil(frame.etaToPullS)
    }

    func testEtaReasonableUnderSteadyRise() {
        let engine = CookEngine(config: steakConfig(doneness: "medium", method: .pan))
        // Rising 0.5 °C/sec is too fast — use a realistic ramp.
        var temp = 30.0
        var frame: CookFrame!
        for i in 0..<300 {
            frame = engine.ingest(tS: Double(i), probeC: temp)
            temp += 0.03  // 0.03 °C/s ≈ 1.8 °C/min (realistic oven-steak rate)
        }
        if frame.filteredC < frame.pullCoreC {
            XCTAssertNotNil(frame.etaToPullS)
            XCTAssertGreaterThan(frame.etaToPullS ?? 0, 0)
        }
    }

    // MARK: - State machine

    func testPullNowWhenAtPullAndSafetySatisfied() {
        let config = steakConfig(doneness: "medium_rare", method: .grill)
        let engine = CookEngine(config: config)
        // Gentle ramp 30 → 54°C; track whether pullNow is ever reached.
        var t = 0.0
        var probe = 30.0
        var sawPullNow = false
        while probe < 54.0 {
            let f = engine.ingest(tS: t, probeC: probe)
            if f.state == .pullNow { sawPullNow = true }
            t += 1; probe += 0.1
        }
        for _ in 0..<30 {
            let f = engine.ingest(tS: t, probeC: 54.0)
            if f.state == .pullNow { sawPullNow = true }
            t += 1
        }
        XCTAssertTrue(sawPullNow, "Engine should transition through pullNow once filter clears pull temp with surface credit")
    }

    func testOvershotTriggersAboveTargetPlusTolerance() {
        let engine = CookEngine(config: steakConfig(doneness: "medium_rare"))
        // Gentle ramp up past target+tolerance (55+2=57°C).
        var t = 0.0
        var probe = 10.0
        while probe < 60.0 {
            _ = engine.ingest(tS: t, probeC: probe)
            t += 1; probe += 0.1
        }
        var frame: CookFrame!
        for _ in 0..<60 {
            frame = engine.ingest(tS: t, probeC: 60.0)
            t += 1
        }
        XCTAssertEqual(frame.state, .overshot)
    }

    // MARK: - Safety-integrator freeze on probe_suspect (engine.md §11)

    func testSafetyFrozenDuringHoldPhaseOfProbeSuspect() {
        // First 3 rejected samples (hold phase) must not credit safety — the
        // engine is still uncertain whether the probe moved or glitched.
        let engine = CookEngine(config: chickenJuicyConfig())
        var t = 0.0, probe = 40.0
        while probe < 60.0 { _ = engine.ingest(tS: t, probeC: probe); t += 1; probe += 0.1 }
        for _ in 0..<120 { _ = engine.ingest(tS: t, probeC: 60.0); t += 1 }

        let before = engine.ingest(tS: t, probeC: 60.0)
            .safety.first { $0.pathogenId == "salmonella_chicken" }!.logReductionAccumulated
        t += 1

        // Two implausible spikes (< 3 → held, safety must stay frozen).
        for _ in 0..<2 { _ = engine.ingest(tS: t, probeC: 200.0); t += 1 }
        let after = engine.ingest(tS: t, probeC: 60.0)
            .safety.first { $0.pathogenId == "salmonella_chicken" }!.logReductionAccumulated

        XCTAssertEqual(after, before, accuracy: 0.01,
                       "Safety integrator must freeze during held-sample phase")
    }

    // MARK: - Telemetry gap (engine.md §11)

    func testTelemetryGapDoesNotCreditSafety() {
        let engine = CookEngine(config: chickenJuicyConfig())
        var t = 0.0, probe = 40.0
        while probe < 60.0 { _ = engine.ingest(tS: t, probeC: probe); t += 1; probe += 0.1 }
        for _ in 0..<60 { _ = engine.ingest(tS: t, probeC: 60.0); t += 1 }

        let before = engine.ingest(tS: t, probeC: 60.0)
            .safety.first { $0.pathogenId == "salmonella_chicken" }!.logReductionAccumulated

        // 600s gap at 60°C — without the gap guard this would credit ~2.1 log.
        let afterGap = engine.ingest(tS: t + 600, probeC: 60.0)
        let after = afterGap.safety.first { $0.pathogenId == "salmonella_chicken" }!.logReductionAccumulated

        XCTAssertTrue(afterGap.warnings.contains("telemetry_gap"))
        XCTAssertEqual(after, before, accuracy: 0.01)
    }

    func testClockSkewSampleRejected() {
        let engine = CookEngine(config: steakConfig())
        _ = engine.ingest(tS: 10, probeC: 50.0)
        let frame = engine.ingest(tS: 5, probeC: 55.0)  // goes backwards
        XCTAssertTrue(frame.warnings.contains("clock_skew"))
    }

    // MARK: - EKF rate estimator (engine.md §5.3)

    func testEkfTracksSteadyRamp() {
        let config = steakConfig(doneness: "well", method: .oven)
        let engine = CookEngine(config: config)
        var t = 0.0, probe = 20.0
        var frame: CookFrame!
        while probe < 50.0 {
            frame = engine.ingest(tS: t, probeC: probe)
            t += 1; probe += 0.05  // 3 °C/min ramp
        }
        // EKF should converge near the true 3 °C/min.
        XCTAssertEqual(frame.rateCPerMin, 3.0, accuracy: 0.5)
    }

    func testEkfRateDecaysToZeroWhenHolding() {
        let engine = CookEngine(config: steakConfig(doneness: "medium", method: .pan))
        var t = 0.0, probe = 20.0
        while probe < 55.0 { _ = engine.ingest(tS: t, probeC: probe); t += 1; probe += 0.05 }
        var frame: CookFrame!
        for _ in 0..<600 { frame = engine.ingest(tS: t, probeC: 55.0); t += 1 }
        XCTAssertEqual(frame.rateCPerMin, 0, accuracy: 0.15)
    }

    // MARK: - Speculative resting (engine.md §11)

    func testSpeculativeRestingOnSustainedNegativeRate() {
        // Close to the end cooling means it was taken off. Far from it, it is
        // a dip: ending the cook there would call half-raw meat ready.
        for (stopC, expected) in [(66.0, CookState.resting), (50.0, .heating)] {
            let engine = CookEngine(config: steakConfig(doneness: "well", method: .oven))
            var t = 0.0, probe = 20.0
            while probe < stopC { _ = engine.ingest(tS: t, probeC: probe); t += 1; probe += 0.05 }
            // Gentle cooling: 0.05 °C/s (~3 °C/min) for 75 s.
            var frame: CookFrame!
            for _ in 0..<75 {
                probe -= 0.05
                frame = engine.ingest(tS: t, probeC: probe)
                t += 1
            }
            XCTAssertEqual(frame.state, expected, "\(stopC)")
        }
    }

    // MARK: - Frame roundtrip

    func testCookFrameIsEncodable() throws {
        let engine = CookEngine(config: steakConfig())
        _ = engine.ingest(tS: 0, probeC: 25.0)
        let frame = engine.ingest(tS: 1, probeC: 25.5)
        let data = try JSONEncoder().encode(frame)
        XCTAssertGreaterThan(data.count, 0)
    }
}
