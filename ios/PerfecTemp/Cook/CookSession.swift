import Foundation
import Observation
import PerfecTempEngine
import SwiftData

/// One running cook: feeds readings to the engine, keeps the curve and saves.
/// It knows nothing about screens, alerts or Bluetooth, and it outlives them.
@Observable
@MainActor
final class CookSession {
    let record: CookRecord
    let config: CookConfig

    private(set) var frame: CookFrame?
    /// Temperature curve ahead of now: the climb, then the carryover.
    private(set) var ahead: [CurvePoint] = []
    /// Peak if it is pulled on time, 2 minutes late and 5 minutes late.
    private(set) var peaksWhenPulledC: [Double] = []
    /// When it will be right to pull. Holds still while the forecast wobbles.
    var readyAt: Date? { steadyReady.atS.map(Date.init(timeIntervalSinceReferenceDate:)) }
    private var steadyReady = SteadyTime()
    private(set) var pulledPoint: CurvePoint?
    private(set) var restEndsAt: Date?
    private(set) var safeAt: Date?
    private(set) var doneAt: Date?
    private(set) var peakC: Double?
    var isProbeConnected = false

    static let latenessS: [Double] = [0, 120, 300]

    private let engine: CookEngine
    private let modelContext: ModelContext
    private var samples: [TemperatureSamplePayload]
    private var smoothed: [CurvePoint] = []
    @ObservationIgnored private var lastSavedAt = Date.distantPast

    /// One stored sample per 5 s is plenty for a curve that moves a degree a
    /// minute, and keeps a six-hour smoke small enough to rewrite.
    private static let sampleInterval: TimeInterval = 5
    private static let saveInterval: TimeInterval = 30
    /// The engine needs a few readings to notice that the probe has left the
    /// meat. Those before it do not belong in the curve either.
    private static let noticeDelay: TimeInterval = 12

    /// Starts a new cook, or picks up `record` where it stopped.
    init?(record: CookRecord, in modelContext: ModelContext) {
        guard let config = record.makeConfig() else { return nil }
        self.record = record
        self.config = config
        self.modelContext = modelContext
        engine = CookEngine(config: config)
        samples = record.samples
        replay()
    }

    // MARK: - Derived

    var look: MeatLook { .forProfile(id: config.profile.id) }
    var donenessWord: String { config.doneness.word(for: config.profile.id) }
    var state: CookState { frame?.state ?? .heating }
    var requiresKill: Bool { !config.doneness.minLogReduction.isEmpty }
    var isOnHeat: Bool { state != .resting && state != .done }
    /// Off the heat before the required log reduction was reached.
    var isUnsafeRest: Bool { state == .resting && frame?.allSafetySatisfied == false }
    /// Last temperature that was the meat's own.
    var coreC: Double { smoothed.last?.tempC ?? frame?.filteredC ?? 0 }
    var isProbeMoved: Bool { frame.map(CookAlertPlan.isProbeMoved) ?? false }
    var lastReadingAt: Date? { frame.map { Date(timeIntervalSinceReferenceDate: $0.tS) } }

    /// Cook so far, without the dip of a warm probe settling into cold meat.
    /// Always at least two points once there is a reading.
    var past: [CurvePoint] {
        let curve = smoothed.withoutSettling()
        guard curve.count == 1, let only = curve.first else { return curve }
        return [CurvePoint(tS: only.tS - 1, tempC: only.tempC), only]
    }

    /// The curves behind `peaksWhenPulledC`, from now to the end of the rest.
    var futureCurves: [[CurvePoint]] { Self.latenessS.map { engine.forecast(pullingAfterReadyS: $0) } }

    // MARK: - Readings

    /// Returns the alert this reading calls for, if any.
    func ingest(tS: TimeInterval, tempC: Double) -> CookAlert? {
        let before = frame
        let next = engine.ingest(tS: tS, probeC: tempC)
        apply(next)
        if tS - (samples.last?.ts.timeIntervalSinceReferenceDate ?? 0) >= Self.sampleInterval {
            samples.append(.init(ts: Date(timeIntervalSinceReferenceDate: tS), tempC: tempC,
                                 isMeat: next.isReadingMeat ? nil : false))
        }
        if before?.state != next.state || Date().timeIntervalSince(lastSavedAt) >= Self.saveInterval { save() }
        return CookAlertPlan.immediate(from: before, to: next)
    }

