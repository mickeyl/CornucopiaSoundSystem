import AppKit
import PaulincheCore
import SwiftUI
import XCTest
@testable import PaulincheApp
@testable import PaulincheIO

@MainActor
final class SIDSoundLabTests: XCTestCase {
    private static let instrumentNames = ["Saw Lead", "Pulse Bass", "Major Chord", "Tight Snare", "Filter Bass", "Ring Bell"]

    /// A session over a tune the kernel played with factory instruments:
    /// no file and no emulator.
    private func session(withDigi: Bool = false) throws -> SIDSoundLabSession {
        let instruments = try Self.instrumentNames.map { try XCTUnwrap(SIDFactoryLibrary.instrument(named: $0)) }
        var notes: [SIDReperformance.Note] = []
        var frame = 4
        for round in 0..<6 {
            for (index, _) in instruments.enumerated() {
                let held = 20 + 6 * ((round + index) % 4)
                notes.append(SIDReperformance.Note(
                    frame: frame, voice: index % 3, instrument: index, midiNote: 48 + (round * 5 + index * 3) % 19,
                    releaseFrame: frame + held
                ))
                frame += held + 8
            }
        }
        let capture = try XCTUnwrap(SIDReperformance.capture(
            notes: notes, instruments: instruments, settings: SIDSongSettings(hardRestart: .off), frames: frame + 20
        ))
        let header = try XCTUnwrap(SIDFileHeader.Contents(data: SIDFileHeader.data(
            info: SIDFileHeader.Info(title: "Factory Round", author: "The Kernel", released: "2026 Tests"),
            chipModel: .mos6581, initAddress: 0x1000, playAddress: 0x1003
        ) + Data([0x00, 0x10, 0x60])))
        var recording = SIDTuneRecorder.Recording(header: header, song: 1, capture: capture)
        if withDigi {
            var writes: [SIDTimedWrite] = []
            for (call, events) in capture.calls.enumerated() {
                var cycle = call * SIDTargetProfile.c64PAL.cyclesPerPlayerCall + 1_000
                for event in events {
                    cycle += Int(event.delayCyclesBefore) + 10
                    writes.append(.init(cycle: cycle, register: event.register, value: event.value))
                }
            }
            writes.removeAll { $0.register == 24 && $0.cycle >= 40_000 && $0.cycle < 40_000 + 120 * 147 }
            for index in 0..<120 {
                writes.append(.init(cycle: 40_000 + index * 147, register: 24, value: UInt8((index * 5) & 15)))
            }
            let extracted = try SIDVolumeDigiImport.record(writes: writes.sorted { $0.cycle < $1.cycle })
            recording.capture = extracted.melodic
            recording.originalCapture = extracted.original
            recording.digi = extracted.digi
        }
        return SIDSoundLabSession(
            fileURL: URL(fileURLWithPath: "/nonexistent/factory-round.sid"),
            imported: SIDTuneSoundImport(recording: recording, fileName: "factory-round"),
            seconds: 30
        )
    }

