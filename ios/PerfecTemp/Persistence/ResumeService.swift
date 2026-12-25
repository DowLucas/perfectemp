import Foundation
import SwiftData

/// Finds and manages in-progress cook sessions across app launches.
enum ResumeService {

    /// A cook without readings for this long is over, whatever the record says.
    static let staleAfter: TimeInterval = 4 * 3600

    /// The cook to pick up again at launch. Any other unfinished record is
    /// closed at its last reading.
    @MainActor
    static func resumable(in context: ModelContext, now: Date = Date()) -> CookRecord? {
        let unfinished = (try? context.fetch(FetchDescriptor<CookRecord>(
            predicate: #Predicate { $0.endedAt == nil },
            sortBy: [SortDescriptor(\.startedAt, order: .reverse)]
        ))) ?? []
        var resumable: CookRecord?
        for record in unfinished {
            let lastReading = record.samples.last?.ts ?? record.startedAt
            if resumable == nil, record.makeConfig() != nil, now.timeIntervalSince(lastReading) < staleAfter {
                resumable = record
            } else {
                record.endedAt = lastReading
            }
        }
        try? context.save()
        return resumable
    }
}
