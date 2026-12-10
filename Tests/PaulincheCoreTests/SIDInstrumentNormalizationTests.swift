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
        instrument.vibrato = SIDVibrato(halfPeriodCalls: 8, step: 4)
        instrument.vibrato?.halfPeriodCalls = 7
        instrument.vibrato?.step = 0
        instrument.filterProgram = SIDFilterProgram()
        instrument.filterProgram?.start.cutoff = 5_000
        instrument.filterProgram?.sweep = SIDFilterProgram.Sweep(target: 100, speed: 1)
        instrument.filterProgram?.sweep?.speed = 0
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
        XCTAssertEqual(normalized.vibrato?.halfPeriodCalls, 6)
        XCTAssertEqual(normalized.vibrato?.step, 1)
        XCTAssertEqual(normalized.filterProgram?.start.cutoff, 2_047)
        XCTAssertEqual(normalized.filterProgram?.sweep?.speed, 1)
        XCTAssertEqual(normalized.sequence.steps.map(\.pitch), [
            .relative(semitones: 48),
            .absolute(midiNote: SIDStepSequence.Step.absoluteMIDINoteRange.upperBound),
        ])
        XCTAssertNil(normalized.sequence.loopStart)
        XCTAssertEqual(normalized.sequence.callsPerStep, 16)
    }

    func testSweepBoundsFollowAPulseWidthThatLeftThem() {
        var instrument = SIDInstrument(name: "Sweep", pulseWidth: 2_048)
        instrument.pulseWidthProgram = SIDPulseWidthProgram(minimum: 1_000, maximum: 3_000, speed: 12)

        instrument.pulseWidth = 3_500
        XCTAssertEqual(instrument.normalized().pulseWidthProgram, SIDPulseWidthProgram(minimum: 1_000, maximum: 3_500, speed: 12))

        instrument.pulseWidth = 400
        XCTAssertEqual(instrument.normalized().pulseWidthProgram, SIDPulseWidthProgram(minimum: 400, maximum: 3_000, speed: 12))
        XCTAssertEqual(errors(of: instrument.normalized()), [])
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
