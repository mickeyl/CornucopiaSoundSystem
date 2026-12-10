import XCTest
@testable import PaulincheCore

final class SIDProjectTemplateTests: XCTestCase {
    func testTheTemplateIsASIDSongThatCompilesClean() throws {
        let song = SIDProjectTemplate.song()

        XCTAssertEqual(song.soundTarget, .commodoreSID)
        XCTAssertEqual(song.channelCount, SIDVoiceLayout.channelCount)
        XCTAssertEqual(song.instruments.count, 6)
        XCTAssertTrue(song.instruments.allSatisfy { if case .sid = $0 { true } else { false } })

        let compilation = SIDProgramCompiler.compile(song: song)
        XCTAssertNotNil(compilation.program)
        XCTAssertEqual(compilation.issues, [])
    }

    func testEveryStarterInstrumentCompilesOnANote() throws {
        var song = SIDProjectTemplate.song()
        for index in song.instruments.indices {
            song.patterns[0].rows[index * 4].cells[index % 3] = PatternCell(note: Note(.c, octave: 3), instrument: index)
            song.patterns[0].rows[index * 4 + 2].cells[index % 3] = PatternCell(note: Note(.g, octave: 5), instrument: index)
        }

        XCTAssertEqual(SIDProgramCompiler.compile(song: song).issues, [])
    }

    // MARK: Note entry per voice

    private func state(selectedInstrument: Int, channel: Int) -> PaulincheAppState {
        var song = SIDProjectTemplate.song()
        song.instruments.append(SIDSongFixture.sample)
        var state = PaulincheAppState(song: song, selectedInstrument: selectedInstrument)
        state.cursor.channel = channel
        return state
    }

    func testAChipInstrumentEntersOnAChipVoiceOnly() {
        var onChip = state(selectedInstrument: 0, channel: 1)
        PaulincheCommandExecutor.execute(.insertNote, payload: .note(Note(.c, octave: 4)), state: &onChip)
        XCTAssertEqual(onChip.song.patterns[0].rows[0].cells[1], PatternCell(note: Note(.c, octave: 4), instrument: 0))

        var onSampleVoice = state(selectedInstrument: 0, channel: 3)
        PaulincheCommandExecutor.execute(.insertNote, payload: .note(Note(.c, octave: 4)), state: &onSampleVoice)
        XCTAssertEqual(onSampleVoice.song.patterns[0].rows[0].cells[3], PatternCell())
        XCTAssertEqual(onSampleVoice.cursor.row, 0)
    }

    func testASampleEntersOnTheSampleVoiceOnly() {
        var onSampleVoice = state(selectedInstrument: 6, channel: 3)
        PaulincheCommandExecutor.execute(.insertNote, payload: .note(Note(.c, octave: 4)), state: &onSampleVoice)
        XCTAssertEqual(onSampleVoice.song.patterns[0].rows[0].cells[3].instrument, 6)

        var onChip = state(selectedInstrument: 6, channel: 0)
        PaulincheCommandExecutor.execute(.insertNote, payload: .note(Note(.c, octave: 4)), state: &onChip)
        XCTAssertEqual(onChip.song.patterns[0].rows[0].cells[0], PatternCell())
    }

    func testEditsDoNotFillInAnInstrumentTheVoiceCannotPlay() {
        var state = state(selectedInstrument: 0, channel: 3)
        state.setCell(PatternCell(note: Note(.c, octave: 4)))

        PaulincheCommandExecutor.execute(.transposeCellSemitones, payload: .integer(1), state: &state)

        XCTAssertNil(state.cell()?.instrument)
        XCTAssertNotNil(state.cell()?.note)
    }

    func testAnOCSSongKeepsItsFreeNoteEntry() {
        var state = PaulincheAppState(
            song: PaulincheSong(instruments: [SIDSongFixture.sample]),
            selectedInstrument: 0
        )
        for channel in 0..<4 {
            state.cursor = TrackerCursor(order: 0, row: 0, channel: channel, field: .note)
            PaulincheCommandExecutor.execute(.insertNote, payload: .note(Note(.c, octave: 4)), state: &state)
            XCTAssertEqual(state.song.patterns[0].rows[0].cells[channel].instrument, 0)
        }
    }

    func testANewSynthInstrumentIsWhatTheTargetSynthesisesWith() {
        var sid = PaulincheAppState(song: SIDProjectTemplate.song())
        PaulincheCommandExecutor.execute(.createSynthInstrument, state: &sid)
        guard case .sid? = sid.song.instruments.last else {
            return XCTFail("expected a SID instrument, got \(String(describing: sid.song.instruments.last))")
        }
        XCTAssertEqual(sid.selectedInstrument, sid.song.instruments.count - 1)
        XCTAssertEqual(SIDProgramCompiler.compile(song: sid.song).errors, [])

        var ocs = PaulincheAppState(song: PaulincheSong())
        PaulincheCommandExecutor.execute(.createSynthInstrument, state: &ocs)
        guard case .wavetable? = ocs.song.instruments.last else {
            return XCTFail("expected a wavetable instrument")
        }
    }
}
