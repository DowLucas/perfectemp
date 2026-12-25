import Foundation

/// Which alerts a cook needs, as pure rules. The app turns these into
/// notifications; keeping the rules here means they can be tested.
public enum CookAlert: String, Sendable, CaseIterable {
    /// About two minutes left.
    case soon
    /// Pull it now.
    case pull
    /// Forecast says it is ready, but no reading confirmed it.
    case pullBackup = "pull_backup"
    /// Nobody pulled it and it is past the pull point.
    case late
    /// Pulled before the required log reduction was reached.
    case notSafe = "not_safe"
    case restOver = "rest_over"
    /// No reading for a while.
    case probeQuiet = "probe_quiet"
    /// Readings come in, but not from the meat.
    case probeMoved = "probe_moved"
}

public enum CookAlertPlan {
    /// Lets the live "pull now" win over its own backup.
    public static let backupGraceS = 45.0
    /// Silence allowed while the probe is connected, and after it dropped out.
    public static let quietAfterS = 240.0
    public static let quietAfterDisconnectS = 60.0
    /// Enough to put a probe back without being told to.
    public static let probeMovedAfterS = 60.0

    /// The readings have not looked like the meat for too long.
    public static func isProbeMoved(_ frame: CookFrame) -> Bool { (frame.probeDoubtS ?? 0) >= probeMovedAfterS }

    /// Alert to deliver right away when the cook moves from `old` to `frame`.
    /// `old` is nil for the first frame, including after a relaunch: whatever
    /// happened before then has already been announced or was backed up.
    public static func immediate(from old: CookFrame?, to frame: CookFrame) -> CookAlert? {
        guard let old else { return nil }
        guard old.state != frame.state else { return isProbeMoved(frame) && !isProbeMoved(old) ? .probeMoved : nil }
        switch frame.state {
        case .heating:         return nil
        case .approachingPull: return .soon
        case .pullNow:         return .pull
        case .overshot:        return .late
        case .resting:         return frame.allSafetySatisfied ? nil : .notSafe
        case .done:            return .restOver
        }
    }

    /// Alerts to keep scheduled, in seconds from now. They only fire if the
    /// app stops replacing them: phone out of range, probe dead, app killed.
    public static func standby(for frame: CookFrame, isProbeConnected: Bool) -> [CookAlert: Double] {
        var alerts: [CookAlert: Double] = [:]
        switch frame.state {
        case .heating, .approachingPull:
            if let eta = frame.etaToReadyS, eta.isFinite { alerts[.pullBackup] = eta + backupGraceS }
            alerts[.probeQuiet] = isProbeConnected ? quietAfterS : quietAfterDisconnectS
        case .pullNow, .overshot:
            break
        case .resting:
            if frame.allSafetySatisfied, let rest = frame.restRemainingS, rest > 0 { alerts[.restOver] = rest }
        case .done:
            break
        }
        return alerts
    }
}
