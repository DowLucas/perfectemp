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

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Text("What are you cooking?")
                    .font(.title2.weight(.semibold))
                    .padding(.horizontal)

                MeatGridView { profile in
                    vm.selectProfile(profile.id)
                    if profile.userSelectableDoneness {
                        donenessForProfile = profile
                    } else {
                        startCook()
                    }
                }
                .padding(.horizontal)
            }
            .padding(.vertical)
        }
        .navigationTitle("New Cook")
        .navigationBarTitleDisplayMode(.inline)
        .sheet(item: $donenessForProfile) { profile in
            DonenessSheet(profile: profile) { doneness in
                vm.selectedDonenessId = doneness.id
                donenessForProfile = nil
                startCook()
            }
            .presentationDetents([.medium, .large])
        }
    }

    private func startCook() {
        vm.persist()
        path.append(AppRoute.cook(probeID: probeID))
    }
}

// MARK: - Meat grid

private struct MeatGridView: View {
    let onSelect: (MeatProfile) -> Void

    private let cols = [GridItem(.adaptive(minimum: 150), spacing: 12)]

    var body: some View {
        LazyVGrid(columns: cols, spacing: 12) {
            ForEach(MeatProfiles.all) { profile in
                Button {
                    onSelect(profile)
                } label: {
                    MeatCard(profile: profile)
                }
                .buttonStyle(.plain)
            }
        }
    }
}

private struct MeatCard: View {
    let profile: MeatProfile

    private var hint: String {
        if profile.userSelectableDoneness { return "Choose doneness" }
        guard let d = profile.doneness.first(where: { $0.id == profile.defaultDonenessId }) else { return "" }
        if let mins = Pasteurization.holdMinutes(for: d), mins >= 1 {
            return "\(Int(d.targetCoreC))°C · ~\(Int(mins.rounded()))m hold"
        }
        return "\(Int(d.targetCoreC))°C"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Image(systemName: profile.icon)
                .font(.title2)
                .foregroundStyle(Color.accentColor)
                .frame(width: 36, height: 36)
                .background(Color.accentColor.opacity(0.12), in: RoundedRectangle(cornerRadius: 8))

            Text(profile.label)
                .font(.body.weight(.semibold))
                .foregroundStyle(.primary)
                .multilineTextAlignment(.leading)

            Text(hint)
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 14))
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
                    ForEach(profile.doneness) { level in
                        DonenessCard(level: level) { onSelect(level) }
                    }
                }
                .padding()
            }
            .navigationTitle(profile.label)
            .navigationBarTitleDisplayMode(.inline)
        }
    }
}

private struct DonenessCard: View {
    let level: DonenessLevel
    let onTap: () -> Void

    private var holdText: String? {
        guard let mins = Pasteurization.holdMinutes(for: level) else { return nil }
        if mins < 1 { return "~\(Int((mins * 60).rounded()))s hold" }
        return "~\(Int(mins.rounded())) min hold at target"
    }

    var body: some View {
        Button(action: onTap) {
            HStack(alignment: .center, spacing: 14) {
                VStack(spacing: 0) {
                    Text("\(Int(level.targetCoreC))")
                        .font(.title.weight(.bold))
                        .monospacedDigit()
                    Text("°C")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
                .frame(width: 56)

                VStack(alignment: .leading, spacing: 4) {
                    Text(level.label)
                        .font(.body.weight(.medium))
                    if let summary = level.summary {
                        Text(summary)
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    if let hold = holdText {
                        Label(hold, systemImage: "clock")
                            .font(.caption2.weight(.medium))
                            .foregroundStyle(.orange)
                    }
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.right")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.tertiary)
            }
            .padding(14)
            .frame(maxWidth: .infinity)
            .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 12))
        }
        .buttonStyle(.plain)
    }
}

// MARK: - Helpers

extension MeatProfile {
    public var defaultDoneness: DonenessLevel? {
        doneness.first { $0.id == defaultDonenessId }
    }
}

// Make MeatProfile usable as sheet item (needs Identifiable — already provided by engine).
