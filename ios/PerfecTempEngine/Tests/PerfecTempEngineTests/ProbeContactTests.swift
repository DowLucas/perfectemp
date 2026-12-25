import XCTest
@testable import PerfecTempEngine

/// The engine only knows what the probe reads. These cooks have a probe that is
/// not, or not yet, or no longer in the meat.
final class ProbeContactTests: XCTestCase {

    private func engine(_ profileId: String, _ donenessId: String? = nil) -> CookEngine {
        let profile = MeatProfiles.get(profileId)!
        let doneness = profile.doneness.first { $0.id == donenessId ?? profile.defaultDonenessId }!
        return CookEngine(config: CookConfig(profile: profile, doneness: doneness,
                                             thicknessM: profile.defaultThicknessM, cookMethod: .oven))
    }

    /// Feeds a reading every 1.5 s, like the real probe. `reads` gets the minutes since the start of this part.
    @discardableResult
    private func feed(_ e: CookEngine, minutes: Double, _ reads: (Double) -> Double) -> [CookFrame] {
        let startS = e.tS
        return stride(from: 1.5, through: minutes * 60, by: 1.5).map { e.ingest(tS: startS + $0, probeC: reads($0 / 60)) }
    }

    /// A probe moving from one temperature to another through air or meat.
    private func settling(from a: Double, to b: Double, tauS: Double = 25) -> (Double) -> Double {
        { b + (a - b) * exp(-$0 * 60 / tauS) }
    }

    private func kill(_ f: CookFrame) -> Double { f.safety.filter(\.binding).map(\.logReductionAccumulated).max() ?? 0 }

    // MARK: - Heat outside the meat is not kill

    func testHotProbePutIntoColdChickenIsNotReady() {
        let e = engine("chicken_breast")
        var frames = feed(e, minutes: 0.3) { _ in 78 }
        frames += feed(e, minutes: 30, settling(from: 78, to: 5))
        XCTAssertFalse(frames.contains { $0.state != .heating })
        XCTAssertEqual(kill(frames.last!), 0, accuracy: 0.01)
    }

    /// Long enough in hot water to look like meat. The fall into the cold chicken gives it away.
    func testProbeKeptHotBeforeTheCookIsForgottenOnceItIsInTheMeat() {
        let e = engine("chicken_breast")
        feed(e, minutes: 5) { _ in 78 }
        let last = feed(e, minutes: 10, settling(from: 78, to: 5)).last!
        XCTAssertEqual(last.state, .heating)
        XCTAssertFalse(last.allSafetySatisfied)
        XCTAssertEqual(kill(last), 0, accuracy: 0.01)
    }

    func testProbeWarmedInTheOvenThenPutIntoChickenNeverGetsDone() {
        let e = engine("chicken_breast")
        feed(e, minutes: 10, settling(from: 22, to: 90, tauS: 90))
        let frames = feed(e, minutes: 20, settling(from: 90, to: 5))
        XCTAssertFalse(frames.suffix(600).contains { $0.state != .heating })
    }

    func testProbeThatSlipsIntoOvenAirGivesNoPullAndNoKill() {
        for id in ["chicken_breast", "beef_steak"] {
            for airC in [90.0, 180.0] {
                let e = engine(id)
                feed(e, minutes: 27) { 8 + $0 * 0.9 }
                let before = kill(feed(e, minutes: 0.1) { _ in 32.3 }.last!)
                let out = feed(e, minutes: 45, settling(from: 32, to: airC, tauS: 90))
                XCTAssertFalse(out.contains { [.pullNow, .overshot, .resting, .done].contains($0.state) }, "\(id) \(airC)")
                XCTAssertGreaterThan(out.last!.probeDoubtS ?? 0, 60, "\(id) \(airC)")
                let told = zip(out, out.dropFirst()).compactMap { CookAlertPlan.immediate(from: $0, to: $1) }
                XCTAssertEqual(told, [.probeMoved], "\(id) \(airC)")
                let back = feed(e, minutes: 5, settling(from: airC, to: 43)).last!
                XCTAssertNil(back.probeDoubtS, "\(id) \(airC)")
                XCTAssertEqual(kill(back), before, accuracy: 0.05, "\(id) \(airC)")
                XCTAssertTrue([.heating, .approachingPull].contains(back.state), "\(id) \(airC)")
            }
        }
    }

