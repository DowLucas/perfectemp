import Foundation

/// Decides whether the readings can be the core of the meat (engine.md §11).
///
/// A core changes slowly. Air, water and a probe being moved do not, so a
/// change no core can make means the probe left the meat. It counts as back
/// once the readings are calm again and no hotter than the core can have
/// become in the meantime. When in doubt the answer is no: heat measured
/// outside the meat must never count as bacteria killed.
struct ProbeWatch {
    enum Event: Equatable {
        /// Left the meat, towards colder or hotter surroundings.
        case lost(isColder: Bool)
        /// Back in the meat. Colder means a spot whose history is unknown.
        case found(isColder: Bool)
    }

    private struct Reading {
        var tS, tempC: Double
        /// Slow average of the climb at that moment.
        var paceCPerMin: Double
    }

    private enum K {
        /// Water boils off at the surface long before a core gets this hot.
        static let maxCoreC = 100.0
        /// Fastest a core moves, with room for a thin cut in a hot pan.
        static let maxRiseCPerMin = 12.0
        static let maxFallCPerMin = 6.0
        /// Once it is warm a core also cannot suddenly speed up: that is a
        /// probe sliding out. The pace just before is the measure, averaged
        /// slowly so that the slide itself hardly moves it.
        static let paceTauS = 60.0
        static let maxPaceFactor = 2.0
        static let minPaceLimitCPerMin = 3.0
        /// Stricter when coming back, so that a probe still cooling in air
        /// is judged by where it ends up.
        static let maxFallWhenCalmCPerMin = 2.0
        static let noiseC = 0.8
        static let warmNoiseC = 0.4
        static let windowS = 12.0
        static let calmForS = 30.0
        /// Readings further apart than this are a gap, not a slope.
        static let gapS = 30.0
        /// While nobody measured it, the core is taken to climb on at its
        /// old pace, but not further than this.
        static let minUnseenRiseCPerMin = 0.5
        static let maxUnseenRiseC = 30.0
        static let maxUnseenRiseCPerMin = 2.5
        static let sameSpotC = 3.0
        /// Tighter towards hot, where a mistake would count as bacteria killed.
        static let hotterSpotC = 2.0
        /// Up to here no bacteria die, so a calm reading is good enough.
        /// Hotter than expected may be hot water or oven air and has to prove
        /// itself: meat keeps climbing evenly, everything else levels off.
        static let coldMeatC = 40.0
        static let climbC = 2.0
        static let climbForS = 240.0
        static let climbUnevenness = 0.4
        static let climbNoiseC = 0.15
    }

    /// True once the probe has been seen in the meat, whatever happened later.
    var hasBeenInMeat: Bool { known != nil }
    private(set) var isInMeat = false
    /// Start of the doubt, nil while the probe is in the meat.
    private(set) var doubtSinceS: Double?

    private var recent: [Reading] = []
    /// Last reading taken for the core.
    private var known: Reading?
    /// Last one from a spot that was seen climbing: certain to be the meat.
    private var meat: Reading?
    private var calmSinceS: Double?
    /// Calm readings since then, while they still have to prove themselves.
    private var climb: [Reading] = []
    private var coldestInMeatC: Double?
    private var paceCPerMin = 0.0

    var knownC: Double? { known?.tempC }

    mutating func observe(tS: Double, tempC: Double, rateCPerMin: Double) -> Event? {
        let last = recent.last
        paceCPerMin += (rateCPerMin - paceCPerMin) * (1 - exp(-(last.map { tS - $0.tS } ?? 0) / K.paceTauS))
        let now = Reading(tS: tS, tempC: tempC, paceCPerMin: paceCPerMin)
        recent.removeAll { tS - $0.tS > K.windowS }
        let reference = recent.first ?? last
        recent.append(now)

        if isInMeat {
            guard let reference, !isPlausible(now, after: reference) else {
                known = now
                let coldest = min(coldestInMeatC ?? tempC, tempC)
                coldestInMeatC = coldest
                if reference.map({ $0.tempC - coldest >= K.climbC }) == true { meat = reference }
                return nil
            }
            isInMeat = false
            doubtSinceS = tS
            known = reference
            calmSinceS = nil
            climb = []
            recent = [now]
            return .lost(isColder: tempC < reference.tempC)
        }

        doubtSinceS = doubtSinceS ?? tS
        guard isCalm(now, after: reference, rateCPerMin: rateCPerMin) else {
            calmSinceS = nil
            climb = []
            recent = [now]
            return nil
        }
        let since = calmSinceS ?? tS
        calmSinceS = since
        guard tS - since >= K.calmForS else { return nil }

        guard isExpected(now) || isProven(now) else { return nil }
        let isColder = known.map { tempC < $0.tempC - K.sameSpotC } ?? false
        isInMeat = true
        doubtSinceS = nil
        known = now
        climb = []
        coldestInMeatC = isColder ? tempC : min(coldestInMeatC ?? tempC, tempC)
        return .found(isColder: isColder)
    }

