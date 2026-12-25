import SwiftUI

/// Shows whatever the coordinator is doing: a cook, its result, or the start.
struct RootView: View {
    @Environment(CookCoordinator.self) private var coordinator

    var body: some View {
        ZStack {
            Palette.background.ignoresSafeArea()
            if let cook = coordinator.cook {
                CookView(cook: cook).transition(.opacity)
            } else if let record = coordinator.finished {
                ResultView(record: record, onDone: coordinator.closeResult).transition(.opacity)
            } else {
                PickView().transition(.opacity)
            }
        }
        .animation(.easeInOut(duration: 0.3), value: coordinator.cook?.record.id)
        .animation(.easeInOut(duration: 0.3), value: coordinator.finished?.id)
        .foregroundStyle(Palette.text)
        .tint(Palette.text)
        .dynamicTypeSize(...DynamicTypeSize.accessibility1)
    }
}
