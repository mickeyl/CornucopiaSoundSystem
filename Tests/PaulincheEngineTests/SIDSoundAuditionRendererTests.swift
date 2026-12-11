import XCTest
import PaulincheCore
@testable import PaulincheEngine

final class SIDSoundAuditionRendererTests: XCTestCase {
    /// A tune of one instrument on the middle voice, as the kernel plays it.
    private func tune(of instrument: SIDInstrument) -> SIDRegisterCapture {
        let plan: [(note: Int, held: Int, pause: Int)] = [(48, 40, 10), (60, 90, 12), (55, 30, 20)]
        var notes: [SIDReperformance.Note] = []
        var frame = 4
        for entry in plan {
            notes.append(SIDReperformance.Note(
                frame: frame, voice: 1, instrument: 0, midiNote: entry.note, releaseFrame: frame + entry.held
            ))
            frame += entry.held + entry.pause
        }
        return SIDReperformance.capture(
            notes: notes, instruments: [instrument], settings: SIDSongSettings(hardRestart: .off), frames: frame
        )!
    }

    private func importedTune(
        of instrument: SIDInstrument,
        chipModel: SIDChipModel
    ) -> (capture: SIDRegisterCapture, result: SIDSoundImport) {
        let capture = tune(of: instrument)
        return (capture, SIDSoundImport(capture: capture, chipModel: chipModel))
    }

    private func sampleCount(ofCalls calls: Int) -> Int {
        SIDOfflineRenderer.sampleCount(calls: calls, profile: .c64PAL, sampleRate: SIDSoundAuditionRenderer.sampleRate)
    }

    private func swing(_ samples: [Float], call: Int) -> Float {
        let stretch = samples[sampleCount(ofCalls: call)..<sampleCount(ofCalls: call + 1)]
        return (stretch.max() ?? 0) - (stretch.min() ?? 0)
    }

    func testBothSidesOfASoundAreAsLongAsTheExampleAndSound() throws {
        for model in SIDChipModel.allCases {
            for name in ["Saw Lead", "Filter Bass"] {
                let instrument = try XCTUnwrap(SIDFactoryLibrary.instrument(named: name))
                let result = importedTune(of: instrument, chipModel: model).result
                let sound = try XCTUnwrap(result.sounds.first)

                let rendering = try SIDSoundAuditionRenderer.render(sound: sound, settings: result.settings)

                let fitted = try XCTUnwrap(rendering.fitted, "\(name), \(model)")
                XCTAssertEqual(fitted.count, rendering.recorded.count, "\(name), \(model)")
                // The chip's resampler runs a little over the nominal count.
                XCTAssertEqual(
                    Double(rendering.recorded.count),
                    Double(sampleCount(ofCalls: sound.example.frames.count)),
                    accuracy: 50,
                    "\(name), \(model)"
                )
                XCTAssertGreaterThan(swing(rendering.recorded, call: 20), 0.05, "\(name), \(model)")
                XCTAssertGreaterThan(swing(fitted, call: 20), 0.05, "\(name), \(model)")
            }
        }
    }

    func testASoundDoesNotOpenWithTheStepOfTheVolumeRegister() throws {
        let slow = SIDInstrument(name: "Slow", adsr: SIDADSR(attack: 12, decay: 0, sustain: 15, release: 0))

        for model in SIDChipModel.allCases {
            let result = importedTune(of: slow, chipModel: model).result
            let sound = try XCTUnwrap(result.sounds.first)

            let rendering = try SIDSoundAuditionRenderer.render(sound: sound, settings: result.settings)

            let fitted = try XCTUnwrap(rendering.fitted, "\(model)")
            for side in [rendering.recorded, fitted] {
                // The level and not the swing: the resting level comes back
                // slowly, so a lead too short leaves the first call far from
                // zero without much movement inside it.
                let opening = side[..<sampleCount(ofCalls: 1)].map(abs).max() ?? 0
                XCTAssertLessThan(opening, swing(side, call: 30) / 10, "\(model)")
            }
        }
    }

    func testASoundWhoseInstrumentDoesNotCompileHasNoFittedSide() throws {
        let instrument = try XCTUnwrap(SIDFactoryLibrary.instrument(named: "Saw Lead"))
        let result = importedTune(of: instrument, chipModel: .mos6581).result
        var sound = try XCTUnwrap(result.sounds.first)
        sound.instrument.fineTune = SIDInstrument.fineTuneRange.upperBound + 1

        let rendering = try SIDSoundAuditionRenderer.render(sound: sound, settings: result.settings)

        XCTAssertNil(rendering.fitted)
        XCTAssertGreaterThan(swing(rendering.recorded, call: 20), 0.05)
    }

    func testTheTuneAndItsImportRenderEquallyLong() throws {
        let instrument = try XCTUnwrap(SIDFactoryLibrary.instrument(named: "Pulse Bass"))
        let (capture, result) = importedTune(of: instrument, chipModel: .csg8580)

        let rendering = try SIDSoundAuditionRenderer.render(tune: capture, import: result)

        let fitted = try XCTUnwrap(rendering.fitted)
        XCTAssertEqual(fitted.count, rendering.recorded.count)
        XCTAssertEqual(Double(rendering.recorded.count), Double(sampleCount(ofCalls: capture.calls.count)), accuracy: 50)
        // Call 60 lies in the second note of the tune.
        XCTAssertGreaterThan(swing(rendering.recorded, call: 60), 0.05)
        XCTAssertGreaterThan(swing(fitted, call: 60), 0.05)
    }
}
