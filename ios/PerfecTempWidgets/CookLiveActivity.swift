import ActivityKit
import PerfecTempEngine
import SwiftUI
import WidgetKit

struct CookLiveActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: CookActivityAttributes.self) { context in
            CookCard(cook: Cook(context))
        } dynamicIsland: { context in
            let cook = Cook(context)
            return DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    MiniCut(cook: cook, showsTemp: true)
                        .frame(width: 108, height: 92)
                        .clipShape(.rect(bottomLeadingRadius: 16, bottomTrailingRadius: 16))
                }
                DynamicIslandExpandedRegion(.trailing) {
                    ExpandedDetails(cook: cook).frame(width: 190, height: 92, alignment: .leading)
                }
            } compactLeading: {
                MiniCut(cook: cook, showsTemp: false)
                    .frame(width: 46, height: 26)
                    .clipShape(.rect(cornerRadius: 6))
            } compactTrailing: {
                CompactStatus(cook: cook)
            } minimal: {
                Text(CookWords.temp(cook.state.coreC, decimals: 0))
                    .font(.display(16))
                    .foregroundStyle(cook.tint)
            }
            .keylineTint(cook.tint)
        }
    }
}

/// One activity update, with the wording the views share.
private struct Cook {
    let attributes: CookActivityAttributes
    let state: CookActivityAttributes.ContentState
    let isStale: Bool

    init(_ context: ActivityViewContext<CookActivityAttributes>) {
        attributes = context.attributes
        state = context.state
        isStale = context.isStale
    }

    var look: MeatLook { .forProfile(id: attributes.profileID) }
    var isUrgent: Bool { state.phase == .pull || state.phase == .late }
    /// Readings stopped while they still mattered. A rest runs on the clock.
    var hasLostProbe: Bool { (state.phase == .cooking || state.phase == .notSafe) && (isStale || !state.isProbeConnected || state.isProbeMoved) }
    var isOverdue: Bool { state.phase == .cooking && (state.readyAt.map { $0 <= .now } ?? false) }
    var tint: Color { isUrgent || state.phase == .notSafe || hasLostProbe ? Palette.alert : Palette.text }

    /// Headline with a countdown the system keeps ticking by itself.
    var headline: Text {
        if isUrgent { return Text("Pull it now") }
        if hasLostProbe {
            if isOverdue { return Text("Check it now") }
            return Text(state.isProbeMoved && !isStale ? "Check the probe" : "Lost the probe")
        }
        switch state.phase {
        case .cooking:
            guard let readyAt = state.readyAt else { return Text("Heating up") }
            let verb = state.isWaitingForSafety ? "Safe" : "Pull"
            return readyAt > .now ? Text("\(verb) in \(forecast(to: readyAt))") : Text("\(verb) any moment")
        case .resting:
            guard let end = state.restEndsAt, end > .now else { return Text("Ready to eat") }
            return Text("Eat in \(countdown(to: end))")
        case .notSafe: return Text("Not safe yet")
        case .done, .pull, .late: return Text("Ready to eat")
        }
    }

    var detail: String {
        if isUrgent {
            return state.phase == .late ? "\(CookWords.temp(state.coreC)) and still climbing" : "Peaks at \(CookWords.temp(state.peakC))"
        }
        if hasLostProbe {
            if let readyAt = state.readyAt, state.phase == .cooking, readyAt > .now { return "Backup alert set for \(CookWords.clock(readyAt))" }
            if state.isProbeMoved && !isStale { return "It isn’t reading the \(look.noun)" }
            return "Last reading \(CookWords.temp(state.coreC)) at \(CookWords.clock(state.readingAt))"
        }
        switch state.phase {
        case .cooking:
            guard let readyAt = state.readyAt else { return look.name }
            return "\(look.name), \(CookWords.temp(state.readyC, decimals: state.isWaitingForSafety ? 0 : 1)) at \(CookWords.clock(readyAt))"
        case .resting: return "\(look.name), climbing to \(CookWords.temp(state.peakC))"
        case .notSafe: return "Put the \(look.noun) back on the heat"
        case .done, .pull, .late: return "\(look.name), peaked at \(CookWords.temp(state.peakC))"
        }
    }

    func countdown(to date: Date) -> Text { Text(timerInterval: Date.now...date, countsDown: true) }

    /// Whole minutes until the last few, like in the app.
    private func forecast(to date: Date) -> Text {
        guard !isExact(date) else { return countdown(to: date) }
        guard #available(iOS 18, *) else { return Text(CookWords.forecast(date.timeIntervalSinceNow)) }
        return Text(.currentDate, format: .offset(to: date, allowedFields: [.hour, .minute], sign: .never))
    }

    func isExact(_ date: Date) -> Bool { date.timeIntervalSinceNow <= CookWords.exactBelowS }
}

private struct MiniCut: View {
    let cook: Cook
    let showsTemp: Bool

