import SwiftUI
import PerfecTempEngine

/// Hero of the cook screen: a 270° heat dial.
///
/// The arc spans start temperature → just past target. Everything on it is a
/// real engine quantity: the filled arc is the filtered core temperature, the
/// notch is the carryover-adjusted pull temperature, the ring marker is the
/// target and the hollow dot is the engine's projected peak after resting.
/// Ember intensity follows the measured heating rate.
struct CookDialView: View {
    let frame: CookFrame?
    let startTempC: Double?

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private enum Layout {
        static let sweepDegrees = 270.0
        static let startDegrees = 135.0     // bottom-left, clockwise
        static let lineWidth: CGFloat = 18
        /// Heating rate (°C/min) that maps to full ember intensity.
        static let fullEmberRateCPerMin = 4.0
    }

    private var state: CookState { frame?.state ?? .heating }
    private var style: StageStyle { .forState(state) }

    private var range: ClosedRange<Double> {
        CookJourney.dialRange(startC: startTempC, targetC: frame?.targetCoreC ?? 60)
    }

    private func fraction(_ tempC: Double) -> Double {
        CookJourney.dialFraction(tempC: tempC, rangeC: range)
    }

    private var emberIntensity: Double {
        guard let frame, state == .heating || state == .approachingPull || state == .pullNow else { return 0 }
        return min(1, max(0.15, frame.rateCPerMin / Layout.fullEmberRateCPerMin))
    }

    var body: some View {
        GeometryReader { geo in
            let side = min(geo.size.width, geo.size.height)
            let radius = (side - Layout.lineWidth) / 2

            ZStack {
                if state == .pullNow {
                    PulseRings(color: style.color, period: 1.4)
                        .scaleEffect(1.18)
                }

                EmberField(intensity: emberIntensity, color: Theme.amber)
                    .mask(Circle().padding(Layout.lineWidth))

                track
                progressArc
                if let frame {
                    projectedPeakDot(frame, radius: radius)
                    pullNotch(frame, radius: radius)
                    targetMarker(frame, radius: radius)
                    tipKnob(frame, radius: radius)
                }
                readout
            }
            .frame(width: side, height: side)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .aspectRatio(1, contentMode: .fit)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilitySummary)
    }

    // MARK: Arc layers

    private var arcStroke: StrokeStyle {
        StrokeStyle(lineWidth: Layout.lineWidth, lineCap: .round)
    }

    private var track: some View {
        Circle()
            .trim(from: 0, to: Layout.sweepDegrees / 360)
            .stroke(Theme.surfaceHi, style: arcStroke)
            .rotationEffect(.degrees(Layout.startDegrees))
    }

    private var progressArc: some View {
        let f = frame.map { fraction($0.filteredC) } ?? 0
        return Circle()
            .trim(from: 0, to: Layout.sweepDegrees / 360 * f)
            .stroke(
                AngularGradient(
                    colors: Theme.heatGradient,
                    center: .center,
                    // Start slightly before 0° so the round cap at the arc's
                    // origin takes the cold colour instead of wrapping to hot.
                    startAngle: .degrees(-12),
                    endAngle: .degrees(Layout.sweepDegrees)
                ),
                style: arcStroke
            )
            .rotationEffect(.degrees(Layout.startDegrees))
            .shadow(color: style.color.opacity(0.55), radius: state == .pullNow ? 18 : 10)
            .animation(.spring(response: 0.8, dampingFraction: 0.85), value: f)
            .animation(.easeInOut(duration: 0.5), value: state)
    }

    private func offset(for tempC: Double, radius: CGFloat) -> CGSize {
        let degrees = Layout.startDegrees + Layout.sweepDegrees * fraction(tempC)
        let radians = degrees * .pi / 180
        return CGSize(width: cos(radians) * radius, height: sin(radians) * radius)
    }

    private func rotation(for tempC: Double) -> Angle {
        .degrees(Layout.startDegrees + Layout.sweepDegrees * fraction(tempC))
    }

    /// White notch across the track at the pull temperature.
    private func pullNotch(_ frame: CookFrame, radius: CGFloat) -> some View {
        Capsule()
            .fill(.white)
            .frame(width: Layout.lineWidth + 8, height: 4)
            .shadow(color: .black.opacity(0.35), radius: 2)
            .rotationEffect(rotation(for: frame.pullCoreC))
            .offset(offset(for: frame.pullCoreC, radius: radius))
    }

    /// Ring marker at the doneness target.
    private func targetMarker(_ frame: CookFrame, radius: CGFloat) -> some View {
        Circle()
            .strokeBorder(.white, lineWidth: 3)
            .background(Circle().fill(Theme.done))
            .frame(width: 14, height: 14)
            .shadow(color: .black.opacity(0.35), radius: 2)
            .offset(offset(for: frame.targetCoreC, radius: radius))
    }