    /// What the core would read by now, or colder.
    private func isExpected(_ now: Reading) -> Bool {
        if now.tempC <= K.coldMeatC { return true }
        guard let meat else { return false }
        return now.tempC <= meat.tempC + min(K.maxUnseenRiseC, unseenRise(since: meat, until: now)) + K.hotterSpotC
    }

    private mutating func isProven(_ now: Reading) -> Bool {
        // Still cooling down from wherever it was.
        if let first = climb.first, now.tempC < first.tempC { climb = [] }
        climb.append(now)
        guard let first = climb.first, now.tS - first.tS >= K.climbForS, now.tempC - first.tempC >= K.climbC else { return false }
        let marks = (0...4).compactMap { quarter in
            climb.first { $0.tS >= first.tS + (now.tS - first.tS) * Double(quarter) / 4 }?.tempC
        }
        let even = (now.tempC - first.tempC) / 4
        let isEven = zip(marks, marks.dropFirst()).allSatisfy {
            abs($1 - $0 - even) <= even * K.climbUnevenness + K.climbNoiseC
        }
        guard isEven else {
            // Look at the newest part only, or one bad stretch would count forever.
            climb.removeAll { now.tS - $0.tS > K.climbForS * 0.75 }
            return false
        }
        guard let meat else { return true }
        // The old pace may be that of a spot the probe had slid to, so there
        // is more room here than for a reading without this proof.
        return now.tempC <= meat.tempC + K.maxUnseenRiseC + K.maxUnseenRiseCPerMin * (now.tS - meat.tS) / 60
    }

    private func unseenRise(since before: Reading, until now: Reading) -> Double {
        // A probe still warming up in its new spot is faster than the meat.
        min(K.maxUnseenRiseCPerMin, max(K.minUnseenRiseCPerMin, before.paceCPerMin)) * (now.tS - before.tS) / 60
    }

    /// Could the core have gone from `before` to `now`?
    private func isPlausible(_ now: Reading, after before: Reading) -> Bool {
        guard now.tempC < K.maxCoreC else { return false }
        let minutes = (now.tS - before.tS) / 60, change = now.tempC - before.tempC
        if now.tS - before.tS > K.gapS {
            return (now.tempC <= K.coldMeatC || change <= unseenRise(since: before, until: now) + K.hotterSpotC)
                && change >= -K.maxFallWhenCalmCPerMin * minutes - K.sameSpotC
        }
        if now.tempC > K.coldMeatC,
           change > max(K.minPaceLimitCPerMin, before.paceCPerMin * K.maxPaceFactor) * minutes + K.warmNoiseC { return false }
        return change <= K.maxRiseCPerMin * minutes + K.noiseC && change >= -K.maxFallCPerMin * minutes - K.noiseC
    }

    private func isCalm(_ now: Reading, after before: Reading?, rateCPerMin: Double) -> Bool {
        guard now.tempC < K.maxCoreC else { return false }
        guard let before else { return true }
        let minutes = (now.tS - before.tS) / 60, change = now.tempC - before.tempC
        // Over a few seconds noise hides a slow fall, so the filtered rate has a say too.
        return change <= K.maxRiseCPerMin * minutes + K.noiseC
            && change >= -K.maxFallWhenCalmCPerMin * minutes - K.noiseC
            && rateCPerMin >= -K.maxFallWhenCalmCPerMin
    }
}
