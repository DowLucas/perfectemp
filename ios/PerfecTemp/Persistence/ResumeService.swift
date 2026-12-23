import Foundation
import SwiftData

/// Finds and manages in-progress cook sessions across app launches.
enum ResumeService {

    /// Return the most recently started in-progress (`endedAt == nil`) record,
    /// or nil if there are none.
    @MainActor
    static func latestActive(in context: ModelContext) -> CookRecord? {
        var descriptor = FetchDescriptor<CookRecord>(
            predicate: #Predicate { $0.endedAt == nil },
            sortBy: [SortDescriptor(\.startedAt, order: .reverse)]
        )
        descriptor.fetchLimit = 1
        return (try? context.fetch(descriptor))?.first
    }

    /// Mark a record as ended without finalizing engine state — used when the
    /// user chooses to discard a stale session.
    @MainActor
    static func discard(_ record: CookRecord, in context: ModelContext) {
        record.endedAt = Date()
        try? context.save()
    }
}
