import AudioToolbox
import Observation
import PerfecTempEngine
import UIKit
import UserNotifications

/// Turns the engine's alert rules into notifications. Three kinds: sent right
/// away, kept ready in case the app or the probe goes quiet, and one reminder.
@Observable
@MainActor
final class CookAlerts: NSObject {
    /// Nil until it has been read. False means the user said no.
    private(set) var isAllowed: Bool?
    let alarm = CookAlarm()

    @ObservationIgnored var onPulled: ((UUID) -> Void)?

    @ObservationIgnored private let center = UNUserNotificationCenter.current()
    /// Fire times of the pending standby alerts.
    @ObservationIgnored private var standby: [CookAlert: Date] = [:]
    /// Both true at launch, because an earlier run may have left some.
    @ObservationIgnored private var mayHaveReminder = true
    @ObservationIgnored private var mayHaveOldStandby = true
    @ObservationIgnored private var hasProbeMoved = false
    @ObservationIgnored private var sounds: [String: SystemSoundID] = [:]

    private static let categoryID = "PULL"
    nonisolated private static let pulledActionID = "MARK_PULLED"
    private static let reminderID = "reminder"
    private static let reminderDelayS: TimeInterval = 60

    override init() {
        super.init()
        center.delegate = self
        center.setNotificationCategories([UNNotificationCategory(
            identifier: Self.categoryID,
            actions: [UNNotificationAction(identifier: Self.pulledActionID, title: "I’ve pulled it")],
            intentIdentifiers: []
        )])
    }

    // MARK: - Permission

    func requestAuthorizationIfNeeded() async {
        if await center.notificationSettings().authorizationStatus == .notDetermined {
            _ = try? await center.requestAuthorization(options: [.alert, .sound])
        }
        await refreshAuthorization()
    }

    func refreshAuthorization() async {
        switch await center.notificationSettings().authorizationStatus {
        case .notDetermined: isAllowed = nil
        case .denied: isAllowed = false
        default: isAllowed = true
        }
        alarm.refresh()
    }

    // MARK: - Delivering

    func deliver(_ alert: CookAlert, for cook: CookSession) {
        let content = content(for: alert, cook)
        add(content, id: alert.rawValue, at: nil)
        if alert == .pull {
            add(content, id: Self.reminderID, at: .now + Self.reminderDelayS)
            mayHaveReminder = true
            alarm.ring(at: .now + 1, title: "Pull the \(cook.look.noun) now", for: cook)
        }
        // Without permission the open app is the only thing that can make a sound.
        if isAllowed == false, UIApplication.shared.applicationState == .active { play(Self.sound(for: alert)) }
    }

    /// Moves the standby alerts along with the forecast. Runs on every reading,
    /// so it only touches the system when a time really changed.
    func keepStandby(for cook: CookSession) {
        guard let frame = cook.frame, let readingAt = cook.lastReadingAt else { return }
        let plan = CookAlertPlan.standby(for: frame, isProbeConnected: cook.isProbeConnected)

        for alert in CookAlert.allCases {
            guard let seconds = plan[alert] else {
                // No forecast while the probe is out of the meat. The last one
                // is still the best guess for when to go and look.
                if alert == .pullBackup && frame.probeDoubtS != nil { continue }
                if standby.removeValue(forKey: alert) != nil || mayHaveOldStandby {
                    center.removePendingNotificationRequests(withIdentifiers: [alert.rawValue])
                }
                continue
            }
            if let old = standby[alert] {
                // Already went off, and nothing has been heard since.
                if old <= .now && readingAt <= old { continue }
                let slack: TimeInterval = alert == .probeQuiet ? 60 : 15
                if abs(readingAt.addingTimeInterval(seconds).timeIntervalSince(old)) < slack { continue }
            }
            // It went off, here or before a relaunch, and readings are back.
            if cook.isProbeConnected, standby[alert] ?? .distantPast <= .now {
                center.removeDeliveredNotifications(withIdentifiers: [alert.rawValue])
            }
            let fireAt = max(readingAt.addingTimeInterval(seconds), .now + 5)
            standby[alert] = fireAt
            add(content(for: alert, cook), id: alert.rawValue, at: fireAt)
        }
        mayHaveOldStandby = false
        if cook.isProbeMoved {
            hasProbeMoved = true
        } else if hasProbeMoved && frame.probeDoubtS == nil {
            hasProbeMoved = false
            center.removeDeliveredNotifications(withIdentifiers: [CookAlert.probeMoved.rawValue])
        }

        if cook.state != .pullNow && cook.state != .overshot {
            if mayHaveReminder {
                center.removePendingNotificationRequests(withIdentifiers: [Self.reminderID])
                mayHaveReminder = false
            }
            alarm.keep(at: standby[.pullBackup], for: cook)
        }
    }

