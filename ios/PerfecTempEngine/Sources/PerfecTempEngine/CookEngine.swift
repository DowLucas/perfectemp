import Foundation

/// Pure computational core. Given a `CookConfig` and 1 Hz probe telemetry,
/// emits a `CookFrame` per sample containing filtered temp, pull temp, ETA,
/// and pathogen safety ledger.
///
/// See `engine.md` for full scientific basis.
/// TODO(engine.md §8): formal surface integrator against estimated surface
///   trajectory; currently credits surface after 60s cook time.
public final class CookEngine {
    private enum K {
        static let maxPhysicalRateCPerS = 0.5
        static let noiseMarginC = 1.0
        static let emaTauS = 8.0
        static let minSafetyTempC = 48.0
        static let approachingPullHorizonS = 120.0
        static let overshootToleranceC = 2.0
        static let minRateForEta = 0.05        // °C/min
        static let restDoneRateThreshold = 0.1 // °C/min
        static let restDoneMinDurationS = 60.0
        static let surfaceCreditAfterS = 60.0
        static let nominalRestS = 360.0
        static let kMeat = 0.04
        static let kMethodTented = 1.2
        static let kMethodExposed = 0.9
        // Failure-mode thresholds (engine.md §11)
        static let telemetryGapS = 30.0
        // EKF (engine.md §5.3)
        static let ekfQt = 1e-4        // process noise on T (°C²)
        static let ekfQr = 5e-6        // process noise on rate ((°C/s)²)
        static let ekfR  = 0.05        // measurement noise (°C²)
        // Speculative resting (engine.md §11)
        static let speculativeRestRateCPerMin = -0.2
        static let speculativeRestHoldS = 30.0
        static let pulledRateCPerMin = -0.05   // cooling after "pull now"
        // Cooling only means "pulled" once the meat has been seen to heat up:
        // a warm probe settling into cold meat cools too.
        static let heatingSeenRateCPerMin = 0.2
        static let heatingSeenHoldS = 30.0
        /// Slow cooks climb below that rate, but they do climb.
        static let heatingSeenRiseC = 3.0
        // A dip is not a rest: the core must have dropped this far, close
        // enough to the end that taking it off makes sense.
        static let speculativeRestFallC = 1.5
        static let speculativeRestMarginC = 5.0
        // A rest the engine assumed ends when the meat clearly heats again.
        static let restRefutedRiseC = 2.0
        static let restRefutedHoldS = 60.0
        // Proof of a real cook: a climb from cold, not a probe that was hot.
        static let coldMeatC = 40.0
        static let realClimbC = 15.0
        /// Time to get the probe into the meat before that is a problem.
        static let startDoubtS = 180.0
        /// Below this a probe that fell out after the pull is in the room.
        static let roomC = 40.0
        // A hold that settles this close under the target counts as at target.
        static let holdToleranceC = 0.5
        // Probe-suspect warning persistence (seconds of continued display
        // after the engine reseeds from a jump — so the user can see it).
        static let probeSuspectWarningS = 15.0
    }

    /// Rate-decay time constant per cook method (seconds). Short on direct
    /// heat (grill), long on sous vide where bath and core equilibrate.
    private static func tauRate(for method: CookMethod) -> Double {
        switch method {
        case .grill:    return 60
        case .pan:      return 90
        case .oven:     return 180
        case .smoker:   return 300
        case .braise:   return 400
        case .sousVide: return 600
        }
    }

    private static let surfaceTempEstimates: [CookMethod: Double] = [
        .oven: 150, .grill: 200, .pan: 180,
        .smoker: 120, .braise: 95, .sousVide: 0,
    ]

    public let config: CookConfig
    private let pathogens: [PathogenKinetics]

    // Mutable state
    private(set) var tS: Double = 0
    private var filteredC: Double? = nil
    private var rateCPerMin: Double = 0
    private var logReductions: [String: Double] = [:]
    private var lastSampleT: Double? = nil
    private var probeSuspectCount: Int = 0
    private var cookStartT: Double? = nil
    private var peakDuringRest: Double? = nil
    private var restStartT: Double? = nil
    private var restPlannedS: Double = 0
    private var restForecastPeakC: Double? = nil
    private var restIsExplicit = false
    private var restStartC: Double = 0
    private var restStartRate: Double = 0
    /// Core temperature when every required log reduction closed.
    private var safeAtC: Double? = nil
    private var risingStartT: Double? = nil
    private var hasSeenHeating = false
    private var currentState: CookState = .heating
    private var negativeRateStartT: Double? = nil
    private var probeSuspectWarnUntilT: Double? = nil
    private var skipSafetyThisSample = false

