import XCTest
@testable import PerfecTempEngine

/// Safety behaviour of cuts that need a log reduction, on the heating curve a
/// real oven produces: the core keeps climbing past the target temperature.
final class CookSafetyTests: XCTestCase {

    private func engine(_ profileId: String, _ donenessId: String, method: CookMethod = .oven) -> CookEngine {
        let profile = MeatProfiles.get(profileId)!
        let doneness = profile.doneness.first { $0.id == donenessId }!
        return CookEngine(config: CookConfig(profile: profile, doneness: doneness,
                                             thicknessM: profile.defaultThicknessM, cookMethod: method))
    }

    /// Climb at `rate` °C/min, one sample a second. Stops when `until` returns true.
    @discardableResult
    private func climb(_ engine: CookEngine, from startC: Double, rate: Double, startS: Double = 0,
                       maxC: Double = 95, until: (CookFrame) -> Bool) -> (frames: [CookFrame], last: CookFrame) {
        var frames: [CookFrame] = []
        var tS = startS
        repeat {
            let c = startC + rate * (tS - startS) / 60
            if c > maxC { break }
            frames.append(engine.ingest(tS: tS, probeC: c))
            tS += 1
        } while !until(frames.last!)
        return (frames, frames.last!)
    }

    private let holdCuts: [(profile: String, doneness: String, rate: Double)] = [
        ("chicken_breast", "juicy_60", 0.9), ("chicken_breast", "juicy_60", 0.4),
        ("chicken_tenderloin", "juicy_60", 2.0), ("chicken_thigh", "tender_62", 1.0),
        ("chicken_leg_bone_in", "tender_75", 0.9), ("turkey_breast", "juicy_60", 0.6),
        ("beef_ground", "fsis_safe", 2.0), ("pork_chop", "rare", 1.0), ("pork_roast", "rare", 0.5),
    ]

    // MARK: - Pull only when safe, and always when safe

    func testHoldCutsReachPullNowOnAnOvenClimbAndOnlyOnceSafe() {
        for cut in holdCuts {
            let e = engine(cut.profile, cut.doneness)
            let run = climb(e, from: 8, rate: cut.rate) { $0.state == .pullNow || $0.state == .overshot }
            XCTAssertEqual(run.last.state, .pullNow, "\(cut) must end in pull_now, not \(run.last.state)")
            for entry in run.last.safety where entry.logReductionRequired > 0 {
                XCTAssertGreaterThanOrEqual(entry.logReductionAccumulated, entry.logReductionRequired, "\(cut)")
            }
        }
    }

    func testRarePorkHoldIsBinding() {
        let e = engine("pork_chop", "rare")
        let run = climb(e, from: 15, rate: 1.0) { $0.filteredC >= 55.5 }
        XCTAssertFalse(run.last.allSafetySatisfied)
        XCTAssertNotEqual(run.last.state, .pullNow)
        XCTAssertTrue(run.last.safety.contains { $0.binding })
    }

    func testHoldCutStillOvershootsWhenLeftOnAfterPullNow() {
        let e = engine("chicken_breast", "juicy_60")
        let run = climb(e, from: 8, rate: 0.9) { $0.state == .overshot }
        XCTAssertEqual(run.last.state, .overshot)
        let pulledAt = run.frames.first { $0.state == .pullNow }!.filteredC
        XCTAssertEqual(run.last.filteredC, pulledAt + 2, accuracy: 0.2)
    }

    func testRestingAboveTargetIsNotAnOvershootForAHoldCut() {
        let e = engine("chicken_breast", "juicy_60")
        let run = climb(e, from: 8, rate: 0.9) { $0.state == .pullNow }
        e.markPulled()
        let after = climb(e, from: run.last.probeC, rate: 0.3, startS: run.last.tS + 1) { _ in e.state != .resting }
        XCTAssertNotEqual(after.last.state, .overshot)
    }

    // MARK: - Forecast

