import XCTest
@testable import PerfecTempEngine

/// Random cooks where the true core is known and the probe is not always in it.
/// Set COOKS and FIRST to run more of them.
final class WanderingProbeTests: XCTestCase {

    private struct SeededRandom: RandomNumberGenerator {
        var state: UInt64
        mutating func next() -> UInt64 {
            state &+= 0x9E3779B97F4A7C15
            var z = state
            z = (z ^ (z >> 30)) &* 0xBF58476D1CE4E5B9
            z = (z ^ (z >> 27)) &* 0x94D049BB133111EB
            return z ^ (z >> 31)
        }
    }

    private var seeds: Range<Int> {
        let environment = ProcessInfo.processInfo.environment
        let first = environment["FIRST"].flatMap(Int.init) ?? 0
        return first..<(first + (environment["COOKS"].flatMap(Int.init) ?? 80))
    }

    private func config(_ id: String) -> CookConfig {
        let profile = MeatProfiles.get(id)!
        return CookConfig(profile: profile, doneness: profile.doneness.first { $0.id == profile.defaultDonenessId }!,
                          thicknessM: profile.defaultThicknessM, cookMethod: .oven)
    }

    /// The one promise that matters: no "pull", no "ready to eat", unless the
    /// true core had the kill. A probe resting somewhere within 2 °C of the
    /// core cannot be told from the core, and 2 °C is a factor of two.
    func testNeverReadyBeforeTheTrueCoreIsSafe() {
        for seed in seeds {
            var random = SeededRandom(state: UInt64(seed))
            let cook = config(["chicken_breast", "turkey_breast", "chicken_thigh", "beef_ground"].randomElement(using: &random)!)
            let engine = CookEngine(config: cook)
            // What a relaunch replays: one reading in five seconds.
            let replayed = CookEngine(config: cook)
            var replayedAtS = -5.0
            let pathogens = cook.profile.pathogenIds.compactMap(Pathogens.get)
            var trueKill = [String: Double]()
            var coreC = Double.random(in: 3...12, using: &random)
            let rate = Double.random(in: 0.25...2.5, using: &random)
            var probeC = [coreC, 22, 60, 78, 95].randomElement(using: &random)!
            // Where the probe is, until when, and how fast it follows.
            var placeC: Double? = Bool.random(using: &random) ? probeC : nil
            var untilS = Double.random(in: 0...400, using: &random), tauS = 25.0
            var tS = 0.0, log = "seed \(seed) \(cook.profile.id) rate \(rate) start \(probeC)"

            while tS < 100 * 60 {
                let step = Double.random(in: 0...1, using: &random) < 0.0005 ? Double.random(in: 10...900, using: &random) : 1.5
                tS += step
                let before = coreC
                coreC = min(88, coreC + rate * step / 60)
                for p in pathogens where before > 48 {
                    trueKill[p.id, default: 0] += step / 60 * pow(10, ((before + coreC) / 2 - p.tRefC) / p.zC) / p.dRefMin
                }
                if tS >= untilS {
                    if placeC != nil { placeC = nil; untilS = tS + Double.random(in: 60...3000, using: &random) } else {
                        placeC = [22, 35, 70, 90, 130, 180].randomElement(using: &random)!
                        untilS = tS + Double.random(in: 5...1500, using: &random)
                        log += "; out to \(placeC!) at \(Int(tS)) for \(Int(untilS - tS))"
                    }
                    tauS = Double.random(in: 15...100, using: &random)
                }
                let goalC = placeC ?? coreC
                probeC = placeC == nil && abs(probeC - goalC) < 0.3 ? goalC : goalC + (probeC - goalC) * exp(-step / tauS)
                let reading = ((probeC + Double.random(in: -0.08...0.08, using: &random)) * 10).rounded() / 10
                var frames = [engine.ingest(tS: tS, probeC: reading)]
                if tS - replayedAtS >= 5 { replayedAtS = tS; frames.append(replayed.ingest(tS: tS, probeC: reading)) }

                guard let frame = frames.first(where: {
                    [.pullNow, .overshot, .done].contains($0.state) || $0.allSafetySatisfied
                }) else { continue }
                let worst = pathogens.compactMap { p in
                    cook.doneness.minLogReduction[p.id].map { (trueKill[p.id] ?? 0) / $0 }
                }.min() ?? 1
                if worst < 0.45 { XCTFail("\(frame.state) at \(Int(tS)) s, core \(coreC), kill \(worst). \(log)"); break }
            }
        }
    }