    private var pace = SteadyPace()
    private var hasHadPace = false
    private var watch = ProbeWatch()
    private var lastCreditC: Double? = nil
    /// Lowest core seen since the climb began, and in the whole cook.
    private var climbFromC: Double? = nil
    private var coldestC: Double? = nil
    private var climbPeakC: Double? = nil
    /// The probe was taken out after the pull and is measuring the room.
    private var isProbeOut = false
    /// The rest began when it was time to pull, so it is probably a real one.
    private var restFollowsPull = false
    private var restLowC: Double? = nil
    private var restRiseStartT: Double? = nil

    // EKF state: x = [T, dT/dt], P is 2×2 covariance.
    private var ekfInitialized = false
    private var kfT: Double = 0
    private var kfR: Double = 0  // °C/s
    private var kfP00: Double = 1.0
    private var kfP01: Double = 0
    private var kfP10: Double = 0
    private var kfP11: Double = 0.01

    public var state: CookState { currentState }

    public init(config: CookConfig) {
        self.config = config
        self.pathogens = config.profile.pathogenIds.compactMap(Pathogens.get)
        for p in self.pathogens { logReductions[p.id] = 0 }
    }

    /// Process one probe sample. Returns the resulting cook frame.
    @discardableResult
    public func ingest(tS: Double, probeC probeCIn: Double) -> CookFrame {
        var warnings: [String] = []
        var probeC = probeCIn

        // engine.md §11 — reject non-monotonic timestamps without altering state.
        if let last = lastSampleT, tS <= last {
            warnings.append("clock_skew")
            self.tS = last
            return buildFrame(probeC: filteredC ?? probeC, warnings: warnings)
        }

        let dt = lastSampleT.map { tS - $0 } ?? 1.0
        if cookStartT == nil { cookStartT = tS }

        // engine.md §11 — telemetry gap: do not extrapolate across it.
        // Reseed filters, skip safety integration, skip plausibility gate.
        let telemetryGap = lastSampleT != nil && dt > K.telemetryGapS
        if telemetryGap { warnings.append("telemetry_gap") }

        // Plausibility gate — hold for up to 3 consecutive bad samples to
        // filter transient glitches. After 3, assume the probe moved: flag
        // the warning and reseed from the new value so the reading resumes.
        // engine.md §5.1 / §11.
        var probeSuspect = false
        skipSafetyThisSample = false
        if let f = filteredC, !telemetryGap {
            let maxDelta = K.maxPhysicalRateCPerS * dt + K.noiseMarginC
            if abs(probeC - f) > maxDelta {
                probeSuspectCount += 1
                if probeSuspectCount < 3 {
                    probeSuspect = true
                    probeC = f  // hold last known value
                } else {
                    // Assume the probe has moved — reseed the filters. Keep
                    // the warning visible for a short window so the user
                    // sees it. Skip safety integration on this sample only
                    // (we don't yet trust the new baseline).
                    probeSuspectWarnUntilT = tS + K.probeSuspectWarningS
                    probeSuspectCount = 0
                    filteredC = probeC
                    reseedEkf(probeC: probeC)
                    skipSafetyThisSample = true
                }
            } else {
                probeSuspectCount = 0
            }
        } else if telemetryGap {
            probeSuspectCount = 0
        }

        // Emit the warning while it's still within its visibility window.
        if let until = probeSuspectWarnUntilT, tS <= until {
            if !warnings.contains("probe_suspect") { warnings.append("probe_suspect") }
        } else if probeSuspectWarnUntilT != nil {
            probeSuspectWarnUntilT = nil
        }

        // EMA filter (display) — reseed after gap, otherwise update.
        if telemetryGap || filteredC == nil {
            filteredC = probeC
        } else if let prev = filteredC {
            let alpha = 1 - exp(-dt / K.emaTauS)
            filteredC = prev + alpha * (probeC - prev)
        }

        // EKF rate estimate (engine.md §5.3)
        if telemetryGap || !ekfInitialized {
            // The meat kept heating while nobody listened, so the pace stays.
            reseedEkf(probeC: probeC, rateCPerS: kfR)
        } else {
            updateEkf(probeC: probeC, dt: dt)
        }
        rateCPerMin = kfR * 60.0

        self.tS = tS
        // A reading held back as a glitch says nothing about the probe yet.
        if !probeSuspect, let event = watch.observe(tS: tS, tempC: probeC, rateCPerMin: rateCPerMin) {
            handle(event)
        }

        if !watch.isInMeat {
            pace = SteadyPace()
        } else if !isProbeOut && !probeSuspect {
            pace.add(tS: tS, tempC: probeC)
            hasHadPace = hasHadPace || pace.cPerMin != nil
        }

        // Safety integrator — freeze on suspect samples, telemetry gaps, the
        // first sample after a probe-move reseed, and whenever the probe may
        // be outside the meat. Between two readings only the lower one counts.
        let creditC = min(probeC, lastCreditC ?? probeC)
        if creditC > K.minSafetyTempC && watch.isInMeat && !isProbeOut
            && !probeSuspect && !telemetryGap && !skipSafetyThisSample {
            for p in pathogens {
                let prev = logReductions[p.id] ?? 0
                let contribution = (dt / 60.0) * pow(10.0, (creditC - p.tRefC) / p.zC) / p.dRefMin
                logReductions[p.id] = prev + contribution
            }
        }
        lastCreditC = probeC

        lastSampleT = tS

        return buildFrame(probeC: probeC, warnings: warnings)
    }

