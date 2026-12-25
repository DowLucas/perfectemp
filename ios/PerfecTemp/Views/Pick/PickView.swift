import PerfecTempEngine
import SwiftUI

/// Start of a cook, one question a page: meat, cut, how done, probe. A tap
/// answers and moves on. Pages with only one answer are skipped.
struct PickView: View {
    @Environment(CookCoordinator.self) private var coordinator
    @State private var setup = SetupViewModel()
    @State private var path: [PickStep] = []

    var body: some View {
        NavigationStack(path: $path) {
            AnimalPage(last: setup.last, onPick: pick, onRepeat: repeatLast)
                .navigationDestination(for: PickStep.self) { step in
                    switch step {
                    case .cut(let animal): CutPage(animal: animal, onPick: pickCut)
                    case .doneness: DonenessPage(setup: setup, onPick: pickDoneness)
                    case .probe: ProbePage(setup: setup, onStart: start)
                    case .history: HistoryView()
                    }
                }
        }
    }

    private func pick(_ animal: Animal) {
        guard animal.profileIDs.count == 1, let only = animal.profileIDs.first else { return path = [.cut(animal)] }
        pickCut(only)
    }

    private func pickCut(_ profileID: String) {
        // Going back and choosing the same cut again keeps its doneness.
        if profileID != setup.selectedProfileId { setup.selectProfile(profileID) }
        path = setup.availableDoneness.count > 1 ? stepsToDoneness : stepsToDoneness.dropLast() + [.probe]
    }

    private func pickDoneness(_ level: DonenessLevel) {
        setup.selectedDonenessId = level.id
        path = stepsToDoneness + [.probe]
    }

    private func repeatLast(_ last: SetupViewModel.Choice) {
        pickCut(last.profile.id)
        setup.selectedDonenessId = last.doneness.id
        if path.last == .doneness { path.append(.probe) }
    }

    /// Whole paths, so that a double tap cannot open a page twice.
    private var stepsToDoneness: [PickStep] {
        let animal = Animal.of(setup.selectedProfileId)
        return animal.profileIDs.count > 1 ? [.cut(animal), .doneness] : [.doneness]
    }

    private func start() {
        guard let config = setup.makeConfig() else { return }
        setup.persist()
        coordinator.start(config)
    }
}

private enum PickStep: Hashable {
    case cut(Animal), doneness, probe, history
}

// MARK: - Pages

/// Progress on top, then the question.
private struct PickPage<Content: View>: View {
    let step: Int
    let question: String
    @ViewBuilder let content: Content

    private static var stepCount: Int { 4 }

    var body: some View {
        GeometryReader { geo in
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    Text(question)
                        .font(.display(38))
                        .lineLimit(2)
                        .minimumScaleFactor(0.7)
                        .accessibilityAddTraits(.isHeader)
                        .padding(.horizontal, 24)
                        .padding(.top, 8)
                        .padding(.bottom, 16)
                    content
                }
                .frame(maxWidth: .infinity, minHeight: geo.size.height, alignment: .top)
            }
            .scrollBounceBehavior(.basedOnSize)
        }
        .background(Palette.background.ignoresSafeArea())
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(.hidden, for: .navigationBar)
        .toolbar {
            ToolbarItem(placement: .principal) {
                HStack(spacing: 5) {
                    ForEach(1...Self.stepCount, id: \.self) { index in
                        Capsule().fill(index <= step ? Palette.text : Palette.control).frame(width: 30, height: 5)
                    }
                }
                .accessibilityElement()
                .accessibilityLabel("Step \(step) of \(Self.stepCount)")
            }
        }
    }
}

private struct AnimalPage: View {
    let last: SetupViewModel.Choice?
    let onPick: (Animal) -> Void
    let onRepeat: (SetupViewModel.Choice) -> Void

    var body: some View {
        PickPage(step: 1, question: "What are you cooking?") {
            ForEach(Animal.allCases, id: \.self) { animal in
                Band(title: animal.name, detail: animal.summary, texture: animal.texture, animal: animal) { onPick(animal) }
            }
            BandEnd()
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if let last {
                Button { onRepeat(last) } label: {
                    VStack(spacing: 2) {
                        Text("Same as last time")
                        Text(last.words).font(.body(15)).foregroundStyle(Palette.secondary)
                    }
                }
                .buttonStyle(.cook(.quiet))
                .padding(.horizontal, 24)
                .padding(.vertical, 10)
                .frame(maxWidth: .infinity)
                .background(Palette.background.ignoresSafeArea())
            }
        }
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) { NavigationLink("History", value: PickStep.history) }
        }
    }
}

private struct CutPage: View {
    let animal: Animal
    let onPick: (String) -> Void

    var body: some View {
        PickPage(step: 2, question: "Which cut?") {
            ForEach(animal.profileIDs, id: \.self) { id in
                let look = MeatLook.forProfile(id: id)
                Band(title: look.name, texture: look.texture, animal: animal) { onPick(id) }
            }
            BandEnd()
        }
    }
}

private struct DonenessPage: View {
    let setup: SetupViewModel
    let onPick: (DonenessLevel) -> Void

