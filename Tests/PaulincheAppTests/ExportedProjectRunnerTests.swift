import XCTest
@testable import PaulincheApp

@MainActor
final class ExportedProjectRunnerTests: XCTestCase {
    private func project(makefile: String) throws -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("paulinche-runner-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        try Data(makefile.utf8).write(to: url.appendingPathComponent("Makefile"))
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        return url
    }

    func testAFailingRunReportsWhatTheToolSaid() async throws {
        let url = try project(makefile: "run:\n\t@echo building\n\t@echo 'Missing x64sc.' >&2; exit 127\n")
        let runner = ExportedProjectRunner()
        let reported = expectation(description: "failure reported")
        var failure: ExportedProjectRunner.Failure?

        try runner.run(target: "run", in: url) {
            failure = $0
            reported.fulfill()
        }
        await fulfillment(of: [reported], timeout: 10)

        XCTAssertEqual(failure?.reason, "Missing x64sc.")
        XCTAssertNotEqual(failure?.exitStatus, 0)
    }

    func testStartingTheNextRunEndsThePreviousOneWithoutAFailure() async throws {
        let running = try project(makefile: "run:\n\t@echo $$$$ > pid; exec sleep 600\n")
        let quick = try project(makefile: "run:\n\t@touch done\n")
        let runner = ExportedProjectRunner()
        var failures = 0

        try runner.run(target: "run", in: running) { _ in failures += 1 }
        let pidURL = running.appendingPathComponent("pid")
        try await waitUntil { FileManager.default.fileExists(atPath: pidURL.path) }
        let pid = try XCTUnwrap(Int32(String(contentsOf: pidURL, encoding: .utf8).trimmingCharacters(in: .whitespacesAndNewlines)))

        try runner.run(target: "run", in: quick) { _ in failures += 1 }
        try await waitUntil { FileManager.default.fileExists(atPath: quick.appendingPathComponent("done").path) }
        try await waitUntil { kill(pid, 0) != 0 }

        XCTAssertEqual(failures, 0)
    }

    func testARunThatEndsWellSaysSo() async throws {
        let url = try project(makefile: "sid:\n\t@touch built\n")
        let runner = ExportedProjectRunner()
        let finished = expectation(description: "success reported")
        var failures = 0

        try runner.run(target: "sid", in: url) {
            finished.fulfill()
        } onFailure: { _ in
            failures += 1
        }
        await fulfillment(of: [finished], timeout: 10)

        XCTAssertTrue(FileManager.default.fileExists(atPath: url.appendingPathComponent("built").path))
        XCTAssertEqual(failures, 0)
    }

    func testAProjectWithoutMakefileIsRefused() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("paulinche-runner-missing")
        XCTAssertThrowsError(try ExportedProjectRunner().run(target: "run", in: url) { _ in })
    }

    private func waitUntil(_ condition: () -> Bool) async throws {
        for _ in 0..<200 {
            if condition() { return }
            try await Task.sleep(for: .milliseconds(50))
        }
        XCTFail("condition not reached")
    }
}
