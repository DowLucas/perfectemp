import UserNotifications
import PerfecTempEngine

// MARK: - CookNotificationService

@MainActor
final class CookNotificationService {

    private let center = UNUserNotificationCenter.current()

    // Category / action identifiers
    static let pullNowCategoryId = "PULL_NOW"
    static let markPulledActionId = "MARK_PULLED"

    // MARK: Authorization

    func requestAuthorizationIfNeeded() async {
        let settings = await center.notificationSettings()
        guard settings.authorizationStatus == .notDetermined else { return }
        _ = try? await center.requestAuthorization(options: [.alert, .sound, .badge])
    }

    // MARK: Categories

    func registerCategories() {
        let markPulled = UNNotificationAction(
            identifier: Self.markPulledActionId,
            title: "Mark Pulled",
            options: [.destructive]
        )
        let pullNow = UNNotificationCategory(
            identifier: Self.pullNowCategoryId,
            actions: [markPulled],
            intentIdentifiers: [],
            options: []
        )
        center.setNotificationCategories([pullNow])
    }

    // MARK: Cook-state notifications

    func notify(for state: CookState, profileLabel: String, restMinutes: Int?) {
        let content = UNMutableNotificationContent()
        content.sound = .default

        switch state {
        case .approachingPull:
            content.title = "Almost there"
            content.body = "Approaching pull — 2 minutes to pull \(profileLabel)."
        case .pullNow:
            let rest = restMinutes.map { " Rest \($0) min." } ?? ""
            content.title = "Pull now!"
            content.body = "Pull \(profileLabel) now!\(rest)"
            content.categoryIdentifier = Self.pullNowCategoryId
        case .done:
            content.title = "Done"
            content.body = "\(profileLabel) is done. Serve."
        default:
            return  // no notification for other states
        }

        let request = UNNotificationRequest(
            identifier: state.rawValue,
            content: content,
            trigger: nil  // deliver immediately
        )
        center.add(request)
    }

    // MARK: Probe suspect

    func notifyProbeSuspect() {
        let content = UNMutableNotificationContent()
        content.sound = .default
        content.title = "Probe issue"
        content.body = "Temperature readings look suspect. Check probe placement."
        let request = UNNotificationRequest(
            identifier: "probe_suspect",
            content: content,
            trigger: nil
        )
        center.add(request)
    }

    // MARK: Cleanup

    func clearAll() {
        center.removeAllPendingNotificationRequests()
        center.removeAllDeliveredNotifications()
    }
}

// MARK: - CookNotificationTrigger

@MainActor
final class CookNotificationTrigger {

    private var lastNotifiedState: CookState?
    private let service: CookNotificationService
    private let profileLabel: String

    init(service: CookNotificationService, profileLabel: String) {
        self.service = service
        self.profileLabel = profileLabel
    }

    /// Call on every new CookFrame. Fires a notification only when state changes.
    func handle(frame: CookFrame, restMinutes: Int?) {
        guard frame.state != lastNotifiedState else { return }
        lastNotifiedState = frame.state
        service.notify(for: frame.state, profileLabel: profileLabel, restMinutes: restMinutes)
    }
}
