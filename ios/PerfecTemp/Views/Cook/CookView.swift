import PerfecTempEngine
import SwiftUI

/// A running cook. The pull takes over the whole screen; every other moment
/// is the same cut with different words.
struct CookView: View {
    let cook: CookSession

    var body: some View {
        let isPull = cook.state == .pullNow || cook.state == .overshot
        ZStack {
            if isPull {
                PullView(cook: cook).transition(.opacity)
            } else {
                CutView(cook: cook).transition(.opacity)
            }
        }
        .animation(.easeInOut(duration: 0.35), value: isPull)
        .sensoryFeedback(.warning, trigger: isPull) { _, now in now }
        .sensoryFeedback(.success, trigger: cook.state) { _, now in now == .done }
    }
}

/// Bell and stop, the same on every cook screen.
struct CookMenu: View {
    @Environment(CookCoordinator.self) private var coordinator
    @State private var isShowingAlerts = false
    @State private var isAskingToStop = false

    var body: some View {
        HStack(spacing: 0) {
            Button { isShowingAlerts = true } label: {
                Image(systemName: coordinator.alerts.isAllowed == false ? "bell.slash.fill" : "bell.fill")
                    .frame(width: 44, height: 44)
            }
            .accessibilityLabel("Alerts")
            Button { isAskingToStop = true } label: {
                Image(systemName: "xmark").frame(width: 44, height: 44)
            }
            .accessibilityLabel("Stop this cook")
        }
        .font(.system(size: 16, weight: .semibold))
        .sheet(isPresented: $isShowingAlerts) { AlertsSheet(alerts: coordinator.alerts) }
        .confirmationDialog("Stop this cook?", isPresented: $isAskingToStop, titleVisibility: .visible) {
            Button("Stop and save it") { coordinator.finish() }
            Button("Delete it", role: .destructive) { coordinator.delete() }
            Button("Keep cooking", role: .cancel) {}
        } message: {
            Text("Alerts for it stop too.")
        }
    }
}