    func testSafeForecastMatchesWhenItActuallyBecomesSafe() {
        for cut in holdCuts where cut.profile != "chicken_leg_bone_in" && cut.profile != "beef_ground" {
            let e = engine(cut.profile, cut.doneness)
            let target = e.config.doneness.targetCoreC
            let early = climb(e, from: 8, rate: cut.rate) { $0.filteredC >= target - 2 }.last
            let eta = early.etaToReadyS
            let core = early.readyCoreC
            XCTAssertNotNil(eta, "\(cut)")
            let end = climb(e, from: early.probeC + cut.rate / 60, rate: cut.rate, startS: early.tS + 1) { $0.state == .pullNow }.last
            // The rate filter reads a steady oven climb about 8 % slow, so forecasts run long by the
            // same share and close in on the truth as the moment approaches.
            let actual = end.tS - early.tS
            XCTAssertEqual(eta ?? 0, actual, accuracy: max(25, actual * 0.1), "\(cut) eta")
            XCTAssertEqual(core, end.filteredC, accuracy: 0.6, "\(cut) core")
        }
    }

    func testReadyIsTheTargetWhenSafetyClosesFirst() {
        let e = engine("chicken_leg_bone_in", "tender_75")
        let f = climb(e, from: 8, rate: 0.9) { $0.filteredC >= 70 }.last
        XCTAssertTrue(f.allSafetySatisfied)
        XCTAssertEqual(f.readyCoreC, 75, accuracy: 0.01)
    }

    func testWaitingForSafetyIsOnlyTrueWhenTheKillComesLast() {
        let breast = climb(engine("chicken_breast", "juicy_60"), from: 8, rate: 0.9) { $0.filteredC >= 55 }.last
        XCTAssertTrue(breast.isWaitingForSafety)
        let leg = climb(engine("chicken_leg_bone_in", "tender_75"), from: 8, rate: 0.9) { $0.filteredC >= 55 }.last
        XCTAssertFalse(leg.isWaitingForSafety)
        let steak = climb(engine("beef_steak", "medium_rare"), from: 8, rate: 0.9) { $0.filteredC >= 45 }.last
        XCTAssertFalse(steak.isWaitingForSafety)
    }

    func testReadyEqualsPullForRedMeat() {
        let e = engine("beef_steak", "medium_rare")
        let f = climb(e, from: 20, rate: 0.9) { $0.filteredC >= 44 }.last
        XCTAssertEqual(f.readyCoreC, f.pullCoreC, accuracy: 1e-9)
        XCTAssertEqual(f.etaToReadyS ?? -1, f.etaToPullS ?? -2, accuracy: 1e-9)
    }

    func testSousVideForecastDoesNotClimbPastTheBath() {
        let e = engine("chicken_breast", "juicy_60", method: .sousVide)
        let f = climb(e, from: 20, rate: 1.0) { $0.filteredC >= 55 }.last
        // 41.6 min at 60 °C is the analytic hold, so a forecast that keeps climbing would be far shorter.
        XCTAssertGreaterThan(f.etaToReadyS ?? 0, 40 * 60)
        XCTAssertEqual(f.readyCoreC, 60, accuracy: 0.01)
    }

    func testApproachingMeansTwoMinutesFromReadyNotFromTarget() {
        let e = engine("chicken_breast", "juicy_60")
        let run = climb(e, from: 8, rate: 0.9) { $0.state == .pullNow }
        let approaching = run.frames.first { $0.state == .approachingPull }!
        XCTAssertEqual(run.last.tS - approaching.tS, 120, accuracy: 30)
    }

    // MARK: - Never serve unsafe food

    func testUnsafeCookNeverReachesDone() {
        let e = engine("chicken_breast", "juicy_60")
        let run = climb(e, from: 8, rate: 0.9) { $0.filteredC >= 60 }
        e.markPulled()
        var last = run.last
        for i in 1...1800 { last = e.ingest(tS: run.last.tS + Double(i), probeC: max(50, 60 - Double(i) * 0.005)) }
        XCTAssertFalse(last.allSafetySatisfied)
        XCTAssertEqual(last.state, .resting)
        XCTAssertTrue(last.advice.contains("Not safe"))
    }

    // MARK: - Explicit pull

    func testMarkPulledStartsRestingWhileStillClimbing() {
        let e = engine("beef_steak", "medium_rare")
        let run = climb(e, from: 20, rate: 0.9) { $0.state == .pullNow }
        e.markPulled()
        let f = e.ingest(tS: run.last.tS + 1, probeC: run.last.probeC + 0.015)
        XCTAssertEqual(f.state, .resting)
        XCTAssertGreaterThan(f.restRemainingS ?? 0, 3 * 60)
        // The forecast peak is fixed at the pull, it does not run away as the core climbs towards it.
        XCTAssertEqual(f.projectedPeakC, 55, accuracy: 0.4)
        let later = climb(e, from: f.probeC, rate: 0.6, startS: f.tS + 1) { $0.tS >= f.tS + 120 }.last
        XCTAssertEqual(later.projectedPeakC, f.projectedPeakC, accuracy: 0.05)
    }

