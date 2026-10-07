import SwiftData
import SwiftUI

/// Self-contained protein summary for Today (number and ink gauge): reads local logs, settings and latest weight.
struct ProteinRingCard: View {
    var size: CGFloat = 120
    @Query private var logs: [FoodLog]
    @Query private var settings: [UserSettings]
    @Query(filter: #Predicate<BodyMeasurement> { $0.kind == "weight" && $0.deletedAt == nil },
           sort: \BodyMeasurement.at, order: .reverse)
    private var weights: [BodyMeasurement]

    init(size: CGFloat = 120) {
        self.size = size
        let since = Date.now.addingTimeInterval(-9 * 86_400)
        _logs = Query(filter: #Predicate<FoodLog> { $0.deletedAt == nil && $0.at >= since })
    }

    var body: some View {
        let timeZone = settings.first.flatMap { TimeZone(identifier: $0.timezone) } ?? .current
        let summary = ProteinMath.summary(
            entries: logs.map { ProteinEntry(at: $0.at, proteinG: $0.proteinG) },
            now: .now, timeZone: timeZone,
            gPerKg: settings.first?.proteinGPerKg ?? ProteinMath.defaultGPerKg,
            bodyweightKg: weights.first?.value
        )
        ProteinRingView(summary: summary, size: size)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}
