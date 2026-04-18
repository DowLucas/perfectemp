import SwiftUI
import PerfecTempEngine

struct TextureProgressView: View {
    let frame: CookFrame?
    let doneness: DonenessLevel

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Texture Window")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.secondary)
                Spacer()
                Text(String(format: "%.0f – %.0f°C",
                            doneness.textureWindowC.lowerBound,
                            doneness.textureWindowC.upperBound))
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
            }

            ProgressView(value: frame?.textureWindowPosition ?? 0)
                .tint(.orange)
                .animation(.easeInOut(duration: 0.4), value: frame?.textureWindowPosition)
        }
        .padding(12)
        .background(.thinMaterial, in: RoundedRectangle(cornerRadius: 12))
    }
}
