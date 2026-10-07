import SwiftData
import SwiftUI

struct MetricOption: Hashable {
    let metric: String
    let unit: String
}

struct LogMeasurementSheet: View {
    let skill: Skill
    let steps: [SkillStep]
    let currentStep: SkillStep?

    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @Environment(AppModel.self) private var app
    @State private var metric = ""
    @State private var valueText = ""
    @State private var at = Date.now
    @State private var saveError: String?

    /// Measurement metrics used by the ladder, each once, in step order.
    static func options(for steps: [SkillStep]) -> [MetricOption] {
        var seen = Set<String>()
        var out: [MetricOption] = []
        for step in steps.sorted(by: { $0.sort < $1.sort }) {
            guard let c = step.criterion, c.type == .measurement, let metric = c.metric, let unit = c.unit,
                  seen.insert(metric).inserted else { continue }
            out.append(MetricOption(metric: metric, unit: unit))
        }
        return out
    }

    private var options: [MetricOption] { Self.options(for: steps) }
    private var selected: MetricOption? { options.first { $0.metric == metric } }
    private var parsedValue: Double? { Double(valueText.replacingOccurrences(of: ",", with: ".")) }

    var body: some View {
        NavigationStack {
            List {
                EddyListSection {
                    Picker("Metric", selection: $metric) {
                        ForEach(options, id: \.self) { option in
                            Text("\(SkillCriterion.metricLabel(option.metric)) (\(SkillCriterion.unitLabel(option.unit)))")
                                .tag(option.metric)
                        }
                    }
                    HStack {
                        // Numbers-and-punctuation so negative values (fingertips below the floor) can be typed.
                        TextField("Value", text: $valueText)
                            .keyboardType(.numbersAndPunctuation)
                            .accessibilityIdentifier("measurement-value")
                        Text(SkillCriterion.unitLabel(selected?.unit ?? "")).foregroundStyle(.ink2)
                    }
                    DatePicker("When", selection: $at)
                    if let hint = SkillCriterion.metricHints[metric] {
                        Text(hint).font(.eddy(.caption)).foregroundStyle(.ink2)
                    }
                }
            }
            .eddyForm()
            .navigationTitle("Log measurement")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() }.eddyBarKey() }.eddyBarKeys()
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { save() }.disabled(parsedValue == nil || selected == nil)
                        .eddyBarKey(.primary)
                }.eddyBarKeys()
            }
            .onAppear {
                if metric.isEmpty { metric = currentStep?.criterion?.metric ?? options.first?.metric ?? "" }
            }
            .alert("Couldn’t save", isPresented: Binding(get: { saveError != nil }, set: { if !$0 { saveError = nil } })) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(saveError ?? "")
            }
        }
    }

    private func save() {
        guard let value = parsedValue, let option = selected else { return }
        SkillGoalActions.logMeasurement(skillId: skill.id, stepId: currentStep?.id, metric: option.metric,
                                        value: value, unit: option.unit, at: at, context: context)
        do {
            try context.save()
        } catch {
            saveError = error.localizedDescription
            return
        }
        app.requestSync()
        dismiss()
    }
}
