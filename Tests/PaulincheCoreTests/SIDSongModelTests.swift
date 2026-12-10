import XCTest
@testable import PaulincheCore

final class SIDSongModelTests: XCTestCase {
    func testProjectWithoutTargetKeyDecodesAsOCS() throws {
        let data = try JSONEncoder().encode(PaulincheSong(title: "Legacy"))
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])

        XCTAssertNil(json["soundTarget"], "OCS songs must keep their established file shape")
        XCTAssertNil(json["sidSettings"])
        XCTAssertEqual(try JSONDecoder().decode(PaulincheSong.self, from: data).soundTarget, .amigaOCS)
    }

    func testSIDSongHasFourChannelsWhateverWasRequested() {
        let song = PaulincheSong(channelCount: 7, soundTarget: .commodoreSID)

        XCTAssertEqual(song.channelCount, 4)
        XCTAssertEqual(SIDVoiceLayout.voice(forChannel: 0), .chip(0))
        XCTAssertEqual(SIDVoiceLayout.voice(forChannel: 2), .chip(2))
        XCTAssertEqual(SIDVoiceLayout.voice(forChannel: 3), .sample)
        XCTAssertNil(SIDVoiceLayout.voice(forChannel: 4))
    }

    func testSIDSongRoundTripsTargetSettingsAndInstruments() throws {
        let instrument = SIDInstrument(
            name: "Lead",
            adsr: SIDADSR(attack: 1, decay: 4, sustain: 12, release: 6),
            baseWaveform: .pulse,
            pulseWidth: 1_024,
            pulseTable: SIDPulseTable(
                segments: [.move(delta: 24, calls: 10), .set(512), .move(delta: -8, calls: 3)],
                loopStart: 1,
                continuesAcrossNotes: true
            ),
            vibrato: SIDVibrato(delayCalls: 12, halfPeriodCalls: 6, step: 16),
            filterRouted: true,
            filterProgram: SIDFilterProgram(
                start: SIDFilterSetting(cutoff: 300, resonance: 9, mode: [.lowPass, .bandPass]),
                table: SIDFilterTable(segments: [
                    .move(delta: 30, calls: 50),
                    .set(SIDFilterSetting(cutoff: 900, resonance: 2, mode: .highPass)),
                ])
            ),
            sequence: SIDStepSequence(
                steps: [
                    SIDStepSequence.Step(waveform: .noise, test: true, pitch: .absolute(midiNote: 96)),
                    SIDStepSequence.Step(pitch: .relative(semitones: 12)),
                    SIDStepSequence.Step(sync: true),
                ],
                loopStart: 1,
                callsPerStep: 2
            )
        )
        let song = PaulincheSong(
            title: "SID",
            instruments: [.sid(instrument)],
            soundTarget: .commodoreSID,
            sidSettings: SIDSongSettings(chipModel: .csg8580, masterVolume: 12, hardRestart: .off)
        )

        let decoded = try JSONDecoder().decode(PaulincheSong.self, from: JSONEncoder().encode(song))

        XCTAssertEqual(decoded, song)
        XCTAssertEqual(decoded.soundTarget, .commodoreSID)
        XCTAssertEqual(decoded.sidSettings.chipModel, .csg8580)
        XCTAssertEqual(decoded.instruments, [.sid(instrument)])
    }

    func testModelInitializersClampToChipRanges() {
        XCTAssertEqual(SIDSongSettings(masterVolume: 99).masterVolume, 15)
        XCTAssertEqual(SIDADSR(attack: -3, decay: 40, sustain: 16, release: 15), SIDADSR(attack: 0, decay: 15, sustain: 15, release: 15))
        XCTAssertEqual(SIDInstrument(name: "x", pulseWidth: 9_000).pulseWidth, 4_095)
        XCTAssertEqual(SIDFilterSetting(cutoff: 5_000, resonance: -1).cutoff, 2_047)
        XCTAssertEqual(SIDWaveformMask(rawValue: 0xff), .all)
        XCTAssertEqual(SIDVibrato(halfPeriodCalls: 7, step: 0), SIDVibrato(halfPeriodCalls: 6, step: 1))


        XCTAssertEqual(SIDPulseTable(segments: [.move(delta: 9_000, calls: 0)]).segments, [.move(delta: 4_095, calls: 1)])
        XCTAssertEqual(SIDPulseTable(segments: []).segments.count, 1)
        XCTAssertEqual(SIDPulseTable(segments: Array(repeating: .set(1), count: 80)).segments.count, 64)
        XCTAssertNil(SIDFilterTable(segments: [.move(delta: 1, calls: 1)], loopStart: 3).loopStart)
    }

    func testStepSequenceIsBoundedAndNeverEmpty() {
        XCTAssertEqual(SIDStepSequence(steps: []).steps.count, 1)
        XCTAssertEqual(SIDStepSequence(steps: Array(repeating: .init(), count: 80)).steps.count, 32)
        XCTAssertNil(SIDStepSequence(steps: [.init()], loopStart: 4).loopStart)
        XCTAssertEqual(SIDStepSequence(callsPerStep: 100).callsPerStep, 16)
    }

    func testADSRPacksIntoRegisterBytes() {
        let adsr = SIDADSR(attack: 2, decay: 9, sustain: 10, release: 8)

        XCTAssertEqual(adsr.attackDecayByte, 0x29)
        XCTAssertEqual(adsr.sustainReleaseByte, 0xa8)
    }

    func testCommandsKeepInstrumentsOfAnotherTargetOutOfASong() {
        let sample = Instrument.sample(SampleInstrument(
            name: "Kick",
            metadata: SampleMetadata(frameCount: 2, sampleRate: 8_000, channelCount: 1),
            frames: [0.5, -0.5]
        ))
        let wavetable = Instrument.wavetable(WavetableEditor.generatedInstrument(name: "Pulse", waveform: .pulse))
        let sid = Instrument.sid(SIDInstrument(name: "Lead"))

        var sidState = PaulincheAppState(song: PaulincheSong(soundTarget: .commodoreSID))
        // A new synth in a SID song is a SID instrument, never a wavetable.
        PaulincheCommandExecutor.execute(.createSynthInstrument, state: &sidState)
        PaulincheCommandExecutor.execute(.importSampleInstruments, payload: .instruments([wavetable, sid, sample]), state: &sidState)
        XCTAssertEqual(Array(sidState.song.instruments.dropFirst()), [sid, sample])
        XCTAssertTrue(sidState.song.instruments.allSatisfy(SoundTarget.commodoreSID.accepts))
        XCTAssertEqual(sidState.song.instruments.count, 3)

        var ocsState = PaulincheAppState(song: PaulincheSong())
        PaulincheCommandExecutor.execute(.importSampleInstruments, payload: .instruments([wavetable, sid, sample]), state: &ocsState)
        XCTAssertEqual(ocsState.song.instruments, [wavetable, sample])
    }

    func testSIDChannelsAcceptOnlyTheirOwnInstrumentKind() {
        let sample = Instrument.sample(SampleInstrument(
            name: "Kick",
            metadata: SampleMetadata(frameCount: 0, sampleRate: 8_000, channelCount: 1)
        ))
        let sid = Instrument.sid(SIDInstrument(name: "Lead"))

        XCTAssertTrue(SIDVoiceLayout.accepts(sid, onChannel: 0))
        XCTAssertFalse(SIDVoiceLayout.accepts(sample, onChannel: 2))
        XCTAssertTrue(SIDVoiceLayout.accepts(sample, onChannel: 3))
        XCTAssertFalse(SIDVoiceLayout.accepts(sid, onChannel: 3))
    }

    func testOCSTargetLabRejectsSIDSong() {
        let song = PaulincheSong(instruments: [.sid(SIDInstrument(name: "Lead"))], soundTarget: .commodoreSID)

        let result = TargetLabCompiler.compileWithAutoFixes(song: song)

        XCTAssertEqual(result.report.status, .fail)
        XCTAssertNil(result.package)
        XCTAssertTrue(result.report.findings.contains { $0.subject == "Sound target" && $0.severity == .error })
    }

    func testOCSReferencePlayerYieldsNoTraceForSIDSong() {
        var song = PaulincheSong(instruments: [.sid(SIDInstrument(name: "Lead"))], soundTarget: .commodoreSID)
        song.patterns[0].rows[0].cells[0] = PatternCell(note: Note(.c, octave: 4), instrument: 0)

        XCTAssertTrue(OCSPlaybackReferencePlayer.traceOnePass(song: song).ticks.isEmpty)
    }
}
