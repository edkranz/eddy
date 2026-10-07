import SwiftUI

struct UpcomingPlansView: View {
    let days: [PlanDay]
    let today: String
    let exerciseNames: [String: String]
    let profileNames: [UUID: String]
    var formatter = UnitFormatter(system: .metric)

    var body: some View {
        List {
            ForEach(days) { day in
                EddyListSection(day.date == today ? "Today" : TodayPlanner.displayTitle(for: day.date)) {
                    if day.groups.isEmpty {
                        Text("Nothing planned").foregroundStyle(.ink2)
                    }
                    ForEach(day.groups) { group in
                        ForEach(group.variants) { plan in
                            NavigationLink {
                                if plan.kindValue == .strength {
                                    PlanDetailView(plan: plan, exerciseNames: exerciseNames,
                                                   profileName: plan.equipmentProfileId.flatMap { profileNames[$0] }, formatter: formatter)
                                } else {
                                    PlanKindDetailView(plan: plan, units: formatter.system)
                                }
                            } label: {
                                HStack(alignment: .firstTextBaseline) {
                                    VStack(alignment: .leading, spacing: 2) {
                                        HStack(alignment: .firstTextBaseline, spacing: 6) {
                                            // ● a run, – a rest day (the History calendar's markers).
                                            if let glyph = PlanKindMarker.glyph(plan.kindValue) {
                                                Text(glyph).eddyText(.body, weight: .semibold).accessibilityHidden(true)
                                            }
                                            Text(PlanKindMarker.title(plan)).eddyText(.body, weight: .semibold)
                                        }
                                        if let profile = plan.equipmentProfileId.flatMap({ profileNames[$0] }) {
                                            Text(profile).eddyText(.caption).foregroundStyle(.ink2)
                                        }
                                    }
                                    Spacer()
                                    if !plan.warnings.isEmpty {
                                        EddyBang()
                                            // EddyBang hides itself from VoiceOver: a new element carries the count.
                                            .accessibilityElement(children: .ignore)
                                            .accessibilityLabel("\(plan.warnings.count) warnings")
                                    }
                                    if plan.kindValue == .rest, plan.statusValue != .skipped {
                                        EddyStatusTag(text: "Rest", tone: .outlined).accessibilityLabel("Rest day")
                                    } else {
                                        StatusBadge(status: plan.statusValue)
                                    }
                                }
                                .padding(.vertical, 4)
                            }
                        }
                    }
                }
            }
        }
        .eddyList()
        .navigationTitle("This week")
    }
}
