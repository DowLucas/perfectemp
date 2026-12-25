import Foundation
import SwiftData

final class PersistenceController {

    static let shared = PersistenceController()

    let container: ModelContainer

    private init() {
        let schema = Schema([CookRecord.self])
        #if DEBUG
        // Demo cooks never touch the real history.
        let defaults = UserDefaults.standard, isDemo = defaults.bool(forKey: "demoProbe")
        let config = isDemo && defaults.bool(forKey: "demoDisk")
            ? ModelConfiguration(schema: schema, url: .temporaryDirectory.appending(path: "demo.store"))
            : ModelConfiguration(schema: schema, isStoredInMemoryOnly: isDemo)
        #else
        let config = ModelConfiguration(schema: schema)
        #endif
        do {
            container = try ModelContainer(for: schema, configurations: [config])
        } catch {
            fatalError("PersistenceController: failed to create ModelContainer — \(error)")
        }
    }
}
