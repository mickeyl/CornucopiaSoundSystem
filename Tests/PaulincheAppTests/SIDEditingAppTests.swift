import PaulincheCore
import XCTest
@testable import PaulincheApp

@MainActor
final class SIDEditingAppTests: XCTestCase {
    private func sidModel() -> PaulincheAppModel {
        let model = PaulincheAppModel()
        model.state.song = SIDProjectTemplate.song()
        return model
    }

    private func sidInstrument(_ model: PaulincheAppModel, at index: Int) throws -> SIDInstrument {
        guard case let .sid(instrument) = model.state.song.instruments[index] else {
            throw XCTSkip("instrument \(index) is not a SID instrument")
        }
        return instrument
    }

    func testTheListPreviewOfASIDInstrumentStartsAndStopsAndSkipsASilentVoice() throws {
        let model = sidModel()
        defer { model.stop() }
        let instrument = try sidInstrument(model, at: 0)

        model.toggleInstrumentPreview(at: 0, looped: false)
        XCTAssertTrue(model.instrumentPreviewState.isPreviewing(instrument.id))
        model.toggleInstrumentPreview(at: 0, looped: false)
        XCTAssertFalse(model.instrumentPreviewState.isPreviewing(instrument.id))

        model.updateSIDInstrument(at: 0) { $0.sequence = SIDStepSequence(steps: [SIDStepSequence.Step(gate: false)]) }
        model.toggleInstrumentPreview(at: 0, looped: false)
        XCTAssertFalse(model.instrumentPreviewState.isPreviewing(instrument.id))
    }

    func testASliderDragOnAnInstrumentIsOneUndoStep() throws {
        let model = sidModel()
        defer { model.stop() }
        let original = try sidInstrument(model, at: 0)

        for attack in 1...5 {
            model.updateSIDInstrument(at: 0, continuous: true) { $0.adsr.attack = attack }
        }
        XCTAssertEqual(try sidInstrument(model, at: 0).adsr.attack, 5)

        model.undo()
        XCTAssertEqual(try sidInstrument(model, at: 0), original)
        XCTAssertFalse(model.canUndo)
    }

    func testDiscreteInstrumentEditsUndoOneByOne() throws {
        let model = sidModel()
        defer { model.stop() }

        model.updateSIDInstrument(at: 0) { $0.filterRouted = true }
        model.updateSIDInstrument(at: 0) { $0.baseWaveform = .sawtooth }
        model.undo()

        let instrument = try sidInstrument(model, at: 0)
        XCTAssertTrue(instrument.filterRouted)
        XCTAssertNotEqual(instrument.baseWaveform, .sawtooth)
    }

    func testAnInstrumentEditNeverLeavesTheSongUncompilable() throws {
        let model = sidModel()
        defer { model.stop() }
        model.updateSIDInstrument(at: 0) {
            $0.pulseTable = .triangle(from: $0.pulseWidth, minimum: 1_000, maximum: 3_000, speed: 8)
        }

        model.updateSIDInstrument(at: 0) { $0.pulseWidth = 4_000 }
        model.updateSIDInstrument(at: 0) { $0.vibrato = SIDVibrato(halfPeriodCalls: 4, step: 4) }
        model.updateSIDInstrument(at: 0) { $0.vibrato?.halfPeriodCalls = 9 }

        let instrument = try sidInstrument(model, at: 0)
        XCTAssertNotNil(instrument.pulseTable)
        XCTAssertEqual(instrument.pulseWidth, 4_000)
        XCTAssertEqual(instrument.vibrato?.halfPeriodCalls, 8)
        XCTAssertEqual(SIDProgramCompiler.compile(song: model.state.song).errors, [])
    }

    func testAnEditWithoutEffectLeavesNoUndoStep() {
        let model = sidModel()
        defer { model.stop() }

        model.updateSIDInstrument(at: 0) { $0.adsr.attack = $0.adsr.attack }
        model.updateSIDInstrument(at: 99) { $0.adsr.attack = 3 }
        model.setSIDSongSettings { $0.masterVolume = 15 }

        XCTAssertFalse(model.canUndo)
    }

    func testChipSettingsChangeUndoAndStayInRange() {
        let model = sidModel()
        defer { model.stop() }

        model.setSIDSongSettings { $0.chipModel = .csg8580 }
        for volume in [12, 9, 40] {
            model.setSIDSongSettings(continuous: true) { $0.masterVolume = volume }
        }
        XCTAssertEqual(model.state.song.sidSettings.chipModel, .csg8580)
        XCTAssertEqual(model.state.song.sidSettings.masterVolume, 15)

        model.setSIDSongSettings(continuous: true) { $0.masterVolume = 4 }
        model.undo()
        XCTAssertEqual(model.state.song.sidSettings.masterVolume, 15)
        XCTAssertEqual(model.state.song.sidSettings.chipModel, .csg8580)
        model.undo()
        XCTAssertEqual(model.state.song.sidSettings.chipModel, .mos6581)
    }

    func testAnOCSSongIgnoresChipSettings() {
        let model = PaulincheAppModel()
        defer { model.stop() }
        model.state.song = PaulincheSong()

        model.setSIDSongSettings { $0.chipModel = .csg8580 }

        XCTAssertEqual(model.state.song.sidSettings, SIDSongSettings())
        XCTAssertFalse(model.canUndo)
    }

    func testTheTargetCheckOfASIDSongShowsItsOwnReportInsteadOfTheOCSOne() throws {
        let model = sidModel()
        defer { model.stop() }

        model.runTargetLabCheck()
        XCTAssertTrue(model.isShowingTargetLabReport)
        XCTAssertNil(model.targetLabReport)
        XCTAssertNotEqual(try XCTUnwrap(model.sidTargetReport).status, .blocked)
        XCTAssertNotNil(model.sidTargetReport?.callCost)
        let passed = model.statusMessage

        model.state.song.patterns[0].rows[0].cells[0] = PatternCell(effect: EffectCommand(code: "7", argument: 0x44))
        model.runTargetLabCheck()
        XCTAssertEqual(model.sidTargetReport?.status, .blocked)
        XCTAssertNil(model.sidTargetReport?.callCost)
        XCTAssertNotEqual(model.statusMessage, passed)

        model.compileOCSPackage()
        XCTAssertNil(model.targetLabCompilationResult)
    }

    func testANewSynthInstrumentInASIDSongIsASIDInstrument() throws {
        let model = sidModel()
        defer { model.stop() }
        let count = model.state.song.instruments.count

        model.createSynthInstrument()

        XCTAssertEqual(model.state.song.instruments.count, count + 1)
        _ = try sidInstrument(model, at: count)
        XCTAssertEqual(SIDProgramCompiler.compile(song: model.state.song).errors, [])
    }
}
