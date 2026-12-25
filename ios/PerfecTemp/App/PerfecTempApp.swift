import SwiftData
import SwiftUI

@main
struct PerfecTempApp: App {
    @UIApplicationDelegateAdaptor private var appDelegate: AppDelegate
    @Environment(\.scenePhase) private var scenePhase

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(CookCoordinator.shared)
                .preferredColorScheme(.dark)
        }
        .modelContainer(PersistenceController.shared.container)
        .onChange(of: scenePhase) { _, phase in
            switch phase {
            case .active: CookCoordinator.shared.didBecomeActive()
            case .background: CookCoordinator.shared.didEnterBackground()
            default: break
            }
        }
    }
}

/// Runs before any scene, and also when iOS starts the app in the background.
final class AppDelegate: NSObject, UIApplicationDelegate {
    func application(_ application: UIApplication,
                     didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
        #if DEBUG
        DemoMode.seed(PersistenceController.shared.container.mainContext)
        #endif
        CookCoordinator.shared.resumeAfterLaunch()
        #if DEBUG
        DemoMode.start(CookCoordinator.shared)
        #endif
        return true
    }

    func applicationWillTerminate(_ application: UIApplication) {
        CookCoordinator.shared.cook?.save()
    }
}
