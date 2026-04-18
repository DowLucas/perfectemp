import SwiftUI
import SwiftData

@main
struct PerfecTempApp: App {
    var body: some Scene {
        WindowGroup {
            RootView()
        }
        .modelContainer(PersistenceController.shared.container)
    }
}
