import XCTest
import PaulincheCore
@testable import PaulincheEngine

final class SIDInstrumentPreviewTests: XCTestCase {
    private func swing(_ samples: ArraySlice<Float>) -> Float {
        (samples.max() ?? 0) - (samples.min() ?? 0)
    }

    private func samples(ofCalls calls: Int) -> Int {
        SIDOfflineRenderer.sampleCount(calls: calls, profile: .c64PAL, sampleRate: SIDInstrumentPreview.sampleRate)
    }

    func testTheNoteSoundsWhileItIsHeldAndFadesAfterItsRelease() throws {
        let instrument = SIDInstrument(name: "Short", adsr: SIDADSR(attack: 0, decay: 0, sustain: 15, release: 1))

        for model in SIDChipModel.allCases {
            var settings = SIDSongSettings()
            settings.chipModel = model
            let rendered = try XCTUnwrap(SIDInstrumentPreview.render(instrument: instrument, settings: settings))

            // Held and released part are rounded to samples one by one.
            XCTAssertEqual(Double(rendered.count), Double(samples(ofCalls: SIDInstrumentPreview.calls)), accuracy: 2, "\(model)")
            let held = rendered[samples(ofCalls: 10)..<samples(ofCalls: 12)]
            let faded = rendered[(rendered.count - samples(ofCalls: 2))...]
            XCTAssertGreaterThan(swing(held), 0.05, "\(model)")
            XCTAssertLessThan(swing(faded), swing(held) / 20, "\(model)")
        }
    }

    func testThePictureDoesNotOpenWithTheStepOfTheVolumeRegister() throws {
        let slow = SIDInstrument(name: "Slow", adsr: SIDADSR(attack: 12, decay: 0, sustain: 15, release: 0))
        var settings = SIDSongSettings()
        settings.chipModel = .mos6581

        let rendered = try XCTUnwrap(SIDInstrumentPreview.render(instrument: slow, settings: settings))

        let opening = rendered[..<samples(ofCalls: 1)]
        let later = rendered[samples(ofCalls: 30)..<samples(ofCalls: 31)]
        XCTAssertLessThan(swing(opening), swing(later) / 4)
    }

    func testAnInstrumentThatNeverOpensTheGateStaysSilent() throws {
        let modulator = try XCTUnwrap(SIDFactoryLibrary.entries.map(\.instrument).first { !$0.sequence.opensGate })

        let rendered = try XCTUnwrap(SIDInstrumentPreview.render(instrument: modulator, settings: SIDSongSettings()))

        XCTAssertLessThan(swing(rendered[...]), 0.01)
    }

    func testAClickLouderThanTheNoteDoesNotSetTheLevelOfThePicture() {
        var samples = (0..<11_025).map { 0.05 * Float(sin(Double($0) * 0.15)) }
        for index in 0..<20 {
            samples[index] = 0.2
        }

        let summary = SIDInstrumentPreview.waveformSummary(of: samples, columnCount: 1_024)

        // The note is drawn on the scale of one voice, 0.05 of 0.25.
        XCTAssertEqual(summary.peak, 0.2, accuracy: 0.01)
        XCTAssertGreaterThan(summary.maxima.max() ?? 0, 0.75)
    }

    func testEveryColumnOfAHeldNoteShowsItsWholeSwing() {
        let frequency = 440 * pow(2, Double(SIDInstrumentPreview.note.midiNote - 69) / 12)
        let samples = (0..<11_025).map {
            0.1 * Float(sin(2 * Double.pi * frequency * Double($0) / SIDInstrumentPreview.sampleRate))
        }

        let summary = SIDInstrumentPreview.waveformSummary(of: samples, columnCount: 1_024)

        // The columns at either end reach to one side only.
        let inner = 4..<(summary.maxima.count - 4)
        XCTAssertGreaterThan(summary.maxima[inner].min() ?? 0, 0.36)
        XCTAssertLessThan(summary.minima[inner].max() ?? 0, -0.36)
    }

    func testEveryFactoryInstrumentThatOpensTheGateShowsASound() throws {
        for entry in SIDFactoryLibrary.entries {
            let rendered = try XCTUnwrap(
                SIDInstrumentPreview.render(instrument: entry.instrument, settings: SIDSongSettings()),
                entry.instrument.name
            )
            guard entry.instrument.sequence.opensGate else { continue }
            XCTAssertGreaterThan(swing(rendered[...]), 0.1, entry.instrument.name)
        }
    }
}