    var body: some View {
        let past = cook.state.past.points, ahead = cook.isUrgent ? [] : cook.state.ahead.points
        var scale = ahead.isEmpty && !cook.isUrgent && cook.state.phase != .cooking
            ? CutScale.whole(past, topC: nil)
            : CutScale.following(past: past, ahead: cook.state.ahead.points, topC: nil)
        let _ = (scale.topShare = showsTemp ? 0.12 : 0.18, scale.lowShare = showsTemp ? 0.55 : 0.7)
        // Further left the probe would stand in the text.
        let hasRoom = (past.last?.tS ?? 0) - scale.startS > (scale.endS - scale.startS) * 0.6
        CutDrawing(look: cook.look, past: past, ahead: ahead, scale: scale,
                   detail: showsTemp ? .card : .mini, probeAt: showsTemp && hasRoom ? past.last : nil)
            .grayscale(cook.hasLostProbe ? 0.95 : 0)
            .overlay(alignment: .bottomLeading) {
                if showsTemp {
                    Text(CookWords.temp(cook.state.coreC, decimals: cook.isUrgent ? 0 : 1))
                        .font(.display(30))
                        .foregroundStyle(cook.look.isPale && !cook.hasLostProbe ? Palette.ink : .white)
                        .padding(.leading, 16)
                        .padding(.bottom, 4)
                }
            }
    }
}

/// Lock Screen card.
private struct CookCard: View {
    let cook: Cook

    var body: some View {
        Group {
            if cook.isUrgent { urgent } else { calm }
        }
        // Drawn as content too: iOS 27 darkens the tint alone.
        .background(cook.isUrgent ? Palette.pull : Palette.card)
        .activityBackgroundTint(cook.isUrgent ? Palette.pull : Palette.card)
        .activitySystemActionForegroundColor(cook.isUrgent ? Palette.pullInk : Palette.text)
    }

    private var calm: some View {
        ZStack(alignment: .topLeading) {
            MiniCut(cook: cook, showsTemp: true)
                .frame(height: 92)
                .frame(maxHeight: .infinity, alignment: .bottom)
            VStack(alignment: .leading, spacing: 1) {
                cook.headline
                    .font(.display(34))
                    .foregroundStyle(cook.phaseColor)
                Text(cook.detail)
                    .font(.body(14))
                    .foregroundStyle(Palette.secondary)
            }
            .lineLimit(1)
            .minimumScaleFactor(0.7)
            .padding(.horizontal, 18)
            .padding(.top, 10)
        }
        .frame(height: 140)
    }

    private var urgent: some View {
        HStack(spacing: 0) {
            MiniCut(cook: cook, showsTemp: true)
                .frame(width: 136, height: 116)
                .frame(maxHeight: .infinity, alignment: .bottom)
            VStack(alignment: .leading, spacing: 2) {
                cook.headline.font(.display(38))
                Text(cook.detail).font(.body(14))
                Spacer(minLength: 4)
                PulledButton(cook: cook, fill: Palette.pullInk, label: .white)
            }
            .lineLimit(1)
            .minimumScaleFactor(0.7)
            .foregroundStyle(Palette.pullInk)
            .padding(.vertical, 12)
            .padding(.horizontal, 16)
        }
        .frame(height: 144)
    }
}

private extension Cook {
    var phaseColor: Color { hasLostProbe || state.phase == .notSafe ? Palette.alert : Palette.text }
}

private struct PulledButton: View {
    let cook: Cook
    let fill: Color
    let label: Color

    var body: some View {
        Button(intent: PulledIntent(cookID: cook.attributes.cookID)) {
            Text("I’ve pulled it")
                .font(.body(16, strong: true))
                .foregroundStyle(label)
                .frame(maxWidth: .infinity, minHeight: 44)
                .background(fill, in: .capsule)
        }
        .buttonStyle(.plain)
    }
}

private struct ExpandedDetails: View {
    let cook: Cook

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            cook.headline
                .font(.display(32))
                .foregroundStyle(cook.tint)
            if cook.isUrgent {
                PulledButton(cook: cook, fill: Palette.pull, label: Palette.pullInk)
            } else {
                Text(cook.detail)
                    .font(.body(14))
                    .foregroundStyle(Palette.secondary)
                    .lineLimit(2)
            }
        }
        .lineLimit(1)
        .minimumScaleFactor(0.7)
    }
}

private struct CompactStatus: View {
    let cook: Cook

    var body: some View {
        Group {
            if cook.isUrgent {
                Text("Pull")
            } else if cook.hasLostProbe {
                Image(systemName: "wifi.slash").accessibilityLabel("Lost the probe")
            } else if let date = cook.state.phase == .resting ? cook.state.restEndsAt : cook.state.readyAt,
                      cook.state.phase == .resting || cook.state.phase == .cooking, date > .now {
                if cook.state.phase == .resting || cook.isExact(date) {
                    cook.countdown(to: date)
                        .multilineTextAlignment(.trailing)
                        .frame(width: 48)
                } else {
                    Text(CookWords.forecast(date.timeIntervalSinceNow))
                }
            } else {
                Text(CookWords.temp(cook.state.coreC, decimals: 0))
            }
        }
        .font(.display(18))
        .foregroundStyle(Palette.alert)
    }
}
