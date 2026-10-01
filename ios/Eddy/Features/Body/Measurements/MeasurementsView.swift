import SwiftData
import SwiftUI

struct MeasurementsView: View {
    @Environment(\.modelContext) private var context
    @Environment(AppModel.self) private var app
    @Query(filter: #Predicate<BodyMeasurement> { $0.deletedAt == nil }, sort: \BodyMeasurement.at)
    private var all: [BodyMeasurement]
    @Query private var settings: [UserSettings]
    @State private var kind: MeasurementKind = .weight
    @State private var adding = false

    private var imperial: Bool { settings.first?.units == "imperial" }
    private var series: [BodyMeasurement] { all.filter { $0.kind == kind.rawValue } }

    var body: some View {
        List {
            Section {
                Picker("Measurement", selection: $kind) {
                    ForEach(MeasurementKind.allCases) { Text($0.title).tag($0) }
                }
                if let latest = series.last {
                    LabeledContent("Latest", value: MeasureUnits.format(latest.value, kind.dimension, imperial: imperial))
                }
                MeasurementChart(points: series, dimension: kind.dimension, imperial: imperial)
                    .frame(height: 200)
            }
            Section {
                NavigationLink {
                    ProgressPhotosView()
                } label: {
                    Label("Progress photos", systemImage: "photo.on.rectangle")
                }
            }
            Section("Entries") {
                let entries = Array(series.reversed())
                ForEach(entries, id: \.id) { m in
                    LabeledContent(m.at.formatted(date: .abbreviated, time: .omitted),
                                   value: MeasureUnits.format(m.value, kind.dimension, imperial: imperial))
                }
                .onDelete { offsets in
                    for index in offsets { try? MeasurementStore.delete(entries[index], in: context) }
                    app.requestSync()
                }
            }
        }
        .navigationTitle("Body")
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button { adding = true } label: { Label("Add measurement", systemImage: "plus") }
            }
        }
        .sheet(isPresented: $adding) {
            AddMeasurementSheet(kind: kind, imperial: imperial) { app.requestSync() }
        }
    }
}
