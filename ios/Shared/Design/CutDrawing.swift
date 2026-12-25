import SwiftUI
import PerfecTempEngine

/// Maps cook time and core temperature onto the cut.
struct CutScale: Equatable {
    var startS: Double
    var endS: Double
    var lowC: Double
    var highC: Double
    /// Where `highC` and `lowC` sit, as shares of the height.
    var topShare: CGFloat = 0.09
    var lowShare: CGFloat = 0.47

    func x(_ tS: Double, in size: CGSize) -> CGFloat {
        size.width * (tS - startS) / max(1, endS - startS)
    }

    func y(_ tempC: Double, in size: CGSize) -> CGFloat {
        size.height * (topShare + (lowShare - topShare) * (highC - tempC) / max(1, highC - lowC))
    }

    func time(atX x: CGFloat, in size: CGSize) -> Double {
        startS + (endS - startS) * x / max(1, size.width)
    }

    /// A running cook: the forecast is always in view, and the start scrolls
    /// off the left edge once "now" would pass three quarters of the width.
    static func following(past: [CurvePoint], ahead: [CurvePoint], topC: Double?) -> CutScale {
        let maxShare = 0.765, minShare = 0.12
        let now = past.last?.tS ?? 0, first = past.first?.tS ?? now
        let elapsed = now - first
        let end = ahead.last.map { $0.tS + max(120, elapsed * 0.03) } ?? (now + max(600, elapsed * 0.4))
        let start = min(max(first, (now - maxShare * end) / (1 - maxShare)),
                        now - (end - now) * minShare / (1 - minShare))
        // Without a forecast a new cook is a flat line. Leave room above it.
        let topC = topC ?? (ahead.isEmpty ? past.first.map { $0.tempC + 14 } : nil)
        return fitted(past: past, ahead: ahead, topC: topC, startS: start, endS: end)
    }

    /// A finished cook, edge to edge.
    static func whole(_ curve: [CurvePoint], topC: Double?) -> CutScale {
        let first = curve.first?.tS ?? 0
        return fitted(past: curve, ahead: [], topC: topC, startS: first, endS: max(first + 60, curve.last?.tS ?? 0))
    }

    private static func fitted(past: [CurvePoint], ahead: [CurvePoint], topC: Double?, startS: Double, endS: Double) -> CutScale {
        let visible = past.filter { $0.tS >= startS } + ahead
        let high = max(visible.map(\.tempC).max() ?? 0, topC ?? -.infinity)
        let low = past.tempC(at: startS) ?? high
        return CutScale(startS: startS, endS: endS, lowC: min(low, high - 14), highC: high)
    }
}

extension Array where Element == CurvePoint {
    /// Temperature at a moment, straight between points and flat outside them.
    func tempC(at tS: Double) -> Double? {
        guard let first, let last else { return nil }
        if tS <= first.tS { return first.tempC }
        if tS >= last.tS { return last.tempC }
        var low = 0, high = count - 1
        while high - low > 1 {
            let middle = (low + high) / 2
            if self[middle].tS <= tS { low = middle } else { high = middle }
        }
        let a = self[low], b = self[high]
        return a.tempC + (b.tempC - a.tempC) * (tS - a.tS) / Swift.max(0.001, b.tS - a.tS)
    }

    /// At most `count` points, always keeping the ends. Keeps every 2nd, 4th,
    /// 8th... point, so a growing curve does not shimmer between redraws.
    func thinned(to count: Int) -> [CurvePoint] {
        guard self.count > count, count > 2, let last else { return self }
        var step = 2
        while self.count / step + 2 > count { step *= 2 }
        return stride(from: 0, to: self.count - 1, by: step).map { self[$0] } + [last]
    }
}

/// The cut whose top edge is the temperature curve. The crust is the cook so
/// far, the dotted line is the forecast, and the colour runs along the curve:
/// every vertical slice shows the inside at that moment.
struct CutDrawing: View {
    enum Detail { case full, card, mini }

    let look: MeatLook
    let past: [CurvePoint]
    var ahead: [CurvePoint] = []
    let scale: CutScale
    var detail: Detail = .full
    /// Target doneness, drawn as a band.
    var windowC: ClosedRange<Double>? = nil
    /// Where to pull, or where it was pulled.
    var pullPoint: CurvePoint? = nil
    var probeAt: CurvePoint? = nil

    var body: some View {
        Canvas { context, size in draw(in: context, size) }
            .accessibilityHidden(true)
    }

