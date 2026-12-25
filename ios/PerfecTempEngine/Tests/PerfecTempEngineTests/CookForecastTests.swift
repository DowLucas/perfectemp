import XCTest
@testable import PerfecTempEngine

final class CookForecastTests: XCTestCase {

    private func engine(_ profileId: String, _ donenessId: String, method: CookMethod = .oven) -> CookEngine {
        let profile = MeatProfiles.get(profileId)!
        let doneness = profile.doneness.first { $0.id == donenessId }!
        return CookEngine(config: CookConfig(profile: profile, doneness: doneness,
                                             thicknessM: profile.defaultThicknessM, cookMethod: method))
    }

    @discardableResult
    private func climb(_ e: CookEngine, from startC: Double, to endC: Double, rate: Double, startS: Double = 0) -> CookFrame {
        var tS = startS, c = startC, frame: CookFrame!
        while c < endC { frame = e.ingest(tS: tS, probeC: c); tS += 1; c += rate / 60 }
        return frame
    }

    // MARK: - Curve

    func testForecastRunsFromNowThroughThePullToThePeakForEveryDoneness() {
        for profile in MeatProfiles.all {
            for doneness in profile.doneness {
                let e = engine(profile.id, doneness.id)
                let f = climb(e, from: 8, to: doneness.targetCoreC - 8, rate: 0.9)
                let curve = e.forecast()
                let name = "\(profile.id)/\(doneness.id)"
                XCTAssertEqual(curve.first?.tS ?? 0, f.tS, accuracy: 0.01, name)
                XCTAssertEqual(curve.first?.tempC ?? 0, f.filteredC, accuracy: 0.01, name)
                XCTAssertEqual(curve.last?.tempC ?? 0, f.projectedPeakC, accuracy: 0.1, name)
                for (a, b) in zip(curve, curve.dropFirst()) {
                    XCTAssertGreaterThan(b.tS, a.tS, name)
                    XCTAssertGreaterThanOrEqual(b.tempC, a.tempC - 0.001, name)
                }
            }
        }
    }

    /// The carryover depends on the core temperature at the pull, not on the
    /// temperature now, so the plan must not drift while the meat heats up.
    func testPullTemperatureIsTheSameFromStartToPull() {
        for profile in MeatProfiles.all {
            for doneness in profile.doneness where doneness.minLogReduction.isEmpty {
                let e = engine(profile.id, doneness.id), name = "\(profile.id)/\(doneness.id)"
                let cold = climb(e, from: 8, to: 12, rate: 0.9)
                XCTAssertEqual(cold.projectedPeakC, doneness.targetCoreC, accuracy: 0.05, name)
                let hot = climb(e, from: 12, to: cold.pullCoreC - 1, rate: 0.9, startS: cold.tS + 1)
                XCTAssertEqual(hot.pullCoreC, cold.pullCoreC, accuracy: 0.05, name)
            }
        }
    }

    func testLateForecastEndsHigher() {
        let e = engine("beef_steak", "medium_rare")
        climb(e, from: 20, to: 45, rate: 0.9)
        let onTime = e.forecast().last!, late = e.forecast(pullingAfterReadyS: 300).last!
        XCTAssertEqual(late.tempC, e.projectedPeakC(pullingAfterReadyS: 300), accuracy: 0.05)
        XCTAssertGreaterThan(late.tempC, onTime.tempC + 3)
    }

    /// Once it is past the pull point, waiting costs from here, not from the
    /// moment it should have come off.
    func testForecastMatchesTheProjectedPeakWhenAlreadyLate() {
        let e = engine("beef_steak", "medium_rare")
        let f = climb(e, from: 20, to: 57.5, rate: 0.9)
        XCTAssertEqual(f.state, .overshot)
        for lateS in [0.0, 120, 300] {
            XCTAssertEqual(e.forecast(pullingAfterReadyS: lateS).map(\.tempC).max() ?? 0,
                           e.projectedPeakC(pullingAfterReadyS: lateS), accuracy: 0.05, "\(lateS) s late")
        }
    }

    func testSousVideForecastLevelsOffAtTheTarget() {
        let e = engine("chicken_breast", "juicy_60", method: .sousVide)
        climb(e, from: 20, to: 55, rate: 1.0)
        XCTAssertEqual(e.forecast().map(\.tempC).max() ?? 0, 60, accuracy: 0.01)
    }

    func testRestForecastStartsOnTheReadingAndEndsAtThePeak() {
        let e = engine("beef_steak", "medium_rare")
        let pull = climb(e, from: 20, to: 51.6, rate: 0.9)
        e.markPulled()
        let f = climb(e, from: pull.probeC, to: pull.probeC + 1, rate: 0.5, startS: pull.tS + 1)
        let curve = e.forecast()
        XCTAssertEqual(curve.first?.tempC ?? 0, f.filteredC, accuracy: 0.05)
        XCTAssertEqual(curve.last?.tempC ?? 0, f.projectedPeakC, accuracy: 0.05)
        XCTAssertEqual((curve.last?.tS ?? 0) - f.tS, f.restRemainingS ?? 0, accuracy: 1)
    }

