import Foundation
import Testing
@testable import Eddy

struct ExportServiceTests {
    @Test func downloadsTheCSVIntoANamedFile() async throws {
        let csv = Data("\"title\",\"start_time\"\n\"Push\",\"2 Sep 2026, 08:00\"\n".utf8)
        let transport = MockTransport { _ in
            (200, csv, ["Content-Type": "text/csv; charset=utf-8",
                        "Content-Disposition": "attachment; filename=\"eddy-workouts-2026-09-30.csv\""])
        }
        let directory = FileManager.default.temporaryDirectory.appending(path: "eddy-export-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)

        let url = try await ExportService(transport: transport).downloadWorkoutsCSV(into: directory)
        #expect(url.lastPathComponent == "eddy-workouts-2026-09-30.csv")
        #expect(try Data(contentsOf: url) == csv)
        #expect(transport.requests.first?.url?.absoluteString == "https://api.test/v1/export/workouts.csv")
    }

    @Test func rejectsHTTPErrors() async {
        let transport = MockTransport { _ in (401, Data(), [:]) }
        await #expect(throws: ExportError.http(401)) {
            _ = try await ExportService(transport: transport).downloadWorkoutsCSV(into: FileManager.default.temporaryDirectory)
        }
    }

    @Test func filenameIgnoresPathTricksAndFallsBack() {
        #expect(ExportService.filename(from: "attachment; filename=\"eddy-workouts-2026-09-30.csv\"") == "eddy-workouts-2026-09-30.csv")
        #expect(ExportService.filename(from: "attachment; filename=\"../../evil.csv\"") == nil)
        #expect(ExportService.filename(from: nil) == nil)
    }
}