    /// Crust thickness for the detail level.
    private func crustWidth(_ size: CGSize) -> CGFloat {
        switch detail {
        case .full: 10 * size.width / 390
        case .card: 5
        case .mini: 4
        }
    }

    private func draw(in context: GraphicsContext, _ size: CGSize) {
        guard past.count > 1 else { return }
        let crust = crustWidth(size)

        if let windowC {
            let top = scale.y(windowC.upperBound, in: size), bottom = scale.y(windowC.lowerBound, in: size)
            context.fill(Path(CGRect(x: 0, y: top, width: size.width, height: bottom - top)),
                         with: .color(look.ramp.color(at: (windowC.lowerBound + windowC.upperBound) / 2).opacity(0.38)))
        }

        let inside = GraphicsContext.Shading.linearGradient(
            insideGradient(size), startPoint: .zero, endPoint: CGPoint(x: size.width, y: 0))

        if ahead.count > 1 {
            // The rest ends level, so the curve runs on level to the edge.
            var line = points(ahead, size)
            if let last = line.last, last.x < size.width { line.append(CGPoint(x: size.width, y: last.y)) }
            let area = area(under: line, size)
            context.fill(area, with: .color(Palette.background.opacity(0.55)))
            var ghost = context
            ghost.opacity = 0.36
            ghost.fill(area, with: inside)
            context.stroke(Path { $0.addLines(line) }, with: .color(Palette.forecast),
                           style: StrokeStyle(lineWidth: max(2, crust * 0.3), lineCap: .round, dash: [0.1, crust * 0.85 + 0.5]))
        }

        let line = extendedLeft(points(past, size), size), edge = Path { $0.addLines(line) }
        let body = area(under: line, size)
        context.fill(body, with: inside)

        var meat = context
        meat.clip(to: body)
        drawTexture(in: meat, size)
        meat.stroke(edge, with: .color(look.crust.light.opacity(0.42)), lineWidth: crust * 5)
        meat.stroke(edge, with: .color(look.crust.dark.opacity(0.63)), lineWidth: crust * 2.6)
        if detail == .full {
            let floor = Path { $0.addLines(floorPoints(from: line[0].x, to: line[line.count - 1].x + crust, size)) }
            if look.fatRim > 0 {
                meat.stroke(floor, with: .color(Color(hex: 0xF6E2CB)), lineWidth: crust * 1.2 + look.fatRim * 2 * size.width / 390)
            } else {
                meat.stroke(floor, with: .color(look.crust.dark.opacity(0.55)), lineWidth: crust * 3.4)
            }
            meat.stroke(floor, with: .color(look.texture == .salmon ? Color(hex: 0x5C6670) : look.crust.line), lineWidth: crust * 1.2)
        }
        context.stroke(edge, with: .color(look.crust.line), style: StrokeStyle(lineWidth: crust, lineJoin: .round))
        var shine = context
        shine.translateBy(x: 0, y: -crust * 0.3)
        shine.stroke(edge, with: .color(look.crust.highlight),
                     style: StrokeStyle(lineWidth: max(1.5, crust * 0.26), dash: [26, 14, 60, 10]))

        if let probeAt {
            drawProbe(in: context, at: CGPoint(x: scale.x(probeAt.tS, in: size), y: scale.y(probeAt.tempC, in: size)), size)
        }
        if let pullPoint {
            let center = CGPoint(x: scale.x(pullPoint.tS, in: size), y: scale.y(pullPoint.tempC, in: size))
            let radius: CGFloat = detail == .full ? 6.5 : 4
            let ring = Path(ellipseIn: CGRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2))
            context.fill(ring, with: .color(Palette.background))
            context.stroke(ring, with: .color(.white), lineWidth: detail == .full ? 3 : 2)
        }
    }

    // MARK: - Geometry

    private func points(_ curve: [CurvePoint], _ size: CGSize) -> [CGPoint] {
        curve.map { CGPoint(x: scale.x($0.tS, in: size), y: scale.y($0.tempC, in: size)) }
    }

    /// Continues the crust past the left edge, so it never starts with a cut end.
    private func extendedLeft(_ line: [CGPoint], _ size: CGSize) -> [CGPoint] {
        let outside = -size.width * 0.05
        guard let first = line.first, first.x > outside else { return line }
        return [CGPoint(x: outside, y: first.y)] + line
    }

    private func floorPoints(from x0: CGFloat, to x1: CGFloat, _ size: CGSize) -> [CGPoint] {
        let unit = size.width / 390
        return (0...20).map { i in
            let x = x0 + (x1 - x0) * CGFloat(i) / 20
            let y = detail == .full ? size.height - 12 * unit + 6 * unit * sin(x / unit / 42 + 1) : size.height + 4
            return CGPoint(x: x, y: y)
        }
    }

    private func area(under line: [CGPoint], _ size: CGSize) -> Path {
        Path { path in
            path.addLines(line + floorPoints(from: line[0].x, to: line[line.count - 1].x, size).reversed())
            path.closeSubpath()
        }
    }

    /// Colour by the hottest the core has been: meat does not turn raw again
    /// when it cools.
    private func insideGradient(_ size: CGSize) -> Gradient {
        let curve = past + ahead, steps = 18
        var hottest = past.filter { $0.tS <= scale.startS }.map(\.tempC).max() ?? -.infinity
        return Gradient(stops: (0...steps).map { i in
            let share = Double(i) / Double(steps)
            hottest = max(hottest, curve.tempC(at: scale.startS + (scale.endS - scale.startS) * share) ?? 0)
            return .init(color: look.ramp.color(at: hottest), location: share)
        })
    }

    private func drawTexture(in context: GraphicsContext, _ size: CGSize) {
        guard detail != .mini else { return }
        let reference = MeatTexture.referenceSize
        let share = max(size.width / reference.width, 0.6)
        var layer = context
        layer.translateBy(x: 0, y: size.height - reference.height * share)
        layer.scaleBy(x: share, y: share)
        for item in look.texture.layers where detail == .full || !item.isFeature {
            if let width = item.lineWidth {
                layer.stroke(item.path, with: .color(item.color), style: StrokeStyle(lineWidth: width, lineCap: .round))
            } else {
                layer.fill(item.path, with: .color(item.color))
            }
        }
    }

    private func drawProbe(in context: GraphicsContext, at point: CGPoint, _ size: CGSize) {
        var probe = context
        probe.translateBy(x: point.x, y: point.y)
        func needle(_ half: CGFloat, from top: CGFloat, to shoulder: CGFloat, tip: CGFloat) -> Path {
            Path { $0.addLines([.init(x: -half, y: top), .init(x: half, y: top), .init(x: half, y: shoulder), .init(x: 0, y: tip), .init(x: -half, y: shoulder)]); $0.closeSubpath() }
        }
        guard detail == .full else {
            probe.fill(needle(2.5, from: -22, to: 12, tip: 18), with: .color(.white))
            return
        }
        probe.fill(needle(4, from: -34, to: 34, tip: 50), with: .linearGradient(
            Gradient(colors: [.white, Color(hex: 0xC9CCCE), Color(hex: 0x75797C)]), startPoint: .init(x: -4, y: 0), endPoint: .init(x: 4, y: 0)))
        probe.fill(Path(roundedRect: CGRect(x: -13, y: -76, width: 26, height: 46), cornerRadius: 9), with: .color(Color(hex: 0x574D49)))
        probe.fill(Path(roundedRect: CGRect(x: -9, y: -71, width: 4, height: 34), cornerRadius: 2), with: .color(Color(hex: 0xA3968F)))
    }
}

