import Foundation
import Observation
import PerfecTempEngine
import SwiftData
import UIKit

/// Owns the cook for the whole life of the app. Created at launch, before any
/// screen exists, because iOS may start the app in the background for a
/// Bluetooth event or a Lock Screen button. Views only read it.
@Observable
@MainActor
final class CookCoordinator {
    static let shared = CookCoordinator()

    let ble = BLEManager()
    let alerts = CookAlerts()

    private(set) var cook: CookSession?
    /// Cook that just ended, until its result has been seen.
    private(set) var finished: CookRecord?

    @ObservationIgnored private let modelContext = PersistenceController.shared.container.mainContext
    @ObservationIgnored private let activity = CookActivity()

    /// A finished cook nobody closed is closed after this long.
    private static let closeAfterDone: TimeInterval = 30 * 60

    private init() {
        ble.onReading = { [weak self] in self?.receive(probeID: $0, tS: $1, tempC: $2) }
        ble.onConnectionChange = { [weak self] in self?.connectionChanged($0) }
        CookIntentBridge.markPulled = { [weak self] id in self?.markPulled(cookID: id) }
        alerts.onPulled = { [weak self] id in self?.markPulled(cookID: id) }
    }

    /// Picks up the cook that was running when the app last stopped.
    func resumeAfterLaunch() {
        if let record = ResumeService.resumable(in: modelContext) { run(record) }
        activity.adopt(cookID: cook?.record.id)
        if cook == nil { alerts.cancelAll() }
    }

    // MARK: - From the screens, notifications and Live Activity

    func start(_ config: CookConfig) {
        guard cook == nil else { return }
        finished = nil
        let record = CookRecordBuilder.makeActive(config: config, probeID: ble.connectedSession?.id)
        modelContext.insert(record)
        run(record)
        cook?.save()
        Task {
            await alerts.requestAuthorizationIfNeeded()
            if let cook { activity.show(cook) }
        }
    }

    func markPulled(cookID: UUID? = nil) {
        guard let cook, cookID == nil || cookID == cook.record.id else { return }
        let alert = cook.markPulled()
        alerts.clearDelivered(for: cook)
        // Whoever pressed the button is looking at the app, the Lock Screen or
        // an alert, and still has to hear that the food is not safe.
        publish(cook, alert: alert, isUrgent: true)
    }

    func markBackOnHeat() {
        guard let cook else { return }
        cook.markBackOnHeat()
        alerts.clearDelivered(for: cook)
        publish(cook, alert: nil, isUrgent: true)
    }

    func finish() {
        guard let cook else { return }
        cook.finish()
        activity.end(cook)
        finished = cook.record
        close(cook)
    }

    func delete() {
        guard let cook else { return }
        activity.end(nil)
        close(cook)
        modelContext.delete(cook.record)
        try? modelContext.save()
    }

    func closeResult() { finished = nil }

    // MARK: - App lifecycle

    func didBecomeActive() {
        ble.resume()
        Task { await alerts.refreshAuthorization() }
        guard let cook else { return }
        if isLongDone(cook) { return finish() }
        // The system ends an activity after 8 hours, and only a visible app
        // may start a new one.
        activity.show(cook)
    }

    func didEnterBackground() {
        cook?.save()
        if cook == nil { ble.pause() }
    }

    // MARK: - Private

    private func run(_ record: CookRecord) {
        guard let session = CookSession(record: record, in: modelContext) else { return }
        cook = session
        session.isProbeConnected = record.probeID.flatMap { ble.sessions[$0] }?.connectionState == .connected
        ble.follow(record.probeID)
    }

    private func close(_ cook: CookSession) {
        alerts.cancelAll()
        self.cook = nil
        ble.follow(nil)
        if UIApplication.shared.applicationState == .background { ble.pause() }
    }

    private func receive(probeID: UUID, tS: TimeInterval, tempC: Double) {
        guard let cook, cook.record.probeID == probeID else { return }
        let before = (cook.state, cook.isProbeMoved, cook.readyAt == nil)
        let alert = cook.ingest(tS: tS, tempC: tempC)
        cook.isProbeConnected = true
        publish(cook, alert: alert, isUrgent: before != (cook.state, cook.isProbeMoved, cook.readyAt == nil))
        if isLongDone(cook) { finish() }
    }

    private func connectionChanged(_ session: ProbeSession) {
        guard let cook else { return }
        // Started from a record of an older version, which has no probe.
        if cook.record.probeID == nil { cook.record.probeID = session.id }
        guard cook.record.probeID == session.id else { return }
        cook.isProbeConnected = session.connectionState == .connected
        publish(cook, alert: nil, isUrgent: true)
    }

    private func publish(_ cook: CookSession, alert: CookAlert?, isUrgent: Bool) {
        if let alert { alerts.deliver(alert, for: cook) }
        alerts.keepStandby(for: cook)
        // A cook has nothing to show until its first reading.
        if activity.isMissing && UIApplication.shared.applicationState == .active {
            activity.show(cook)
        } else {
            activity.update(cook, now: isUrgent)
        }
    }

    private func isLongDone(_ cook: CookSession) -> Bool {
        let restedAt = cook.isUnsafeRest ? nil : cook.doneAt ?? cook.restEndsAt
        return restedAt.map { Date().timeIntervalSince($0) > Self.closeAfterDone } ?? false
    }
}