    // MARK: - Probe contact

    private func handle(_ event: ProbeWatch.Event) {
        let isOnHeat = currentState != .resting && currentState != .done
        switch event {
        case .lost(isColder: true):
            // Taking the probe out is how many people pull. Only after a real
            // climb, or a probe that was hot from the start would end the cook.
            let isReady = currentState == .pullNow || currentState == .overshot
            guard isReady, let c = watch.knownC, let coldestC,
                  coldestC < K.coldMeatC, c - coldestC >= K.realClimbC else { return }
            startRest(atC: c, forecastPeakC: c, explicit: false)
        case .found(isColder: true):
            if !isOnHeat && (filteredC ?? 0) < K.roomC {
                isProbeOut = true
            } else if isOnHeat || !restIsExplicit {
                returnToHeat(isNewSpot: true)
            }
        case .found(isColder: false):
            // Back in the resting meat: carry on from what it reads now.
            isProbeOut = false
            restLowC = nil; restRiseStartT = nil
        case .lost(isColder: false):
            break
        }
    }

    /// Back to cooking. A new spot has a history nobody measured, so its
    /// bacteria count as alive.
    private func returnToHeat(isNewSpot: Bool) {
        currentState = .heating
        restStartT = nil; restForecastPeakC = nil; peakDuringRest = nil; restIsExplicit = false
        restLowC = nil; restRiseStartT = nil
        hasSeenHeating = false; risingStartT = nil; negativeRateStartT = nil
        climbFromC = filteredC; climbPeakC = filteredC
        if isNewSpot {
            for p in pathogens { logReductions[p.id] = 0 }
            safeAtC = nil
            coldestC = filteredC
        }
        isProbeOut = false
    }

    // MARK: - EKF

    private func reseedEkf(probeC: Double, rateCPerS: Double = 0) {
        kfT = probeC; kfR = rateCPerS
        kfP00 = 1.0; kfP01 = 0; kfP10 = 0; kfP11 = 0.01
        ekfInitialized = true
    }

    private func updateEkf(probeC: Double, dt: Double) {
        let tau = Self.tauRate(for: config.cookMethod)
        let decay = exp(-dt / tau)

        // Predict: x' = F x,  P' = F P F^T + Q
        // F = [[1, dt], [0, decay]]
        let xT = kfT + kfR * dt
        let xR = kfR * decay
        let p00p = kfP00 + (kfP01 + kfP10) * dt + kfP11 * dt * dt + K.ekfQt
        let p01p = (kfP01 + kfP11 * dt) * decay
        let p10p = (kfP10 + kfP11 * dt) * decay
        let p11p = kfP11 * decay * decay + K.ekfQr

        // Update: H = [1, 0], S = P'00 + R, K = P' H^T / S
        let y = probeC - xT
        let s = p00p + K.ekfR
        let k0 = p00p / s
        let k1 = p10p / s
        kfT = xT + k0 * y
        kfR = xR + k1 * y
        kfP00 = (1 - k0) * p00p
        kfP01 = (1 - k0) * p01p
        kfP10 = p10p - k1 * p00p
        kfP11 = p11p - k1 * p01p
    }