/// A slice seen from the front: crust outside, doneness colour inside.
struct FaceCut: View {
    let tempC: Double
    let look: MeatLook
    var width: CGFloat = 48
    var height: CGFloat = 60
    var fontSize: CGFloat = 22
    var ring: Color? = nil

    private var shape: UnevenRoundedRectangle {
        let unit = width / 48
        return UnevenRoundedRectangle(topLeadingRadius: 20 * unit, bottomLeadingRadius: 16 * unit,
                                      bottomTrailingRadius: 22 * unit, topTrailingRadius: 17 * unit, style: .continuous)
    }

    var body: some View {
        let inside = look.ramp.color(at: tempC)
        Text("\(Int(tempC.rounded()))°")
            .font(.display(fontSize))
            .foregroundStyle(look.ink(at: tempC))
            .frame(width: width, height: height)
            .background {
                EllipticalGradient(stops: [
                    .init(color: inside, location: 0), .init(color: inside, location: 0.5),
                    .init(color: look.crust.light, location: 0.78), .init(color: look.crust.dark, location: 0.9),
                    .init(color: look.crust.line, location: 1),
                ], center: .center, endRadiusFraction: 0.7)
            }
            .clipShape(shape)
            .overlay { if let ring { shape.inset(by: -3).stroke(ring, lineWidth: 4) } }
    }
}