    /// Hollow dot where the engine expects the core to peak during the rest.
    /// Hidden until it diverges from the target (i.e. once past pull).
    @ViewBuilder
    private func projectedPeakDot(_ frame: CookFrame, radius: CGFloat) -> some View {
        if abs(frame.projectedPeakC - frame.targetCoreC) > 0.2 {
            Circle()
                .strokeBorder(Theme.rest, style: StrokeStyle(lineWidth: 2, dash: [3, 2]))
                .frame(width: 16, height: 16)
                .offset(offset(for: frame.projectedPeakC, radius: radius))
                .animation(.spring(response: 0.8, dampingFraction: 0.85), value: frame.projectedPeakC)
                .transition(.scale.combined(with: .opacity))
        }
    }

    /// Glowing knob at the tip of the progress arc.
    private func tipKnob(_ frame: CookFrame, radius: CGFloat) -> some View {
        Circle()
            .fill(.white)
            .frame(width: 10, height: 10)
            .shadow(color: style.color, radius: 6)
            .offset(offset(for: frame.filteredC, radius: radius))
            .animation(.spring(response: 0.8, dampingFraction: 0.85), value: frame.filteredC)
    }

    // MARK: Centre readout

    private var readout: some View {
        VStack(spacing: 2) {
            Text("CORE")
                .font(.caption2.weight(.semibold))
                .kerning(1.5)
                .foregroundStyle(.secondary)

            HStack(alignment: .firstTextBaseline, spacing: 2) {
                Text(frame.map { String(format: "%.1f", $0.filteredC) } ?? "––")
                    .font(Theme.numeric(64))
                    .contentTransition(.numericText())
                    .animation(.snappy(duration: 0.3), value: frame?.filteredC)
                Text("°C")
                    .font(.title3.weight(.medium))
                    .foregroundStyle(.secondary)
            }
            .minimumScaleFactor(0.6)
            .lineLimit(1)

            if let frame {
                RateBadge(rateCPerMin: frame.rateCPerMin)
            } else {
                Text("Waiting for probe…")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.horizontal, Layout.lineWidth * 2)
        .scaleEffect(pulsing ? 1.04 : 1)
        .animation(
            state == .pullNow && !reduceMotion
                ? .easeInOut(duration: 0.7).repeatForever(autoreverses: true)
                : .default,
            value: pulsing
        )
        .onChange(of: state, initial: true) { _, new in pulsing = new == .pullNow }
    }

    @State private var pulsing = false

    private var accessibilitySummary: String {
        guard let frame else { return "Waiting for probe" }
        return String(format: "Core temperature %.1f degrees Celsius. %@. Pull at %.1f, target %.0f.",
                      frame.filteredC, style.title, frame.pullCoreC, frame.targetCoreC)
    }
}

// MARK: - Rate badge

private struct RateBadge: View {
    let rateCPerMin: Double

    /// Below this magnitude the temperature is treated as steady.
    private static let steadyBandCPerMin = 0.1

    private var info: (symbol: String, color: Color) {
        if rateCPerMin > Self.steadyBandCPerMin { return ("arrow.up.right", Theme.ember) }
        if rateCPerMin < -Self.steadyBandCPerMin { return ("arrow.down.right", Theme.cool) }
        return ("arrow.right", .secondary)
    }

    var body: some View {
        Label {
            Text(String(format: "%+.1f °C/min", rateCPerMin))
                .monospacedDigit()
                .contentTransition(.numericText())
        } icon: {
            Image(systemName: info.symbol)
        }
        .font(.footnote.weight(.semibold))
        .foregroundStyle(info.color)
        .padding(.horizontal, 10)
        .padding(.vertical, 5)
        .background(info.color.opacity(0.14), in: Capsule())
        .animation(.snappy, value: rateCPerMin)
    }
}

// MARK: - Legend

/// Key for the dial markers, with their live values.
struct CookDialLegend: View {
    let frame: CookFrame

    var body: some View {
        HStack(spacing: 14) {
            item(title: "Pull", value: Format.temp(frame.pullCoreC, decimals: 1)) {
                Capsule().fill(.primary).frame(width: 12, height: 4)
            }
            item(title: "Target", value: Format.temp(frame.targetCoreC)) {
                Circle().fill(Theme.done).frame(width: 9, height: 9)
            }
            item(title: "Peak est.", value: Format.temp(frame.projectedPeakC, decimals: 1)) {
                Circle()
                    .strokeBorder(Theme.rest, style: StrokeStyle(lineWidth: 1.5, dash: [2, 1.5]))
                    .frame(width: 10, height: 10)
            }
        }
        .font(.caption)
        .frame(maxWidth: .infinity)
    }

    private func item(title: String, value: String, @ViewBuilder swatch: () -> some View) -> some View {
        HStack(spacing: 5) {
            swatch()
            Text(title).foregroundStyle(.secondary)
            Text(value).fontWeight(.semibold).monospacedDigit()
        }
        .accessibilityElement(children: .combine)
    }
}