    public func reset() {
        tS = 0; filteredC = nil; rateCPerMin = 0
        logReductions.removeAll()
        for p in pathogens { logReductions[p.id] = 0 }
        lastSampleT = nil; probeSuspectCount = 0; cookStartT = nil
        peakDuringRest = nil; restStartT = nil; currentState = .heating
        negativeRateStartT = nil
        restPlannedS = 0; restForecastPeakC = nil; restIsExplicit = false
        safeAtC = nil; risingStartT = nil; hasSeenHeating = false
        probeSuspectWarnUntilT = nil
        skipSafetyThisSample = false
        ekfInitialized = false
        pace = SteadyPace(); hasHadPace = false
        watch = ProbeWatch(); lastCreditC = nil; isProbeOut = false
        climbFromC = nil; coldestC = nil; climbPeakC = nil; restLowC = nil; restRiseStartT = nil
    }

    // MARK: - User input

    /// The user took the meat off the heat. Works from any on-heat state,
    /// including early and after an overshoot. `atS` is when it happened, for
    /// a pull long after the last reading.
    @discardableResult
    public func markPulled(atS: Double? = nil) -> CookFrame? {
        guard currentState != .resting, currentState != .done, let latest = filteredC else { return nil }
        let t = watch.isInMeat ? latest : watch.knownC ?? latest
        startRest(atC: t, forecastPeakC: t + estimateCarryover(atC: t), explicit: true)
        restStartT = max(tS, atS ?? tS)
        return buildFrame(probeC: t, warnings: [])
    }

    /// The user put the meat back on the heat (pulled too early, or not safe
    /// yet). Also counts when the engine has not noticed the rest: a replay
    /// may notice it a little later than the live cook did.
    @discardableResult
    public func markBackOnHeat() -> CookFrame? {
        guard let t = filteredC else { return nil }
        // The core keeps cooling for a while after it goes back on.
        returnToHeat(isNewSpot: false)
        return buildFrame(probeC: t, warnings: [])
    }

    private func startRest(atC t: Double, forecastPeakC: Double, explicit: Bool) {
        restFollowsPull = currentState == .pullNow || currentState == .overshot
        currentState = .resting
        restStartT = tS
        restPlannedS = Double(restMinutes(carryC: estimateCarryover(atC: t))) * 60
        restForecastPeakC = forecastPeakC
        restIsExplicit = explicit
        restStartC = t
        restStartRate = rateCPerMin
        peakDuringRest = t
        negativeRateStartT = nil
        restLowC = nil; restRiseStartT = nil
    }

    // MARK: - Forecasts

    /// Only for looking ahead. What happens now is judged by `rateCPerMin`,
    /// which notices a change within seconds.
    private var forecastRateCPerMin: Double {
        // Just back in the meat, the quick rate is better than no forecast.
        pace.cPerMin ?? (hasHadPace ? rateCPerMin : 0)
    }

    /// Peak core temperature if the meat is pulled `lateS` seconds after it is ready.
    public func projectedPeakC(pullingAfterReadyS lateS: Double) -> Double {
        let t = filteredC ?? 20
        let pull = plannedPullC
        let ready = max(t, forecastReady(t: t, rate: forecastRateCPerMin, pull: pull).coreC)
        let atPull = config.cookMethod == .sousVide ? ready : ready + max(0, forecastRateCPerMin) * lateS / 60
        return atPull + estimateCarryover(atC: atPull)
    }

