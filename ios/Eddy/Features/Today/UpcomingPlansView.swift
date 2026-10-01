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
                Section(day.date == today ? "Today" : TodayPlanner.displayTitle(for: day.date)) {
                    if day.groups.isEmpty {
                        Text("Nothing planned").foregroundStyle(.secondary)
                    }
                    ForEach(day.groups) { group in
                        ForEach(group.variants) { plan in
                            NavigationLink {
                                ScrollView {
                                    PlanCardView(plan: plan, exerciseNames: exerciseNames, profileName: plan.equipmentProfileId.flatMap { profileNames[$0] }, formatter: formatter)
                                        .padding()
                                }
                                .navigationTitle(plan.name)
                            } label: {
                                HStack {
                                    VStack(alignment: .leading) {
                                        Text(plan.name)
                                        if let profile = plan.equipmentProfileId.flatMap({ profileNames[$0] }) {
                                            Text(profile).font(.caption).foregroundStyle(.secondary)
                                        }
                                    }
                                    Spacer()
                                    if !plan.warnings.isEmpty {
                                        Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                                            .accessibilityLabel("\(plan.warnings.count) warnings")
                                    }
                                    StatusBadge(status: plan.statusValue)
                                }
                            }
                        }
                    }
                }
            }
        }
        .navigationTitle("This week")
    }
}
