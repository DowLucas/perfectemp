import PerfecTempEngine
import SwiftUI

/// The live cut: temperature curve on top, core temperature inside, what
/// happens next above and below it.
struct CutView: View {
    let cook: CookSession
    @Environment(CookCoordinator.self) private var coordinator
    /// Moment the probe has been dragged back to.
    @State private var lookBackS: Double?

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { timeline in
            let words = CutWords(cook: cook, now: timeline.date)
            VStack(spacing: 0) {
                GeometryReader { geo in
                    ZStack(alignment: .topLeading) {
                        if cook.frame != nil { cut(geo.size, words) }
                        header(words)
                    }
                }
                VStack(alignment: .leading, spacing: 18) {
                    below
                    buttons
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 24)
                .padding(.top, 18)
                .padding(.bottom, 10)
                .layoutPriority(1)
            }
        }
    }

    // MARK: - Header

    private func header(_ words: CutWords) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                line(Text("\(cook.look.name), \(cook.donenessWord.lowercased())").font(.body(16, strong: true)))
                Spacer()
                CookMenu().padding(.trailing, -14)
            }
            .frame(height: 44)
            line(Text(words.title).font(.display(60)))
                .foregroundStyle(words.isWarning ? Palette.alert : Palette.text)
                .trimmedDisplay(60)
                .padding(.top, 8)
            line(Text(words.detail).font(.body(16)))
                .foregroundStyle(Palette.secondary)
                .padding(.top, 10)
        }
        .padding(.horizontal, 24)
    }

    /// Set per text: on the whole header it would reach into the Alerts sheet.
    private func line(_ text: Text) -> some View { text.lineLimit(1).minimumScaleFactor(0.6) }

    private static let headerHeight: CGFloat = 136

    // MARK: - Cut

    @ViewBuilder
    private func cut(_ size: CGSize, _ words: CutWords) -> some View {
        let past = cook.past, ahead = cook.ahead, look = cook.look
        let window = cook.config.doneness.textureWindowC
        // A cut that is kept on until it is safe ends above its window.
        let showsWindow = cook.frame?.isWaitingForSafety == false && !cook.requiresKill
        let scale = scale(size, past: past, ahead: ahead, topC: showsWindow ? window.upperBound : nil)
        let now = past.last ?? CurvePoint(tS: 0, tempC: 0)
        let shown = lookBackS.flatMap { at in past.tempC(at: at).map { CurvePoint(tS: at, tempC: $0) } } ?? now
        let pull = cook.pulledPoint ?? pullAhead
        let nowX = scale.x(now.tS, in: size)

        CutDrawing(look: look, past: past.filter { $0.tS >= scale.startS - 60 }.thinned(to: 240), ahead: ahead, scale: scale,
                   windowC: showsWindow ? window : nil, pullPoint: pull,
                   probeAt: words.isLost || cook.state == .done ? nil : shown)
            .grayscale(words.isLost ? 0.9 : 0)
            .contentShape(Rectangle())
            .gesture(lookBack(scale, size, now: now.tS))
            .accessibilityElement()
            .accessibilityLabel(words.spoken)

        if showsWindow {
            Text(cook.donenessWord)
                .font(.body(14))
                .foregroundStyle(Color(hex: 0xF6C3B4))
                .offset(x: 24, y: scale.y(window.upperBound, in: size) - 22)
                .allowsHitTesting(false)
        }
        if let pull, let label = words.pullLabel {
            let x = scale.x(pull.tS, in: size)
            let labelX = min(max(x - 60, 0), size.width - 108)
            // Below the forecast line, however steep it is.
            let lineY = ahead.tempC(at: scale.time(atX: labelX + 14, in: size)).map { scale.y($0, in: size) } ?? 0
            let y = cook.pulledPoint == nil
                ? min(max(scale.y(pull.tempC, in: size) + 14, lineY + 6), scale.y(pull.tempC, in: size) + 48)
                : scale.y(pull.tempC, in: size) + 34
            // Close to now the probe is in the way, and the title says it all.
            if abs(x - nowX) > 44 || cook.state == .done {
                Text(label)
                    .font(.body(15, strong: true))
                    .foregroundStyle(cook.pulledPoint == nil ? .white : look.ink(at: pull.tempC))
                    .fixedSize()
                    .frame(width: 120)
                    .dynamicTypeSize(...DynamicTypeSize.xLarge)
                    .offset(x: labelX, y: y)
                    .allowsHitTesting(false)
            }
        }
        number(shown, words, isLookingBack: lookBackS != nil, nowX: nowX, size)
            .allowsHitTesting(false)
    }

    private func number(_ shown: CurvePoint, _ words: CutWords, isLookingBack: Bool, nowX: CGFloat, _ size: CGSize) -> some View {
        let big = min(156 * size.width / 390, size.height * 0.34, 230)
        let tenths = Int((shown.tempC * 10).rounded())
        return SplitInk(splitX: nowX - 24, left: cook.look.isPale ? Palette.ink : .white, right: .white) {
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .firstTextBaseline, spacing: 0) {
                    Text("\(tenths / 10)").font(.display(big))
                    Text(".\(abs(tenths % 10))°").font(.display(big / 3))
                }
                .trimmedDisplay(big)
                Text(isLookingBack ? words.ago(shown.tS) : words.rate)
                    .font(.body(15, strong: true))
            }
            .fixedSize()
        }
        .padding(.leading, 24)
        .padding(.bottom, (26 + cook.look.fatRim * 0.75) * size.width / 390)
        .frame(width: size.width, height: size.height, alignment: .bottomLeading)
        .accessibilityHidden(true)
    }

    private func scale(_ size: CGSize, past: [CurvePoint], ahead: [CurvePoint], topC: Double?) -> CutScale {
        var scale = cook.state == .done
            ? CutScale.whole(past, topC: topC)
            : CutScale.following(past: past, ahead: ahead, topC: topC)
        let top = Self.headerHeight + 34
        scale.topShare = top / size.height
        scale.lowShare = (top + (size.height - top) * 0.42) / size.height
        return scale
    }

    /// Where the forecast says to pull.
    private var pullAhead: CurvePoint? {
        guard cook.isOnHeat, let frame = cook.frame, let eta = frame.etaToReadyS, !cook.ahead.isEmpty else { return nil }
        return CurvePoint(tS: frame.tS + eta, tempC: frame.readyCoreC)
    }

    private func lookBack(_ scale: CutScale, _ size: CGSize, now: Double) -> some Gesture {
        DragGesture(minimumDistance: 6)
            .onChanged { value in
                let at = scale.time(atX: value.location.x, in: size)
                lookBackS = at < now ? max(at, scale.startS) : nil
            }
            .onEnded { _ in withAnimation(.snappy) { lookBackS = nil } }
    }

    // MARK: - Below the cut

    @ViewBuilder
    private var below: some View {
        if let frame = cook.frame {
            if cook.isProbeMoved {
                Text("Until it’s back in the \(cook.look.noun), the app can’t tell when to pull."
                    + (cook.requiresKill ? " Bacteria killed until then don’t count." : ""))
                    .font(.body(15))
                    .foregroundStyle(Palette.secondary)
            }
            if cook.requiresKill && (cook.isOnHeat || cook.isUnsafeRest) {
                KillBars(safety: frame.safety)
                if cook.isOnHeat, let safeAt = cook.safeAt {
                    Text("Safe since \(CookWords.clock(safeAt)). " + (cook.config.profile.cutClass == .poultry
                        ? "Now it’s cooking for tenderness."
                        : "Now on the way to \(CookWords.temp(cook.config.doneness.targetCoreC, decimals: 0))."))
                        .font(.body(15))
                        .foregroundStyle(Palette.secondary)
                }
            } else if cook.isOnHeat {
                if !cook.isProbeMoved { futures }
            } else {
                landing(peakC: cook.state == .done ? cook.peakC ?? cook.coreC : frame.projectedPeakC)
            }
        }
    }

    private var futures: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("How it ends up inside").font(.body(15, strong: true))
            HStack(spacing: 0) {
                ForEach(Array(zip(cook.peaksWhenPulledC.indices, cook.peaksWhenPulledC)), id: \.0) { index, peakC in
                    if index > 0 { Spacer(minLength: 4) }
                    HStack(spacing: 8) {
                        FaceCut(tempC: peakC, look: cook.look)
                        Text(["Pulled\non time", "2 min\nlate", "5 min\nlate"][index])
                            .font(.body(15))
                            .lineLimit(2)
                            .minimumScaleFactor(0.8)
                    }
                    .accessibilityElement(children: .combine)
                }
            }
            // Three across is all the width there is.
            .dynamicTypeSize(...DynamicTypeSize.large)
        }
    }

    private func landing(peakC: Double) -> some View {
        HStack(spacing: 14) {
            FaceCut(tempC: peakC, look: cook.look)
            VStack(alignment: .leading, spacing: 3) {
                Text(cook.state == .done ? "Peaked at \(CookWords.temp(peakC))" : "Ends up at \(CookWords.temp(peakC))")
                    .font(.body(17, strong: true))
                Text(Outcome(peakC: peakC, config: cook.config, idealPeakC: cook.record.idealPeakC).sentence)
                    .font(.body(15))
                    .foregroundStyle(Palette.secondary)
            }
        }
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder
    private var buttons: some View {
        VStack(spacing: 10) {
            if cook.isOnHeat {
                Button("I pulled it early") { coordinator.markPulled() }.buttonStyle(.cook(.quiet))
            } else if cook.isUnsafeRest {
                Button("It’s back on the heat") { coordinator.markBackOnHeat() }.buttonStyle(.cook(.light))
            } else if cook.state == .done {
                Button("See how it went") { coordinator.finish() }.buttonStyle(.cook(.light))
            } else {
                Button("Eat now") { coordinator.finish() }.buttonStyle(.cook(.quiet))
                Button("It’s back on the heat") { coordinator.markBackOnHeat() }
                    .font(.body(15, strong: true))
                    .frame(maxWidth: .infinity, minHeight: 44)
            }
        }
        .frame(maxWidth: .infinity)
        .disabled(cook.frame == nil)
    }
}

