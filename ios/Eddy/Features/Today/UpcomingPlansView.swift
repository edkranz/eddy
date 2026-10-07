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
                                PlanDetailView(plan: plan, exerciseNames: exerciseNames,
                                               profileName: plan.equipmentProfileId.flatMap { profileNames[$0] }, formatter: formatter)
                            } label: {
                                HStack(alignment: .firstTextBaseline) {
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(plan.name).eddyText(.body, weight: .semibold)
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
                                    StatusBadge(status: plan.statusValue)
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
