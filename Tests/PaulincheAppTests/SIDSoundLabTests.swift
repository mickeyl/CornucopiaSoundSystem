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
    private func session() throws -> SIDSoundLabSession {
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
        let recording = SIDTuneRecorder.Recording(header: header, song: 1, capture: capture)
        return SIDSoundLabSession(
            fileURL: URL(fileURLWithPath: "/nonexistent/factory-round.sid"),
            imported: SIDTuneSoundImport(recording: recording, fileName: "factory-round"),
            seconds: 30
        )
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

    func testTheOrderSortsByMatchWithoutLosingASound() throws {
        let session = try session()

        for order in SIDSoundLabSession.Order.allCases {
            session.order = order
            XCTAssertEqual(session.orderedSounds.sorted(), Array(session.sounds.indices), "\(order)")
        }
        session.order = .worstMatch
        let shares = session.orderedSounds.map { session.sounds[$0].score.voice.share }
        XCTAssertEqual(shares, shares.sorted())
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

    /// Writes the lab window as images, for a look at the layout without a
    /// SID file and without clicking through the app.
    func testRenderTheLabInBothAppearances() async throws {
        let model = PaulincheAppModel()
        defer { model.stop() }
        let session = try session()
        session.chosenSounds.remove(1)
        for index in session.sounds.indices {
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
        }
    }
}