    var body: some View {
        let id = setup.selectedProfileId, look = MeatLook.forProfile(id: id)
        PickPage(step: 3, question: "How do you want it?") {
            VStack(spacing: 10) {
                ForEach(setup.availableDoneness) { level in
                    Button { onPick(level) } label: {
                        HStack(spacing: 16) {
                            FaceCut(tempC: level.targetCoreC, look: look)
                            VStack(alignment: .leading, spacing: 3) {
                                HStack(alignment: .firstTextBaseline, spacing: 8) {
                                    Text(level.word(for: id)).font(.body(19, strong: true))
                                    if level.id == setup.selectedProfile?.defaultDonenessId {
                                        Text("Suggested").font(.body(13, strong: true)).foregroundStyle(Palette.alert)
                                    }
                                }
                                Text(level.hint(for: id))
                                    .font(.body(15))
                                    .foregroundStyle(Palette.secondary)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                            Spacer(minLength: 0)
                            Chevron()
                        }
                        .multilineTextAlignment(.leading)
                        .padding(14)
                        .background(Palette.card, in: .rect(cornerRadius: 22, style: .continuous))
                        .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                    .accessibilityElement(children: .ignore)
                    .accessibilityAddTraits(.isButton)
                    .accessibilityLabel("\(level.word(for: id)), \(Int(level.targetCoreC)) degrees. \(level.hint(for: id))")
                }
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 16)
        }
    }
}

private struct ProbePage: View {
    @Environment(CookCoordinator.self) private var coordinator
    let setup: SetupViewModel
    let onStart: () -> Void

    var body: some View {
        let look = MeatLook.forProfile(id: setup.selectedProfileId)
        PickPage(step: 4, question: "Put the probe in") {
            VStack(alignment: .leading, spacing: 18) {
                Text(setup.selectedProfileId == "chicken_leg_bone_in"
                    ? "Push the tip into the middle of the thickest part, without touching the bone."
                    : "Push the tip into the middle of the thickest part.")
                    .font(.body(17))
                    .padding(.horizontal, 24)
                ProbeInCut(look: look).frame(height: 230)
                if let choice = setup.choice {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(choice.words).font(.body(17, strong: true))
                        if let note = choice.doneness.holdNote {
                            Text(note).font(.body(15)).foregroundStyle(Palette.secondary)
                        }
                    }
                    .padding(.horizontal, 24)
                }
            }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            VStack(spacing: 12) {
                ProbeStatus(ble: coordinator.ble)
                Button("Start cooking", action: onStart)
                    .buttonStyle(.cook(.light))
                    .disabled(coordinator.ble.connectedSession == nil)
            }
            .padding(.horizontal, 24)
            .padding(.vertical, 10)
            .frame(maxWidth: .infinity)
            .background(Palette.background.ignoresSafeArea())
        }
    }
}

/// The raw cut with the probe where it should go.
private struct ProbeInCut: View {
    let look: MeatLook

    var body: some View {
        // The cut is drawn from a temperature curve, here a nearly flat one.
        let top = stride(from: 0.0, through: 660, by: 20).map { CurvePoint(tS: $0, tempC: 7.2 + 0.8 * sin($0 / 130)) }
        CutDrawing(look: look, past: top,
                   scale: CutScale(startS: 0, endS: 600, lowC: 0, highC: 8, topShare: 0.36, lowShare: 0.9),
                   probeAt: CurvePoint(tS: 300, tempC: 6.6))
    }
}

// MARK: - Parts

extension DonenessLevel {
    var isHold: Bool { (Pasteurization.holdMinutes(for: self) ?? 0) >= 1 }

    var holdNote: String? {
        guard isHold, let minutes = Pasteurization.holdMinutes(for: self) else { return nil }
        let hold = "Safe after \(CookWords.duration(minutes * 60)) at \(CookWords.temp(targetCoreC, decimals: 0)), sooner if it gets hotter."
        return id == "rare" ? hold + " It only stays rare in a water bath." : hold
    }

    func hint(for profileID: String) -> String {
        let summary = summary ?? ""
        guard profileID.hasPrefix("pork") else { return summary }
        switch id {
        case "rare": return "Pink and juicy. " + (holdNote ?? "")
        case "fsis_safe": return "Juicy, with a little pink."
        default: return summary
        }
    }
}

enum Animal: String, CaseIterable {
    case beef, lamb, pork, poultry, fish

    static func of(_ profileID: String) -> Animal { allCases.first { $0.profileIDs.contains(profileID) } ?? .beef }

    var name: String { rawValue.capitalized }

    var profileIDs: [String] {
        switch self {
        case .beef: ["beef_steak", "beef_roast", "beef_ground"]
        case .lamb: ["lamb_chop"]
        case .pork: ["pork_chop", "pork_roast"]
        case .poultry: ["chicken_breast", "chicken_tenderloin", "chicken_thigh", "chicken_leg_bone_in", "turkey_breast"]
        case .fish: ["salmon"]
        }
    }

    var summary: String {
        switch self {
        case .beef: "Steak, roast, ground"
        case .lamb: "Chop"
        case .pork: "Chop, roast"
        case .poultry: "Chicken, turkey"
        case .fish: "Salmon"
        }
    }

