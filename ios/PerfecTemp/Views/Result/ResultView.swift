import PerfecTempEngine
import SwiftData
import SwiftUI

/// How a finished cook turned out. Shown right after it, and from History.
struct ResultView: View {
    let record: CookRecord
    /// Nil when opened from History.
    var onDone: (() -> Void)?

    // Decoded once: both parse the stored samples.
    @State private var curve: [CurvePoint] = []
    @State private var score: CookScore?

    private var look: MeatLook { .forProfile(id: record.profileId) }
    private var config: CookConfig? { record.makeConfig() }
    private var word: String { config?.doneness.word(for: record.profileId) ?? record.donenessLabel }

    var body: some View {
        VStack(spacing: 0) {
            header.padding(.horizontal, 24)
            GeometryReader { geo in cut(geo.size) }
                .frame(minHeight: 180, maxHeight: 460)
            VStack(alignment: .leading, spacing: 24) {
                if record.isSafe == false {
                    Text("Too few bacteria were killed in the \(look.noun). Cook it more before anyone eats it.")
                        .font(.body(16))
                } else if record.isSafe == nil, config?.doneness.minLogReduction.isEmpty == false {
                    Text("This cook is from before the app kept a record of bacteria, so it can’t tell if it was safe.")
                        .font(.body(16))
                }
                stats
                if let onDone {
                    LastFive()
                    Button("Done", action: onDone).buttonStyle(.cook(.light)).frame(maxWidth: .infinity)
                }
            }
            .padding(.horizontal, 24)
            .padding(.top, 20)
            .padding(.bottom, 10)
            .layoutPriority(1)
            if onDone == nil { Spacer(minLength: 0) }
        }
        .background(Palette.background.ignoresSafeArea())
        .task(id: record.id) {
            curve = record.curve(maxPoints: 240)
            score = record.score
        }
        .sensoryFeedback(.success, trigger: score?.grade) { _, grade in onDone != nil && grade == .bullseye }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(title)
                .font(.display(78))
                .trimmedDisplay(78)
                .foregroundStyle(record.isSafe == false ? Palette.alert : Palette.text)
                .padding(.top, 18)
                .accessibilityAddTraits(.isHeader)
            Text(subtitle)
                .font(.body(16))
                .foregroundStyle(Palette.secondary)
                .padding(.top, 14)
        }
        .lineLimit(1)
        .minimumScaleFactor(0.5)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.bottom, 14)
    }

    private var title: String {
        if record.isSafe == false { return "Not safe yet" }
        return switch score?.grade {
        case .bullseye: "Bullseye"
        case .inWindow: "Nicely done"
        case .under: "Came up short"
        case .over: "A bit over"
        case nil: "Cook ended"
        }
    }

    private var subtitle: String {
        var parts = [look.name, word.lowercased()]
        if let duration = record.duration { parts.append(CookWords.duration(duration)) }
        if onDone == nil { parts.append(record.startedAt.formatted(.dateTime.day().month())) }
        return parts.joined(separator: ", ")
    }

    @ViewBuilder
    private func cut(_ size: CGSize) -> some View {
        if curve.count > 1, let peak = curve.max(by: { $0.tempC < $1.tempC }) {
            let window = record.isSafe == nil ? config?.doneness.textureWindowC : nil
            let scale = scale(topC: window?.upperBound)
            let pulled = record.pulledAt.map(\.timeIntervalSinceReferenceDate).flatMap { at in
                curve.tempC(at: at).map { CurvePoint(tS: at, tempC: $0) }
            }
            let peakC = score?.peakC ?? peak.tempC
            ZStack(alignment: .topLeading) {
                CutDrawing(look: look, past: curve, scale: scale, windowC: window, pullPoint: pulled)
                if let pulled {
                    Text("Pulled \(CookWords.clock(Date(timeIntervalSinceReferenceDate: pulled.tS)))")
                        .font(.body(15, strong: true))
                        .foregroundStyle(look.ink(at: pulled.tempC))
                        .fixedSize()
                        .frame(width: 120)
                        .dynamicTypeSize(...DynamicTypeSize.xLarge)
                        .offset(x: min(max(scale.x(pulled.tS, in: size) - 60, 4), size.width - 128),
                                y: scale.y(pulled.tempC, in: size) + 34)
                }
                let big = min(148 * size.width / 390, size.height * 0.42), tenths = Int((peakC * 10).rounded())
                HStack(alignment: .firstTextBaseline, spacing: 0) {
                    Text("\(tenths / 10)").font(.display(big))
                    Text(".\(tenths % 10)°").font(.display(big / 3))
                }
                .foregroundStyle(look.isPale ? Palette.ink : .white)
                .trimmedDisplay(big)
                .padding(.leading, 24)
                .padding(.bottom, (26 + look.fatRim * 0.75) * size.width / 390)
                .frame(maxHeight: .infinity, alignment: .bottom)
            }
            .accessibilityElement()
            .accessibilityLabel("Peaked at \(CookWords.temp(peakC))")
        }
    }

    private func scale(topC: Double?) -> CutScale {
        var scale = CutScale.whole(curve, topC: topC)
        scale.topShare = 0.07
        scale.lowShare = 0.5
        return scale
    }

    private var stats: some View {
        HStack(alignment: .top) {
            if let score {
                stat("Precision", "\(score.precision)")
                stat("Off target", CookWords.temp(abs(score.deviationC)))
            }
            if let pulledAt = record.pulledAt, let endedAt = record.endedAt, endedAt > pulledAt {
                stat("Rested", CookWords.duration(endedAt.timeIntervalSince(pulledAt)))
            }
        }
    }

    private func stat(_ label: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(label).font(.body(15)).foregroundStyle(Palette.secondary)
            Text(value).font(.display(42)).trimmedDisplay(42).lineLimit(1).minimumScaleFactor(0.6)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}

