import AppIntents
import Foundation

/// "I've pulled it" on the Lock Screen, in the Dynamic Island and on the
/// alarm. The system runs it inside the app, in the background if needed.
struct PulledIntent: LiveActivityIntent {
    static let title: LocalizedStringResource = "I’ve pulled it"
    static let isDiscoverable = false

    @Parameter(title: "Cook") var cookID: String

    init() {}

    init(cookID: UUID) { self.cookID = cookID.uuidString }

    @MainActor
    func perform() async throws -> some IntentResult {
        if let id = UUID(uuidString: cookID) { CookIntentBridge.markPulled?(id) }
        return .result()
    }
}

/// Lets the intent reach the app without the widget having to link it.
@MainActor
enum CookIntentBridge {
    static var markPulled: ((UUID) -> Void)?
}