    func testRestEndsAfterThePlannedRest() {
        let e = engine("beef_steak", "medium_rare")
        let run = climb(e, from: 20, rate: 0.9) { $0.state == .pullNow }
        e.markPulled()
        // Keeps drifting up at 0.2 °C/min, so the flat-rate rule alone would never finish.
        let end = climb(e, from: run.last.probeC, rate: 0.2, startS: run.last.tS + 1) { $0.state == .done }
        XCTAssertEqual(end.last.state, .done)
        XCTAssertEqual(end.last.tS - run.last.tS, 6 * 60, accuracy: 90)
    }

    func testBackOnHeatReturnsToHeating() {
        let e = engine("chicken_breast", "juicy_60")
        let run = climb(e, from: 8, rate: 0.9) { $0.filteredC >= 58 }
        e.markPulled()
        XCTAssertEqual(e.state, .resting)
        e.markBackOnHeat()
        let end = climb(e, from: run.last.probeC, rate: 0.9, startS: run.last.tS + 1) { $0.state == .pullNow || $0.state == .overshot }
        XCTAssertEqual(end.last.state, .pullNow)
    }

    func testPullingLateRaisesThePeak() {
        let e = engine("beef_steak", "medium_rare")
        _ = climb(e, from: 20, rate: 0.9) { $0.filteredC >= 44 }
        let onTime = e.projectedPeakC(pullingAfterReadyS: 0)
        XCTAssertEqual(onTime, 55, accuracy: 0.4)
        XCTAssertEqual(e.projectedPeakC(pullingAfterReadyS: 120) - onTime, 1.7, accuracy: 0.3)
    }

    // MARK: - Start of the cook

    /// A probe at room temperature drops fast when it goes into cold meat. That is not "pulled from the heat".
    func testWarmProbeInColdMeatIsNotTakenForResting() {
        for id in ["beef_steak", "pork_chop", "salmon", "chicken_breast"] {
            let profile = MeatProfiles.get(id)!
            let e = engine(id, profile.defaultDonenessId)
            var states: [CookState] = []
            for s in 0..<(20 * 60) {
                let t = Double(s)
                let c = 5 + 17 * exp(-t / 25) + max(0, t - 240) * 0.9 / 60
                let state = e.ingest(tS: t, probeC: c).state
                if states.last != state { states.append(state) }
            }
            XCTAssertEqual(states, [.heating], id)
        }
    }

    func testBackOnHeatIsNotUndoneWhileTheMeatIsStillCooling() {
        let e = engine("chicken_breast", "juicy_60")
        let run = climb(e, from: 8, rate: 0.9) { $0.filteredC >= 58 }
        e.markPulled()
        _ = e.ingest(tS: run.last.tS + 1, probeC: run.last.probeC)
        e.markBackOnHeat()
        var last = run.last
        for i in 2...180 { last = e.ingest(tS: run.last.tS + Double(i), probeC: run.last.probeC - Double(i) * 0.01) }
        XCTAssertEqual(last.state, .heating)
    }

    // MARK: - Holding just under the target

    func testAHoldSlightlyUnderTargetStillEndsInPullNow() {
        let e = engine("chicken_breast", "juicy_60", method: .sousVide)
        var state = climb(e, from: 40, rate: 1.0) { $0.probeC >= 59.7 }.last
        let start = state.tS
        while state.state != .pullNow && state.tS < start + 90 * 60 { state = e.ingest(tS: state.tS + 1, probeC: 59.7) }
        XCTAssertEqual(state.state, .pullNow)
        XCTAssertTrue(state.allSafetySatisfied)
    }

    // MARK: - Best possible result

    func testIdealPeakIsTheTargetForRedMeatAndTheSafePeakForAClimbingHoldCut() {
        let steak = climb(engine("beef_steak", "medium_rare"), from: 20, rate: 0.9) { $0.state == .pullNow }.last
        XCTAssertEqual(steak.idealPeakC, 55, accuracy: 0.01)
        let chicken = climb(engine("chicken_breast", "juicy_60"), from: 8, rate: 0.9) { $0.state == .pullNow }.last
        XCTAssertGreaterThan(chicken.idealPeakC, chicken.filteredC)
    }
}
