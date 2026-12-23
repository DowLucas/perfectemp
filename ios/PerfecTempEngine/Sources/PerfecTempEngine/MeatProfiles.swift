import Foundation

public struct PathogenKinetics: Sendable, Hashable, Codable {
    public let id: String
    public let name: String
    public let tRefC: Double
    public let dRefMin: Double
    public let zC: Double
}

public enum CutClass: String, Sendable, Codable {
    case wholeMuscle = "whole_muscle"
    case ground
    case toughCut = "tough_cut"
    case poultry
    case fish
}

public enum GeometryShape: String, Sendable, Codable {
    case slab, cylinder, sphere
}

public enum CookMethod: String, Sendable, Codable, CaseIterable {
    case oven, pan, grill
    case sousVide = "sous_vide"
    case smoker, braise
}

public struct DonenessLevel: Sendable, Hashable, Codable, Identifiable {
    public let id: String
    public let label: String
    public let targetCoreC: Double
    public let textureWindowC: ClosedRange<Double>
    public let minLogReduction: [String: Double]
    /// One-line tradeoff summary shown in the setup UI. Optional.
    public let summary: String?

    public init(id: String, label: String, targetCoreC: Double,
                textureWindowC: ClosedRange<Double>,
                minLogReduction: [String: Double] = [:],
                summary: String? = nil) {
        self.id = id; self.label = label; self.targetCoreC = targetCoreC
        self.textureWindowC = textureWindowC; self.minLogReduction = minLogReduction
        self.summary = summary
    }
}

public struct MeatProfile: Sendable, Hashable, Codable, Identifiable {
    public let id: String
    public let label: String
    public let icon: String                // SF Symbol name for UI
    public let cutClass: CutClass
    public let surfaceContaminatedOnly: Bool
    public let pathogenIds: [String]
    public let doneness: [DonenessLevel]
    public let diffusivityM2S: Double
    public let geometryShape: GeometryShape
    public let defaultThicknessM: Double
    /// ID of the doneness level the engine picks when the user doesn't choose.
    public let defaultDonenessId: String
    /// If false, the engine picks the doneness scientifically (poultry,
    /// ground meats, fish). If true, user picks from the doneness ladder
    /// (whole-muscle beef/lamb/pork).
    public let userSelectableDoneness: Bool
}

// MARK: - Pathogen kinetics (peer-reviewed meat-matrix D/z values — see engine.md §2.1)

public enum Pathogens {
    public static let all: [String: PathogenKinetics] = [
        "salmonella_beef": .init(id: "salmonella_beef", name: "Salmonella (beef)",
                                 tRefC: 60, dRefMin: 2.03, zC: 3.94), // [Hassan-2023]
        "salmonella_beef_ground": .init(id: "salmonella_beef_ground", name: "Salmonella (ground beef)",
                                        tRefC: 60, dRefMin: 3.5, zC: 5.74), // [Murphy-2004]
        "salmonella_chicken": .init(id: "salmonella_chicken", name: "Salmonella (chicken)",
                                    tRefC: 60, dRefMin: 4.68, zC: 6.45), // [OBryan-2006]
        "salmonella_pork": .init(id: "salmonella_pork", name: "Salmonella (pork)",
                                 tRefC: 60, dRefMin: 3.5, zC: 5.7), // [Juneja-2001a]
        "listeria_beef": .init(id: "listeria_beef", name: "L. monocytogenes (beef)",
                               tRefC: 60, dRefMin: 6.1, zC: 6.01), // [Murphy-2004]
        "listeria_chicken": .init(id: "listeria_chicken", name: "L. monocytogenes (chicken)",
                                  tRefC: 60, dRefMin: 5.94, zC: 5.66), // [OBryan-2006]
        "ecoli_o157h7": .init(id: "ecoli_o157h7", name: "E. coli O157:H7",
                              tRefC: 60, dRefMin: 3.17, zC: 6.0), // [Juneja-1997]
    ]

