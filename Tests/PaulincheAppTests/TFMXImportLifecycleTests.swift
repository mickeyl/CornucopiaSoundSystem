import XCTest
import PaulincheCore
import PaulincheControl
@testable import PaulincheApp

@MainActor
final class TFMXImportLifecycleTests: XCTestCase {
    private let url = URL(fileURLWithPath: "/tmp/import-lifecycle.mdat")

    private func start(_ model: PaulincheAppModel, gate: ImportGate, url: URL, hippel: Bool = false) async throws -> Task<Void, Never> {
        if hippel {
            model.hippelSongLoader = { try await gate.load($0) }
            model.importHippel(from: url)
        } else {
            model.tfmxSongLoader = { try await gate.load($0) }
            model.importTFMX(from: url)
        }
        if model.isShowingReplaceSongConfirmation { model.confirmPendingSongOpen() }
        let task = try XCTUnwrap(model.moduleImportTask)
        await gate.waitForStart(url)
        return task
    }

    func testNewProjectRejectsLateConversion() async throws {
        let model = PaulincheAppModel()
        defer { model.stop() }
        let gate = ImportGate()
        let task = try await start(model, gate: gate, url: url)
        model.newProject()
        let replacement = model.song
        let status = model.statusMessage
        XCTAssertFalse(model.isImportingModule)
        await gate.finish(url, title: "Stale")
        await task.value
        XCTAssertEqual(model.song, replacement)
        XCTAssertEqual(model.statusMessage, status)
    }

    func testOpeningMODRejectsLateConversion() async throws {
        let model = PaulincheAppModel()
        defer { model.stop() }
        let gate = ImportGate()
        let task = try await start(model, gate: gate, url: url)
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        model.importMOD(from: root.appendingPathComponent("Examples/Modules/bo_traps.mod"))
        let replacement = model.song
        XCTAssertEqual(replacement.title, "b.o.traps")
        await gate.finish(url, title: "Stale")
        await task.value
        XCTAssertEqual(model.song, replacement)
    }

    func testBothFormatsBlockEditingTransportAndHardwareUntilCompletion() async throws {
        for hippel in [false, true] {
            let model = PaulincheAppModel()
            defer { model.stop() }
            let gate = ImportGate()
            // Cancel a pending playback start as well as an already running song.
            model.play()
            let task = try await start(model, gate: gate, url: url, hippel: hippel)
            let original = model.state
            XCTAssertTrue(model.isImportingModule)
            XCTAssertEqual(model.importingModuleFileName, url.lastPathComponent)
            XCTAssertFalse(model.playback.isTransportActive)
            XCTAssertFalse(model.isStartingPlayback)
            model.setSongTempo(original.song.tempo + 1)
            model.state.song.title = "Blocked direct binding"
            model.execute(.transportPlay)
            model.performTransportCommand(.transportPlay)
            model.playSelectedPattern(looped: true)
            model.runFromStart()
            model.handle(.encoder(index: 0, delta: 1))
            model.undo()
            XCTAssertEqual(model.state, original)
            XCTAssertFalse(model.canUndo)
            XCTAssertFalse(model.isStartingPlayback)
            await gate.finish(url, title: "Imported")
            await task.value
            XCTAssertEqual(model.song.title, "Imported")
            XCTAssertFalse(model.isImportingModule)
            XCTAssertFalse(model.isDocumentEdited)
            model.setSongTempo(model.song.tempo + 1)
            XCTAssertTrue(model.canUndo)
        }
    }

    func testLatestImportOwnsCompletion() async throws {
        let model = PaulincheAppModel()
        defer { model.stop() }
        let gate = ImportGate()
        let first = try await start(model, gate: gate, url: url)
        let secondURL = URL(fileURLWithPath: "/tmp/import-lifecycle-second.hipc")
        let second = try await start(model, gate: gate, url: secondURL, hippel: true)
        await gate.finish(url, title: "Stale")
        await first.value
        XCTAssertNotNil(model.moduleImportTask)
        XCTAssertEqual(model.importingModuleFileName, secondURL.lastPathComponent)
        await gate.finish(secondURL, title: "Latest")
        await second.value
        XCTAssertEqual(model.song.title, "Latest")
        XCTAssertNil(model.moduleImportTask)
    }

    func testBothFormatsCancelWithoutReplacingSongOrLosingRedo() async throws {
        for hippel in [false, true] {
            let model = PaulincheAppModel()
            defer { model.stop() }
            let gate = ImportGate()
            let original = model.song
            model.setSongTempo(original.tempo + 1)
            model.undo()
            XCTAssertTrue(model.canRedo)
            let task = try await start(model, gate: gate, url: url, hippel: hippel)
            XCTAssertFalse(model.canRedo)
            model.cancelModuleImport()
            let status = model.statusMessage
            XCTAssertTrue(task.isCancelled)
            XCTAssertFalse(model.isImportingModule)
            XCTAssertTrue(model.canRedo)
            await gate.finish(url, title: "Stale")
            await task.value
            XCTAssertEqual(model.song, original)
            XCTAssertEqual(model.statusMessage, status)
            model.redo()
            XCTAssertEqual(model.song.tempo, original.tempo + 1)
        }
    }

    func testBothFormatsFailWithoutReplacingSongAndUnlockEditing() async throws {
        for hippel in [false, true] {
            let model = PaulincheAppModel()
            defer { model.stop() }
            let original = model.song
            let gate = ImportGate()
            let task = try await start(model, gate: gate, url: url, hippel: hippel)
            await gate.fail(url)
            await task.value
            XCTAssertFalse(model.isImportingModule)
            XCTAssertNil(model.moduleImportTask)
            XCTAssertEqual(model.song, original)
            model.setSongTempo(original.tempo + 1)
            XCTAssertEqual(model.song.tempo, original.tempo + 1)
        }
    }
}

private actor ImportGate {
    private var requests: [URL: CheckedContinuation<PaulincheSong, Error>] = [:]
    private var observers: [URL: CheckedContinuation<Void, Never>] = [:]

    func load(_ url: URL) async throws -> PaulincheSong {
        try await withCheckedThrowingContinuation { continuation in
            requests[url] = continuation
            observers.removeValue(forKey: url)?.resume()
        }
    }

    func waitForStart(_ url: URL) async {
        if requests[url] != nil { return }
        await withCheckedContinuation { observers[url] = $0 }
    }

    func finish(_ url: URL, title: String) {
        requests.removeValue(forKey: url)?.resume(returning: PaulincheSong(title: title))
    }

    func fail(_ url: URL) {
        requests.removeValue(forKey: url)?.resume(throwing: CocoaError(.fileReadCorruptFile))
    }
}
