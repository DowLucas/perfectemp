import SwiftUI

/// What makes a sound, and how loud it may be.
struct AlertsSheet: View {
    let alerts: CookAlerts
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL

    var body: some View {
        VStack(alignment: .leading, spacing: 22) {
            HStack {
                Text("Alerts").font(.display(38)).trimmedDisplay(38)
                Spacer()
                Button("Close") { dismiss() }.font(.body(16, strong: true)).frame(minHeight: 44)
            }
            if alerts.isAllowed == false {
                row("Notifications are off", "Without them you hear nothing when your phone is locked.")
                Button("Turn them on in Settings") { openSettings() }.buttonStyle(.cook(.light))
            } else {
                row("Notifications", "You hear one 2 minutes before, when it’s time to pull, when it has rested, and if the probe goes quiet or slips out.")
            }
            if CookAlarm.isSupported {
                Toggle(isOn: Binding(get: { alerts.alarm.isOn }, set: { on in Task { await alerts.alarm.setOn(on) } })) {
                    row("Ring like an alarm", alerts.alarm.isDenied
                        ? "Alarms are off for PerfecTemp. Turn them on in Settings."
                        : "The pull also rings in silent mode and during a Focus.")
                }
                .tint(Palette.pull)
                if alerts.alarm.isDenied { Button("Open Settings") { openSettings() }.buttonStyle(.cook(.quiet)) }
            }
            Spacer(minLength: 0)
        }
        .padding(24)
        .foregroundStyle(Palette.text)
        .presentationDetents([.medium, .large])
        .presentationBackground(Palette.card)
    }

    private func row(_ title: String, _ detail: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.body(17, strong: true))
            Text(detail).font(.body(15)).foregroundStyle(Palette.secondary)
        }
    }

    private func openSettings() {
        if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
    }
}
