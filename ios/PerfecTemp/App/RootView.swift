import SwiftUI

enum AppRoute: Hashable {
    case setup(probeID: UUID)
    case cook(probeID: UUID)
    case cookDetail(recordID: UUID)
}

struct RootView: View {
    @State private var path = NavigationPath()
    @State private var ble = BLEManager()

    var body: some View {
        TabView {
            NavigationStack(path: $path) {
                ScanView(path: $path)
                    .navigationDestination(for: AppRoute.self) { route in
                        switch route {
                        case .setup(let probeID):
                            SetupView(probeID: probeID, path: $path)
                        case .cook(let probeID):
                            CookView(probeID: probeID)
                        case .cookDetail(let id):
                            CookDetailView(recordID: id)
                        }
                    }
            }
            .tabItem { Label("Cook", systemImage: "flame") }

            NavigationStack {
                HistoryView()
            }
            .tabItem { Label("History", systemImage: "clock") }
        }
        .environment(ble)
    }
}