    /// The temperature curve ahead of now: the climb to the pull, then the
    /// carryover until the rest is over. Empty when it cannot be forecast.
    /// `lateS` pulls that many seconds after it is ready.
    public func forecast(pullingAfterReadyS lateS: Double = 0) -> [CurvePoint] {
        guard let t = filteredC, currentState != .done else { return [] }

        if currentState == .resting {
            guard let start = restStartT else { return [] }
            let elapsedMin = (tS - start) / 60, restMin = restPlannedS / 60
            guard elapsedMin < restMin else { return [] }
            let gain = (restForecastPeakC ?? restStartC) - restStartC
            func planned(_ x: Double) -> Double {
                restStartC + Self.carryoverRise(afterMin: x, restMin: restMin, rate: restStartRate, gainC: gain)
            }
            // Start on the real reading and ease into the planned curve.
            let miss = t - planned(elapsedMin)
            return Self.steps(from: elapsedMin, to: restMin).map { x in
                CurvePoint(tS: start + x * 60,
                           tempC: planned(x) + miss * (restMin - x) / (restMin - elapsedMin))
            }
        }

        let rate = max(0, forecastRateCPerMin)
        let ready = forecastReady(t: t, rate: forecastRateCPerMin, pull: plannedPullC)
        guard let etaS = ready.etaS, etaS.isFinite else { return [] }
        let isCapped = config.cookMethod == .sousVide
        let pullS = etaS + lateS
        // Past the pull point already: being later still adds to where it is now.
        let readyC = max(t, ready.coreC)
        let pullC = isCapped ? max(t, min(ready.coreC, t + rate * pullS / 60)) : readyC + rate * lateS / 60
        let climb = Self.steps(from: 0, to: pullS / 60).map { x -> CurvePoint in
            let c = isCapped ? min(pullC, t + rate * x) : t + (pullC - t) * (pullS > 0 ? x * 60 / pullS : 1)
            return CurvePoint(tS: tS + x * 60, tempC: c)
        }
        let gain = estimateCarryover(atC: pullC)
        let restMin = Double(restMinutes(carryC: gain))
        let rest = Self.steps(from: 0, to: restMin).dropFirst(pullS > 0 ? 1 : 0).map { x in
            CurvePoint(tS: tS + pullS + x * 60,
                       tempC: pullC + Self.carryoverRise(afterMin: x, restMin: restMin, rate: rate, gainC: gain))
        }
        return (pullS > 0 ? climb : []) + rest
    }

    private static func steps(from a: Double, to b: Double, count: Int = 14) -> [Double] {
        (0...count).map { a + (b - a) * Double($0) / Double(count) }
    }

    /// Rise after the pull: leaves at the heating rate and crests at `gainC`
    /// when the rest ends. The rate is limited so the curve never dips back.
    private static func carryoverRise(afterMin x: Double, restMin R: Double, rate: Double, gainC g: Double) -> Double {
        guard R > 0, g > 0 else { return 0 }
        let r = min(max(0, rate), 3 * g / R), u = min(x, R)
        return r * u + (3 * g - 2 * r * R) / (R * R) * u * u + (r * R - 2 * g) / (R * R * R) * u * u * u
    }

    private var requiresLogReduction: Bool { !config.doneness.minLogReduction.isEmpty }

    /// For pasteurization-hold doneness (poultry, ground, pork-rare), pull
    /// equals target. Carryover subtraction only applies to red-meat
    /// pull-early mode. Sous vide is always an equilibrium hold.
    ///
    /// The carryover depends on the core temperature at the pull, so this is
    /// the temperature that lands on the target with its own carryover.
    private lazy var plannedPullC: Double = {
        let target = config.doneness.targetCoreC
        guard config.cookMethod != .sousVide, !requiresLogReduction else { return target }
        // Converges fast: a degree of core changes the carryover by about 3 %.
        return (0..<6).reduce(target) { pull, _ in target - estimateCarryover(atC: pull) }
    }()

    /// At the pull temperature, or holding steady just under it.
    private func isAtPull(t: Double, rate: Double, pull: Double) -> Bool {
        t >= pull || (requiresLogReduction && rate <= K.minRateForEta && t >= pull - K.holdToleranceC)
    }

    /// When it will be right to pull, and the core temperature at that moment:
    /// the later of "at pull temperature" and "every log reduction closed",
    /// assuming the current heating rate continues.
    private func forecastReady(t: Double, rate: Double, pull: Double)
        -> (etaS: Double?, coreC: Double, isSafetyLast: Bool) {
        let isHeating = rate > K.minRateForEta
        let toPullS: Double?
        if isAtPull(t: t, rate: rate, pull: pull) { toPullS = 0 }
        else if isHeating { toPullS = max(0, (pull - t) / rate * 60) }
        else { toPullS = nil }

        guard requiresLogReduction, safeAtC == nil else { return (toPullS, max(pull, safeAtC ?? pull), false) }
        guard let toPullS else { return (nil, pull, true) }

        let ceilingC = config.cookMethod == .sousVide ? max(t, pull) : .infinity
        let climb = isHeating ? rate : 0
        var etaS = toPullS
        for p in pathogens {
            let remaining = (config.doneness.minLogReduction[p.id] ?? 0) - (logReductions[p.id] ?? 0)
            if remaining > 0 { etaS = max(etaS, secondsToClose(remaining, p, fromC: t, rate: climb, ceilingC: ceilingC)) }
        }
        return (etaS, max(pull, min(ceilingC, t + climb * etaS / 60)), etaS > toPullS)
    }