    // MARK: - User input

    func markPulled() -> CookAlert? {
        let before = frame, now = Date()
        guard let next = engine.markPulled(atS: now.timeIntervalSinceReferenceDate) else { return nil }
        record.pulledAt = now
        apply(next)
        save()
        return CookAlertPlan.immediate(from: before, to: next)
    }

    func markBackOnHeat() {
        guard let next = engine.markBackOnHeat() else { return }
        record.backOnHeatAt = Date()
        apply(next)
        save()
    }

    func finish() {
        record.endedAt = doneAt ?? Date()
        if isOnHeat {
            record.pulledAt = nil
        } else if let noticedAt = pulledPoint.map({ Date(timeIntervalSinceReferenceDate: $0.tS) }) {
            // The user's own moment is later when the probe had gone quiet.
            record.pulledAt = max(noticedAt, record.pulledAt ?? noticedAt)
        }
        save()
    }

    func save() {
        record.samples = samples
        if let frame {
            record.finalState = frame.state.rawValue
            record.finalTempC = coreC
            record.isSafe = requiresKill ? frame.allSafetySatisfied : nil
        }
        try? modelContext.save()
        lastSavedAt = Date()
    }

    // MARK: - Private

    /// Runs the stored samples through a fresh engine, with the user's own
    /// input at the moments it was given, so safety and rest carry on.
    private func replay() {
        var input: [(at: Date, apply: () -> CookFrame?)] = []
        if let at = record.pulledAt {
            input.append((at, { [engine] in engine.markPulled(atS: at.timeIntervalSinceReferenceDate) }))
        }
        if let at = record.backOnHeatAt { input.append((at, engine.markBackOnHeat)) }
        input.sort { $0.at < $1.at }

        for sample in samples {
            while let next = input.first, next.at <= sample.ts {
                if let frame = next.apply() { apply(frame) }
                input.removeFirst()
            }
            apply(engine.ingest(tS: sample.ts.timeIntervalSinceReferenceDate, probeC: sample.tempC))
        }
        for next in input { if let frame = next.apply() { apply(frame) } }
    }

    private func apply(_ next: CookFrame) {
        let before = frame?.state
        if frame?.isReadingMeat == true && !next.isReadingMeat { forgetReadings(since: next.tS - Self.noticeDelay) }
        let now = Date(timeIntervalSinceReferenceDate: next.tS)
        frame = next
        steadyReady.follow(etaS: next.etaToReadyS, nowS: next.tS)
        // On the heat, the curve and the time appear together.
        ahead = next.isReadingMeat && (readyAt != nil || !isOnHeat) ? engine.forecast() : []

        let point = next.isReadingMeat ? CurvePoint(tS: next.tS, tempC: next.filteredC) : smoothed.last
            ?? CurvePoint(tS: next.tS, tempC: next.filteredC)
        if !next.isReadingMeat {
            // Nothing to add to the curve of the meat.
        } else if let last = smoothed.indices.last, last > 0,
           smoothed[last].tS - smoothed[last - 1].tS < Self.sampleInterval {
            smoothed[last] = point
        } else if smoothed.last?.tS != point.tS {
            smoothed.append(point)
        }

        restEndsAt = next.restRemainingS.map { now.addingTimeInterval($0) }
        if requiresKill && next.allSafetySatisfied && safeAt == nil { safeAt = now }

        switch next.state {
        case .resting, .done:
            if pulledPoint == nil { pulledPoint = point }
            peakC = max(peakC ?? point.tempC, point.tempC)
            if next.state == .done && before != .done { doneAt = now }
        default:
            pulledPoint = nil; doneAt = nil; peakC = nil
            guard next.isReadingMeat else { return }
            peaksWhenPulledC = Self.latenessS.map { engine.projectedPeakC(pullingAfterReadyS: $0) }
            record.idealPeakC = next.idealPeakC
        }
    }

    private func forgetReadings(since tS: Double) {
        // The curve always keeps one point.
        while smoothed.count > 1, let last = smoothed.last, last.tS > tS { smoothed.removeLast() }
        for index in samples.indices.reversed() {
            guard samples[index].ts.timeIntervalSinceReferenceDate > tS else { break }
            samples[index].isMeat = false
        }
    }
}