    /// Being careful must not mean silence: once the probe is back for good,
    /// the pull is announced (or that it is late), within minutes of when it
    /// could be known.
    func testAProbePutBackStillGetsToThePull() {
        for seed in seeds {
            var random = SeededRandom(state: UInt64(seed) &+ 1_000_000)
            let cook = config(["chicken_breast", "turkey_breast", "beef_steak", "pork_chop"].randomElement(using: &random)!)
            let engine = CookEngine(config: cook), perfect = CookEngine(config: cook)
            let rate = Double.random(in: 0.3...2, using: &random)
            let startC = [8.0, 22, 60, 80].randomElement(using: &random)!
            let outAtS = Double.random(in: 60...(25 / rate * 60), using: &random)
            let outForS = Double.random(in: 10...900, using: &random)
            let placeC = [22.0, 35, 90, 130, 180].randomElement(using: &random)!, tauS = Double.random(in: 15...60, using: &random)
            var coreC = 8.0, probeC = startC, tS = 0.0, toldAtS: Double?, idealAtS: Double?
            while tS < 7 * 3600, toldAtS == nil {
                tS += 1.5
                coreC = min(92, coreC + rate * 1.5 / 60)
                let goalC = (outAtS..<(outAtS + outForS)).contains(tS) ? placeC : coreC
                probeC = goalC + (probeC - goalC) * exp(-1.5 / tauS)
                func reading(_ c: Double) -> Double { ((c + Double.random(in: -0.08...0.08, using: &random)) * 10).rounded() / 10 }
                if [.pullNow, .overshot].contains(engine.ingest(tS: tS, probeC: reading(probeC)).state) { toldAtS = tS }
                if perfect.ingest(tS: tS, probeC: reading(coreC)).state == .pullNow, idealAtS == nil { idealAtS = tS }
            }
            let name = "seed \(seed) \(cook.profile.id) rate \(rate) start \(startC) out to \(placeC) at \(Int(outAtS)) for \(Int(outForS))"
            guard let toldAtS else { XCTFail("never told, \(engine.state). \(name)"); continue }
            let knowableAtS = max(idealAtS ?? toldAtS, idealAtS.map { $0 >= outAtS } == true ? outAtS + outForS : 0)
            XCTAssertLessThan(toldAtS - knowableAtS, 8 * 60, name)
        }
    }

    /// The other side of being careful: an ordinary cook must never be doubted.
    func testAnOrdinaryCookIsNeverDoubted() {
        var random = SeededRandom(state: 7)
        for profile in MeatProfiles.all {
            for doneness in profile.doneness {
                for (rate, method) in [(0.25, CookMethod.smoker), (0.9, .oven), (4.0, .grill), (8.0, .pan)] {
                    let engine = CookEngine(config: CookConfig(profile: profile, doneness: doneness,
                                                               thicknessM: profile.defaultThicknessM, cookMethod: method))
                    let name = "\(profile.id)/\(doneness.id) \(rate)"
                    var probeC = 22.0, coreC = 6.0, tS = 0.0, doubted = false
                    // Straight from the counter: the probe is still warm.
                    while tS < 8 * 3600, engine.state != .pullNow, engine.state != .overshot {
                        tS += 1.5
                        coreC += rate * 1.5 / 60
                        probeC = coreC + (probeC - coreC) * exp(-1.5 / 25)
                        let reading = ((probeC + Double.random(in: -0.1...0.1, using: &random)) * 10).rounded() / 10
                        doubted = doubted || engine.ingest(tS: tS, probeC: reading).probeDoubtS != nil
                    }
                    XCTAssertEqual(engine.state, .pullNow, name)
                    XCTAssertFalse(doubted, name)
                }
            }
        }
    }
}
