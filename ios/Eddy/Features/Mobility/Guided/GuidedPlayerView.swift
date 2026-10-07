import SwiftData
import SwiftUI

struct GuidedPlayerView: View {
    @State var model: GuidedPlayerModel
    let onClose: () -> Void
    @Environment(\.scenePhase) private var scenePhase
    @State private var confirmQuit = false

    var body: some View {
        NavigationStack {
            TimelineView(.periodic(from: .now, by: 0.2)) { context in
                content(at: context.date)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .padding()
            .eddyScreen()
            .navigationTitle(model.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Close", systemImage: "xmark") { closeTapped() }
                        .eddyBarKey()
                }.eddyBarKeys()
                ToolbarItem(placement: .topBarTrailing) {
                    Button(model.voiceEnabled ? "Mute voice" : "Unmute voice",
                           systemImage: model.voiceEnabled ? "speaker.wave.2.fill" : "speaker.slash.fill") {
                        model.setVoice(!model.voiceEnabled)
                    }
                        .eddyBarKey()
                }.eddyBarKeys()
            }
        }
        .onAppear { model.startIfNeeded() }
        .onDisappear { model.viewDisappeared() }
        .onChange(of: scenePhase) { _, phase in
            switch phase {
            case .background: model.enteredBackground()
            case .active: model.becameActive()
            default: break
            }
        }
        .sensoryFeedback(trigger: model.hapticPulse) { _, pulse -> SensoryFeedback? in
            switch pulse?.kind {
            case .stepStart: .impact(weight: .heavy)
            case .countdown: .impact(weight: .light)
            case .finish: .success
            case nil: nil
            }
        }
        .confirmationDialog("End this routine?", isPresented: $confirmQuit, titleVisibility: .visible) {
            Button("Save what I did") { model.finishEarly() }
            Button("Discard", role: .destructive) { model.discard(); onClose() }
            Button("Keep going", role: .cancel) {}
        }
    }

    private func closeTapped() {
        if model.machine.phase == .finished || !model.hasLoggedSets {
            if model.machine.phase != .finished { model.discard() }
            onClose()
        } else {
            confirmQuit = true
        }
    }

    @ViewBuilder
    private func content(at now: Date) -> some View {
        let machine = model.machine
        if machine.phase == .finished {
            VStack(spacing: 16) {
                EddyCheckboxBox(isOn: true, variant: .large)
                Text("Routine complete").eddyText(.title)
                Text(model.summaryText).foregroundStyle(.ink2)
                EddyButton("Done") { onClose() }
            }
        } else if let step = machine.current {
            let remaining = machine.remaining(at: now)
            let progress = step.durationS > 0 ? 1 - remaining / Double(step.durationS) : 1
            VStack(spacing: 16) {
                Text("Step \(machine.index + 1) of \(machine.steps.count)").font(.eddy(.caption)).foregroundStyle(.ink2)
                Text(Self.title(for: step)).eddyText(.display).multilineTextAlignment(.center)
                    .lineLimit(2).minimumScaleFactor(0.6)
                if step.kind == .work {
                    HStack(spacing: 12) {
                        if let side = step.side { Text(side == .left ? "Left side" : "Right side") }
                        if let reps = step.targetReps { Text("\(reps) reps") }
                        if step.setCount > 1 { Text("Set \(step.setIndex + 1) of \(step.setCount)") }
                    }
                    .font(.eddy(.title))
                }
                // The demo of the exercise being held, or of the one coming up during rests.
                GuidedMediaView(exerciseId: step.exerciseId)
                // The `timer` and an ink gauge of the step's progress (Grey Ledger: no ring, no hue).
                VStack(spacing: 10) {
                    Text(Self.clock(remaining))
                        .eddyText(.timer)
                        .foregroundStyle(step.kind == .work ? EddyToken.ink : EddyToken.ink2)
                        .accessibilityLabel(step.kind == .work ? "Hold" : "Rest")
                        .accessibilityValue(Self.clock(remaining))
                    EddyGauge(percent: min(max(progress, 0), 1) * 100)
                        .frame(maxWidth: 240)
                }
                if let next = Self.upNext(machine) {
                    Text("Next: \(next)").foregroundStyle(.ink2)
                }
                HStack(spacing: 40) {
                    Button("Back", systemImage: "backward.fill") { model.back() }
                    Button(machine.phase == .paused ? "Resume" : "Pause",
                           systemImage: machine.phase == .paused ? "play.fill" : "pause.fill") { model.togglePause() }
                        .font(.eddy(.display))
                    Button("Skip", systemImage: "forward.fill") { model.skip() }
                }
                .labelStyle(.iconOnly)
                .font(.eddy(.title))
            }
        } else {
            EddyEmptyState(title: "Nothing to follow along", systemImage: "figure.flexibility",
                           message: "This routine has no timed holds.")
        }
    }

    static func title(for step: GuidedStep) -> String {
        switch step.kind {
        case .prepare: "Get ready"
        case .work: step.exerciseName
        case .switchSides: "Switch sides"
        case .transition: "Rest"
        }
    }

    static func clock(_ seconds: TimeInterval) -> String {
        let s = Int(seconds.rounded(.up))
        return s >= 60 ? String(format: "%d:%02d", s / 60, s % 60) : "\(s)"
    }

    static func upNext(_ machine: GuidedPlayerMachine) -> String? {
        guard let step = machine.current else { return nil }
        if step.kind == .prepare || step.kind == .transition { return step.nextName }
        return machine.steps[(machine.index + 1)...]
            .first { $0.kind == .work && $0.itemIndex != step.itemIndex }?.exerciseName
    }
}

/// The guided step's exercise demo (GIF, YouTube clip or still), keyed by exercise so a step change swaps it.
struct GuidedMediaView: View {
    @Query private var exercises: [Exercise]

    init(exerciseId: String) {
        _exercises = Query(filter: #Predicate<Exercise> { $0.id == exerciseId })
    }

    var body: some View {
        if let exercise = exercises.first, !exercise.media.isEmpty {
            ExerciseMediaView(items: exercise.media, height: 200)
                .id(exercise.id)
        }
    }
}