    func testDigiSelectionAuditionAndSavedSampleSurviveTheLab() async throws {
        let session = try session(withDigi: true)
        let index = try XCTUnwrap(session.digiIndices.first)
        XCTAssertEqual(session.chosenSounds, Set(session.allSoundIndices))
        session.chosenSounds = [index]
        XCTAssertEqual(session.chosenSoundInstruments.count, 1)
        guard case .sample = session.chosenSoundInstruments[0] else { return XCTFail("Expected a sample") }
        XCTAssertEqual(session.song.instruments.count, 1)
        XCTAssertEqual(session.song.patterns.count, 1)
        XCTAssertNotNil(session.song.patterns.last?.rows[0].cells[3].note)
        XCTAssertNotNil(SIDProgramCompiler.compile(song: session.song).program)
        await session.prepareAudition(ofSound: index)
        let audition = try XCTUnwrap(session.soundAuditions[index])
        let fitted = try XCTUnwrap(audition.fitted)
        XCTAssertEqual(audition.recorded.frames.count, fitted.frames.count)
        XCTAssertGreaterThan(fitted.frames.map(abs).max() ?? 0, 0.05)
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".paulinche")
        defer { try? FileManager.default.removeItem(at: url) }
        try ProjectStore.save(session.song, to: url)
        let restored = try ProjectStore.load(from: url)
        XCTAssertEqual(restored.instruments, session.song.instruments)
        XCTAssertNotNil(SIDProgramCompiler.compile(song: restored).program)
        let model = PaulincheAppModel()
        defer { model.stop() }
        model.state.song = SIDProjectTemplate.song()
        model.sidSoundLab = session
        let before = model.state.song.instruments.count
        model.addSIDSoundLabInstrumentsToSong()
        model.addSIDSoundLabInstrumentsToSong()
        let added = Array(model.state.song.instruments.dropFirst(before))
        XCTAssertEqual(added.count, 2)
        XCTAssertNotEqual(added[0].id, added[1].id)
        guard case .sample = added[0] else { return XCTFail("Expected imported sample") }
        model.undo()
        XCTAssertEqual(model.state.song.instruments.count, before + 1)
        session.chosenSounds = []
        XCTAssertTrue(session.song.instruments.isEmpty)
    }

    func testTheSongOfASessionHoldsTheChosenSoundsOnly() throws {
        let session = try session()
        XCTAssertGreaterThanOrEqual(session.sounds.count, 3)
        XCTAssertEqual(session.chosenSounds, Set(session.sounds.indices))

        session.chosenSounds = [0, 2]

        XCTAssertEqual(session.chosenInstruments.map(\.name), [session.sounds[0], session.sounds[2]].map(\.instrument.name))
        XCTAssertEqual(session.song.instruments.count, 2)
        XCTAssertEqual(session.song.patterns.count, 2)
        XCTAssertEqual(session.song.soundTarget, .commodoreSID)
    }

    func testTheOrderPutsTheBestOrTheWorstMatchFirstWithoutLosingASound() throws {
        let made = try session()
        var imported = made.imported
        let shares = [60, 100, 20, 100, 85, 40]
        for (index, share) in shares.enumerated() {
            var score = SIDFitScore()
            score.voice.compared = 100
            score.voice.matching = share
            imported.result.sounds[index].score = score
        }
        let session = SIDSoundLabSession(fileURL: made.fileURL, imported: imported, seconds: 30)
        XCTAssertEqual(session.sounds.count, shares.count)

        XCTAssertEqual(session.orderedSounds, [0, 1, 2, 3, 4, 5])
        session.order = .bestMatch
        XCTAssertEqual(session.orderedSounds, [1, 3, 4, 0, 5, 2])
        session.order = .worstMatch
        XCTAssertEqual(session.orderedSounds, [2, 5, 0, 4, 1, 3])
    }

    func testARowSaysWhatItsSoundAloneCannotRepeat() throws {
        let session = try session()

        let hints = session.sounds.map { SIDSoundLabText.hints(of: $0) }

        XCTAssertEqual(hints.filter { !$0.isEmpty }.count, 1)
        XCTAssertEqual(hints.joined().count, 1)
    }

    func testBothSidesOfASoundAreRenderedOnce() async throws {
        let session = try session()
        XCTAssertNil(session.soundAuditions[0])

        await session.prepareAudition(ofSound: 0)

        let audition = try XCTUnwrap(session.soundAuditions[0])
        XCTAssertFalse(audition.recorded.frames.isEmpty)
        XCTAssertEqual(audition.fitted?.frames.count, audition.recorded.frames.count)
        await session.prepareAudition(ofSound: 0)
        XCTAssertEqual(session.soundAuditions[0]?.recorded.id, audition.recorded.id)
    }

    func testChosenSoundsJoinAnOpenC64SongAsOneUndoStepWithIdsOfTheirOwn() throws {
        let model = PaulincheAppModel()
        defer { model.stop() }
        model.state.song = SIDProjectTemplate.song()
        let before = model.state.song.instruments
        let session = try session()
        session.chosenSounds = [0, 1]
        model.sidSoundLab = session

        model.addSIDSoundLabInstrumentsToSong()
        model.addSIDSoundLabInstrumentsToSong()

        let added = model.state.song.instruments.dropFirst(before.count)
        XCTAssertEqual(added.count, 4)
        XCTAssertEqual(Set(added.map(\.id)).count, 4)
        model.undo()
        XCTAssertEqual(model.state.song.instruments.count, before.count + 2)
    }

    func testAnOCSSongTakesNoSoundsOfTheLab() throws {
        let model = PaulincheAppModel()
        defer { model.stop() }
        let before = model.state.song.instruments.count
        model.sidSoundLab = try session()

        model.addSIDSoundLabInstrumentsToSong()

        XCTAssertEqual(model.state.song.instruments.count, before)
    }

    func testFailedImportClearsPreviousLabButKeepsOpenSong() async throws {
        let model = PaulincheAppModel()
        defer { model.stop() }
        model.state.song = SIDProjectTemplate.song()
        let song = model.state.song
        model.sidSoundLab = try session()
        let missing = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".sid")
        model.importSIDSounds(from: missing)
        XCTAssertNil(model.sidSoundLab)
        for _ in 0..<200 where model.isImportingSIDSounds {
            try await Task.sleep(for: .milliseconds(10))
        }
        XCTAssertNotNil(model.sidSoundLabFailure)
        XCTAssertNil(model.sidSoundLab)
        XCTAssertEqual(model.state.song, song)
    }

    func testTrackerDropRoutesFileProviderToSIDLab() async throws {
        let model = PaulincheAppModel()
        defer { model.stop() }
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".sid")
        try Data().write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }

        let provider = NSItemProvider(object: url as NSURL)
        XCTAssertTrue(ContentView(model: model).handleDrop([provider]))
        // An empty fixture exercises the complete drop path without running VICE.
        for _ in 0..<200 where model.sidSoundLabFailure == nil {
            try await Task.sleep(for: .milliseconds(10))
        }
        XCTAssertNotNil(model.sidSoundLabOpenRequestID)
        XCTAssertNotNil(model.sidSoundLabFailure)
        XCTAssertEqual(model.state.song.soundTarget, .commodoreSID)
    }

    func testDroppedSIDStartsRecordingAndOpensLabOnlyOnce() {
        let model = PaulincheAppModel()
        defer { model.stop() }
        let url = URL(fileURLWithPath: "/nonexistent/drop.SiD")
        XCTAssertFalse(SupportedSongFile.opensSoundLab(url.deletingLastPathComponent().appendingPathComponent("folder.sid", isDirectory: true)))
        XCTAssertFalse(SupportedSongFile.opensSoundLab(url.appendingPathExtension("mod")))
        model.openSupportedSongFile(url)
        XCTAssertEqual(model.state.song.soundTarget, .commodoreSID)
        XCTAssertEqual(model.importingSIDSoundsFileName, "drop.SiD")
        let request = model.sidSoundLabOpenRequestID
        XCTAssertNotNil(request)
        model.openSupportedSongFile(URL(fileURLWithPath: "/nonexistent/second.sid"))
        XCTAssertEqual(model.sidSoundLabOpenRequestID, request)
        XCTAssertEqual(model.importingSIDSoundsFileName, "drop.SiD")
    }

    func testTheImportContextReplacesAnUneditedOCSSongWithAC64Song() throws {
        let model = PaulincheAppModel()
        defer { model.stop() }
        XCTAssertEqual(model.state.song.soundTarget, .amigaOCS)

        XCTAssertTrue(model.prepareSIDSoundImportContext())

        XCTAssertEqual(model.state.song.soundTarget, .commodoreSID)
        XCTAssertTrue(model.state.song.instruments.isEmpty)
        XCTAssertFalse(model.isDocumentEdited)
    }

    func testTheImportContextKeepsAC64Song() throws {
        let model = PaulincheAppModel()
        defer { model.stop() }
        model.state.song = SIDProjectTemplate.song()
        let title = model.state.song.title
        let instrumentCount = model.state.song.instruments.count

        XCTAssertTrue(model.prepareSIDSoundImportContext())

        XCTAssertEqual(model.state.song.soundTarget, .commodoreSID)
        XCTAssertEqual(model.state.song.title, title)
        XCTAssertEqual(model.state.song.instruments.count, instrumentCount)
    }

    func testArrangementOpensTheRecordingIndependentlyOfSoundSelection() async throws {
        let model = PaulincheAppModel()
        defer { model.stop() }
        let session = try session(withDigi: true)
        model.sidSoundLab = session
        session.chosenSounds = []
        await session.prepareArrangement()
        guard case let .ready(sketch, _) = session.arrangement else { return XCTFail("No arrangement") }
        model.openSIDSoundLabArrangement()
        XCTAssertEqual(model.state.song, sketch.song)
        XCTAssertEqual(model.state.song.title, session.imported.title)
        XCTAssertEqual(model.state.song.instruments.count, session.soundCount)
        XCTAssertTrue(model.state.song.patterns.flatMap(\.rows).contains { $0.cells[3].note != nil })
        XCTAssertTrue(session.chosenSounds.isEmpty)
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".paulinche")
        defer { try? FileManager.default.removeItem(at: url) }
        try ProjectStore.save(model.state.song, to: url)
        XCTAssertEqual(try ProjectStore.load(from: url), sketch.song)
    }

    func testTheChosenSoundsOpenAsANewC64Song() throws {
        let model = PaulincheAppModel()
        defer { model.stop() }
        let session = try session()
        session.chosenSounds = [0, 2]
        model.sidSoundLab = session

        model.openSIDSoundLabSong()

        XCTAssertEqual(model.state.song.soundTarget, .commodoreSID)
        XCTAssertEqual(model.state.song.instruments.map(\.name), [session.sounds[0], session.sounds[2]].map(\.instrument.name))
        XCTAssertEqual(model.state.song.title, session.imported.songTitle)
    }

    func testASongThatCannotHoldTheSoundsKeepsItsInstrumentsAndTheLabSaysWhy() throws {
        let model = PaulincheAppModel()
        defer { model.stop() }
        var song = SIDProjectTemplate.song()
        let filler = try XCTUnwrap(SIDFactoryLibrary.instrument(named: "Saw Lead"))
        while song.instruments.count < 254 {
            var copy = filler
            copy.id = UUID()
            song.instruments.append(.sid(copy))
        }
        model.state.song = song
        let session = try session()
        session.chosenSounds = [0, 1, 2]
        model.sidSoundLab = session

        model.addSIDSoundLabInstrumentsToSong()

        XCTAssertEqual(model.state.song.instruments.count, 254)
        XCTAssertNotNil(model.sidSoundLabFailure)

        session.chosenSounds = [0]
        model.addSIDSoundLabInstrumentsToSong()

        XCTAssertEqual(model.state.song.instruments.count, 255)
        XCTAssertNil(model.sidSoundLabFailure)
    }

    func testALabSoundPlaysOnAStateOfItsOwnAndStopsWithEveryPreview() async throws {
        let model = PaulincheAppModel()
        defer { model.stop() }
        let session = try session()
        await session.prepareAudition(ofSound: 0)
        let sample = try XCTUnwrap(session.soundAuditions[0]?.recorded)

        model.playSIDSoundLabAudition(sample)
        XCTAssertTrue(model.sidSoundLabPreviewState.isPreviewing(sample.id))
        XCTAssertNil(model.instrumentPreviewState.instrumentID)

        model.stopInstrumentPreview()
        XCTAssertFalse(model.sidSoundLabPreviewState.isPreviewing(sample.id))

        model.playSIDSoundLabAudition(sample)
        model.stopSIDSoundLabAudition()
        XCTAssertNil(model.sidSoundLabPreviewState.instrumentID)
    }

    func testACancelledTuneRenderLeavesNoAudition() async throws {
        let session = try session()

        session.startTuneAudition()
        guard case .rendering = session.tuneAudition else {
            return XCTFail("the render must start synchronously: \(session.tuneAudition)")
        }
        session.cancelRenders()
        try await Task.sleep(for: .seconds(1.5))

        guard case .notRendered = session.tuneAudition else {
            return XCTFail("a cancelled render must not deliver: \(session.tuneAudition)")
        }
    }

    /// Writes the lab window as images, for a look at the layout without a
    /// SID file and without clicking through the app.
    func testRenderTheLabInBothAppearances() async throws {
        let model = PaulincheAppModel()
        defer { model.stop() }
        let session = try session(withDigi: true)
        await session.prepareArrangement()
        session.chosenSounds.remove(1)
        for index in session.allSoundIndices {
            await session.prepareAudition(ofSound: index)
        }
        await session.prepareTuneAudition()
        model.sidSoundLab = session

        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("paulinche-sid-lab-qa", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let language = SIDStrings.text("Recording") == "Recording" ? "en" : "de"
        for (name, scheme) in [("light", ColorScheme.light), ("dark", ColorScheme.dark)] {
            let lab = SIDSoundLabView(model: model)
                .background(Color(nsColor: .windowBackgroundColor))
                .environment(\.colorScheme, scheme)
            let view = NSHostingView(rootView: lab)
            view.appearance = NSAppearance(named: scheme == .dark ? .darkAqua : .aqua)
            view.frame = NSRect(x: 0, y: 0, width: 920, height: 900)
            view.layoutSubtreeIfNeeded()
            let image = try XCTUnwrap(view.bitmapImageRepForCachingDisplay(in: view.bounds))
            view.cacheDisplay(in: view.bounds, to: image)
            let data = try XCTUnwrap(image.representation(using: .png, properties: [:]))
            try data.write(to: directory.appendingPathComponent("sid-lab-\(name)-\(language).png"))

            // A list draws no rows off screen, so they get a sheet of
            // their own.
            let rows = VStack(alignment: .leading, spacing: 0) {
                ForEach(session.orderedSounds, id: \.self) { index in
                    SIDSoundLabSoundRow(
                        session: session,
                        index: index,
                        previewState: model.instrumentPreviewState,
                        play: { _ in },
                        stop: {}
                    )
                    Divider()
                }
            }
            .padding()
            .background(Color(nsColor: .windowBackgroundColor))
            .environment(\.colorScheme, scheme)
            let rowsView = NSHostingView(rootView: rows)
            rowsView.appearance = view.appearance
            rowsView.frame = NSRect(x: 0, y: 0, width: 920, height: 640)
            rowsView.layoutSubtreeIfNeeded()
            let rowsImage = try XCTUnwrap(rowsView.bitmapImageRepForCachingDisplay(in: rowsView.bounds))
            rowsView.cacheDisplay(in: rowsView.bounds, to: rowsImage)
            let rowsData = try XCTUnwrap(rowsImage.representation(using: .png, properties: [:]))
            try rowsData.write(to: directory.appendingPathComponent("sid-lab-rows-\(name)-\(language).png"))
            if let index = session.digiIndices.first {
                let digiRow = SIDSoundLabDigiRow(session: session, index: index, previewState: model.instrumentPreviewState,
                    play: { _ in }, stop: {})
                    .padding().background(Color(nsColor: .windowBackgroundColor)).environment(\.colorScheme, scheme)
                let digiView = NSHostingView(rootView: digiRow)
                digiView.appearance = view.appearance
                digiView.frame = NSRect(x: 0, y: 0, width: 920, height: 190)
                digiView.layoutSubtreeIfNeeded()
                let bitmap = try XCTUnwrap(digiView.bitmapImageRepForCachingDisplay(in: digiView.bounds))
                digiView.cacheDisplay(in: digiView.bounds, to: bitmap)
                try XCTUnwrap(bitmap.representation(using: .png, properties: [:])).write(
                    to: directory.appendingPathComponent("sid-lab-digi-\(name)-\(language).png"))
            }

            model.importingSIDSoundsFileName = "commando.sid"
            let recordingLab = SIDSoundLabView(model: model)
                .background(Color(nsColor: .windowBackgroundColor))
                .environment(\.colorScheme, scheme)
            let recordingView = NSHostingView(rootView: recordingLab)
            recordingView.appearance = view.appearance
            recordingView.frame = NSRect(x: 0, y: 0, width: 920, height: 900)
            recordingView.layoutSubtreeIfNeeded()
            let recordingImage = try XCTUnwrap(recordingView.bitmapImageRepForCachingDisplay(in: recordingView.bounds))
            recordingView.cacheDisplay(in: recordingView.bounds, to: recordingImage)
            let recordingData = try XCTUnwrap(recordingImage.representation(using: .png, properties: [:]))
            try recordingData.write(to: directory.appendingPathComponent("sid-lab-recording-\(name)-\(language).png"))
            model.importingSIDSoundsFileName = nil
        }
    }
}