    func testACookGoesOnToThePullAfterTheProbeWasPutBack() {
        for id in ["chicken_breast", "beef_steak", "pork_chop"] {
            let e = engine(id)
            feed(e, minutes: 30) { 8 + $0 * 0.9 }
            feed(e, minutes: 4, settling(from: 35, to: 22, tauS: 60))
            feed(e, minutes: 2, settling(from: 22, to: 38))
            var states: [CookState] = []
            for f in feed(e, minutes: 45, { 38 + $0 * 0.9 }) where states.last != f.state { states.append(f.state) }
            XCTAssertEqual(Array(states.prefix(3)), [.heating, .approachingPull, .pullNow], id)
        }
    }

    func testAProbePutBackLateIsTrustedAgain() {
        // Fell out early, noticed after 15 or 40 minutes.
        for outMinutes in [15.0, 40] {
            let e = engine("chicken_breast")
            feed(e, minutes: 5) { 8 + $0 * 0.9 }
            feed(e, minutes: outMinutes, settling(from: 12, to: 85, tauS: 90))
            let coreC = 12.5 + outMinutes * 0.9
            let back = feed(e, minutes: 8) { coreC + $0 * 0.9 + (85 - coreC) * exp(-$0 * 60 / 25) }.last!
            XCTAssertNil(back.probeDoubtS, "\(outMinutes)")
            XCTAssertNotNil(back.etaToReadyS, "\(outMinutes)")
        }
    }

    func testAShortDropoutIsCreditedAtTheLowerReading() {
        let e = engine("chicken_breast")
        feed(e, minutes: 50) { 5 + $0 }
        let before = kill(feed(e, minutes: 0.1) { _ in 55 }.last!)
        let after = e.ingest(tS: e.tS + 29, probeC: 56)
        XCTAssertLessThan(kill(after) - before, 0.12)
        let e2 = engine("chicken_breast")
        feed(e2, minutes: 50) { 5 + $0 }
        XCTAssertLessThan(kill(e2.ingest(tS: e2.tS + 29, probeC: 70)), 0.2)
    }

    func testMovingTheProbeToAColderSpotStartsTheKillAgain() {
        let e = engine("chicken_breast")
        var c = 8.0
        while e.state != .pullNow { c += 0.9 / 40; _ = e.ingest(tS: e.tS + 1.5, probeC: c) }
        let moved = feed(e, minutes: 4, settling(from: c, to: 48)).last!
        XCTAssertFalse(moved.allSafetySatisfied)
        XCTAssertEqual(moved.state, .heating)
    }

    // MARK: - Cooling that is not the end of the cook

    func testASagOnTheHeatDoesNotEndTheCook() {
        for id in ["beef_steak", "pork_chop"] {
            let e = engine(id)
            feed(e, minutes: 28) { 8 + $0 * 0.9 }
            feed(e, minutes: 2) { 33.2 - $0 * 0.4 }
            let frames = feed(e, minutes: 60) { 32.4 + $0 * 0.9 }
            XCTAssertFalse(frames.contains { $0.state == .done }, id)
            XCTAssertTrue(frames.contains { $0.state == .pullNow }, id)
        }
    }

    func testARestTheEngineAssumedEndsWhenTheMeatHeatsUpAgain() {
        let e = engine("chicken_breast")
        feed(e, minutes: 55) { 8 + $0 * 0.9 }
        let sag = feed(e, minutes: 8) { 57.5 - $0 * 0.6 }
        XCTAssertTrue(sag.contains { $0.state == .resting && !$0.allSafetySatisfied }, "taken off too early, untold")
        var c = 52.7, seen: [CookState] = []
        while c < 80, e.state != .pullNow { c += 0.9 / 40; let s = e.ingest(tS: e.tS + 1.5, probeC: c).state; if seen.last != s { seen.append(s) } }
        XCTAssertEqual(e.state, .pullNow)
        XCTAssertFalse(seen.contains(.done))
    }