    /// Takes down everything that asked for the pull or warned about it.
    func clearDelivered(for cook: CookSession) {
        center.removeDeliveredNotifications(withIdentifiers: CookAlert.allCases.map(\.rawValue) + [Self.reminderID])
        alarm.cancel()
    }

    func cancelAll() {
        standby = [:]
        center.removeAllPendingNotificationRequests()
        center.removeAllDeliveredNotifications()
        alarm.cancel()
    }

    // MARK: - Private

    private func add(_ content: UNNotificationContent, id: String, at date: Date?) {
        let trigger = date.map { UNTimeIntervalNotificationTrigger(timeInterval: max(1, $0.timeIntervalSinceNow), repeats: false) }
        center.add(UNNotificationRequest(identifier: id, content: content, trigger: trigger))
    }

    private func content(for alert: CookAlert, _ cook: CookSession) -> UNNotificationContent {
        let content = UNMutableNotificationContent()
        let words = CookAlertWords(alert, cook)
        content.title = words.title
        content.body = words.body
        content.sound = UNNotificationSound(named: UNNotificationSoundName(Self.sound(for: alert)))
        content.threadIdentifier = cook.record.id.uuidString
        content.userInfo = ["cookID": cook.record.id.uuidString]
        switch alert {
        case .pull, .pullBackup, .late:
            content.interruptionLevel = .timeSensitive
            content.relevanceScore = 1
            content.categoryIdentifier = Self.categoryID
        case .notSafe, .probeQuiet, .probeMoved:
            content.interruptionLevel = .timeSensitive
        case .soon, .restOver:
            content.interruptionLevel = .active
        }
        return content
    }

    private static func sound(for alert: CookAlert) -> String {
        switch alert {
        case .pull, .pullBackup, .late, .notSafe: "pull.caf"
        case .soon, .restOver, .probeQuiet, .probeMoved: "chime.caf"
        }
    }

    private func play(_ name: String) {
        if sounds[name] == nil, let url = Bundle.main.url(forResource: name, withExtension: nil) {
            var id: SystemSoundID = 0
            AudioServicesCreateSystemSoundID(url as CFURL, &id)
            sounds[name] = id
        }
        if let id = sounds[name] { AudioServicesPlayAlertSound(id) }
    }
}

extension CookAlerts: UNUserNotificationCenterDelegate {
    /// The open app already shows it in full, so only the sound is needed.
    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter,
                                            willPresent notification: UNNotification) async -> UNNotificationPresentationOptions {
        [.list, .sound]
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter,
                                            didReceive response: UNNotificationResponse) async {
        guard response.actionIdentifier == Self.pulledActionID,
              let id = (response.notification.request.content.userInfo["cookID"] as? String).flatMap(UUID.init) else { return }
        await MainActor.run { onPulled?(id) }
    }
}

/// What each alert says.
@MainActor
struct CookAlertWords {
    let title: String
    let body: String

    init(_ alert: CookAlert, _ cook: CookSession) {
        let noun = cook.look.noun
        let peaks = cook.peaksWhenPulledC
        switch alert {
        case .soon:
            title = cook.frame?.isWaitingForSafety == true ? "Almost safe" : "Almost there"
            body = "The \(noun) is ready to pull in about 2 minutes."
        case .pull:
            title = "Pull the \(noun) now"
            body = peaks.count > 1 && peaks[1] - peaks[0] >= 0.1
                ? "Now it peaks at \(CookWords.temp(peaks[0])). In 2 minutes, \(CookWords.temp(peaks[1]))."
                : "It’s ready."
        case .pullBackup:
            title = "Check the \(noun)"
            body = "It should be ready now, but the probe can’t confirm it."
        case .late:
            title = "Pull the \(noun) now"
            body = "It’s past \(cook.donenessWord.lowercased()) and still climbing."
        case .notSafe:
            title = "Not safe yet"
            body = "Put the \(noun) back on the heat. It needs longer to kill the bacteria."
        case .restOver:
            title = "Ready to eat"
            body = "The \(noun) has rested."
        case .probeMoved:
            title = "Check the probe"
            body = "It isn’t reading the \(noun). Push it back into the thickest part."
        case .probeQuiet:
            title = "Lost the probe"
            if let readyAt = cook.readyAt, readyAt > .now {
                body = "Bring your phone closer. The \(noun) should be ready at about \(CookWords.clock(readyAt))."
            } else {
                body = "Bring your phone closer, or check that the probe is on."
            }
        }
    }
}
