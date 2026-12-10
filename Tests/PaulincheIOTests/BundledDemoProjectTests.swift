import Foundation
import PaulincheCore
import PaulincheIO
import XCTest

final class BundledDemoProjectTests: XCTestCase {
    func testVectorFlightBundleContainsTheApprovedStudyAndAllSounds() throws {
        let song = try BundledDemoProject.vectorFlight.loadSong()
        let packageRoot = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let approvedStudy = try Data(contentsOf: packageRoot.appendingPathComponent(
            "Studies/VectorFlight/Vector Flight.paulinche"
        ))

        XCTAssertEqual(try PaulincheProjectCodec.encode(song), approvedStudy)
        XCTAssertEqual(song.title, "Vector Flight - Four-Voice OCS Study")
        XCTAssertEqual(song.channelCount, 4)
        XCTAssertEqual(song.orders.count, 6)
        XCTAssertEqual(song.patterns.reduce(0) { $0 + $1.rows.count }, 384)
        XCTAssertEqual(song.speed, 5)
        XCTAssertEqual(song.instruments.count, 9)
        let synths = song.instruments.compactMap { instrument -> WavetableInstrument? in
            guard case let .wavetable(synth) = instrument else { return nil }
            return synth
        }
        XCTAssertEqual(synths.count, 9)
        XCTAssertEqual(synths[1].synthProgram.timbreClock, .note)
        XCTAssertTrue(synths[1].timbre.filter.isEnabled)
        XCTAssertTrue(synths[1].timbre.ringMod.isEnabled)
        XCTAssertEqual(synths[1].synthProgram.timbreSweep.loopMode, .pingPong)
        XCTAssertFalse(synths[1].synthProgram.timbreSweep.isEnabled)
        XCTAssertEqual(song.bankModulations.count, 1)
        XCTAssertEqual(song.bankModulations[0].instrumentID, synths[1].id)
        XCTAssertEqual(song.bankModulations[0].points[1].tick, 240)
        let attacks = synths.compactMap(\.attack)
        XCTAssertEqual(attacks.count, 2)
        XCTAssertTrue(attacks.allSatisfy { !$0.frames.isEmpty })
    }

    func testOpeningDemoResetsTransportSelectionsAndKeepsTheBundleReusable() throws {
        let song = try BundledDemoProject.vectorFlight.loadSong()
        var state = PaulincheAppState()
        state.cursor.row = 17
        state.playback.isPlaying = true
        state.playback.isRecording = true
        state.playback.mutedChannels = [0, 1]
        state.playback.soloedChannels = [2]
        state.selectedPatternColumn = PatternColumnSelection(channel: 2, field: .volume)

        PaulincheCommandExecutor.execute(.openDemoProject, payload: .demoSong(song), state: &state)

        XCTAssertEqual(state, PaulincheAppState(song: song, selectedInstrument: 0))
        state.song.title = "My variation"
        XCTAssertEqual(try BundledDemoProject.vectorFlight.loadSong(), song)
        XCTAssertEqual(try PaulincheProjectCodec.decode(PaulincheProjectCodec.encode(state.song)), state.song)
    }

    func testGlassTidePlaysEveryVoiceFromWindowBanks() throws {
        let song = try BundledDemoProject.glassTide.loadSong()
        let synths = song.instruments.compactMap { instrument -> WavetableInstrument? in
            guard case let .wavetable(synth) = instrument else { return nil }
            return synth
        }

        XCTAssertEqual(synths.count, song.instruments.count)
        XCTAssertTrue(synths.allSatisfy { $0.windowBank != nil })
        XCTAssertTrue(synths.contains { $0.frameCount > WavetableInstrument.maxFrameCount })
        let arp = try XCTUnwrap(synths.first { $0.name == "Glass Arp" })
        let layout = OCSWavetableAdapter.layout(for: arp, maximumEffectiveSampleRate: nil, profile: .amiga500OCSPAL512K)
        XCTAssertNotNil(layout.frameOffsets, "overlapping arp windows ship as one shared span")
        XCTAssertFalse(TargetLabAnalyzer.analyze(song: song, profile: .amiga500OCSPAL512K).findings.contains { $0.severity == .error })
    }