    func testTakingTheProbeOutAtThePullCountsAsPulled() {
        for id in ["chicken_breast", "beef_steak"] {
            let e = engine(id)
            var c = 8.0
            while e.state != .pullNow { c += 0.9 / 40; _ = e.ingest(tS: e.tS + 1.5, probeC: c) }
            let out = feed(e, minutes: 20, settling(from: c, to: 22, tauS: 90))
            XCTAssertEqual(out.last!.state, .done, id)
            XCTAssertTrue(out.last!.allSafetySatisfied, id)
            XCTAssertNil(out.last!.probeDoubtS, id)
        }
    }

    /// Climbs to the pull, takes the probe out for 2 minutes and puts it back.
    /// `after` is the core since then, by minutes and the core at the pull.
    private func probeOutAtThePull(_ id: String, minutes: Double, after: (Double, Double) -> Double) -> [CookFrame] {
        let e = engine(id)
        var c = 8.0
        while e.state != .pullNow { c += 0.9 / 40; _ = e.ingest(tS: e.tS + 1.5, probeC: c) }
        let out = feed(e, minutes: 2, settling(from: c, to: 22, tauS: 30))
        return feed(e, minutes: minutes) { after($0, c) + (out.last!.probeC - after($0, c)) * exp(-$0 * 60 / 20) }
    }

    func testProbePutBackIntoRestingMeatDoesNotRestartTheCook() {
        for id in ["chicken_breast", "beef_steak"] {
            // Carryover: 3 °C more, then slowly down.
            let frames = probeOutAtThePull(id, minutes: 15) { m, c in c + 3 * (1 - exp(-m / 3)) - m * 0.05 }
            XCTAssertFalse(frames.contains { ![.resting, .done].contains($0.state) }, id)
            XCTAssertTrue(frames.last!.allSafetySatisfied, id)
            XCTAssertEqual(frames.last!.state, .done, id)
            XCTAssertTrue(frames.last!.isReadingMeat, id)
        }
    }

    func testProbeThatOnlySlippedOutAtThePullIsNotTakenForARestForever() {
        for id in ["chicken_breast", "beef_steak"] {
            // Still in the oven, still climbing.
            let frames = probeOutAtThePull(id, minutes: 20) { m, c in c + 1.8 + m * 0.9 }
            XCTAssertTrue([.pullNow, .overshot].contains(frames.last!.state), id)
        }
    }

    func testMeatTakenOffASlowCookUntoldIsNoticed() {
        let e = engine("turkey_breast")
        feed(e, minutes: 245) { 8 + $0 * 0.2 }
        let off = feed(e, minutes: 15) { 57 - $0 * 0.5 }
        XCTAssertEqual(off.last!.state, .resting)
        XCTAssertFalse(off.last!.allSafetySatisfied)
    }

    // MARK: - Silence

    func testARestStartsWhenTheUserSaysSoNotAtTheLastReading() {
        let e = engine("beef_steak")
        var c = 8.0
        while e.state != .pullNow { c += 0.9 / 40; _ = e.ingest(tS: e.tS + 1.5, probeC: c) }
        let pulledAtS = e.tS + 20 * 60
        let f = e.markPulled(atS: pulledAtS)!
        XCTAssertGreaterThan(f.tS + (f.restRemainingS ?? 0), pulledAtS + 3 * 60)
        XCTAssertEqual(e.ingest(tS: pulledAtS + 5, probeC: c + 1).state, .resting)
    }

    func testTheForecastSurvivesAGap() {
        let e = engine("beef_steak")
        let before = feed(e, minutes: 40) { 8 + $0 * 0.9 }.last!
        let after = e.ingest(tS: e.tS + 120, probeC: 8 + 42 * 0.9)
        XCTAssertEqual((after.etaToReadyS ?? 0) + 120, before.etaToReadyS ?? -1, accuracy: 60)
    }

    func testBackOnTheHeatCountsEvenBeforeTheEngineNoticedTheRest() {
        let e = engine("chicken_breast")
        feed(e, minutes: 55) { 8 + $0 * 0.9 }
        feed(e, minutes: 2.2) { 57.5 - $0 * 0.6 }
        XCTAssertEqual(e.state, .heating, "not noticed yet")
        e.markBackOnHeat()
        XCTAssertFalse(feed(e, minutes: 3) { 56.2 - $0 * 0.6 }.contains { $0.state == .resting })
    }
}
