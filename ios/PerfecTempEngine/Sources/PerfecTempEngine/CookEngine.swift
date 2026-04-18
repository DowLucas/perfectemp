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
    private var tS: Double = 0
    private var filteredC: Double? = nil
    private var rateCPerMin: Double = 0
    private var logReductions: [String: Double] = [:]
    private var lastSampleT: Double? = nil
    private var probeSuspectCount: Int = 0
    private var cookStartT: Double? = nil
    private var peakDuringRest: Double? = nil
    private var restStartT: Double? = nil
    private var currentState: CookState = .heating
    private var negativeRateStartT: Double? = nil
    private var probeSuspectWarnUntilT: Double? = nil
    private var skipSafetyThisSample = false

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
            reseedEkf(probeC: probeC)
        } else {
            updateEkf(probeC: probeC, dt: dt)
        }
        rateCPerMin = kfR * 60.0

        // Safety integrator — freeze on suspect samples, telemetry gaps,
        // and the first sample after a probe-move reseed.
        if probeC > K.minSafetyTempC && !probeSuspect && !telemetryGap && !skipSafetyThisSample {
            for p in pathogens {
                let prev = logReductions[p.id] ?? 0
                let contribution = (dt / 60.0) * pow(10.0, (probeC - p.tRefC) / p.zC) / p.dRefMin
                logReductions[p.id] = prev + contribution
            }
        }

        lastSampleT = tS
        self.tS = tS

        return buildFrame(probeC: probeC, warnings: warnings)
    }

    // MARK: - EKF

    private func reseedEkf(probeC: Double) {
        kfT = probeC; kfR = 0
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
        probeSuspectWarnUntilT = nil
        skipSafetyThisSample = false
        ekfInitialized = false
    }

    // MARK: - Frame construction

    private func buildFrame(probeC: Double, warnings: [String]) -> CookFrame {
        let target = config.doneness.targetCoreC
        let carry = estimateCarryover()
        // For pasteurization-hold doneness (poultry, ground, pork-rare), pull
        // equals target — the engine holds the core at target until the safety
        // integral closes. Carryover subtraction only applies to red-meat
        // pull-early mode. Sous vide is always an equilibrium hold.
        let isPasteurizationHold = !config.doneness.minLogReduction.isEmpty
        let pull = (config.cookMethod == .sousVide || isPasteurizationHold)
            ? target
            : target - carry
        let t = filteredC ?? probeC
        let r = rateCPerMin

        var eta: Double? = nil
        if r > K.minRateForEta && t < pull {
            eta = max(0, (pull - t) / r * 60.0)
        }
        let projectedPeak = t >= pull ? t + carry : target

        let tw = config.doneness.textureWindowC
        let twRange = tw.upperBound - tw.lowerBound
        let twPos = twRange > 0 ? min(1, max(0, (t - tw.lowerBound) / twRange)) : 0

        let safety = buildSafetyEntries()
        let allSafetySatisfied = safety.allSatisfy { $0.satisfied || !$0.binding }

        updateState(t: t, pull: pull, target: target, eta: eta,
                    safetySatisfied: allSafetySatisfied, rate: r)

        let advice = generateAdvice(eta: eta, carry: carry, target: target,
                                    t: t, safetySatisfied: allSafetySatisfied)

        return CookFrame(
            tS: tS, probeC: probeC, filteredC: t, rateCPerMin: r,
            targetCoreC: target, pullCoreC: pull, etaToPullS: eta,
            projectedPeakC: projectedPeak, textureWindowPosition: twPos,
            safety: safety, allSafetySatisfied: allSafetySatisfied,
            state: currentState, advice: advice, warnings: warnings
        )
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
            let binding = !surfaceOnly && required > 0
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
                             eta: Double?, safetySatisfied: Bool, rate: Double) {
        let prev = currentState

        if prev == .resting || prev == .pullNow {
            if let p = peakDuringRest { peakDuringRest = max(p, t) } else { peakDuringRest = t }
        }

        // engine.md §11 — sustained negative rate while heating suggests the
        // cook was interrupted (oven off, meat pulled without acknowledgement).
        // Track the time rate first dropped below threshold; transition after hold.
        if currentState == .heating {
            if rate < K.speculativeRestRateCPerMin {
                if negativeRateStartT == nil { negativeRateStartT = tS }
                if let start = negativeRateStartT,
                   tS - start >= K.speculativeRestHoldS {
                    currentState = .resting
                    restStartT = tS
                    peakDuringRest = t
                    negativeRateStartT = nil
                    return
                }
            } else {
                negativeRateStartT = nil
            }
        }

        switch prev {
        case .heating:
            if t >= target + K.overshootToleranceC {
                currentState = .overshot
            } else if t >= pull && safetySatisfied {
                currentState = .pullNow
            } else if let e = eta, e <= K.approachingPullHorizonS {
                currentState = .approachingPull
            }

        case .approachingPull:
            if t >= target + K.overshootToleranceC {
                currentState = .overshot
            } else if t >= pull && safetySatisfied {
                currentState = .pullNow
            }

        case .pullNow:
            if t >= target + K.overshootToleranceC {
                currentState = .overshot
            } else if rate < -0.05 {
                currentState = .resting
                restStartT = tS
                peakDuringRest = t
            }

        case .resting:
            let restDuration = restStartT.map { tS - $0 } ?? 0
            if abs(rate) < K.restDoneRateThreshold && restDuration >= K.restDoneMinDurationS {
                currentState = .done
            }
            if t >= target + K.overshootToleranceC {
                currentState = .overshot
            }

        case .overshot, .done:
            break
        }
    }

    // MARK: - Advice

    private func generateAdvice(eta: Double?, carry: Double, target: Double,
                                t: Double, safetySatisfied: Bool) -> String {
        let restMin = max(4, Int((carry * 1.5).rounded()))
        let tentedSuffix = config.restTented ? " tented" : ""

        switch currentState {
        case .heating:
            if let e = eta, e > 900 { return "Continue cooking." }
            if let e = eta { return "~\(formatDuration(e)) to pull." }
            return "Heating. Rate too low for ETA."

        case .approachingPull:
            if !safetySatisfied { return "Hold temperature. Pasteurization still accumulating." }
            if let e = eta { return "Pull in ~\(formatDuration(e)). Rest \(restMin) min\(tentedSuffix)." }
            return "Approaching target. Rest \(restMin) min after pull."

        case .pullNow:
            return "Pull now! Rest \(restMin) min\(tentedSuffix)."

        case .resting:
            return "Resting. Carryover in progress."

        case .done:
            return "Done. Serve."

        case .overshot:
            let over = t - target
            if over < 4 {
                return String(format: "%.1f°C over target. Rest uncovered to limit rise.", over)
            }
            return String(format: "%.1f°C past target. Next cook, pull %d°C earlier.",
                          over, Int(over.rounded()))
        }
    }

    // MARK: - Carryover

    private func estimateCarryover() -> Double {
        if config.cookMethod == .sousVide { return 0 }
        let L = config.thicknessM / 2.0
        let alpha = config.profile.diffusivityM2S
        let tauRest = (L * L) / (Double.pi * Double.pi * alpha)
        let tSurfEst = Self.surfaceTempEstimates[config.cookMethod] ?? 150
        let kMethod = config.restTented ? K.kMethodTented : K.kMethodExposed
        let dTSurfCore = max(0, tSurfEst - (filteredC ?? 20))
        return K.kMeat * kMethod * dTSurfCore * (1 - exp(-K.nominalRestS / tauRest))
    }
}

private func formatDuration(_ seconds: Double) -> String {
    if seconds < 60 { return "\(Int(seconds.rounded()))s" }
    let min = Int(seconds / 60)
    let sec = Int(seconds.truncatingRemainder(dividingBy: 60).rounded())
    return sec == 0 ? "\(min) min" : "\(min)m \(sec)s"
}
