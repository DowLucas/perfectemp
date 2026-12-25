import PerfecTempEngine
import SwiftUI

/// "Pull it now", readable from across the kitchen, with what waiting costs.
struct PullView: View {
    let cook: CookSession
    @Environment(CookCoordinator.self) private var coordinator

    var body: some View {
        GeometryReader { geo in
            // A short screen gives up title before it gives up the drawing.
            let titleSize = min(136 * geo.size.width / 390, (geo.size.height - 330) * 0.315, 220)
            VStack(alignment: .leading, spacing: 0) {
                HStack {
                    Text(cook.state == .overshot ? "Past \(cook.donenessWord.lowercased()) and still climbing"
                                                 : "\(cook.look.name), \(cook.donenessWord.lowercased())")
                        .font(.body(16, strong: true))
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                    Spacer()
                    CookMenu().padding(.trailing, -14)
                }
                .frame(height: 44)
                .padding(.horizontal, 24)

                VStack(alignment: .leading, spacing: titleSize * 0.1) {
                    Text("Pull it").trimmedDisplay(titleSize)
                    Text("now").trimmedDisplay(titleSize)
                }
                .font(.display(titleSize))
                .padding(.leading, 22)
                .padding(.top, 14)
                .accessibilityElement(children: .combine)
                .accessibilityAddTraits(.isHeader)

                PullDrawing(cook: cook).frame(maxHeight: .infinity)
                faces.padding(.top, 14).layoutPriority(1)
                Button("I’ve pulled it") { coordinator.markPulled() }
                    .buttonStyle(.cook(.dark))
                    .frame(maxWidth: .infinity)
                    .padding(.horizontal, 24)
                    .padding(.top, 20)
                    .padding(.bottom, 10)
                    .layoutPriority(1)
            }
        }
        .foregroundStyle(Palette.pullInk)
        .background(Palette.pull.ignoresSafeArea())
    }

    private var faces: some View {
        HStack(alignment: .bottom, spacing: 8) {
            ForEach(Array(zip(cook.peaksWhenPulledC.indices, cook.peaksWhenPulledC)), id: \.0) { index, peakC in
                let isNow = index == 0
                VStack(spacing: 8) {
                    FaceCut(tempC: peakC, look: cook.look, width: isNow ? 90 : 68, height: isNow ? 108 : 82,
                            fontSize: isNow ? 36 : 28, ring: isNow ? Palette.pullInk : nil)
                    VStack(spacing: 1) {
                        Text(["Now", "In 2 min", "In 5 min"][index])
                        Text(Outcome(peakC: peakC, config: cook.config, idealPeakC: cook.record.idealPeakC).short)
                    }
                    .font(.body(15, strong: isNow))
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                }
                .frame(maxWidth: .infinity)
                .accessibilityElement(children: .combine)
            }
        }
        .padding(.horizontal, 16)
    }
}

/// The cut so far and the three ways it can go from here.
private struct PullDrawing: View {
    let cook: CookSession

    var body: some View {
        let past = cook.past, futures = cook.futureCurves
        if let now = past.last, let end = futures.last?.last?.tS {
            GeometryReader { geo in
                let size = geo.size
                let window = cook.config.doneness.textureWindowC
                let showsWindow = !cook.requiresKill
                let scale = Self.scale(now: now, end: end, past: past,
                                       highC: max(futures.flatMap { $0 }.map(\.tempC).max() ?? 0, showsWindow ? window.upperBound : 0))
                ZStack(alignment: .topLeading) {
                    CutDrawing(look: cook.look, past: past.filter { $0.tS >= scale.startS - 60 }.thinned(to: 160),
                               scale: scale, detail: .full)
                    Canvas { context, size in
                        if showsWindow {
                            let top = scale.y(window.upperBound, in: size), bottom = scale.y(window.lowerBound, in: size)
                            context.fill(Path(CGRect(x: 0, y: top, width: size.width, height: bottom - top)), with: .color(.white.opacity(0.32)))
                        }
                        for (index, curve) in futures.enumerated().reversed() {
                            var points = curve.map { CGPoint(x: scale.x($0.tS, in: size), y: scale.y($0.tempC, in: size)) }
                            if let last = points.last { points.append(CGPoint(x: scale.x(end, in: size), y: last.y)) }
                            let line = Path { $0.addLines(points) }
                            context.stroke(line, with: .color(Palette.pullInk), style: index == 0
                                ? StrokeStyle(lineWidth: 6, lineCap: .round)
                                : StrokeStyle(lineWidth: 3, lineCap: .round, dash: [0.1, 8]))
                        }
                        Self.drawProbe(context, CGPoint(x: scale.x(now.tS, in: size), y: scale.y(now.tempC, in: size)),
                                       size: min(1, size.height / 210))
                    }
                    let big = min(60 * size.width / 390, size.height * 0.3)
                    Text(CookWords.temp(now.tempC))
                        .font(.display(big))
                        .foregroundStyle(cook.look.isPale ? Palette.ink : .white)
                        .trimmedDisplay(big)
                        .padding(.leading, 18)
                        .padding(.bottom, 14 * size.width / 390)
                        .frame(maxHeight: .infinity, alignment: .bottom)
                    ForEach(Array(labels(futures, scale, size).enumerated()), id: \.0) { _, label in
                        Text(label.text)
                            .font(.display(26))
                            .foregroundStyle(Palette.pullInk)
                            .fixedSize()
                            .position(x: size.width - 31, y: label.y)
                    }
                }
            }
            .accessibilityHidden(true)
        } else {
            Color.clear
        }
    }

    private static func scale(now: CurvePoint, end: Double, past: [CurvePoint], highC: Double) -> CutScale {
        // Now sits at 40 %, and the curves end short of the labels.
        let ahead = (end - now.tS) / 0.43
        let startS = now.tS - ahead * 0.4
        let lowC = min(past.tempC(at: startS) ?? now.tempC, highC - 8)
        return CutScale(startS: startS, endS: startS + ahead, lowC: lowC, highC: highC, topShare: 0.26, lowShare: 0.78)
    }

    /// End labels, pushed apart when the curves end close together.
    private func labels(_ futures: [[CurvePoint]], _ scale: CutScale, _ size: CGSize) -> [(text: String, y: CGFloat)] {
        var lowest = CGFloat.infinity
        return futures.compactMap { curve in
            guard let peak = curve.map(\.tempC).max(), let last = curve.last else { return nil }
            let y = min(scale.y(last.tempC, in: size), lowest - 25)
            lowest = y
            return (CookWords.temp(peak), y)
        }
    }

    private static func drawProbe(_ context: GraphicsContext, _ point: CGPoint, size: CGFloat) {
        var probe = context
        probe.translateBy(x: point.x, y: point.y)
        probe.scaleBy(x: size, y: size)
        probe.fill(Path { $0.addLines([.init(x: -4, y: -34), .init(x: 4, y: -34), .init(x: 4, y: 40), .init(x: 0, y: 56), .init(x: -4, y: 40)]); $0.closeSubpath() },
                   with: .color(Color(hex: 0xEDEDED)))
        probe.fill(Path(roundedRect: CGRect(x: -13, y: -76, width: 26, height: 46), cornerRadius: 9), with: .color(Palette.pullInk))
        probe.fill(Path(roundedRect: CGRect(x: -9, y: -71, width: 4, height: 34), cornerRadius: 2), with: .color(Color(hex: 0xA3968F)))
    }
}
