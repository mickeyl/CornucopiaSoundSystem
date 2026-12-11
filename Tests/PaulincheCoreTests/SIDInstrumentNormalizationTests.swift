import XCTest
@testable import PaulincheCore

final class SIDInstrumentNormalizationTests: XCTestCase {
    private func errors(of instrument: SIDInstrument) -> [SIDCompileIssue] {
        var song = SIDProjectTemplate.song()
        song.instruments = [.sid(instrument)]
        // Low enough that a step 48 semitones up still fits the frequency table.
        song.patterns[0].rows[0].cells[0] = PatternCell(note: Note(.c, octave: 2), instrument: 0)
        return SIDProgramCompiler.compile(song: song).errors
    }

    func testEveryFieldReturnsToItsRange() {
        var instrument = SIDInstrument(name: "Wild")
        instrument.adsr.attack = 99
        instrument.adsr.release = -3
        instrument.pulseWidth = 9_000
        instrument.fineTune = -700
        instrument.vibrato = SIDVibrato(halfPeriodCalls: 8, step: 4)
        instrument.vibrato?.halfPeriodCalls = 7
        instrument.vibrato?.step = 0
        instrument.filterProgram = SIDFilterProgram()
        instrument.filterProgram?.start.cutoff = 5_000
        var wideOpen = SIDFilterSetting()
        wideOpen.cutoff = 9_000
        instrument.filterProgram?.table = SIDFilterTable(segments: [.move(delta: -10, calls: 5)])
        instrument.filterProgram?.table?.segments = [.move(delta: -9_000, calls: 0), .set(wideOpen)]
        instrument.filterProgram?.table?.loopStart = 7
        instrument.pulseTable = SIDPulseTable(segments: [.move(delta: 8, calls: 4)])
        instrument.pulseTable?.segments = [.set(-5), .move(delta: 70_000, calls: 900)]
        instrument.sequence.steps = [
            SIDStepSequence.Step(pitch: .relative(semitones: 90)),
            SIDStepSequence.Step(pitch: .absolute(midiNote: 200)),
        ]
        instrument.sequence.loopStart = 5
        instrument.sequence.callsPerStep = 40
        XCTAssertFalse(errors(of: instrument).isEmpty)

        let normalized = instrument.normalized()

        XCTAssertEqual(errors(of: normalized), [])
        XCTAssertEqual(normalized.adsr.attack, 15)
        XCTAssertEqual(normalized.adsr.release, 0)
        XCTAssertEqual(normalized.pulseWidth, 4_095)
        XCTAssertEqual(normalized.fineTune, SIDInstrument.fineTuneRange.lowerBound)
        XCTAssertEqual(normalized.vibrato?.halfPeriodCalls, 6)
        XCTAssertEqual(normalized.vibrato?.step, 1)
        XCTAssertEqual(normalized.filterProgram?.start.cutoff, 2_047)
        XCTAssertEqual(normalized.filterProgram?.table?.segments, [
            .move(delta: -2_047, calls: 1),
            .set(SIDFilterSetting(cutoff: 2_047)),
        ])
        XCTAssertNil(normalized.filterProgram?.table?.loopStart)
        XCTAssertEqual(normalized.pulseTable?.segments, [.set(0), .move(delta: 4_095, calls: 255)])
        XCTAssertEqual(normalized.sequence.steps.map(\.pitch), [
            .relative(semitones: 48),
            .absolute(midiNote: SIDStepSequence.Step.absoluteMIDINoteRange.upperBound),
        ])
        XCTAssertNil(normalized.sequence.loopStart)
        XCTAssertEqual(normalized.sequence.callsPerStep, 16)
    }

    func testAnInstrumentStoredBeforeTheFineTuneIsUntuned() throws {
        let encoded = try JSONEncoder().encode(SIDInstrument(name: "Tuned", fineTune: 48))
        var object = try XCTUnwrap(JSONSerialization.jsonObject(with: encoded) as? [String: Any])
        XCTAssertEqual(object["fineTune"] as? Int, 48)
        XCTAssertEqual(try JSONDecoder().decode(SIDInstrument.self, from: encoded).fineTune, 48)

        object["fineTune"] = nil
        let older = try JSONSerialization.data(withJSONObject: object)
        XCTAssertEqual(try JSONDecoder().decode(SIDInstrument.self, from: older).fineTune, 0)
    }

    func testAFactoryInstrumentStaysAsItIs() {
        for entry in SIDFactoryLibrary.entries {
            XCTAssertEqual(entry.instrument.normalized(), entry.instrument, entry.instrument.name)
        }
    }

    func testAValidInstrumentStaysAsItIs() {
        for instrument in SIDProjectTemplate.starterInstruments() {
            XCTAssertEqual(instrument.normalized(), instrument)
        }
    }

    func testSongSettingsReturnToTheirRange() {
        var settings = SIDSongSettings()
        settings.masterVolume = 40
        settings.idleFilter.resonance = -2

        XCTAssertEqual(settings.normalized().masterVolume, 15)
        XCTAssertEqual(settings.normalized().idleFilter.resonance, 0)
    }

    func testNominalEnvelopeTimesFollowTheDataSheet() {
        XCTAssertEqual(SIDADSR.nominalAttackSeconds(rate: 0), 0.002)
        XCTAssertEqual(SIDADSR.nominalAttackSeconds(rate: 15), 8)
        XCTAssertEqual(SIDADSR.nominalDecayReleaseSeconds(rate: 9), 0.75)
    }
}