/// Everything the live screen says, for one moment.
@MainActor
private struct CutWords {
    var title = ""
    var detail = ""
    var isWarning = false
    var isLost = false
    var pullLabel: String?
    var rate = ""
    private let now: Date

    /// Readings come every second or two, so a minute of silence is a fault.
    private static let quietAfterS: TimeInterval = 60

    init(cook: CookSession, now: Date) {
        self.now = now
        guard let frame = cook.frame, let readingAt = cook.lastReadingAt else {
            title = "Waiting"
            detail = "For the first reading from the probe"
            return
        }
        isLost = (cook.isOnHeat || cook.isUnsafeRest)
            && (cook.isProbeMoved || !cook.isProbeConnected || now.timeIntervalSince(readingAt) > Self.quietAfterS)
        rate = frame.isReadingMeat ? Self.rate(frame.rateCPerMin) : "Core, last known"

        if cook.state == .done {
            title = "Ready to eat"
            detail = "Rested. Slice it and enjoy."
        } else if cook.isUnsafeRest {
            title = "Not safe yet"
            detail = "Put it back on the heat"
            isWarning = true
        } else if cook.state == .resting {
            let left = cook.restEndsAt.map { $0.timeIntervalSince(now) } ?? 0
            title = left > 0 ? "Eat in \(CookWords.countdown(left))" : "Ready to eat"
            detail = frame.projectedPeakC > cook.coreC + 0.1
                ? "Climbing to \(CookWords.temp(frame.projectedPeakC))" : "Resting, so the juices stay in"
        } else if isLost && cook.isProbeMoved && cook.isProbeConnected {
            title = "Check the probe"
            detail = "It reads \(CookWords.temp(frame.probeC, decimals: 0)). Push it into the thickest part"
            isWarning = true
        } else if isLost {
            title = "Lost the probe"
            isWarning = true
            if let readyAt = cook.readyAt, readyAt > now {
                detail = "Bring your phone closer. Backup alert \(CookWords.clock(readyAt))"
            } else {
                detail = "Last reading at \(CookWords.clock(readingAt)). Bring your phone closer"
            }
        } else if let readyAt = cook.readyAt {
            let left = readyAt.timeIntervalSince(now), verb = frame.isWaitingForSafety ? "Safe" : "Pull"
            title = left > 0 ? "\(verb) in \(CookWords.forecast(left))" : "\(verb) any moment"
            detail = "\(frame.isWaitingForSafety ? "Pull at" : "At") \(CookWords.temp(frame.readyCoreC, decimals: frame.isWaitingForSafety ? 0 : 1)), about \(CookWords.clock(readyAt))"
        } else {
            title = "Heating up"
            detail = "The time shows once it climbs steadily"
        }

        if let pulled = cook.pulledPoint {
            pullLabel = "Pulled \(CookWords.clock(Date(timeIntervalSinceReferenceDate: pulled.tS)))"
        } else if let readyAt = cook.readyAt {
            pullLabel = "\(frame.isWaitingForSafety ? "Safe" : "Pull") \(CookWords.clock(readyAt))"
        }
        spoken = "Core \(CookWords.temp(cook.coreC)). \(rate)."
    }

    var spoken = ""

    func ago(_ tS: Double) -> String {
        let date = Date(timeIntervalSinceReferenceDate: tS)
        return "\(CookWords.duration(now.timeIntervalSince(date))) ago, \(CookWords.clock(date))"
    }

    private static func rate(_ perMin: Double) -> String {
        if abs(perMin) < 0.05 { return "Core, holding steady" }
        return "Core, \(perMin > 0 ? "up" : "down") \(CookWords.temp(abs(perMin))) a minute"
    }
}
