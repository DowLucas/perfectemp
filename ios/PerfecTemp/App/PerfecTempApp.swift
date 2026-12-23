import SwiftUI
import SwiftData
import UserNotifications

@main
struct PerfecTempApp: App {
    private let notificationService = CookNotificationService()

    init() {
        UNUserNotificationCenter.current().delegate = ForegroundNotificationDelegate.shared
        notificationService.registerCategories()
        let svc = notificationService
        #if DEBUG
        // Keep the permission prompt out of simulated-probe runs.
        if DemoMode.isProbeEnabled { return }
        #endif
        Task { await svc.requestAuthorizationIfNeeded() }
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(\.cookNotificationService, notificationService)
        }
        .modelContainer(PersistenceController.shared.container)
    }
}

// MARK: - Environment injection

private struct CookNotificationServiceKey: EnvironmentKey {
    @MainActor static let defaultValue: CookNotificationService = CookNotificationService()
}

extension EnvironmentValues {
    var cookNotificationService: CookNotificationService {
        get { self[CookNotificationServiceKey.self] }
        set { self[CookNotificationServiceKey.self] = newValue }
    }
}
