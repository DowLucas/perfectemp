import ActivityKit
import Foundation
import PerfecTempEngine

/// Keeps the Lock Screen and Dynamic Island in step with the cook. Silent on
/// purpose: the sound comes from the notification.
@MainActor
final class CookActivity {
    private typealias CookActivityKit = Activity<CookActivityAttributes>

    private var activity: Activity<CookActivityAttributes>?
    private var lastUpdateAt = Date.distantPast
    /// Updates go out one after the other, or an old one could land last.
    private var queue: Task<Void, Never>?

    /// The countdown ticks by itself, so only the curve needs refreshing.
    private static let updateInterval: TimeInterval = 15
    private static let dismissAfter: TimeInterval = 10 * 60

    /// Never started. One that was swiped away or has ended is not missing.
    var isMissing: Bool { activity == nil }

    /// Takes over the activity a previous run of the app left on screen.
    func adopt(cookID: UUID?) {
        for existing in CookActivityKit.activities {
            if existing.attributes.cookID == cookID, activity == nil, existing.isLive {
                activity = existing
            } else {
                enqueue { await existing.end(nil, dismissalPolicy: .immediate) }
            }
        }
    }

    /// Starts the activity if there is none. Needs the app on screen.
    func show(_ cook: CookSession) {
        if let activity {
            // Swiped away: the user does not want it back for this cook.
            if activity.isLive || activity.activityState == .dismissed { return update(cook, now: true) }
        }
        guard ActivityAuthorizationInfo().areActivitiesEnabled, let content = Self.content(for: cook) else { return }
        activity = try? CookActivityKit.request(
            attributes: CookActivityAttributes(cookID: cook.record.id, profileID: cook.config.profile.id),
            content: content,
            pushType: nil
        )
        lastUpdateAt = Date()
    }

    func update(_ cook: CookSession, now: Bool) {
        guard now || Date().timeIntervalSince(lastUpdateAt) >= Self.updateInterval else { return }
        guard let activity, activity.isLive, let content = Self.content(for: cook) else { return }
        lastUpdateAt = Date()
        enqueue { await activity.update(content) }
    }

    /// Ends with a last look at `cook`, or at once when there is nothing to show.
    func end(_ cook: CookSession?) {
        guard let activity else { return }
        self.activity = nil
        let content = cook.flatMap(Self.content)
        enqueue {
            await activity.end(content, dismissalPolicy: content == nil ? .immediate : .after(.now + Self.dismissAfter))
        }
    }

    private func enqueue(_ work: @escaping @Sendable () async -> Void) {
        queue = Task { [queue] in
            await queue?.value
            await work()
        }
    }

    private static func content(for cook: CookSession) -> ActivityContent<CookActivityAttributes.ContentState>? {
        guard let frame = cook.frame, let readingAt = cook.lastReadingAt else { return nil }
        let past = cook.past, ahead = cook.ahead
        let startS = CutScale.following(past: past, ahead: ahead, topC: nil).startS
        let state = CookActivityAttributes.ContentState(
            phase: phase(of: cook),
            coreC: cook.coreC,
            readyC: frame.readyCoreC,
            readyAt: cook.isOnHeat ? cook.readyAt : nil,
            isWaitingForSafety: frame.isWaitingForSafety,
            peakC: frame.state == .done ? cook.peakC ?? cook.coreC : frame.projectedPeakC,
            restEndsAt: cook.restEndsAt,
            readingAt: readingAt,
            isProbeConnected: cook.isProbeConnected,
            isProbeMoved: cook.isProbeMoved,
            past: CompactCurve(past.filter { $0.tS >= startS }, limit: 48),
            ahead: CompactCurve(ahead, limit: 18)
        )
        return ActivityContent(state: state, staleDate: staleDate(for: state))
    }

    /// When the card has to redraw itself because no update came.
    private static func staleDate(for state: CookActivityAttributes.ContentState) -> Date? {
        switch state.phase {
        case .cooking:
            let quiet = state.readingAt.addingTimeInterval(CookAlertPlan.quietAfterS)
            let overdue = state.readyAt?.addingTimeInterval(CookAlertPlan.backupGraceS)
            return max(.now + 30, min(quiet, overdue ?? quiet))
        case .resting: return state.restEndsAt
        case .notSafe: return state.readingAt.addingTimeInterval(CookAlertPlan.quietAfterS)
        case .pull, .late, .done: return nil
        }
    }

    private static func phase(of cook: CookSession) -> CookActivityAttributes.Phase {
        switch cook.state {
        case .heating, .approachingPull: .cooking
        case .pullNow: .pull
        case .overshot: .late
        case .resting: cook.isUnsafeRest ? .notSafe : .resting
        case .done: .done
        }
    }
}

private extension Activity {
    var isLive: Bool { activityState == .active || activityState == .stale }
}
