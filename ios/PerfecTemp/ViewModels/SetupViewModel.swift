import Foundation
import Observation
import PerfecTempEngine

private enum DefaultsKeys {
    static let profileId = "setup.profileId"
    static let donenessId = "setup.donenessId"
    static let cookMethod = "setup.cookMethod"
    static let thicknessM = "setup.thicknessM"
}

@Observable
@MainActor
final class SetupViewModel {
    // MARK: - Selections

    var selectedProfileId: String
    var selectedDonenessId: String
    var selectedCookMethod: CookMethod
    /// Thickness in metres.
    var thicknessM: Double

    // MARK: - Derived

    var selectedProfile: MeatProfile? {
        MeatProfiles.get(selectedProfileId)
    }

    var availableDoneness: [DonenessLevel] {
        selectedProfile?.doneness ?? []
    }

    // MARK: - Init

    init() {
        let defaults = UserDefaults.standard
        let profileId = defaults.string(forKey: DefaultsKeys.profileId) ?? MeatProfiles.all.first!.id
        let profile = MeatProfiles.get(profileId) ?? MeatProfiles.all.first!

        selectedProfileId = profile.id

        let savedDoneness = defaults.string(forKey: DefaultsKeys.donenessId)
        if let d = savedDoneness, profile.doneness.contains(where: { $0.id == d }) {
            selectedDonenessId = d
        } else {
            selectedDonenessId = profile.doneness.first?.id ?? ""
        }

        let savedMethod = defaults.string(forKey: DefaultsKeys.cookMethod)
        selectedCookMethod = CookMethod(rawValue: savedMethod ?? "") ?? .oven

        let savedThickness = defaults.double(forKey: DefaultsKeys.thicknessM)
        thicknessM = savedThickness > 0 ? savedThickness : profile.defaultThicknessM
    }

    // MARK: - Persistence

    func persist() {
        let defaults = UserDefaults.standard
        defaults.set(selectedProfileId, forKey: DefaultsKeys.profileId)
        defaults.set(selectedDonenessId, forKey: DefaultsKeys.donenessId)
        defaults.set(selectedCookMethod.rawValue, forKey: DefaultsKeys.cookMethod)
        defaults.set(thicknessM, forKey: DefaultsKeys.thicknessM)
    }

    // MARK: - Profile selection side-effects

    func selectProfile(_ id: String) {
        guard let profile = MeatProfiles.get(id) else { return }
        selectedProfileId = id
        // Reset doneness to the engine's default for this profile
        selectedDonenessId = profile.defaultDonenessId
        // Reset thickness to profile default
        thicknessM = profile.defaultThicknessM
    }

    /// Shortcut for the single-tap path: pick a meat and accept the engine's
    /// default doneness (used for poultry/ground/fish where the user doesn't
    /// choose).
    func selectProfileAndDefault(_ id: String) {
        selectProfile(id)
    }

    // MARK: - Build config

    func makeConfig() -> CookConfig? {
        guard
            let profile = selectedProfile,
            let doneness = profile.doneness.first(where: { $0.id == selectedDonenessId })
        else { return nil }

        return CookConfig(
            profile: profile,
            doneness: doneness,
            thicknessM: thicknessM,
            cookMethod: selectedCookMethod
        )
    }
}
