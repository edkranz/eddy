import SwiftUI

struct SkillDetailView: View {
    let route: SkillGoalRoute
    let store: SkillProgressStore

    var body: some View {
        Text(route.skillId)
    }
}
