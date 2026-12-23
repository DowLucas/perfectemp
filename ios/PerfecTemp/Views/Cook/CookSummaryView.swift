import SwiftUI
import PerfecTempEngine

/// End-of-cook debrief: how precisely the cook landed, with confetti when it
/// finished inside the texture window.
struct CookSummaryView: View {
    let record: CookRecord
    let score: CookScore?
    let safetySatisfied: Bool?
    let onDone: () -> Void

    private var meat: MeatStyle { .forProfile(id: record.profileId) }

    var body: some View {
        ZStack {
            Theme.background.ignoresSafeArea()

            ScrollView {
                VStack(spacing: Theme.sectionSpacing) {
                    Text(meat.emoji)
                        .font(.system(size: 72))
                        .padding(.top, 28)

                    VStack(spacing: 4) {
                        Text(headline)
                            .font(.largeTitle.weight(.bold))
                            .multilineTextAlignment(.center)
                        Text("\(record.profileLabel) · \(record.donenessLabel)")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                    .padding(.bottom, 8)

                    if let score {
                        CookScoreCard(score: score)
                    }

                    HStack(spacing: 10) {
                        if let duration = record.duration {
                            StatCard(label: "Cook time", value: Format.duration(duration),
                                     systemImage: "clock", tint: Theme.ember)
                        }
                        if let safetySatisfied {
                            StatCard(label: "Pasteurized",
                                     value: safetySatisfied ? "Yes" : "Not yet",
                                     systemImage: safetySatisfied ? "checkmark.shield.fill" : "exclamationmark.shield.fill",
                                     tint: safetySatisfied ? Theme.done : Theme.coal)
                        }
                    }

                    if safetySatisfied == false {
                        Label("The pasteurization target was not reached before this cook ended.",
                              systemImage: "exclamationmark.triangle.fill")
                            .font(.footnote.weight(.medium))
                            .foregroundStyle(Theme.coal)
                            .card(tint: Theme.coal)
                    }
                }
                .padding(.horizontal, Theme.screenPadding)
                .padding(.bottom, 100)
            }

            if score?.grade.isCelebration == true {
                ConfettiBurst().ignoresSafeArea()
            }
        }
        .safeAreaInset(edge: .bottom) {
            Button("Done", action: onDone)
                .buttonStyle(PrimaryButtonStyle())
                .padding(.horizontal, Theme.screenPadding)
                .padding(.bottom, 8)
        }
        .sensoryFeedback(.success, trigger: score?.grade.isCelebration == true)
        .interactiveDismissDisabled()
    }

    private var headline: String {
        switch score?.grade {
        case .bullseye: "Bullseye!"
        case .inWindow: "Nicely done"
        case .under:    "Came in under"
        case .over:     "A little over"
        case nil:       "Cook ended"
        }
    }
}
