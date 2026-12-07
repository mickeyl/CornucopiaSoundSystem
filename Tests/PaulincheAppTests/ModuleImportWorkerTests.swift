import XCTest
import PaulincheCore
@testable import PaulincheApp

final class ModuleImportWorkerTests: XCTestCase {
    func testCancellingImportStopsDetachedConversion() async throws {
        let started = expectation(description: "Conversion started")
        let task = Task {
            try await ModuleImportWorker.load {
                started.fulfill()
                for _ in 0..<1_000 {
                    try Task.checkCancellation()
                    Thread.sleep(forTimeInterval: 0.001)
                }
                return PaulincheSong(title: "Should have been cancelled")
            }
        }
        await fulfillment(of: [started], timeout: 5)
        task.cancel()
        do {
            _ = try await task.value
            XCTFail("Expected cancellation to reach the worker")
        } catch is CancellationError {
            // Expected: cancelling the UI task also cancels the converter.
        }
    }
}
