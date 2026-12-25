import ActivityKit
import AlarmKit
import Foundation
import Observation
import SwiftUI

/// Optional real alarm for the pull. It rings in silent mode and through a
/// Focus, which a notification does not. Off until the user turns it on.
@Observable
@MainActor
final class CookAlarm {
    private(set) var isOn: Bool
    /// The user turned alarms off for this app in Settings.
    private(set) var isDenied = false

    static var isSupported: Bool {
        if #available(iOS 26.0, *) { true } else { false }
    }

    @ObservationIgnored private var scheduled: (id: UUID, at: Date)?
    /// True at launch: an alarm outlives the app, and this one may have been
    /// set by a run that was killed.
    @ObservationIgnored private var mayHaveOldAlarm = true
    @ObservationIgnored private var queue: Task<Void, Never>?

    private static let defaultsKey = "alerts.alarm"

    init() { isOn = Self.isSupported && UserDefaults.standard.bool(forKey: Self.defaultsKey) }

    func refresh() {
        guard #available(iOS 26.0, *) else { return }
        isDenied = AlarmManager.shared.authorizationState == .denied
        if isDenied { isOn = false }
    }

    func setOn(_ wanted: Bool) async {
        guard #available(iOS 26.0, *) else { return }
        var allowed = wanted
        if wanted { allowed = (try? await AlarmManager.shared.requestAuthorization()) == .authorized }
        isDenied = wanted && !allowed
        isOn = allowed
        UserDefaults.standard.set(allowed, forKey: Self.defaultsKey)
        if !allowed { cancel() }
    }

    /// Keeps the alarm at the forecast time, in case nothing else gets through.
    func keep(at date: Date?, for cook: CookSession) {
        guard let date else { return cancel() }
        if let scheduled, abs(scheduled.at.timeIntervalSince(date)) < 15 { return }
        // A forecast, not a reading, so it must not say "pull".
        ring(at: date, title: "Check the \(cook.look.noun)", for: cook)
    }

    func ring(at date: Date, title: String, for cook: CookSession) {
        guard isOn, #available(iOS 26.0, *) else { return }
        cancel()
        let id = UUID(), cookID = cook.record.id
        scheduled = (id, date)
        enqueue {
            _ = try? await AlarmManager.shared.schedule(id: id, configuration: .alarm(
                schedule: .fixed(date),
                attributes: Self.attributes(title: title),
                secondaryIntent: PulledIntent(cookID: cookID),
                sound: Self.sound
            ))
        }
    }

    func cancel() {
        guard #available(iOS 26.0, *), scheduled != nil || mayHaveOldAlarm else { return }
        scheduled = nil
        mayHaveOldAlarm = false
        // The app never has more than this one alarm.
        enqueue {
            for alarm in (try? AlarmManager.shared.alarms) ?? [] { try? AlarmManager.shared.cancel(id: alarm.id) }
        }
    }

    /// One at a time, or a cancel could overtake the schedule it is meant for.
    private func enqueue(_ work: @escaping () async -> Void) {
        queue = Task { [queue] in
            await queue?.value
            await work()
        }
    }

    /// The simulator's home screen crashes on any custom alarm sound (seen on
    /// iOS 26.2: `-[AVAudioSession reporterID]: unrecognized selector`).
    private static var sound: AlertConfiguration.AlertSound {
        #if targetEnvironment(simulator)
        .default
        #else
        .named("pull.caf")
        #endif
    }

    @available(iOS 26.0, *)
    private static func attributes(title: String) -> AlarmAttributes<CookAlarmMetadata> {
        let pulled = AlarmButton(text: "I’ve pulled it", textColor: .white, systemImageName: "checkmark")
        let alert: AlarmPresentation.Alert
        if #available(iOS 26.1, *) {
            alert = .init(title: "\(title)", secondaryButton: pulled, secondaryButtonBehavior: .custom)
        } else {
            alert = .init(title: "\(title)", stopButton: .init(text: "Stop", textColor: .white, systemImageName: "stop.fill"),
                          secondaryButton: pulled, secondaryButtonBehavior: .custom)
        }
        return AlarmAttributes(presentation: AlarmPresentation(alert: alert), tintColor: Palette.pull)
    }
}

@available(iOS 26.0, *)
nonisolated struct CookAlarmMetadata: AlarmMetadata {}
