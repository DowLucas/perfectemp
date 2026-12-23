import SwiftUI

/// A compact metric tile: icon + caption above a large rounded value.
struct StatCard: View {
    let label: String
    let value: String
    var systemImage: String? = nil
    var tint: Color = .secondary

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 5) {
                if let systemImage {
                    Image(systemName: systemImage)
                        .foregroundStyle(tint)
                }
                Text(label)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
            .font(.caption.weight(.medium))

            Text(value)
                .font(Theme.numeric(22, weight: .semibold))
                .contentTransition(.numericText())
                .animation(.snappy(duration: 0.3), value: value)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.surface, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(Theme.hairline)
        }
        .accessibilityElement(children: .combine)
    }
}