    /// Seconds until pathogen `p` loses another `remaining` logs, on a linear
    /// climb of `rate` °C/min that stops at `ceilingC`. Closed form of the
    /// safety integral (engine.md §8).
    private func secondsToClose(_ remaining: Double, _ p: PathogenKinetics,
                                fromC t: Double, rate: Double, ceilingC: Double) -> Double {
        func logsPerMin(_ c: Double) -> Double { pow(10, (c - p.tRefC) / p.zC) / p.dRefMin }
        guard rate > 0 else { return t > K.minSafetyTempC ? remaining / logsPerMin(t) * 60 : .infinity }

        let startC = max(t, K.minSafetyTempC)
        let scale = p.zC / (rate * M_LN10)
        let closedAtC = p.tRefC + p.zC * log10((logsPerMin(startC) + remaining / scale) * p.dRefMin)
        if closedAtC <= ceilingC { return (closedAtC - t) / rate * 60 }
        let duringClimb = scale * (logsPerMin(ceilingC) - logsPerMin(startC))
        return ((ceilingC - t) / rate + (remaining - duringClimb) / logsPerMin(ceilingC)) * 60
    }

    // MARK: - Frame construction

    private func buildFrame(probeC: Double, warnings: [String]) -> CookFrame {
        let target = config.doneness.targetCoreC
        let t = filteredC ?? probeC
        let r = rateCPerMin
        let pull = plannedPullC

        var eta: Double? = nil
        if forecastRateCPerMin > K.minRateForEta && t < pull {
            eta = max(0, (pull - t) / forecastRateCPerMin * 60.0)
        }

        let tw = config.doneness.textureWindowC
        let twRange = tw.upperBound - tw.lowerBound
        let twPos = twRange > 0 ? min(1, max(0, (t - tw.lowerBound) / twRange)) : 0

        let safety = buildSafetyEntries()
        let allSafetySatisfied = safety.allSatisfy { $0.satisfied || !$0.binding }
        if requiresLogReduction && allSafetySatisfied && safeAtC == nil { safeAtC = t }

        // No forecast from a probe that may be measuring something else.
        let isLost = !watch.isInMeat && watch.hasBeenInMeat
        let ready = isLost ? (etaS: nil, coreC: pull, isSafetyLast: false) : forecastReady(t: t, rate: forecastRateCPerMin, pull: pull)
        updateState(t: t, pull: pull, target: target, etaToReady: ready.etaS,
                    safetySatisfied: allSafetySatisfied, rate: r)

        let isResting = currentState == .resting || currentState == .done
        let projectedPeak: Double
        if isResting, let forecast = restForecastPeakC {
            projectedPeak = max(forecast, peakDuringRest ?? forecast)
        } else {
            projectedPeak = projectedPeakC(pullingAfterReadyS: 0)
        }
        let idealPeak = requiresLogReduction
            ? max(target, ready.coreC + estimateCarryover(atC: ready.coreC))
            : target
        let restRemaining = currentState == .resting
            ? restStartT.map { max(0, restPlannedS - (tS - $0)) }
            : nil

        return CookFrame(
            tS: tS, probeC: probeC, filteredC: t, rateCPerMin: r,
            targetCoreC: target, pullCoreC: pull, etaToPullS: isLost ? nil : eta,
            etaToReadyS: ready.etaS, readyCoreC: ready.coreC,
            isWaitingForSafety: ready.isSafetyLast,
            projectedPeakC: projectedPeak, idealPeakC: idealPeak,
            restRemainingS: restRemaining, textureWindowPosition: twPos,
            safety: safety, allSafetySatisfied: allSafetySatisfied,
            state: currentState,
            advice: generateAdvice(etaToReady: ready.etaS, readyC: ready.coreC, target: target,
                                   t: t, safetySatisfied: allSafetySatisfied),
            warnings: warnings,
            isReadingMeat: !isLost && !isProbeOut, probeDoubtS: probeDoubtS
        )
    }

