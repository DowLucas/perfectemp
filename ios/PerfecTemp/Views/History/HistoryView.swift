import SwiftUI
import SwiftData

struct HistoryView: View {

    @Query(sort: \CookRecord.startedAt, order: .reverse)
    private var records: [CookRecord]

    var body: some View {
        Group {
            if records.isEmpty {
                ContentUnavailableView(
                    "No cooks yet",
                    systemImage: "fork.knife",
                    description: Text("Completed sessions will appear here.")
                )
            } else {
                List(records) { record in
                    NavigationLink(value: record.id) {
                        HistoryRowView(record: record)
                    }
                }
                .listStyle(.plain)
            }
        }
        .navigationTitle("History")
    }
}

// MARK: - Row

private struct HistoryRowView: View {

    let record: CookRecord

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(record.profileLabel)
                    .font(.headline)
                Spacer()
                Text(record.startedAt, style: .date)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            HStack(spacing: 8) {
                Text(record.donenessLabel)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                Text("·")
                    .foregroundStyle(.tertiary)
                Text(record.finalState.replacingOccurrences(of: "_", with: " ").capitalized)
                    .font(.subheadline)
                    .foregroundStyle(stateColor(record.finalState))
            }
        }
        .padding(.vertical, 4)
    }

    private func stateColor(_ raw: String) -> Color {
        switch raw {
        case "done":           return .green
        case "overshot":       return .orange
        case "pull_now":       return .yellow
        default:               return .secondary
        }
    }
}
