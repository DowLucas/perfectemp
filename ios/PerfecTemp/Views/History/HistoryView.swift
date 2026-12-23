import SwiftUI
import SwiftData
import PerfecTempEngine

struct HistoryView: View {

    @Query(
        filter: #Predicate<CookRecord> { $0.endedAt != nil },
        sort: \CookRecord.startedAt,
        order: .reverse
    )
    private var records: [CookRecord]

    @Environment(\.modelContext) private var modelContext

    /// Scores keyed by record ID. Computed once per data change, because
    /// scoring decodes each record's sample blob.
    @State private var scores: [UUID: CookScore] = [:]

    var body: some View {
        Group {
            if records.isEmpty {
                ContentUnavailableView {
                    Label("No cooks yet", systemImage: "flame")
                } description: {
                    Text("Finish a cook and its temperature curve and precision score land here.")
                }
            } else {
                List {
                    Section {
                        HistoryStatsHeader(cookCount: records.count, scores: Array(scores.values))
                            .listRowInsets(EdgeInsets())
                            .listRowBackground(Color.clear)
                    }
                    Section("Cooks") {
                        ForEach(records) { record in
                            NavigationLink(value: record.id) {
                                HistoryRowView(record: record, score: scores[record.id])
                            }
                            .listRowBackground(Theme.surface)
                        }
                        .onDelete(perform: delete)
                    }
                }
                .listStyle(.insetGrouped)
                .scrollContentBackground(.hidden)
            }
        }
        .background(Theme.background.ignoresSafeArea())
        .navigationTitle("History")
        .navigationDestination(for: UUID.self) { id in
            CookDetailView(recordID: id)
        }
        .task(id: records.map(\.id)) {
            scores = Dictionary(uniqueKeysWithValues: records.compactMap { record in
                record.score.map { (record.id, $0) }
            })
        }
    }

    private func delete(at offsets: IndexSet) {
        for index in offsets {
            modelContext.delete(records[index])
        }
        try? modelContext.save()
    }
}

// MARK: - Stats header

private struct HistoryStatsHeader: View {
    let cookCount: Int
    let scores: [CookScore]

    private var bullseyes: Int { scores.filter { $0.grade == .bullseye }.count }

    private var averagePrecision: String {
        guard !scores.isEmpty else { return "––" }
        let mean = Double(scores.map(\.precision).reduce(0, +)) / Double(scores.count)
        return "\(Int(mean.rounded()))"
    }

    var body: some View {
        HStack(spacing: 10) {
            StatCard(label: "Cooks", value: "\(cookCount)", systemImage: "flame.fill", tint: Theme.ember)
            StatCard(label: "Bullseyes", value: "\(bullseyes)", systemImage: "scope", tint: Theme.done)
            StatCard(label: "Precision", value: averagePrecision, systemImage: "chart.bar.fill", tint: Theme.amber)
        }
    }
}

// MARK: - Row

private struct HistoryRowView: View {

    let record: CookRecord
    let score: CookScore?

    var body: some View {
        HStack(spacing: 12) {
            Text(MeatStyle.forProfile(id: record.profileId).emoji)
                .font(.title2)
                .frame(width: 44, height: 44)
                .background(MeatStyle.forProfile(id: record.profileId).tint.opacity(0.16), in: Circle())

            VStack(alignment: .leading, spacing: 3) {
                Text(record.profileLabel)
                    .font(.headline)
                Text("\(record.donenessLabel) · \(record.startedAt.formatted(date: .abbreviated, time: .omitted))")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }

            Spacer(minLength: 8)

            if let score {
                VStack(alignment: .trailing, spacing: 2) {
                    Text("\(score.precision)")
                        .font(Theme.numeric(20))
                        .foregroundStyle(score.grade.color)
                    Text(score.grade.title)
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.secondary)
                }
            }
        }
        .padding(.vertical, 4)
        .accessibilityElement(children: .combine)
    }
}
