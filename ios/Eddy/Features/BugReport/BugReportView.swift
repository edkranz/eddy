import SwiftUI

/// Report a bug or suggest a feature: which one, what happened or what they'd like (required), an optional title, and what else is sent, readable before it goes. Sent,
/// it shows the GitHub issue, or that the server kept the report to post later.
struct BugReportView: View {
    @Bindable var model: BugReportModel
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    @State private var showsTelemetry = false
    @State private var confirmDiscard = false
    @FocusState private var detailsFocused: Bool

    var body: some View {
        NavigationStack {
            Group {
                if let result = model.result {
                    sent(result)
                } else {
                    form
                }
            }
            .navigationTitle(model.kind.navigationTitle)
            .navigationBarTitleDisplayMode(.inline)
        }
        .diagnosticsScreen("Report a bug")
        // A tap on Send, and the report landing.
        .sensoryFeedback(.impact(weight: .light), trigger: model.isSending) { _, sending in
            sending && FeedbackSettings.hapticsEnabled()
        }
        .successHaptic(trigger: model.result)
        .eddyErrorAlert("Couldn't send the report", message: $model.errorMessage)
    }

    private var form: some View {
        List {
            EddyListSection {
                EddyChips(options: BugReportKind.allCases, selection: $model.kind) { $0.choiceTitle }
                    .accessibilityIdentifier("bugReportKind")
            }
            EddyListSection(model.kind.detailsHeading) {
                TextField(model.kind.placeholder, text: $model.details, axis: .vertical)
                    .lineLimit(5...14)
                    .focused($detailsFocused)
                    .accessibilityIdentifier("bugReportDescription")
            } footer: {
                if model.isOverLimit {
                    EddyWarning("\((model.trimmedDetails.count - BugReportRequest.maxDescription).formatted()) characters over the limit",
                                style: .caption)
                }
            }
            EddyListSection("Title") {
                // Left empty, the description's first line is the title; the placeholder shows it.
                TextField(model.title.isEmpty && !model.trimmedDetails.isEmpty ? model.issueTitle : "Optional",
                          text: $model.title)
                    .accessibilityIdentifier("bugReportTitle")
            }
            EddyListSection {
                Button {
                    withAnimation { showsTelemetry.toggle() }
                } label: {
                    Text("What's sent")
                }
                .buttonStyle(.eddyLink(isExpanded: showsTelemetry))
                .accessibilityIdentifier("bugReportWhatsSent")
            } footer: {
                Text("The screen, the workout, sync and settings, and your last \(model.telemetry.breadcrumbs.count) actions.")
            }
            if showsTelemetry {
                ForEach(model.telemetry.sections(), id: \.title) { section in
                    EddyListSection(section.title) {
                        ForEach(Array(section.rows.enumerated()), id: \.offset) { _, row in
                            TelemetryRow(row: row)
                        }
                    }
                }
            }
        }
        .eddyForm()
        .scrollDismissesKeyboard(.interactively)
        .toolbar {
            EddyCancelItem(identifier: "cancelBugReport") {
                if model.hasText { confirmDiscard = true } else { dismiss() }
            }
            EddyConfirmItem("Send", identifier: "sendBugReport", isEnabled: model.canSend, isWorking: model.isSending) {
                Task { await model.send() }
            }
        }
        .interactiveDismissDisabled(model.hasText)
        .onChange(of: model.details) { model.saveDraft() }
        .onChange(of: model.title) { model.saveDraft() }
        .onChange(of: model.kind) { model.saveDraft() }
        .onAppear { if model.details.isEmpty { detailsFocused = true } }
        .confirmationDialog("Discard this report?", isPresented: $confirmDiscard, titleVisibility: .visible) {
            Button("Discard", role: .destructive) {
                model.discardDraft()
                dismiss()
            }
            Button("Keep editing", role: .cancel) {}
        }
    }

    private func sent(_ result: BugReportResponse) -> some View {
        EddyPromptSheet(systemImage: result.status == .posted ? "checkmark.square" : "tray.and.arrow.up",
                        title: Self.sentTitle(result), message: Self.sentMessage(result)) {
            if let url = result.issueURL {
                EddyButton("Open issue") { openURL(url) }
                    .accessibilityIdentifier("openBugIssue")
                EddyButton("Done", kind: .secondary) { dismiss() }
                    .accessibilityIdentifier("bugReportDone")
            } else {
                EddyButton("Done") { dismiss() }
                    .accessibilityIdentifier("bugReportDone")
            }
        }
        .eddyScreen()
    }

    static func sentTitle(_ result: BugReportResponse) -> String {
        switch result.status {
        case .posted: result.issueNumber.map { "Issue #\($0)" } ?? "Sent"
        case .queued: "Saved"
        }
    }

    static func sentMessage(_ result: BugReportResponse) -> String {
        switch result.status {
        case .posted: "Your report is on GitHub."
        case .queued: "It'll post when GitHub is reachable."
        }
    }
}

/// A telemetry field: its key in `ink2`, the value under it (breadcrumbs and errors run long).
private struct TelemetryRow: View {
    let row: BugTelemetry.Row

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Text(row.key)
                .eddyText(.caption)
                .foregroundStyle(.ink2)
            Spacer(minLength: 8)
            Text(row.value)
                .eddyText(.caption)
                .multilineTextAlignment(.trailing)
                .textSelection(.enabled)
        }
        .accessibilityElement(children: .combine)
    }
}