    func testTiedLinesContrastsRetriggersWithTies() throws {
        let song = try BundledDemoProject.tiedLines.loadSong()
        func cells(_ order: Int, channel: Int) -> [PatternCell] {
            let pattern = song.patterns.first { $0.id == song.orders[order].patternID }!
            return pattern.rows.map { $0.cells[channel] }.filter { $0.note != nil }
        }

        XCTAssertTrue(cells(0, channel: 0).allSatisfy { $0.effect == nil }, "the opening line retriggers every note")
        XCTAssertEqual(cells(1, channel: 0).filter { $0.effect?.isLegato == true }.count, 63, "only the first note of the pattern retriggers")
        XCTAssertTrue(cells(2, channel: 1).contains { $0.effect?.code == EffectCommand.preciseTonePortamentoCode })
        XCTAssertTrue(cells(2, channel: 2).dropFirst().allSatisfy { $0.effect?.isLegato == true })
        XCTAssertFalse(TargetLabAnalyzer.analyze(song: song, profile: .amiga500OCSPAL512K).findings.contains { $0.severity == .error })
    }

    func testDemoProjectsAreGroupedByTheirSoundTarget() throws {
        XCTAssertEqual(BundledDemoProject.projects(for: .amigaOCS), [.vectorFlight, .glassTide, .tiedLines])
        XCTAssertEqual(BundledDemoProject.projects(for: .commodoreSID), [.pulseRunner, .glidePath, .ringStation, .digiBreak])
        for demo in BundledDemoProject.allCases {
            XCTAssertEqual(try demo.loadSong().soundTarget, demo.soundTarget, demo.rawValue)
        }
    }

    func testSIDDemosCompileWithoutAnyIssue() throws {
        for demo in BundledDemoProject.projects(for: .commodoreSID) {
            let compilation = SIDProgramCompiler.compile(song: try demo.loadSong())
            XCTAssertNotNil(compilation.program, demo.rawValue)
            XCTAssertTrue(compilation.issues.isEmpty, "\(demo.rawValue): \(compilation.issues)")
        }
    }

    func testPulseRunnerShowsTheClassicInstrumentMoves() throws {
        let song = try BundledDemoProject.pulseRunner.loadSong()
        let instruments = sidInstruments(of: song)

        XCTAssertEqual(song.sidSettings.chipModel, .mos6581)
        XCTAssertTrue(instruments.contains { $0.pulseWidthProgram != nil && ($0.vibrato?.delayCalls ?? 0) > 0 })
        XCTAssertTrue(instruments.contains { $0.filterRouted && $0.filterProgram?.sweep != nil })
        XCTAssertTrue(instruments.contains { $0.sequence.loopStart != nil && $0.sequence.steps.count == 4 }, "chords are looping step sequences")
        let onThirdVoice = Set(cells(of: song, order: 1, channel: 2).compactMap(\.instrument).map { instruments[$0].name })
        XCTAssertTrue(onThirdVoice.isSuperset(of: ["Kick", "Snare", "Minor Chord", "Major Chord"]), "one voice is drum kit and chord player")
        XCTAssertTrue(song.patterns.allSatisfy { pattern in pattern.rows.allSatisfy { row in row.cells.allSatisfy { $0.effect == nil } } })
    }

    func testGlidePathPlaysItsThemeThroughTheEffectColumn() throws {
        let song = try BundledDemoProject.glidePath.loadSong()
        func effects(order: Int, channel: Int) -> Set<String> {
            Set(cells(of: song, order: order, channel: channel).compactMap(\.effect).map { effect in
                effect.code == "E" ? "E\(String(effect.argument >> 4, radix: 16, uppercase: true))" : effect.code
            })
        }

        XCTAssertEqual(song.sidSettings.chipModel, .csg8580)
        XCTAssertEqual(song.groove, [7, 5])
        XCTAssertEqual(effects(order: 0, channel: 0), [], "the theme is first heard plain")
        XCTAssertEqual(effects(order: 1, channel: 0), ["3", "4"])
        XCTAssertEqual(effects(order: 2, channel: 0), [EffectCommand.legatoCode, "EC", "ED", "4", "2"])
        XCTAssertEqual(effects(order: 3, channel: 0), ["3", "4", "2"])
        XCTAssertEqual(effects(order: 1, channel: 1), ["0", "ED"])
        XCTAssertEqual(effects(order: 2, channel: 2), ["3", "2"])
        let theme = cells(of: song, order: 0, channel: 0).compactMap(\.note)
        XCTAssertEqual(cells(of: song, order: 1, channel: 0).compactMap(\.note), theme, "the glided pattern plays the same notes")
    }