    public static func get(_ id: String) -> PathogenKinetics? { all[id] }
}

// MARK: - Meat profiles

public enum MeatProfiles {
    public static let all: [MeatProfile] = [
        // ── Red meats — user picks doneness ───────────────────────────
        MeatProfile(
            id: "beef_steak", label: "Beef Steak", icon: "flame",
            cutClass: .wholeMuscle, surfaceContaminatedOnly: true,
            pathogenIds: ["salmonella_beef", "ecoli_o157h7"],
            doneness: [
                .init(id: "rare", label: "Rare", targetCoreC: 52, textureWindowC: 50...54, summary: "Cool red center."),
                .init(id: "medium_rare", label: "Medium Rare", targetCoreC: 55, textureWindowC: 54...57, summary: "Warm red center, most tender."),
                .init(id: "medium", label: "Medium", targetCoreC: 60, textureWindowC: 58...63, summary: "Pink, juicy."),
                .init(id: "medium_well", label: "Medium Well", targetCoreC: 65, textureWindowC: 63...68, summary: "Slight pink, firmer."),
                .init(id: "well", label: "Well Done", targetCoreC: 71, textureWindowC: 70...74, summary: "No pink, drier."),
            ],
            diffusivityM2S: 1.3e-7, geometryShape: .slab, defaultThicknessM: 0.035,
            defaultDonenessId: "medium_rare", userSelectableDoneness: true
        ),
        MeatProfile(
            id: "beef_roast", label: "Beef Roast", icon: "fork.knife",
            cutClass: .wholeMuscle, surfaceContaminatedOnly: true,
            pathogenIds: ["salmonella_beef"],
            doneness: [
                .init(id: "rare", label: "Rare", targetCoreC: 52, textureWindowC: 50...54, summary: "Cool red center."),
                .init(id: "medium_rare", label: "Medium Rare", targetCoreC: 55, textureWindowC: 54...57, summary: "Warm red center."),
                .init(id: "medium", label: "Medium", targetCoreC: 60, textureWindowC: 58...63, summary: "Pink throughout."),
            ],
            diffusivityM2S: 1.3e-7, geometryShape: .cylinder, defaultThicknessM: 0.08,
            defaultDonenessId: "medium_rare", userSelectableDoneness: true
        ),
        MeatProfile(
            id: "lamb_chop", label: "Lamb Chop", icon: "flame",
            cutClass: .wholeMuscle, surfaceContaminatedOnly: true,
            pathogenIds: ["salmonella_beef"], // closest kinetics
            doneness: [
                .init(id: "rare", label: "Rare", targetCoreC: 54, textureWindowC: 52...56, summary: "Cool red center."),
                .init(id: "medium_rare", label: "Medium Rare", targetCoreC: 57, textureWindowC: 55...59, summary: "Warm pink, most tender."),
                .init(id: "medium", label: "Medium", targetCoreC: 63, textureWindowC: 61...66, summary: "Slight pink."),
                .init(id: "well", label: "Well Done", targetCoreC: 71, textureWindowC: 70...74, summary: "No pink."),
            ],
            diffusivityM2S: 1.3e-7, geometryShape: .slab, defaultThicknessM: 0.03,
            defaultDonenessId: "medium_rare", userSelectableDoneness: true
        ),
        // ── Whole-muscle pork — user picks doneness ───────────────────
        MeatProfile(
            id: "pork_chop", label: "Pork Chop", icon: "flame",
            cutClass: .wholeMuscle, surfaceContaminatedOnly: true,
            pathogenIds: ["salmonella_pork"],
            doneness: [
                .init(id: "rare", label: "Rare (55°C hold)", targetCoreC: 55, textureWindowC: 54...58,
                      minLogReduction: ["salmonella_pork": 6.5],
                      summary: "Pink, juicy. Pasteurization hold required."),
                .init(id: "fsis_safe", label: "FSIS-Safe", targetCoreC: 63, textureWindowC: 60...66,
                      summary: "USDA recommended. Slight pink OK."),
                .init(id: "well", label: "Well Done", targetCoreC: 71, textureWindowC: 70...74,
                      summary: "No pink, drier."),
            ],
            diffusivityM2S: 1.3e-7, geometryShape: .slab, defaultThicknessM: 0.03,
            defaultDonenessId: "fsis_safe", userSelectableDoneness: true
        ),
        MeatProfile(
            id: "pork_roast", label: "Pork Roast", icon: "fork.knife",
            cutClass: .wholeMuscle, surfaceContaminatedOnly: true,
            pathogenIds: ["salmonella_pork"],
            doneness: [
                .init(id: "rare", label: "Rare (55°C hold)", targetCoreC: 55, textureWindowC: 54...58,
                      minLogReduction: ["salmonella_pork": 6.5],
                      summary: "Juicy. Hold at target until pasteurization closes."),
                .init(id: "fsis_safe", label: "FSIS-Safe", targetCoreC: 63, textureWindowC: 60...66,
                      summary: "USDA recommended."),
                .init(id: "well", label: "Well Done", targetCoreC: 71, textureWindowC: 70...74,
                      summary: "Fully cooked, drier."),
            ],
            diffusivityM2S: 1.3e-7, geometryShape: .cylinder, defaultThicknessM: 0.07,
            defaultDonenessId: "fsis_safe", userSelectableDoneness: true
        ),
        // ── Poultry — engine picks (earliest-safe hold) ───────────────
        MeatProfile(
            id: "chicken_breast", label: "Chicken Breast", icon: "bird",
            cutClass: .poultry, surfaceContaminatedOnly: false,
            pathogenIds: ["salmonella_chicken", "listeria_chicken"],
            doneness: [
                .init(id: "juicy_60", label: "Juicy", targetCoreC: 60, textureWindowC: 58...63,
                      minLogReduction: ["salmonella_chicken": 7.0, "listeria_chicken": 7.0],
                      summary: "Earliest-pull, safest via time-integral pasteurization."),
            ],
            diffusivityM2S: 1.35e-7, geometryShape: .slab, defaultThicknessM: 0.035,
            defaultDonenessId: "juicy_60", userSelectableDoneness: false
        ),
        MeatProfile(
            id: "chicken_tenderloin", label: "Chicken Tenderloin", icon: "bird",
            cutClass: .poultry, surfaceContaminatedOnly: false,
            pathogenIds: ["salmonella_chicken", "listeria_chicken"],
            doneness: [
                .init(id: "juicy_60", label: "Juicy", targetCoreC: 60, textureWindowC: 58...63,
                      minLogReduction: ["salmonella_chicken": 7.0, "listeria_chicken": 7.0],
                      summary: "Earliest-pull, safest via time-integral pasteurization. Thin cut heats quickly."),
            ],
            diffusivityM2S: 1.35e-7, geometryShape: .slab, defaultThicknessM: 0.010,
            defaultDonenessId: "juicy_60", userSelectableDoneness: false
        ),
        MeatProfile(
            id: "chicken_thigh", label: "Chicken Thigh", icon: "bird",
            cutClass: .poultry, surfaceContaminatedOnly: false,
            pathogenIds: ["salmonella_chicken"],
            doneness: [
                .init(id: "tender_62", label: "Tender", targetCoreC: 62, textureWindowC: 60...65,
                      minLogReduction: ["salmonella_chicken": 7.0],
                      summary: "Juicy dark meat. Short pasteurization hold."),
            ],
            diffusivityM2S: 1.35e-7, geometryShape: .slab, defaultThicknessM: 0.025,
            defaultDonenessId: "tender_62", userSelectableDoneness: false
        ),
        MeatProfile(
            id: "chicken_leg_bone_in", label: "Chicken Leg (bone-in)", icon: "bird",
            cutClass: .poultry, surfaceContaminatedOnly: false,
            pathogenIds: ["salmonella_chicken"],
            doneness: [
                .init(id: "tender_75", label: "Tender", targetCoreC: 75, textureWindowC: 73...80,
                      minLogReduction: ["salmonella_chicken": 7.0],
                      summary: "Bone-in dark meat: collagen renders, juicy, falls cleanly off the bone."),
            ],
            diffusivityM2S: 1.35e-7, geometryShape: .cylinder, defaultThicknessM: 0.05,
            defaultDonenessId: "tender_75", userSelectableDoneness: false
        ),
        MeatProfile(
            id: "turkey_breast", label: "Turkey Breast", icon: "bird",
            cutClass: .poultry, surfaceContaminatedOnly: false,
            pathogenIds: ["salmonella_chicken"], // equivalent kinetics
            doneness: [
                .init(id: "juicy_60", label: "Juicy", targetCoreC: 60, textureWindowC: 58...63,
                      minLogReduction: ["salmonella_chicken": 7.0],
                      summary: "Earliest-pull, safest via time-integral pasteurization."),
            ],
            diffusivityM2S: 1.35e-7, geometryShape: .slab, defaultThicknessM: 0.05,
            defaultDonenessId: "juicy_60", userSelectableDoneness: false
        ),
        // ── Ground meats — engine picks (FSIS instant-kill) ───────────
        MeatProfile(
            id: "beef_ground", label: "Ground Beef", icon: "square.grid.2x2",
            cutClass: .ground, surfaceContaminatedOnly: false,
            pathogenIds: ["salmonella_beef_ground", "ecoli_o157h7"],
            doneness: [
                .init(id: "fsis_safe", label: "FSIS-Safe", targetCoreC: 71, textureWindowC: 70...74,
                      minLogReduction: ["salmonella_beef_ground": 6.5, "ecoli_o157h7": 5.0],
                      summary: "Instant-kill temperature for ground meat."),
            ],
            diffusivityM2S: 1.3e-7, geometryShape: .slab, defaultThicknessM: 0.02,
            defaultDonenessId: "fsis_safe", userSelectableDoneness: false
        ),
        // ── Fish — engine picks ───────────────────────────────────────
        MeatProfile(
            id: "salmon", label: "Salmon", icon: "fish",
            cutClass: .fish, surfaceContaminatedOnly: true,
            pathogenIds: [],
            doneness: [
                .init(id: "medium", label: "Medium", targetCoreC: 52, textureWindowC: 50...55,
                      summary: "Flaky but moist. Best eating texture."),
            ],
            diffusivityM2S: 1.3e-7, geometryShape: .slab, defaultThicknessM: 0.025,
            defaultDonenessId: "medium", userSelectableDoneness: false
        ),
    ]

    public static func get(_ id: String) -> MeatProfile? {
        all.first { $0.id == id }
    }
}

/// Analytical pasteurization hold-time estimator. Given a doneness's target
/// core temperature and its required log-reduction targets, returns the
/// minimum hold time (minutes) at that temp to close the binding integral.
/// Returns nil if no binding safety requirement exists (whole-muscle cuts).
public enum Pasteurization {
    public static func holdMinutes(for doneness: DonenessLevel) -> Double? {
        guard !doneness.minLogReduction.isEmpty else { return nil }
        var worst: Double = 0
        for (pid, required) in doneness.minLogReduction {
            guard let p = Pathogens.get(pid) else { continue }
            // D at target temp = D_ref * 10^((T_ref - T) / z)
            let dAtTarget = p.dRefMin * pow(10.0, (p.tRefC - doneness.targetCoreC) / p.zC)
            let hold = required * dAtTarget
            if hold > worst { worst = hold }
        }
        return worst > 0 ? worst : nil
    }
}