    private var probeDoubtS: Double? {
        guard currentState == .heating || currentState == .approachingPull, let since = watch.doubtSinceS else { return nil }
        // At the start the probe is on its way into the meat.
        let doubtS = tS - since - (watch.hasBeenInMeat ? 0 : K.startDoubtS)
        return doubtS >= 0 ? doubtS : nil
    }

    private func buildSafetyEntries() -> [SafetyEntry] {
        let profile = config.profile
        let doneness = config.doneness
        let surfaceOnly = profile.surfaceContaminatedOnly
        let cookTime = cookStartT.map { tS - $0 } ?? 0

        return pathogens.map { p in
            let accumulated = logReductions[p.id] ?? 0
            let required = doneness.minLogReduction[p.id] ?? 0
            let surfaceCredited = surfaceOnly && cookTime > K.surfaceCreditAfterS
            // A doneness that asks for a log reduction needs it in the core,
            // whether or not the raw cut is only contaminated on the surface.
            let binding = required > 0
            return SafetyEntry(
                pathogenId: p.id, pathogenName: p.name,
                logReductionAccumulated: accumulated,
                logReductionRequired: required,
                surfaceCredited: surfaceCredited, binding: binding,
                satisfied: binding ? accumulated >= required : true
            )
        }
    }

    // MARK: - State machine

    private func updateState(t: Double, pull: Double, target: Double,
                             etaToReady: Double?, safetySatisfied: Bool, rate: Double) {
        // Outside the meat a reading can neither end nor finish anything.
        guard watch.isInMeat && !isProbeOut else {
            if currentState == .approachingPull { currentState = .heating }
            finishRestIfDue(rate: rate, safetySatisfied: safetySatisfied)
            refuteRest(t: t, rate: rate)
            return
        }
        trackHeating(t: t, rate: rate)
        if currentState == .resting { peakDuringRest = max(peakDuringRest ?? t, t) }

        // engine.md §11 — sustained cooling on the heat means the meat was
        // pulled (or the oven went off) without the user saying so.
        let isOnHeat = currentState != .resting && currentState != .done
        if isOnHeat && isCoolingLikeARest(t: t, pull: pull, rate: rate) {
            let start = negativeRateStartT ?? tS
            negativeRateStartT = start
            if tS - start >= K.speculativeRestHoldS {
                startRest(atC: t, forecastPeakC: t, explicit: false)
                return
            }
        } else {
            negativeRateStartT = nil
        }
        if refuteRest(t: t, rate: rate) { return }

        // Past the target is only "too late" once it is safe to stop: before
        // that the meat has to keep cooking, whatever the texture costs.
        let overshootFromC = requiresLogReduction ? safeAtC.map { max(target, $0) } : target
        let isOvershot = overshootFromC.map { t >= $0 + K.overshootToleranceC } ?? false

        switch currentState {
        case .heating, .approachingPull:
            if isOvershot {
                currentState = .overshot
            } else if safetySatisfied && isAtPull(t: t, rate: rate, pull: pull) {
                currentState = .pullNow
            } else if let e = etaToReady {
                if e <= K.approachingPullHorizonS { currentState = .approachingPull }
                // It cooled down again, so the two minutes no longer hold.
                else if e > K.approachingPullHorizonS * 2 { currentState = .heating }
            }

        case .pullNow:
            if isOvershot { currentState = .overshot }

        case .resting:
            finishRestIfDue(rate: rate, safetySatisfied: safetySatisfied)

        case .overshot, .done:
            break
        }
    }

    private func finishRestIfDue(rate: Double, safetySatisfied: Bool) {
        guard currentState == .resting, safetySatisfied else { return }
        let restDuration = restStartT.map { tS - $0 } ?? 0
        // Detected late, so part of the rest is already over: flat is enough.
        let hasSettled = !restIsExplicit && watch.isInMeat && !isProbeOut
            && abs(rate) < K.restDoneRateThreshold && restDuration >= K.restDoneMinDurationS
        if hasSettled || restDuration >= restPlannedS { currentState = .done }
    }

