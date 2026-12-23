import SwiftUI
import SwiftData
import PerfecTempEngine

struct CookDetailView: View {

    private let recordID: UUID

    @Query private var matches: [CookRecord]

    init(recordID: UUID) {
        self.recordID = recordID
        _matches = Query(filter: #Predicate<CookRecord> { $0.id == recordID })
    }

    var body: some View {
        Group {
            if let record = matches.first {
                CookDetailContent(record: record)
            } else {
                ContentUnavailableView("Record not found", systemImage: "questionmark.circle")
            }
        }
        .background(Theme.background.ignoresSafeArea())
    }
}

private struct CookDetailContent: View {
    let record: CookRecord

    // Decoded once on appear — `record.samples` / `record.score` parse a JSON blob.
    @State private var readings: [TemperatureSample] = []
    @State private var score: CookScore?

    private var doneness: DonenessLevel? { record.makeConfig()?.doneness }
    private var stage: StageStyle { .forRawState(record.finalState) }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Theme.sectionSpacing) {
                header

                if let score {
                    CookScoreCard(score: score)
                }

                statsGrid

                if !readings.isEmpty {
                    TempChartView(
                        readings: readings,
                        pullC: nil,
                        targetC: doneness?.targetCoreC,
                        height: 220
                    )
                }
            }
            .padding(Theme.screenPadding)
        }
        .navigationTitle(record.profileLabel)
        .navigationBarTitleDisplayMode(.inline)
        .task(id: record.id) {
            readings = record.samples.map { TemperatureSample(ts: $0.ts, tempC: $0.tempC) }
            score = record.score
        }
    }

    private var header: some View {
        HStack(spacing: 14) {
            Text(MeatStyle.forProfile(id: record.profileId).emoji)
                .font(.system(size: 40))
                .frame(width: 68, height: 68)
                .background(MeatStyle.forProfile(id: record.profileId).tint.opacity(0.16), in: Circle())

            VStack(alignment: .leading, spacing: 4) {
                Text(record.profileLabel)
                    .font(.title2.weight(.bold))
                Text(record.donenessLabel)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                Text(record.startedAt.formatted(date: .abbreviated, time: .shortened))
                    .font(.caption)
                    .foregroundStyle(.tertiary)
            }
            Spacer(minLength: 0)
        }
    }

    private var statsGrid: some View {
        let columns = [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)]
        return LazyVGrid(columns: columns, spacing: 10) {
            StatCard(label: "Finished as", value: stage.title,
                     systemImage: stage.symbol, tint: stage.color)
            if let duration = record.duration {
                StatCard(label: "Cook time", value: Format.duration(duration),
                         systemImage: "clock", tint: Theme.ember)
            }
            if let temp = record.finalTempC {
                StatCard(label: "Final temp", value: String(format: "%.1f°C", temp),
                         systemImage: "thermometer.medium", tint: Theme.coal)
            }
            if let doneness {
                StatCard(label: "Target", value: String(format: "%.0f°C", doneness.targetCoreC),
                         systemImage: "scope", tint: Theme.done)
            }
        }
    }
}
