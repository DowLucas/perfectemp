import SwiftUI

enum AppRoute: Hashable {
    case setup(probeID: UUID)
    case cook(probeID: UUID, resumeRecordID: UUID?)
    case cookDetail(recordID: UUID)
}

struct RootView: View {
    @State private var path = NavigationPath()
    @State private var ble = BLEManager()
    @State private var tab: Tab = .cook

    private enum Tab { case cook, history }

    var body: some View {
        TabView(selection: $tab) {
            NavigationStack(path: $path) {
                ScanView(path: $path)
                    .navigationDestination(for: AppRoute.self) { route in
                        switch route {
                        case .setup(let probeID):
                            SetupView(probeID: probeID, path: $path)
                        case .cook(let probeID, let resumeRecordID):
                            CookView(probeID: probeID, resumeRecordID: resumeRecordID, path: $path)
                        case .cookDetail(let id):
                            CookDetailView(recordID: id)
                        }
                    }
            }
            .tabItem { Label("Cook", systemImage: "flame") }
            .tag(Tab.cook)

            NavigationStack {
                HistoryView()
            }
            .tabItem { Label("History", systemImage: "clock") }
            .tag(Tab.history)
        }
        .environment(ble)
        .tint(Theme.ember)
        #if DEBUG
        .onAppear {
            DemoMode.installProbeIfRequested(into: ble)
            if DemoMode.opensHistory { tab = .history }
        }
        #endif
    }
}