    var color: Color {
        switch self {
        case .beef: Color(hex: 0xA3182C)
        case .lamb: Color(hex: 0xB5344A)
        case .pork: Color(hex: 0xE08F92)
        case .poultry: Color(hex: 0xF1BFA2)
        case .fish: Color(hex: 0xEE7440)
        }
    }

    var ink: Color { self == .beef || self == .lamb ? .white : Palette.ink }

    var texture: MeatTexture {
        switch self {
        case .beef: .roast
        case .lamb: .lamb
        case .pork: .porkRoast
        case .poultry: .breast
        case .fish: .salmon
        }
    }
}

/// One answer as a slab of meat.
private struct Band: View {
    let title: String
    var detail: String? = nil
    let texture: MeatTexture
    let animal: Animal
    let onTap: () -> Void

    var body: some View {
        Button(action: onTap) {
            HStack(spacing: 12) {
                Text(title).font(.display(30)).lineLimit(1).minimumScaleFactor(0.7)
                Spacer(minLength: 8)
                if let detail { Text(detail).font(.body(15)) }
                Chevron()
            }
            .padding(.horizontal, 24)
            .padding(.top, 4)
            .frame(maxWidth: .infinity, minHeight: 76, maxHeight: 130)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(animal.ink)
        .background {
            BandTexture(texture: texture).opacity(0.5)
                .background(animal.color)
                .clipShape(Wave())
                .overlay { Wave(isLineOnly: true).stroke(Palette.background, lineWidth: 3.5) }
                .padding(.top, -9)
        }
    }
}

/// The uneven lower edge of the last band.
private struct BandEnd: View {
    var body: some View { Wave().fill(Palette.background).frame(height: 26).padding(.top, -9) }
}

private struct Chevron: View {
    var body: some View {
        Image(systemName: "chevron.right").font(.system(size: 14, weight: .bold)).opacity(0.7).accessibilityHidden(true)
    }
}

private struct BandTexture: View {
    let texture: MeatTexture

    var body: some View {
        Canvas { context, size in
            var layer = context
            let share = max(1, size.width / MeatTexture.referenceSize.width)
            layer.scaleBy(x: share, y: share)
            for item in texture.layers where !item.isFeature {
                if let width = item.lineWidth {
                    layer.stroke(item.path, with: .color(item.color), style: StrokeStyle(lineWidth: width, lineCap: .round))
                } else {
                    layer.fill(item.path, with: .color(item.color))
                }
            }
        }
        .accessibilityHidden(true)
    }
}

/// Rectangle with an uneven top, like a cut surface.
private struct Wave: Shape {
    var isLineOnly = false

    func path(in rect: CGRect) -> Path {
        let unit = rect.width / 390
        func at(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: rect.minX + x * unit, y: rect.minY + y) }
        return Path { p in
            p.move(to: at(0, 9))
            p.addCurve(to: at(160, 7), control1: at(50, 0), control2: at(100, 16))
            p.addCurve(to: at(330, 9), control1: at(220, -2), control2: at(280, 1))
            p.addCurve(to: at(390, 8), control1: at(355, 13), control2: at(380, 5))
            guard !isLineOnly else { return }
            p.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY))
            p.addLine(to: CGPoint(x: rect.minX, y: rect.maxY))
            p.closeSubpath()
        }
    }
}

/// Where the probe is, and what to do when it is not there.
private struct ProbeStatus: View {
    let ble: BLEManager
    @Environment(\.openURL) private var openURL
    @State private var isSlow = false
    @State private var isShowingHelp = false

    var body: some View {
        VStack(spacing: 8) {
            if ble.isDenied {
                Text("PerfecTemp needs Bluetooth to read the probe.")
                link("Allow it in Settings") { URL(string: UIApplication.openSettingsURLString).map { openURL($0) } }
            } else if !ble.isBluetoothOn {
                Text("Turn on Bluetooth to find the probe.")
            } else if let session = ble.connectedSession {
                HStack(spacing: 8) {
                    Circle().fill(Color(hex: 0x9BD08A)).frame(width: 9, height: 9)
                    Text(session.currentTempC.map { "Probe on, \(CookWords.temp($0))" } ?? "Probe on")
                }
            } else {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small).tint(Palette.secondary)
                    Text(ble.sessions.isEmpty ? "Looking for the probe" : "Connecting to the probe")
                }
                if isShowingHelp {
                    Text("Hold the probe’s button for 3 seconds until its light blinks blue. Keep the phone within 3 metres.")
                        .foregroundStyle(Palette.secondary)
                        .multilineTextAlignment(.center)
                } else if isSlow {
                    link("Not finding it?") { withAnimation { isShowingHelp = true } }
                }
            }
        }
        .font(.body(15))
        .task {
            try? await Task.sleep(for: .seconds(8))
            withAnimation { isSlow = true }
        }
    }

    private func link(_ title: String, action: @escaping () -> Void) -> some View {
        Button(title, action: action).font(.body(15, strong: true)).underline().frame(minHeight: 44)
    }
}
