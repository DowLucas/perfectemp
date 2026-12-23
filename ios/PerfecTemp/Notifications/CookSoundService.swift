import AudioToolbox
import UIKit
import PerfecTempEngine

/// Plays audible + haptic cues for cook state transitions while the app is
/// foregrounded. Background alerts are delivered via `UNUserNotificationCenter`
/// with sound already enabled — this service complements them.
@MainActor
final class CookSoundService {

    // System sound IDs (well-known iOS UISounds).
    // cf. TUNER88 / iPhoneDevWiki SystemSounds tables.
    private enum SysSound {
        static let gentleChime: SystemSoundID = 1013   // Anticipate
        static let alertTone:   SystemSoundID = 1005   // Tritone (pull now)
        static let successTone: SystemSoundID = 1025   // Tink (done)
        static let errorBuzz:   SystemSoundID = 1073   // Vibrating tone
    }

    private let notificationHaptic = UINotificationFeedbackGenerator()
    private let impactHaptic = UIImpactFeedbackGenerator(style: .medium)

    /// Gate for testing / user preference — default on.
    var isEnabled: Bool = true

    func play(for state: CookState) {
        guard isEnabled else { return }
        switch state {
        case .approachingPull:
            AudioServicesPlaySystemSound(SysSound.gentleChime)
            impactHaptic.impactOccurred(intensity: 0.7)
        case .pullNow:
            AudioServicesPlaySystemSound(SysSound.alertTone)
            notificationHaptic.notificationOccurred(.warning)
            // Second pulse after a short delay — pull_now is important.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { [weak self] in
                guard let self, self.isEnabled else { return }
                AudioServicesPlaySystemSound(SysSound.alertTone)
            }
        case .done:
            AudioServicesPlaySystemSound(SysSound.successTone)
            notificationHaptic.notificationOccurred(.success)
        default:
            break
        }
    }

    func playProbeSuspect() {
        guard isEnabled else { return }
        AudioServicesPlaySystemSound(SysSound.errorBuzz)
        notificationHaptic.notificationOccurred(.warning)
    }
}
