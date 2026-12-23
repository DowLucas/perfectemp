import SwiftUI
import PerfecTempEngine

/// Minimal onboarding: pick a meat. If the profile lets the user choose
/// doneness (red meats + whole-muscle pork), a doneness sheet slides up.
/// Everything else (poultry / ground / fish) goes straight to the cook.
struct SetupView: View {
    let probeID: UUID
    @Binding var path: NavigationPath

    @State private var vm = SetupViewModel()
    @State private var donenessForProfile: MeatProfile?
    #if DEBUG
    @State private var didAutoStartDemo = false
    #endif

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                VStack(alignment: .leading, spacing: 6) {
                    Text("What are you cooking?")
                        .font(.largeTitle.weight(.bold))
                    Text("Pick the cut. The engine works out pull temperature, carryover and safety.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }

                MeatGridView { profile in
                    vm.selectProfile(profile.id)
                    if profile.userSelectableDoneness {
                        donenessForProfile = profile
                    } else {
                        startCook()
                    }
                }
            }
            .padding(Theme.screenPadding)
        }
        .background(Theme.background.ignoresSafeArea())
        .navigationTitle("New Cook")
        .navigationBarTitleDisplayMode(.inline)
        .sensoryFeedback(.selection, trigger: vm.selectedProfileId)
        #if DEBUG
        .task {
            guard let id = DemoMode.meatID, MeatProfiles.get(id) != nil, !didAutoStartDemo else { return }
            didAutoStartDemo = true
            vm.selectProfile(id)
            startCook()
        }
        #endif
        .sheet(item: $donenessForProfile) { profile in
            DonenessSheet(profile: profile) { doneness in
                vm.selectedDonenessId = doneness.id
                donenessForProfile = nil
                startCook()
            }
            .presentationDetents([.medium, .large])
            .presentationDragIndicator(.visible)
        }
    }

    private func startCook() {
        vm.persist()
        path.append(AppRoute.cook(probeID: probeID, resumeRecordID: nil))
    }
}

// MARK: - Meat grid

private struct MeatGridView: View {
    let onSelect: (MeatProfile) -> Void

    private let cols = [GridItem(.adaptive(minimum: 150), spacing: 12)]

    var body: some View {
        LazyVGrid(columns: cols, spacing: 12) {
            ForEach(Array(MeatProfiles.all.enumerated()), id: \.element.id) { index, profile in
                Button {
                    onSelect(profile)
                } label: {
                    MeatCard(profile: profile)
                }
                .buttonStyle(PressableCardStyle())
                .staggeredAppear(index: index)
            }
        }
    }
}

private struct MeatCard: View {
    let profile: MeatProfile

    private var style: MeatStyle { .forProfile(id: profile.id) }

    private var hint: String {
        if profile.userSelectableDoneness { return "Choose doneness" }
        guard let d = profile.doneness.first(where: { $0.id == profile.defaultDonenessId }) else { return "" }
        if let mins = Pasteurization.holdMinutes(for: d), mins >= 1 {
            return "\(Int(d.targetCoreC))°C · ~\(Int(mins.rounded()))m hold"
        }
        return "\(Int(d.targetCoreC))°C"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(style.emoji)
                .font(.system(size: 30))
                .frame(width: 54, height: 54)
                .background(style.tint.opacity(0.16), in: Circle())

            VStack(alignment: .leading, spacing: 3) {
                Text(profile.label)
                    .font(.body.weight(.semibold))
                    .foregroundStyle(.primary)
                    .multilineTextAlignment(.leading)
                    .lineLimit(2, reservesSpace: false)

                Text(hint)
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, minHeight: 132, alignment: .topLeading)
        .background(Theme.surface, in: RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous).strokeBorder(Theme.hairline)
        }
        .accessibilityElement(children: .combine)
    }
}

// MARK: - Doneness sheet (red meats + whole-muscle pork)

private struct DonenessSheet: View {
    let profile: MeatProfile
    let onSelect: (DonenessLevel) -> Void

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 10) {
                    ForEach(Array(profile.doneness.enumerated()), id: \.element.id) { index, level in
                        DonenessCard(
                            level: level,
                            isRecommended: level.id == profile.defaultDonenessId
                        ) { onSelect(level) }
                        .staggeredAppear(index: index)
                    }
                }
                .padding(Theme.screenPadding)
            }
            .background(Theme.background.ignoresSafeArea())
            .navigationTitle("\(MeatStyle.forProfile(id: profile.id).emoji) \(profile.label)")
            .navigationBarTitleDisplayMode(.inline)
        }
    }
}

private struct DonenessCard: View {
    let level: DonenessLevel
    let isRecommended: Bool
    let onTap: () -> Void

    private var holdText: String? {
        guard let mins = Pasteurization.holdMinutes(for: level) else { return nil }
        if mins < 1 { return "~\(Int((mins * 60).rounded()))s hold" }
        return "~\(Int(mins.rounded())) min hold at target"
    }

    var body: some View {
        Button(action: onTap) {
            HStack(alignment: .center, spacing: 14) {
                // Swatch approximating the cooked interior at this temperature.
                VStack(spacing: -2) {
                    Text("\(Int(level.targetCoreC))")
                        .font(Theme.numeric(22))
                    Text("°C")
                        .font(.caption2.weight(.semibold))
                        .opacity(0.85)
                }
                .foregroundStyle(.white)
                .frame(width: 60, height: 60)
                .background(level.interiorColor.gradient, in: RoundedRectangle(cornerRadius: 14, style: .continuous))

                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 6) {
                        Text(level.label)
                            .font(.body.weight(.semibold))
                        if isRecommended {
                            Text("Recommended")
                                .font(.caption2.weight(.bold))
                                .foregroundStyle(Theme.ember)
                                .padding(.horizontal, 7)
                                .padding(.vertical, 3)
                                .background(Theme.ember.opacity(0.15), in: Capsule())
                        }
                    }
                    if let summary = level.summary {
                        Text(summary)
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    if let hold = holdText {
                        Label(hold, systemImage: "clock")
                            .font(.caption2.weight(.medium))
                            .foregroundStyle(Theme.amber)
                    }
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.right")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.tertiary)
            }
            .padding(12)
            .frame(maxWidth: .infinity)
            .background(Theme.surface, in: RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous)
                    .strokeBorder(isRecommended ? Theme.ember.opacity(0.5) : Theme.hairline)
            }
        }
        .buttonStyle(PressableCardStyle())
    }
}

// MARK: - Helpers

extension MeatProfile {
    public var defaultDoneness: DonenessLevel? {
        doneness.first { $0.id == defaultDonenessId }
    }
}

// Make MeatProfile usable as sheet item (needs Identifiable — already provided by engine).
