import PerfecTempEngine
import SwiftData
import SwiftUI

struct HistoryView: View {
    @Query(
        filter: #Predicate<CookRecord> { $0.endedAt != nil },
        sort: \CookRecord.startedAt,
        order: .reverse
    )
    private var records: [CookRecord]

    @Environment(\.modelContext) private var modelContext

    /// Keyed by record ID. Computed once per data change, because both decode
    /// each record's sample blob.
    @State private var scores: [UUID: CookScore] = [:]
    @State private var curves: [UUID: [CurvePoint]] = [:]

    var body: some View {
        Group {
            if records.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    Text("No cooks yet").font(.display(38))
                    Text("Finish a cook and it shows up here with its curve and how close you got.")
                        .font(.body(16))
                        .foregroundStyle(Palette.secondary)
                }
                .padding(24)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            } else {
                List {
                    summary
                        .listRowSeparator(.hidden)
                        .listRowBackground(Color.clear)
                    ForEach(records) { record in
                        NavigationLink { ResultView(record: record) } label: {
                            HistoryRow(record: record, score: scores[record.id], curve: curves[record.id] ?? [])
                        }
                        .listRowBackground(Color.clear)
                        .listRowSeparatorTint(Palette.control)
                    }
                    .onDelete(perform: delete)
                }
                .listStyle(.plain)
                .scrollContentBackground(.hidden)
            }
        }
        .background(Palette.background.ignoresSafeArea())
        .navigationTitle("History")
        .navigationBarTitleDisplayMode(.inline)
        .task(id: records.map(\.id)) {
            for record in records where curves[record.id] == nil {
                curves[record.id] = record.curve(maxPoints: 60)
                scores[record.id] = record.score
            }
        }
    }

    private var summary: some View {
        let scored = records.compactMap { scores[$0.id] }
        let bullseyes = scored.filter { $0.grade == .bullseye }.count
        return VStack(alignment: .leading, spacing: 4) {
            Text(bullseyes == 1 ? "1 bullseye" : "\(bullseyes) bullseyes").font(.display(46)).trimmedDisplay(46)
            Text(scored.isEmpty ? " " : "In \(records.count == 1 ? "1 cook" : "\(records.count) cooks"). Average precision \(scored.map(\.precision).reduce(0, +) / scored.count).")
                .font(.body(16))
                .foregroundStyle(Palette.secondary)
                .padding(.top, 8)
        }
        .padding(.vertical, 12)
        .accessibilityElement(children: .combine)
    }

    private func delete(at offsets: IndexSet) {
        for index in offsets { modelContext.delete(records[index]) }
        try? modelContext.save()
    }
}

private struct HistoryRow: View {
    let record: CookRecord
    let score: CookScore?
    let curve: [CurvePoint]

    var body: some View {
        let look = MeatLook.forProfile(id: record.profileId)
        HStack(spacing: 14) {
            Group {
                if let score { CutThumbnail(look: look, curve: curve, peakC: score.peakC) } else { Color.clear }
            }
            .frame(width: 84, height: 70)
            VStack(alignment: .leading, spacing: 3) {
                Text(look.name).font(.body(17, strong: true))
                Text(detail).font(.body(15)).foregroundStyle(Palette.secondary)
            }
            Spacer(minLength: 8)
            if let score {
                VStack(alignment: .trailing, spacing: 3) {
                    Text("\(score.precision)").font(.display(30)).trimmedDisplay(30)
                    Text("precision").font(.body(13)).foregroundStyle(Palette.secondary)
                }
            }
        }
        .padding(.vertical, 6)
        .accessibilityElement(children: .combine)
    }

    private var detail: String {
        let word = record.makeConfig()?.doneness.word(for: record.profileId) ?? record.donenessLabel
        let date = record.startedAt.formatted(.dateTime.day().month())
        return record.isSafe == false ? "Not safe, \(date)" : "\(word), \(date)"
    }
}