    func testRingStationModulatesTheSecondVoiceAndSteersTheSong() throws {
        let song = try BundledDemoProject.ringStation.loadSong()
        let instruments = sidInstruments(of: song)
        let bell = try XCTUnwrap(instruments.firstIndex { $0.sequence.steps.contains(where: \.ring) })
        let sync = try XCTUnwrap(instruments.firstIndex { $0.sequence.steps.contains(where: \.sync) })

        // Ring and sync take the oscillator of the voice before.
        XCTAssertTrue(cells(of: song, order: 1, channel: 1).compactMap(\.instrument).allSatisfy { $0 == bell })
        XCTAssertEqual(cells(of: song, order: 2, channel: 1).compactMap(\.instrument), [sync])
        XCTAssertEqual(instruments[sync].filterProgram?.start.mode, .bandPass)
        XCTAssertEqual(song.orders.map(\.repeatCount), [1, 2, 1, 1, 1])
        let flow = cells(of: song, order: 4, channel: SIDVoiceLayout.sampleVoiceChannel).compactMap(\.effect)
        XCTAssertEqual(flow.map(\.code), ["F", "F", "F", "B"])
        XCTAssertEqual(flow.last?.argument, 1, "the intro plays once")

        let program = try XCTUnwrap(SIDProgramCompiler.compile(song: song).program)
        let rows = 32 + 2 * 64 + 64 + 64 + 32
        let slowedCalls = 4 * 1 + 2 * 3 + 2 * 5
        XCTAssertEqual(SIDPlaybackReferencePlayer.traceOnePass(program: program).calls.count, rows * song.speed + slowedCalls)
    }

    func testDigiBreakPlaysSamplesOnTheFourthVoice() throws {
        let song = try BundledDemoProject.digiBreak.loadSong()
        let program = try XCTUnwrap(SIDProgramCompiler.compile(song: song).program)
        let voice = SIDVoiceLayout.sampleVoiceChannel
        func sampleNames(order: Int) -> Set<String> {
            Set(cells(of: song, order: order, channel: voice).compactMap(\.instrument).map { song.instruments[$0].name })
        }

        XCTAssertEqual(song.sidSettings.chipModel, .mos6581, "the volume register is loud on this chip only")
        XCTAssertEqual(program.samples.count, 4)
        XCTAssertEqual(program.samples.filter { $0.loopStartByte != nil }.count, 1, "the choir loops")
        XCTAssertEqual(sampleNames(order: 0), ["Digi Kick", "Digi Snare", "Digi Hat"])
        XCTAssertEqual(sampleNames(order: 3), ["Digi Choir"])
        XCTAssertTrue(cells(of: song, order: 0, channel: 0).prefix(32).allSatisfy { $0 == PatternCell() }, "the kit starts alone")

        let choir = cells(of: song, order: 3, channel: voice)
        XCTAssertTrue(choir.contains { $0.effect == .noteCut(tick: 3) })
        XCTAssertTrue(choir.contains { $0.effect?.isNativeNoteOff == true })
        let root = try XCTUnwrap(song.instruments.compactMap { instrument -> Int? in
            guard case let .sample(sample) = instrument, sample.loop != nil else { return nil }
            return sample.rootNote.midiNote
        }.first)
        let range = SIDSampleVoice.noteRange(rootMIDINote: root)
        XCTAssertTrue(choir.compactMap(\.note?.midiNote).allSatisfy(range.contains))
    }

    private func sidInstruments(of song: PaulincheSong) -> [SIDInstrument] {
        song.instruments.compactMap { instrument -> SIDInstrument? in
            guard case let .sid(sid) = instrument else { return nil }
            return sid
        }
    }

    private func cells(of song: PaulincheSong, order: Int, channel: Int) -> [PatternCell] {
        let pattern = song.patterns.first { $0.id == song.orders[order].patternID }!
        return pattern.rows.map { $0.cells[channel] }
    }
}