    func testNoForecastWithoutARate() {
        let e = engine("beef_steak", "medium_rare")
        for i in 0..<60 { _ = e.ingest(tS: Double(i), probeC: 20) }
        XCTAssertTrue(e.forecast().isEmpty)
    }

    // MARK: - Alerts

    /// Runs a cook and returns the alerts in the order they are delivered.
    private func alerts(_ e: CookEngine, rate: Double, maxC: Double, pullOn: CookState? = nil) -> [CookAlert] {
        var sent: [CookAlert] = [], last: CookFrame?, tS = 0.0, c = 8.0
        func note(_ f: CookFrame) {
            if let a = CookAlertPlan.immediate(from: last, to: f) { sent.append(a) }
            last = f
        }
        while c < maxC {
            let f = e.ingest(tS: tS, probeC: c)
            note(f)
            tS += 1
            if f.state == .resting || f.state == .done { c += 0.1 / 60 } else { c += rate / 60 }
            if f.state == pullOn, let rested = e.markPulled() { note(rested) }
            if f.state == .done || tS > 4 * 3600 { break }
        }
        return sent
    }

    func testAlertsForAWellTimedCook() {
        XCTAssertEqual(alerts(engine("beef_steak", "medium_rare"), rate: 0.9, maxC: 90, pullOn: .pullNow), [.soon, .pull, .restOver])
        XCTAssertEqual(alerts(engine("chicken_breast", "juicy_60"), rate: 0.9, maxC: 90, pullOn: .pullNow), [.soon, .pull, .restOver])
    }

    func testAlertsWhenNobodyPullsIt() {
        XCTAssertEqual(alerts(engine("beef_steak", "medium_rare"), rate: 0.9, maxC: 62), [.soon, .pull, .late])
        XCTAssertEqual(alerts(engine("chicken_breast", "juicy_60"), rate: 0.9, maxC: 75), [.soon, .pull, .late])
    }

    func testPullingChickenEarlyWarnsAndNeverSaysServe() {
        let e = engine("chicken_breast", "juicy_60")
        let before = climb(e, from: 8, to: 58, rate: 0.9)
        let pulled = e.markPulled()!
        XCTAssertEqual(CookAlertPlan.immediate(from: before, to: pulled), .notSafe)
        XCTAssertNil(CookAlertPlan.standby(for: pulled, isProbeConnected: true)[.restOver])
    }

    func testRelaunchDoesNotRepeatAnAlert() {
        let e = engine("beef_steak", "medium_rare")
        let f = climb(e, from: 20, to: 52, rate: 0.9)
        XCTAssertEqual(f.state, .pullNow)
        XCTAssertNil(CookAlertPlan.immediate(from: nil, to: f))
    }

    func testBackupFollowsTheForecastAndComesSoonerWhenTheProbeDropsOut() {
        let e = engine("beef_steak", "medium_rare")
        let f = climb(e, from: 20, to: 45, rate: 0.9)
        let on = CookAlertPlan.standby(for: f, isProbeConnected: true)
        let off = CookAlertPlan.standby(for: f, isProbeConnected: false)
        XCTAssertEqual(on[.pullBackup] ?? 0, (f.etaToReadyS ?? 0) + CookAlertPlan.backupGraceS, accuracy: 0.01)
        XCTAssertEqual(on[.pullBackup], off[.pullBackup])
        XCTAssertEqual(off[.probeQuiet], CookAlertPlan.quietAfterDisconnectS)
        XCTAssertGreaterThan(on[.probeQuiet]!, off[.probeQuiet]!)
    }

    func testRestAlertIsOnStandbyDuringASafeRest() {
        let e = engine("beef_steak", "medium_rare")
        climb(e, from: 20, to: 52, rate: 0.9)
        let f = e.markPulled()!
        XCTAssertEqual(CookAlertPlan.standby(for: f, isProbeConnected: true), [.restOver: f.restRemainingS!])
    }

    // MARK: - Score

    func testAChickenPulledOnTimeScoresFull() {
        let e = engine("chicken_breast", "juicy_60")
        var tS = 0.0, c = 8.0, f: CookFrame!
        repeat { f = e.ingest(tS: tS, probeC: c); tS += 1; c += 0.9 / 60 } while f.state != .pullNow
        let onTime = CookScore(peakC: f.projectedPeakC, doneness: e.config.doneness, idealPeakC: f.idealPeakC)
        XCTAssertEqual(onTime.grade, .bullseye)
        XCTAssertGreaterThanOrEqual(onTime.precision, 98)
        let late = CookScore(peakC: f.projectedPeakC + 5, doneness: e.config.doneness, idealPeakC: f.idealPeakC)
        XCTAssertEqual(late.grade, .over)
    }
}
