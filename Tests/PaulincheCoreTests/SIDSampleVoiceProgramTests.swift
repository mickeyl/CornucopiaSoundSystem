import XCTest
@testable import PaulincheCore

/// What the compiler and the player kernel make of the sample voice's cells.
final class SIDSampleVoiceProgramTests: XCTestCase {
    private let sampleVoice = SIDVoiceLayout.sampleVoiceChannel
    private let root = Note(.c, octave: 4)

    private func song(_ cells: [(row: Int, cell: PatternCell)], sample: Instrument = SIDSongFixture.sample, speed: Int = 4) -> PaulincheSong {
        var song = SIDSongFixture.song(instruments: [.sid(SIDInstrument(name: "Lead")), sample], speed: speed)
        for (row, cell) in cells {
            song.patterns[0].rows[row].cells[sampleVoice] = cell
        }
        return song
    }

    private func commands(_ song: PaulincheSong, calls: Int) throws -> [SIDSampleCommand] {
        let program = try XCTUnwrap(SIDProgramCompiler.compile(song: song).program)
        return SIDPlaybackReferencePlayer.trace(program: program, calls: calls).calls.map(\.transport.sampleCommand)
    }

    private func cut(_ call: UInt8) -> EffectCommand {
        EffectCommand(code: "E", argument: 0xc0 | call)
    }

    func testSamplesArePackedIntoTheProgram() throws {
        let program = try XCTUnwrap(SIDProgramCompiler.compile(song: song([])).program)

        let sample = try XCTUnwrap(program.samples.first)
        XCTAssertEqual(sample.sourceInstrumentIndex, 1)
        XCTAssertEqual(sample.rootMIDINote, UInt8(root.midiNote))
        XCTAssertEqual(sample.valueCount, 4)
        XCTAssertNil(sample.loopStartByte)
        XCTAssertEqual((0..<4).map(sample.value(at:)), [sample.data[0] >> 4, sample.data[0] & 0x0f, sample.data[1] >> 4, sample.data[1] & 0x0f])
    }

    func testANoteBeyondTheVoicesRangeIsAnError() {
        let above = song([(0, PatternCell(note: Note(midiNote: root.midiNote + 3), instrument: 1))])
        let top = song([(0, PatternCell(note: Note(midiNote: root.midiNote + 2), instrument: 1))])
        let below = song([(0, PatternCell(note: Note(midiNote: root.midiNote - 37), instrument: 1))])

        XCTAssertEqual(SIDProgramCompiler.compile(song: above).errors.map(\.kind), [.sampleNoteOutOfRange(midiNote: root.midiNote + 3)])
        XCTAssertNotNil(SIDProgramCompiler.compile(song: top).program)
        XCTAssertEqual(SIDProgramCompiler.compile(song: below).errors.map(\.kind), [.sampleNoteOutOfRange(midiNote: root.midiNote - 37)])
    }

    func testPartsOfASampleTheVoiceCannotPlayAreWarnedAbout() throws {
        guard case var .sample(instrument) = SIDSongFixture.sample else { return XCTFail("the fixture holds a sample") }
        instrument.volumeEnvelope = SampleVolumeEnvelope(points: [SampleVolumeEnvelopePoint(tick: 0, value: 64)])
        instrument.variance = InstrumentVariance(pitchCents: 20)

        let compilation = SIDProgramCompiler.compile(song: song([], sample: .sample(instrument)))

        XCTAssertNotNil(compilation.program)
        XCTAssertEqual(compilation.warnings.map(\.kind), [
            .sampleFeatureIgnored(instrumentIndex: 1, feature: .volumeEnvelope),
            .sampleFeatureIgnored(instrumentIndex: 1, feature: .variance),
        ])
    }

    func testTheNoteCutIsTheOnlyVoiceEffectOfTheSampleVoice() {
        let withCut = song([(0, PatternCell(note: root, instrument: 1, effect: cut(2)))])
        let withDelay = song([(0, PatternCell(note: root, instrument: 1, effect: EffectCommand(code: "E", argument: 0xd2)))])

        XCTAssertEqual(SIDProgramCompiler.compile(song: withCut).issues, [])
        XCTAssertEqual(SIDProgramCompiler.compile(song: withDelay).errors.map(\.kind), [.unsupportedEffect(code: "E", argument: 2)])
    }

    func testACutStopsTheSampleOnItsCallOfTheRow() throws {
        let commands = try commands(song([(0, PatternCell(note: root, instrument: 1, effect: cut(2)))]), calls: 8)

        XCTAssertEqual(commands, [.start(sample: 0, midiNote: 60), .none, .stop, .none, .none, .none, .none, .none])
    }

    func testACutOnTheFirstCallKeepsTheSampleFromStarting() throws {
        let commands = try commands(song([(0, PatternCell(note: root, instrument: 1, effect: cut(0)))]), calls: 4)

        XCTAssertEqual(commands, [.stop, .none, .none, .none])
    }

    func testACutBehindTheRowsLastCallNeverComes() throws {
        let commands = try commands(song([(0, PatternCell(note: root, instrument: 1, effect: cut(9)))]), calls: 8)

        XCTAssertEqual(commands.filter { $0 == .stop }, [])
    }

    func testANoteOffInTheNotesOwnCellWins() throws {
        let noteOff = EffectCommand(code: EffectCommand.nativeNoteOffCode)
        let commands = try commands(song([(0, PatternCell(note: root, instrument: 1, effect: noteOff))]), calls: 2)

        XCTAssertEqual(commands, [.stop, .none])
    }
}
