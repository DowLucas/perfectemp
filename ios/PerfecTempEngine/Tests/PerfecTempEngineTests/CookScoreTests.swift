import XCTest
@testable import PerfecTempEngine

final class CookScoreTests: XCTestCase {

    /// Medium-rare steak: target 55 °C, texture window 54...57 °C.
    private var mediumRare: DonenessLevel {
        MeatProfiles.get("beef_steak")!.doneness.first { $0.id == "medium_rare" }!
    }

    // MARK: - Grade

    func testPeakOnTargetIsBullseyeWithFullPrecision() {
        let score = CookScore(peakC: 55, doneness: mediumRare)
        XCTAssertEqual(score.grade, .bullseye)
        XCTAssertEqual(score.precision, 100)
        XCTAssertEqual(score.deviationC, 0, accuracy: 1e-9)
    }

    func testPeakInsideWindowButOffTargetIsInWindow() {
        let score = CookScore(peakC: 56.8, doneness: mediumRare)
        XCTAssertEqual(score.grade, .inWindow)
        XCTAssertEqual(score.precision, 82)
    }

    func testPeakBelowWindowIsUnder() {
        XCTAssertEqual(CookScore(peakC: 50, doneness: mediumRare).grade, .under)
    }

    func testPeakAboveWindowIsOver() {
        let score = CookScore(peakC: 60, doneness: mediumRare)
        XCTAssertEqual(score.grade, .over)
        XCTAssertEqual(score.deviationC, 5, accuracy: 1e-9)
    }

    func testPrecisionFloorsAtZero() {
        XCTAssertEqual(CookScore(peakC: 90, doneness: mediumRare).precision, 0)
    }

    /// Within 1 °C of target but outside the texture window must not be a
    /// bullseye — the window is the authority on texture.
    func testNearTargetOutsideWindowIsNotBullseye() {
        let narrow = DonenessLevel(id: "x", label: "X", targetCoreC: 55, textureWindowC: 55...57)
        XCTAssertEqual(CookScore(peakC: 54.5, doneness: narrow).grade, .under)
    }

    // MARK: - Robust peak

    func testNoSamplesGivesNoScore() {
        XCTAssertNil(CookScore(samplesC: [], doneness: mediumRare))
        XCTAssertNil(CookScore.robustPeak([]))
    }

    func testFewSamplesFallBackToPlainMax() {
        XCTAssertEqual(CookScore.robustPeak([20, 22, 21]), 22)
    }

    func testSingleSpikeIsRejected() {
        var samples = (0..<60).map { 20.0 + Double($0) * 0.5 }   // ramps to 49.5
        samples[30] = 95                                           // probe glitch
        let peak = CookScore.robustPeak(samples)!
        XCTAssertLessThan(peak, 50)
        XCTAssertGreaterThan(peak, 48)
    }

    func testSustainedPeakIsKept() {
        let samples = Array(repeating: 40.0, count: 10)
            + Array(repeating: 55.0, count: 10)
            + Array(repeating: 50.0, count: 10)
        XCTAssertEqual(CookScore.robustPeak(samples), 55)
    }

    // MARK: - Journey

    func testStageMapping() {
        XCTAssertEqual(CookJourney.stage(for: .heating), .heat)
        XCTAssertEqual(CookJourney.stage(for: .approachingPull), .approach)
        XCTAssertEqual(CookJourney.stage(for: .pullNow), .pull)
        XCTAssertEqual(CookJourney.stage(for: .overshot), .pull)
        XCTAssertEqual(CookJourney.stage(for: .resting), .rest)
        XCTAssertEqual(CookJourney.stage(for: .done), .serve)
    }

    func testHeatFractionClampsAndInterpolates() {
        XCTAssertEqual(CookJourney.heatFraction(currentC: 5, startC: 5, pullC: 50), 0)
        XCTAssertEqual(CookJourney.heatFraction(currentC: 27.5, startC: 5, pullC: 50), 0.5, accuracy: 1e-9)
        XCTAssertEqual(CookJourney.heatFraction(currentC: 60, startC: 5, pullC: 50), 1)
        XCTAssertEqual(CookJourney.heatFraction(currentC: 0, startC: 5, pullC: 50), 0)
    }

    func testHeatFractionWithStartAbovePullIsComplete() {
        XCTAssertEqual(CookJourney.heatFraction(currentC: 55, startC: 60, pullC: 50), 1)
    }

    func testDialRangeCoversStartToPastTarget() {
        let range = CookJourney.dialRange(startC: 8, targetC: 55)
        XCTAssertEqual(range.lowerBound, 8)
        XCTAssertEqual(range.upperBound, 59)
    }

    func testDialRangeDefaultsToFridgeTempAndKeepsMinimumSpan() {
        XCTAssertEqual(CookJourney.dialRange(startC: nil, targetC: 55).lowerBound, 5)
        // Resumed cook that starts hot: arc must still have a usable span.
        let hot = CookJourney.dialRange(startC: 54, targetC: 55)
        XCTAssertEqual(hot.upperBound - hot.lowerBound, 10, accuracy: 1e-9)
    }

    func testDialFraction() {
        XCTAssertEqual(CookJourney.dialFraction(tempC: 30, rangeC: 10...50), 0.5, accuracy: 1e-9)
        XCTAssertEqual(CookJourney.dialFraction(tempC: 99, rangeC: 10...50), 1)
        XCTAssertEqual(CookJourney.dialFraction(tempC: -5, rangeC: 10...50), 0)
    }
}
