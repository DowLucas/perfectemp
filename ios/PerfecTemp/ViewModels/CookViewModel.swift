import Combine
import Foundation
import Observation
import PerfecTempEngine
import SwiftData

@Observable
@MainActor
final class CookViewModel {
    // MARK: - Public state

    private(set) var frame: CookFrame?
    /// Filtered core temperature of the first frame — anchors the dial and
    /// heat-progress so they show how far the cook has come.
    private(set) var startTempC: Double?
    /// Persistent SwiftData record for this cook. Updated in place as samples arrive.
    let record: CookRecord

    // MARK: - Private

    let engine: CookEngine
    private let session: ProbeSession
    private let modelContext: ModelContext
    private var cancellable: AnyCancellable?
    private let notificationTrigger: CookNotificationTrigger
    private let sound = CookSoundService()

    private var lastNotifiedState: CookState?
    private var probeSuspectNotified = false

    /// Throttle persistence — disk writes happen at most this often.
    private static let saveInterval: TimeInterval = 5
    private var lastSaveAt: Date = .distantPast
    /// In-memory sample buffer flushed to `record.samples` on save.
    private var pendingSamples: [TemperatureSamplePayload] = []

    // MARK: - Init

    /// Start (or resume) a cook. Pass `existingRecord` to resume; otherwise a fresh
    /// active record is inserted into `modelContext`.
    init(session: ProbeSession,
         config: CookConfig,
         modelContext: ModelContext,
         existingRecord: CookRecord? = nil,
         notificationService: CookNotificationService) {
        self.session = session
        self.engine = CookEngine(config: config)
        self.modelContext = modelContext
        self.notificationTrigger = CookNotificationTrigger(
            service: notificationService,
            profileLabel: config.profile.label
        )

        if let existingRecord {
            self.record = existingRecord
            // Replay prior samples through the engine so safety integrals
            // and state machine resume from where they left off.
            for s in existingRecord.samples {
                let tS = s.ts.timeIntervalSinceReferenceDate
                let replayed = self.engine.ingest(tS: tS, probeC: s.tempC)
                if self.startTempC == nil { self.startTempC = replayed.filteredC }
                self.frame = replayed
            }
        } else {
            let r = CookRecordBuilder.makeActive(config: config)
            modelContext.insert(r)
            try? modelContext.save()
            self.record = r
        }

        subscribe()
    }

    // MARK: - API

    /// Persist the cook as ended. Idempotent.
    var isEnded: Bool { !record.isActive }

    /// Score for the cook so far, from the persisted + pending samples.
    var score: CookScore? {
        let temps = record.samples.map(\.tempC) + pendingSamples.map(\.tempC)
        return CookScore(samplesC: temps, doneness: engine.config.doneness)
    }

    func endCook() {
        guard record.isActive else { return }
        flushPending()
        record.endedAt = Date()
        if let f = frame {
            record.finalState = f.state.rawValue
            record.finalTempC = f.filteredC
        }
        try? modelContext.save()
        cancellable?.cancel()
        cancellable = nil
    }

    /// Stop the live subscription without ending the cook (e.g. view dismissed
    /// but session persists in DB so it can be resumed later).
    func detach() {
        flushPending()
        cancellable?.cancel()
        cancellable = nil
    }

    // MARK: - Private

    private func subscribe() {
        cancellable = session.temperaturePublisher
            .receive(on: DispatchQueue.main)
            .sink { [weak self] tS, tempC in
                guard let self else { return }
                let result = self.engine.ingest(tS: tS, probeC: tempC)
                if self.startTempC == nil { self.startTempC = result.filteredC }
                self.frame = result
                self.recordSample(tS: tS, tempC: tempC)
                self.handleAlerts(frame: result)
            }
    }

    private func recordSample(tS: TimeInterval, tempC: Double) {
        let date = Date(timeIntervalSinceReferenceDate: tS)
        pendingSamples.append(.init(ts: date, tempC: tempC))

        let now = Date()
        if now.timeIntervalSince(lastSaveAt) >= Self.saveInterval {
            flushPending()
            lastSaveAt = now
        }
    }

    private func flushPending() {
        guard !pendingSamples.isEmpty else { return }
        var merged = record.samples
        merged.append(contentsOf: pendingSamples)
        record.samples = merged
        pendingSamples.removeAll(keepingCapacity: true)

        if let f = frame {
            record.finalState = f.state.rawValue
            record.finalTempC = f.filteredC
        }
        try? modelContext.save()
    }

    private func handleAlerts(frame: CookFrame) {
        if frame.state != lastNotifiedState {
            lastNotifiedState = frame.state
            sound.play(for: frame.state)
            notificationTrigger.handle(frame: frame, restMinutes: nil)
        }

        let suspect = frame.warnings.contains("probe_suspect")
        if suspect && !probeSuspectNotified {
            probeSuspectNotified = true
            sound.playProbeSuspect()
        } else if !suspect {
            probeSuspectNotified = false
        }
    }
}