/// Peaks of the latest cooks, newest last.
private struct LastFive: View {
    @Query(Self.latest) private var records: [CookRecord]
    @State private var cards: [Card] = []

    private struct Card: Identifiable {
        let id: UUID
        let look: MeatLook
        let curve: [CurvePoint]
        let peakC: Double
    }

    private static var latest: FetchDescriptor<CookRecord> {
        var descriptor = FetchDescriptor<CookRecord>(predicate: #Predicate { $0.endedAt != nil },
                                                     sortBy: [SortDescriptor(\.startedAt, order: .reverse)])
        descriptor.fetchLimit = 5
        return descriptor
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if cards.count > 1 {
                Text("Your last \(["two", "three", "four", "five"][cards.count - 2])").font(.body(15, strong: true))
                HStack(spacing: 11) {
                    ForEach(cards) { card in
                        VStack(alignment: .leading, spacing: 5) {
                            CutThumbnail(look: card.look, curve: card.curve, peakC: card.peakC, fontSize: 22).frame(height: 66)
                            Text(card.look.shortName).font(.body(13)).foregroundStyle(Palette.secondary).lineLimit(1).fixedSize()
                        }
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel("\(card.look.name), \(CookWords.temp(card.peakC, decimals: 0))")
                    }
                }
            }
        }
        .task(id: records.map(\.id)) {
            cards = records.reversed().compactMap { record in
                record.score.map { Card(id: record.id, look: .forProfile(id: record.profileId), curve: record.curve(maxPoints: 40), peakC: $0.peakC) }
            }
        }
    }
}

/// A small finished cut with its peak.
struct CutThumbnail: View {
    let look: MeatLook
    let curve: [CurvePoint]
    let peakC: Double
    var fontSize: CGFloat = 26

    var body: some View {
        CutDrawing(look: look, past: curve, scale: scale, detail: .mini)
            .overlay(alignment: .bottomLeading) {
                Text(CookWords.temp(peakC, decimals: 0))
                    .font(.display(fontSize))
                    .foregroundStyle(look.isPale ? Palette.ink : .white)
                    .padding(.leading, 7)
            }
            .clipShape(.rect(bottomLeadingRadius: 9, bottomTrailingRadius: 9))
    }

    private var scale: CutScale {
        var scale = CutScale.whole(curve, topC: nil)
        scale.topShare = 0.08
        scale.lowShare = 0.6
        return scale
    }
}
