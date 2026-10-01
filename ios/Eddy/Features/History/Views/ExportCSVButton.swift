import SwiftUI
import UIKit

struct ExportedFile: Identifiable {
    let url: URL
    var id: URL { url }
}

struct ActivityView: UIViewControllerRepresentable {
    let items: [Any]

    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: items, applicationActivities: nil)
    }

    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}

struct ExportCSVButton: View {
    @Environment(AppModel.self) private var app
    @State private var file: ExportedFile?
    @State private var exporting = false
    @State private var errorMessage: String?

    var body: some View {
        Button {
            Task { await export() }
        } label: {
            if exporting {
                ProgressView()
            } else {
                Label("Export CSV", systemImage: "square.and.arrow.up")
            }
        }
        .disabled(exporting)
        .sheet(item: $file) { ActivityView(items: [$0.url]) }
        .alert("Export failed", isPresented: Binding(get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(errorMessage ?? "")
        }
    }

    private func export() async {
        exporting = true
        defer { exporting = false }
        // Push local edits first, so the export includes them (a failed sync still exports what the server has).
        await app.refresh(afterLocalChange: true)
        do {
            file = ExportedFile(url: try await ExportService(transport: app.api).downloadWorkoutsCSV())
        } catch {
            errorMessage = "Couldn't download your workouts. Check your connection and try again."
        }
    }
}
