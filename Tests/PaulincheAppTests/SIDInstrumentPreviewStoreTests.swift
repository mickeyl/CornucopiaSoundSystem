import AppKit
import PaulincheCore
import SwiftUI
import XCTest
@testable import PaulincheApp

@MainActor
final class SIDInstrumentPreviewStoreTests: XCTestCase {
    private func request(_ instrument: SIDInstrument) -> SIDInstrumentPreviewStore.Request {
        SIDInstrumentPreviewStore.Request(instrument: instrument, settings: SIDSongSettings())
    }

    func testAPictureArrivesForAnInstrumentAndFollowsItsSound() async throws {
        let store = SIDInstrumentPreviewStore()
        var instrument = try XCTUnwrap(SIDFactoryLibrary.instrument(named: "Saw Lead"))
        XCTAssertNil(store.summary(forInstrument: instrument.id))

        await store.update(request(instrument))
        let first = try XCTUnwrap(store.summary(forInstrument: instrument.id))
        XCTAssertGreaterThan(first.peak, 0.05)

        instrument.baseWaveform = .triangle
        await store.update(request(instrument))
        XCTAssertNotEqual(store.summary(forInstrument: instrument.id), first)
    }

    func testANameIsNoReasonForANewPicture() throws {
        var instrument = try XCTUnwrap(SIDFactoryLibrary.instrument(named: "Saw Lead"))
        let before = request(instrument)

        instrument.name = "Another Name"
        instrument.color = nil

        XCTAssertEqual(request(instrument), before)
    }

    func testThePictureOfADeletedInstrumentIsForgotten() async throws {
        let store = SIDInstrumentPreviewStore()
        let kept = try XCTUnwrap(SIDFactoryLibrary.instrument(named: "Saw Lead"))
        let deleted = try XCTUnwrap(SIDFactoryLibrary.instrument(named: "Deep Kick"))
        await store.update(request(kept))
        await store.update(request(deleted))

        store.keep(only: [kept.id])

        XCTAssertNotNil(store.summary(forInstrument: kept.id))
        XCTAssertNil(store.summary(forInstrument: deleted.id))
    }

    /// Writes the pictures of all factory instruments as images, for a look
    /// at what the list shows without clicking through the app.
    func testRenderThePicturesOfTheFactoryInstrumentsInBothAppearances() async throws {
        let store = SIDInstrumentPreviewStore()
        let instruments = SIDFactoryLibrary.entries.map(\.instrument)
        for instrument in instruments {
            await store.update(request(instrument))
        }

        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("paulinche-sid-preview-qa", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let columns = Array(repeating: GridItem(.fixed(250), spacing: 16), count: 4)
        for (name, scheme) in [("light", ColorScheme.light), ("dark", ColorScheme.dark)] {
            let sheet = LazyVGrid(columns: columns, spacing: 10) {
                ForEach(Array(instruments.enumerated()), id: \.offset) { index, instrument in
                    AuditionableWaveformView(
                        name: instrument.name,
                        title: instrument.name,
                        subtitle: SIDInstrumentSummary.label(for: instrument),
                        summary: store.summary(forInstrument: instrument.id) ?? WaveformSummary(frames: []),
                        playheadProgress: index == 0 ? 0.4 : nil,
                        isPreviewing: index == 0,
                        isPreviewingLooped: false,
                        supportsOneShot: instrument.sequence.opensGate,
                        supportsLooped: false,
                        preview: { _ in }
                    )
                }
            }
            .padding()
            .background(Color(nsColor: .windowBackgroundColor))
            .environment(\.colorScheme, scheme)
            let view = NSHostingView(rootView: sheet)
            view.appearance = NSAppearance(named: scheme == .dark ? .darkAqua : .aqua)
            view.frame = NSRect(x: 0, y: 0, width: 1100, height: 1150)
            view.layoutSubtreeIfNeeded()
            let image = try XCTUnwrap(view.bitmapImageRepForCachingDisplay(in: view.bounds))
            view.cacheDisplay(in: view.bounds, to: image)
            let data = try XCTUnwrap(image.representation(using: .png, properties: [:]))
            try data.write(to: directory.appendingPathComponent("sid-previews-\(name).png"))
        }
    }
}
