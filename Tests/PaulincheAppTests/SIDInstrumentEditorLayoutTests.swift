import AppKit
import PaulincheCore
import SwiftUI
import XCTest
@testable import PaulincheApp

@MainActor
final class SIDInstrumentEditorLayoutTests: XCTestCase {
    /// Writes the editor of an instrument that uses every table feature as
    /// images, for a look at the layout without clicking through the app.
    func testRenderTheEditorOfAnInstrumentWithTablesInBothAppearances() throws {
        let instrument = SIDInstrument(
            name: "Tables",
            pulseWidth: 3900,
            pulseTable: SIDPulseTable(
                segments: [.move(delta: 80, calls: 4), .set(512), .move(delta: 0, calls: 2), .move(delta: -40, calls: 3)],
                loopStart: 1,
                continuesAcrossNotes: true
            ),
            filterRouted: true,
            filterProgram: SIDFilterProgram(
                start: SIDFilterSetting(cutoff: 300, resonance: 8, mode: .lowPass),
                table: SIDFilterTable(
                    segments: [
                        .move(delta: 50, calls: 3),
                        .set(SIDFilterSetting(cutoff: 1200, resonance: 15, mode: .bandPass)),
                        .move(delta: -30, calls: 4),
                    ],
                    loopStart: 1
                )
            ),
            sequence: SIDStepSequence(steps: [
                SIDStepSequence.Step(waveform: .noise, test: true, pitch: .absolute(midiNote: 84)),
                SIDStepSequence.Step(waveform: .pulse),
            ])
        )
        let model = PaulincheAppModel()
        defer { model.stop() }
        var song = SIDProjectTemplate.song()
        song.instruments[0] = .sid(instrument)
        model.state.song = song

        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("paulinche-sid-editor-qa", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let language = SIDStrings.text("Pulse Table") == "Pulse Table" ? "en" : "de"
        for (name, scheme) in [("light", ColorScheme.light), ("dark", ColorScheme.dark)] {
            let editor = SIDInstrumentEditorView(model: model, index: 0, instrument: instrument)
                .padding()
                .background(Color(nsColor: .windowBackgroundColor))
                .environment(\.colorScheme, scheme)
            let view = NSHostingView(rootView: editor)
            view.appearance = NSAppearance(named: scheme == .dark ? .darkAqua : .aqua)
            view.frame = NSRect(x: 0, y: 0, width: 1100, height: 1500)
            view.layoutSubtreeIfNeeded()
            let image = try XCTUnwrap(view.bitmapImageRepForCachingDisplay(in: view.bounds))
            view.cacheDisplay(in: view.bounds, to: image)
            let data = try XCTUnwrap(image.representation(using: .png, properties: [:]))
            try data.write(to: directory.appendingPathComponent("sid-editor-tables-\(name)-\(language).png"))
        }
    }
}
