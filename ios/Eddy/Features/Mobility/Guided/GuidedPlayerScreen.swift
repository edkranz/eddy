import SwiftData
import SwiftUI

/// Entry point for every "Follow along" / guided start. Present with `.fullScreenCover(item:)`.
struct GuidedPlayerScreen: View {
    let session: GuidedSession
    @Environment(AppModel.self) private var app
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @AppStorage("eddy.guided.voice") private var voiceEnabled = true
    @State private var model: GuidedPlayerModel?

    var body: some View {
        Group {
            if let model {
                GuidedPlayerView(model: model, onClose: { dismiss() })
                    .onChange(of: model.voiceEnabled) { _, on in voiceEnabled = on }
            } else {
                ProgressView()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .eddyScreen()
            }
        }
        .task {
            if model == nil { model = makeModel() }
        }
        // Lock-screen cues ask for permission here, over the full-screen player (spec §5.3).
        .notificationPrimer()
    }

    private func makeModel() -> GuidedPlayerModel {
        let lookup = GuidedExerciseLookup(context: context)
        let steps = GuidedPlanBuilder.build(session.doc, lookup: lookup.info(for:))
        let recorder = SwiftDataGuidedRecorder(context: context, name: session.name, routineId: session.routineId,
                                               plannedWorkoutId: session.plannedWorkoutId, startedAt: .now)
        let app = self.app
        let plannedWorkoutId = session.plannedWorkoutId
        return GuidedPlayerModel(
            title: session.name, steps: steps, speaker: GuidedCueSpeaker(),
            background: GuidedBackgroundCues(center: SystemNotificationScheduling(
                gate: {
                    let prefs = app.notificationPrefs
                    return .init(allowed: prefs.schedulesRestAlert && NotificationDeviceSettings.deliversOnThisDevice(app.defaults),
                                 silent: prefs.restAlert == .silent)
                },
                askPermission: { Task { await app.permissions.requestIfUndetermined(reason: .workout) } })),
            recorder: recorder, voiceEnabled: voiceEnabled,
            onFinished: { workout in await app.guidedWorkoutFinished(workout) },
            onDiscarded: { app.guidedWorkoutDiscarded(plannedWorkoutId: plannedWorkoutId) })
    }
}