    private func isCoolingLikeARest(t: Double, pull: Double, rate: Double) -> Bool {
        guard hasSeenHeating else { return false }
        if currentState == .pullNow || currentState == .overshot { return rate < K.pulledRateCPerMin }
        let peak = climbPeakC ?? t
        let isNearTheEnd = peak >= (requiresLogReduction ? K.minSafetyTempC : pull - K.speculativeRestMarginC)
        return isNearTheEnd && rate < K.speculativeRestRateCPerMin && peak - t >= K.speculativeRestFallC
    }

    /// The engine took it for a rest, but the meat is heating again. What the
    /// user said themselves is never overruled.
    @discardableResult
    private func refuteRest(t: Double, rate: Double) -> Bool {
        guard currentState == .resting || currentState == .done, !restIsExplicit else { return false }
        let low = min(restLowC ?? t, t)
        restLowC = low
        guard rate > K.heatingSeenRateCPerMin else { restRiseStartT = nil; return false }
        let start = restRiseStartT ?? tS
        restRiseStartT = start
        // Meat off the heat still climbs by its carryover.
        let carryoverC = restFollowsPull ? restStartC + estimateCarryover(atC: restStartC) : low
        guard watch.isInMeat, tS - start >= K.restRefutedHoldS,
              t >= max(low, carryoverC) + K.restRefutedRiseC else { return false }
        returnToHeat(isNewSpot: isProbeOut)
        return true
    }

    private func trackHeating(t: Double, rate: Double) {
        coldestC = min(coldestC ?? t, t)
        let from = min(climbFromC ?? t, t)
        climbFromC = from
        climbPeakC = max(climbPeakC ?? t, t)
        guard !hasSeenHeating else { return }
        if t - from >= K.heatingSeenRiseC { hasSeenHeating = true; return }
        guard rate > K.heatingSeenRateCPerMin else { risingStartT = nil; return }
        let start = risingStartT ?? tS
        risingStartT = start
        hasSeenHeating = tS - start >= K.heatingSeenHoldS
    }

    // MARK: - Advice

    private func restMinutes(carryC: Double) -> Int { max(4, Int((carryC * 1.5).rounded())) }

    private func generateAdvice(etaToReady: Double?, readyC: Double, target: Double,
                                t: Double, safetySatisfied: Bool) -> String {
        let restMin = restMinutes(carryC: estimateCarryover(atC: t))
        let tentedSuffix = config.restTented ? " tented" : ""

        switch currentState {
        case .heating, .approachingPull:
            guard let e = etaToReady else { return "Heating. Rate too low for ETA." }
            if !safetySatisfied {
                return String(format: "Not safe yet. Ready in ~%@ at %.0f°C.", formatDuration(e), readyC)
            }
            if currentState == .approachingPull {
                return "Pull in ~\(formatDuration(e)). Rest \(restMin) min\(tentedSuffix)."
            }
            return e > 900 ? "Continue cooking." : "~\(formatDuration(e)) to pull."

        case .pullNow:
            return "Pull now! Rest \(restMin) min\(tentedSuffix)."

        case .resting:
            return safetySatisfied
                ? "Resting. Carryover in progress."
                : "Not safe yet. Put it back on the heat."

        case .done:
            return "Done. Serve."

        case .overshot:
            let over = t - max(target, readyC)
            if over < 4 {
                return String(format: "%.1f°C past the pull point. Rest uncovered to limit rise.", over)
            }
            return String(format: "%.1f°C past the pull point. Next cook, pull %d°C earlier.",
                          over, Int(over.rounded()))
        }
    }

    // MARK: - Carryover

    private func estimateCarryover(atC coreC: Double) -> Double {
        if config.cookMethod == .sousVide { return 0 }
        let L = config.thicknessM / 2.0
        let alpha = config.profile.diffusivityM2S
        let tauRest = (L * L) / (Double.pi * Double.pi * alpha)
        let tSurfEst = Self.surfaceTempEstimates[config.cookMethod] ?? 150
        let kMethod = config.restTented ? K.kMethodTented : K.kMethodExposed
        let dTSurfCore = max(0, tSurfEst - coreC)
        return K.kMeat * kMethod * dTSurfCore * (1 - exp(-K.nominalRestS / tauRest))
    }
}

private func formatDuration(_ seconds: Double) -> String {
    if seconds < 60 { return "\(Int(seconds.rounded()))s" }
    let min = Int(seconds / 60)
    let sec = Int(seconds.truncatingRemainder(dividingBy: 60).rounded())
    return sec == 0 ? "\(min) min" : "\(min)m \(sec)s"
}
