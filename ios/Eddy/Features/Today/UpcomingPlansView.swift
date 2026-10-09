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
                        EddyEmptyRow("Nothing planned")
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
                                EddyRow(PlanKindMarker.title(plan),
                                        subtitle: plan.equipmentProfileId.flatMap { profileNames[$0] }) {
                                    // ● a run, – a rest day (the History calendar's markers), beside the title.
                                    if let glyph = PlanKindMarker.glyph(plan.kindValue) {
                                        Text(glyph)
                                            .eddyText(.headline)
                                            .frame(maxHeight: .infinity, alignment: .top)
                                            .padding(.trailing, -6)
                                            .accessibilityHidden(true)
                                    }
                                } details: {
                                    EmptyView()
                                } trailing: {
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
