import SwiftUI
import PerfecTempEngine

/// Where the core temperature sits relative to the doneness texture window.
/// The bar spans a few degrees either side of the window so the approach and
/// any overshoot are visible.
struct TextureWindowView: View {
    let frame: CookFrame
    let doneness: DonenessLevel

    private enum Scale {
        static let leadInC = 8.0     // shown below the window
        static let overrunC = 4.0    // shown above the window
    }

    private var window: ClosedRange<Double> { doneness.textureWindowC }
    private var scale: ClosedRange<Double> {
        (window.lowerBound - Scale.leadInC)...(window.upperBound + Scale.overrunC)
    }

    private func position(_ tempC: Double) -> Double {
        CookJourney.dialFraction(tempC: tempC, rangeC: scale)
    }

    private var status: (text: String, color: Color) {
        let t = frame.filteredC
        if t < window.lowerBound {
            return (String(format: "%.1f° to go", window.lowerBound - t), .secondary)
        }
        if t > window.upperBound {
            return (String(format: "%.1f° past", t - window.upperBound), Theme.coal)
        }
        return ("In the window", Theme.done)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            CardHeader(
                title: "Texture window",
                symbol: "square.stack.3d.down.forward.fill",
                tint: Theme.amber,
                detail: String(format: "%.0f – %.0f°C", window.lowerBound, window.upperBound)
            )

            GeometryReader { geo in
                let w = geo.size.width
                let lo = position(window.lowerBound) * w
                let hi = position(window.upperBound) * w

                ZStack(alignment: .leading) {
                    Capsule().fill(Theme.surfaceHi).frame(height: 10)

                    // The window itself.
                    Capsule()
                        .fill(Theme.done.opacity(0.85))
                        .frame(width: max(4, hi - lo), height: 10)
                        .offset(x: lo)

                    // Target tick.
                    Rectangle()
                        .fill(.white)
                        .frame(width: 2, height: 10)
                        .offset(x: position(doneness.targetCoreC) * w - 1)

                    // Live marker.
                    Circle()
                        .fill(.white)
                        .overlay(Circle().strokeBorder(status.color == .secondary ? Theme.ember : status.color, lineWidth: 4))
                        .frame(width: 20, height: 20)
                        .shadow(color: .black.opacity(0.25), radius: 3, y: 1)
                        .offset(x: position(frame.filteredC) * (w - 20))
                        .animation(.spring(response: 0.7, dampingFraction: 0.8), value: frame.filteredC)
                }
                .frame(maxHeight: .infinity)
            }
            .frame(height: 22)

            Text(status.text)
                .font(.footnote.weight(.semibold))
                .monospacedDigit()
                .foregroundStyle(status.color)
                .contentTransition(.numericText())
        }
        .card()
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Texture window \(Int(window.lowerBound)) to \(Int(window.upperBound)) degrees. \(status.text)")
    }
}
