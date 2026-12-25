import Foundation

/// How times and temperatures are written, in the app and the Live Activity.
enum CookWords {
    static func temp(_ c: Double, decimals: Int = 1) -> String { String(format: "%.\(decimals)f°", c) }

    static func clock(_ date: Date) -> String { date.formatted(date: .omitted, time: .shortened) }

    /// "7:32", or "1 h 5 min" from an hour up.
    static func countdown(_ seconds: TimeInterval) -> String {
        let total = max(0, Int(seconds.rounded()))
        if total >= 3600 { return hours(minutes: total / 60) }
        return String(format: "%d:%02d", total / 60, total % 60)
    }

    /// A forecast in whole minutes until this close. Seconds an hour ahead
    /// would look more exact than it is.
    static let exactBelowS: TimeInterval = 5 * 60

    /// "25 min", then "4:59".
    static func forecast(_ seconds: TimeInterval) -> String {
        seconds > exactBelowS ? duration(seconds) : countdown(seconds)
    }

    /// "42 seconds", "6 min", "1 h 5 min".
    static func duration(_ seconds: TimeInterval) -> String {
        let total = max(0, Int(seconds.rounded()))
        if total < 60 { return "\(total) seconds" }
        let minutes = Int((Double(total) / 60).rounded())
        return minutes < 60 ? "\(minutes) min" : hours(minutes: minutes)
    }

    private static func hours(minutes: Int) -> String {
        minutes % 60 == 0 ? "\(minutes / 60) h" : "\(minutes / 60) h \(minutes % 60) min"
    }
}
