import Foundation
import PaulincheCore
import XCTest
@testable import PaulincheIO

final class OCSTestProjectExporterTests: XCTestCase {
    func testSequenceOnlyInstrumentExportsEveryTickAndRejectsOversizedCombinations() throws {
        var wave = WavetableInstrument(name: "Sequence", frameCount: 1, frameSize: 32)
        wave.synthProgram.stepSequence = .init(isEnabled: true, ticksPerStep: 3, loopStart: 1,
            steps: [.init(id: 0), .init(id: 1, pitch: 12, volume: 32), .init(id: 2, pitch: 7, volume: 0)])
        let song = makeSong(instrument: .wavetable(wave), note: Note(.c, octave: 3))
        let output = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: output) }
        let compiled = TargetLabCompiler.compileWithAutoFixes(song: song, profile: .amiga500OCSPAL512K)
        _ = try OCSTestProjectExporter.export(compiled, to: output)
        let data = try String(contentsOf: output.appendingPathComponent("asm/song_data.i"), encoding: .utf8)
        XCTAssertTrue(data.contains("Paulinche_WaveMacro_0:"))
        XCTAssertTrue(data.contains("dc.w    9,3,16,1"))
        XCTAssertTrue(data.contains("128,32"))
        XCTAssertFalse(OCSTestProjectExporter.usesMacroTickHold(song: song))

        wave.synthProgram.vibrato = .init(isEnabled: true, rate: 0.13, depthSemitones: 0.2)
        wave.synthProgram.stepSequence = .init(isEnabled: true, ticksPerStep: 7,
            steps: (0..<31).map { .init(id: $0, pitch: $0 % 12) })
        let tooLong = TargetLabCompiler.compileWithAutoFixes(song:
            makeSong(instrument: .wavetable(wave), note: Note(.c, octave: 2)), profile: .amiga500OCSPAL512K)
        XCTAssertThrowsError(try OCSTestProjectExporter.export(tooLong, to: output))
    }

    func testSongBankTimelineExportsStaticBanksAndExpandedOrderRepeats() throws {
        let wave = WavetableInstrument(name: "Static", frameCount: 8, frameSize: 32)
        var pattern = Pattern(id: 0, rowCount: 16)
        pattern.rows[8].cells[0] = PatternCell(note: Note(.c, octave: 3), instrument: 0, volume: 48)
        pattern.rows[12].cells[0] = PatternCell(note: Note(.e, octave: 3))
        let song = PaulincheSong(speed: 4, groove: [3, 4, 5],
            orders: [OrderEntry(patternID: 0, repeatCount: 2), OrderEntry(patternID: 0)],
            patterns: [pattern], instruments: [.wavetable(wave)], bankModulations: [
                .init(instrumentID: wave.id, points: [.init(tick: 0, position: 0), .init(tick: 192, position: 1)])
            ])
        let output = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: output) }
        let compiled = TargetLabCompiler.compileWithAutoFixes(song: song, profile: .amiga500OCSPAL512K)
        _ = try OCSTestProjectExporter.export(compiled, to: output)
        let data = try String(contentsOf: output.appendingPathComponent("asm/song_data.i"), encoding: .utf8)
        let player = try String(contentsOf: output.appendingPathComponent("asm/player.asm"), encoding: .utf8)
        XCTAssertTrue(data.contains("Paulinche_SongBankRows:"))
        XCTAssertTrue(data.contains("Paulinche_SongBankTick_1:\n        dc.w    0,65535,65535,65535"),
            "A held voice needs the start-of-song frame on arrangement wrap, even before its first new note")
        XCTAssertEqual(data.components(separatedBy: "dc.l    Paulinche_SongBankTick_").count - 1, 48)
        XCTAssertTrue(data.contains("Paulinche_WaveMacro_0:"), "Static banks still need a running macro for song modulation")
        XCTAssertTrue(data.contains("Paulinche_OrderPatternRows:"))
        XCTAssertTrue(player.contains(".fast_song_trigger_keep:"))
        XCTAssertTrue(player.contains(".slow_song_trigger_keep:"))
        XCTAssertTrue(player.contains("addq.l  #8,Paulinche_SongBankCursor"))
    }

    func testPatternTimbreExportsRotatedMacrosAndDistinguishesThemFromHybridAttacks() throws {
        var song = PaulincheSong()
        song.speed = 5
        song.groove = [5, 5]
        song.instruments = [.wavetable(WavetableInstrument(name: "Arp", frameCount: 32, frameSize: 32,
            synthProgram: WavetableSynthProgram(
                frameScan: WavetableFrameScanModulation(isEnabled: true, shape: .saw, rate: 0.3125, depthFrames: 31),
                amplitudeEnvelope: WavetableAmplitudeEnvelope(isEnabled: true, decay: 0.1, sustain: 0.7),
                timbreClock: .pattern
            ))) ]
        song.patterns[0].rows[0].cells[0] = PatternCell(note: Note(.c, octave: 3), instrument: 0, volume: 48)
        song.patterns[0].rows[8].cells[0] = PatternCell(note: Note(.e, octave: 3), volume: 48)
        song.patterns[0].rows[16].cells[0] = PatternCell(note: Note(.g, octave: 3), instrument: 0, volume: 48)
        let output = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: output) }
        let compiled = TargetLabCompiler.compileWithAutoFixes(song: song, profile: .amiga500OCSPAL512K)
        _ = try OCSTestProjectExporter.export(compiled, to: output)
        let data = try String(contentsOf: output.appendingPathComponent("asm/song_data.i"), encoding: .utf8)
        let player = try String(contentsOf: output.appendingPathComponent("asm/player.asm"), encoding: .utf8)
        XCTAssertTrue(data.contains("Paulinche_WaveMacro_0_Timbre_40:"))
        XCTAssertTrue(data.contains("Paulinche_WaveMacro_0_Timbre_80:"))
        XCTAssertTrue(data.contains("dc.w    65534"))
        XCTAssertTrue(data.contains("dc.b    0,45"), "Note-only triggers carry a macro override without changing instrument/volume semantics")
        XCTAssertTrue(player.contains("cmpa.w  #-2,a4"))
        XCTAssertTrue(player.contains("btst    #5,d6"))
        XCTAssertFalse(OCSTestProjectExporter.usesMacroTickHold(song: song))
    }

    func testExportsAssemblerHarnessAndEmulatorProject() throws {
        let outputURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("paulinche-ocs-test-\(UUID().uuidString)")
            .appendingPathExtension("ocs-test")
        defer { try? FileManager.default.removeItem(at: outputURL) }

        let sample = SampleInstrument(
            name: "Kick",
            metadata: SampleMetadata(frameCount: 128, sampleRate: 11_025, channelCount: 1),
            frames: (0..<128).map { index in Float(sin(Double(index) / 8.0)) },
            source: SampleSource(kind: .created),
            rootNote: Note(.c, octave: 4)
        )
        let song = makeSong(instrument: .sample(sample), note: Note(.c, octave: 4))
        let result = TargetLabCompiler.compileWithAutoFixes(song: song, profile: .amiga500OCSPAL512K)

        let manifest = try OCSTestProjectExporter.export(result, to: outputURL)

        XCTAssertEqual(manifest.formatVersion, 2)
        XCTAssertEqual(manifest.packagePath, "package")
        XCTAssertEqual(manifest.songDataPath, "asm/song_data.i")
        XCTAssertEqual(manifest.displayMode, .debug)
        XCTAssertEqual(manifest.showcaseAssetPath, "assets/showcase-hero.planes")
        XCTAssertTrue(FileManager.default.fileExists(atPath: outputURL.appendingPathComponent("test-project.json").path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: outputURL.appendingPathComponent("package/manifest.json").path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: outputURL.appendingPathComponent("package/events.json").path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: outputURL.appendingPathComponent("Makefile").path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: outputURL.appendingPathComponent("fs-uae.conf").path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: outputURL.appendingPathComponent("tools/check_trace.py").path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: outputURL.appendingPathComponent("tools/compare_parity.py").path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: outputURL.appendingPathComponent("reference-trace.json").path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: outputURL.appendingPathComponent("dh0/S/startup-sequence").path))
        let showcaseAsset = try Data(
            contentsOf: outputURL.appendingPathComponent("assets/showcase-hero.planes")
        )
        XCTAssertEqual(showcaseAsset.count, 3 * 320 * 256 / 8)
        for plane in 0..<3 {
            let start = plane * OCSShowcaseArtwork.planeByteCount
            let end = start + OCSShowcaseArtwork.planeByteCount
            XCTAssertTrue(showcaseAsset[start..<end].contains { $0 != 0 })
        }

        let playerASM = try String(contentsOf: outputURL.appendingPathComponent("asm/player.asm"), encoding: .utf8)
        // Player code inside an exported program is MIT, not GPL like the app.
        XCTAssertTrue(playerASM.hasPrefix("; This file is part of an exported program."))
        XCTAssertTrue(playerASM.contains("; SPDX-License-Identifier: MIT"))
        XCTAssertTrue(playerASM.contains("Paulinche_Init"))
        XCTAssertTrue(playerASM.contains("Paulinche_Tick"))
        XCTAssertTrue(playerASM.contains("Paulinche_Stop"))
        XCTAssertTrue(playerASM.contains("Paulinche_ProcessRow"))
        XCTAssertTrue(playerASM.contains("Paulinche_ApplyEvent"))
        XCTAssertTrue(playerASM.contains("Paulinche_FinishDMARestarts"))
        XCTAssertTrue(playerASM.contains("Paulinche_PendingDMAMask"))
        XCTAssertTrue(playerASM.contains("Paulinche_ChannelLoopDelay"))
        XCTAssertTrue(playerASM.contains("Paulinche_ChannelDMADelay"))
        XCTAssertTrue(playerASM.contains("Paulinche_TraceFrame"))
        XCTAssertTrue(playerASM.contains("Paulinche_WriteTraceFile"))
        XCTAssertTrue(playerASM.contains("SYS:paulinche.trace"))
        XCTAssertTrue(playerASM.contains("Paulinche_UpdateRasterStats"))
        XCTAssertTrue(playerASM.contains("Paulinche_MaxRasterLines"))
        XCTAssertTrue(playerASM.contains("cmp.w   VPOSR,d0\n        bne.s   .raster_retry"))
        XCTAssertTrue(playerASM.contains("Paulinche_ChannelVU"))
        XCTAssertTrue(playerASM.contains("movem.l d0/a3,-(sp)"))
        XCTAssertTrue(playerASM.contains("movem.l (sp)+,d0/a3"))
        XCTAssertTrue(playerASM.contains("AUD0LCH"))
        XCTAssertTrue(playerASM.contains("DMACON"))
        XCTAssertTrue(playerASM.contains("COLOR00"))
        XCTAssertTrue(playerASM.contains("CIAAPRA         equ     $bfe001"))
        XCTAssertTrue(playerASM.contains("CIAADDRA        equ     $bfe201"))
        XCTAssertTrue(playerASM.contains("Paulinche_WaitDMASlot"))
        // The DMA begin/finish halves, volume commit, and raster stats are
        // inlined in Paulinche_Tick since the 2026-08-04 raster optimization;
        // the row-start stop mask carries the compile-time retrigger set.
        XCTAssertTrue(playerASM.contains("Paulinche_RowStopMask"))
        XCTAssertTrue(playerASM.contains("Paulinche_DMAOffVPos"))
        XCTAssertTrue(playerASM.contains("bsr     Paulinche_ApplyWaveMacros"))
        XCTAssertTrue(playerASM.contains("Paulinche_LastRasterLines"))
        for offset in [8, 24, 40, 56] {
            XCTAssertEqual(
                playerASM.components(separatedBy: "move.w  d1,\(offset)(a1)").count - 1,
                1,
                "each channel gets one final AUDxVOL write after all volume layers"
            )
        }
        XCTAssertTrue(playerASM.contains("""
        _start:
                ; /LED is also the switchable Amiga audio low-pass control.
                ; Prime the output latch high before making the pin an output,
                ; so the very first player action bypasses the filter without
                ; a transient low pulse that would briefly enable it.
                bset.b  #1,CIAAPRA
                bset.b  #1,CIAADDRA
                bsr     Paulinche_Init
        """))
        XCTAssertTrue(playerASM.contains("include \"asm/player_config.i\""))
        XCTAssertTrue(playerASM.contains("include \"asm/song_data.i\""))
        XCTAssertTrue(playerASM.contains("IFD     PAULINCHE_DISPLAY_SHOWCASE"))
        XCTAssertTrue(playerASM.contains("incbin  \"assets/showcase-hero.planes\""))
        XCTAssertTrue(playerASM.contains("Paulinche_DrawShowcaseUI"))
        XCTAssertTrue(playerASM.contains("Paulinche_UpdateShowcaseSprites"))
        XCTAssertTrue(playerASM.contains("Paulinche_WriteShowcaseSprite"))
        XCTAssertTrue(playerASM.contains("Paulinche_SetShowcaseSpritePointers"))
        XCTAssertTrue(playerASM.contains("Paulinche_ShowcaseSpriteTraceCoords"))
        XCTAssertTrue(playerASM.contains("OCS_SPRITE_MESSAGE_LENGTH equ"))
        XCTAssertTrue(playerASM.contains("Cornucopia 13x15 display face"))
        XCTAssertTrue(playerASM.contains("SPR0PTH"))
        XCTAssertTrue(playerASM.contains("move.w  #$8320,DMACON"))
        XCTAssertEqual(
            playerASM.components(separatedBy: "Paulinche_Tick:").count - 1,
            1,
            "both display skins must share exactly one playback tick entry point"
        )
        let echoASM = try String(contentsOf: outputURL.appendingPathComponent("asm/echo.asm"), encoding: .utf8)
        XCTAssertTrue(echoASM.contains("Paulinche OCS test booting"))
        XCTAssertTrue(echoASM.contains("dos.library"))

        let playerConfig = try String(contentsOf: outputURL.appendingPathComponent("asm/player_config.i"), encoding: .utf8)
        XCTAssertTrue(playerConfig.contains("PAULINCHE_CHANNELS"))
        XCTAssertTrue(playerConfig.contains("PAULINCHE_SAMPLE_ASSETS  equ 1"))
        XCTAssertTrue(playerConfig.contains("PAULINCHE_SPEED"))
        XCTAssertTrue(playerConfig.contains("PAULINCHE_PLAY_ROWS"))

        let fsUAEConfig = try String(contentsOf: outputURL.appendingPathComponent("fs-uae.conf"), encoding: .utf8)
        XCTAssertTrue(fsUAEConfig.contains("ntsc_mode = 0"))
        XCTAssertTrue(fsUAEConfig.contains("floppy_drive_0_sounds = 0"))

        let songData = try String(contentsOf: outputURL.appendingPathComponent("asm/song_data.i"), encoding: .utf8)
        XCTAssertTrue(songData.contains("Paulinche_SampleTable"))
        XCTAssertTrue(songData.contains("Paulinche_OrderTable"))
        XCTAssertTrue(songData.contains("Paulinche_PlayRowTable"))
        XCTAssertTrue(songData.contains("Paulinche_InstrumentSampleMap"))
        XCTAssertTrue(songData.contains("Paulinche_Pattern_0"))
        XCTAssertTrue(songData.contains("Paulinche_Pattern_0_Row_0"))
        XCTAssertTrue(songData.contains("incbin  \"package/samples/"))

        let makefile = try String(contentsOf: outputURL.appendingPathComponent("Makefile"), encoding: .utf8)
        XCTAssertTrue(makefile.contains("prepare-dh0"))
        XCTAssertTrue(makefile.contains("prepare-trace-dh0"))
        XCTAssertTrue(makefile.contains("check_trace.py"))
        XCTAssertTrue(makefile.contains("dh0/C/paulinche_test"))
        XCTAssertTrue(makefile.contains("dh0/C/paulinche_trace"))
        XCTAssertTrue(makefile.contains("dh0/C/Echo"))
        XCTAssertTrue(makefile.contains("override TRACE_HARD_MAX_RASTER := 30"))
        XCTAssertTrue(makefile.contains("TRACE_MAX_RASTER ?= $(TRACE_HARD_MAX_RASTER)"))
        XCTAssertTrue(makefile.contains("trace: check-raster-budget prepare-trace-dh0"))
        XCTAssertTrue(makefile.contains("parity: prepare-trace-dh0"))
        XCTAssertTrue(makefile.contains("--ignore-raster"))
        XCTAssertTrue(makefile.contains("KICKSTART_ROM ?="))
        XCTAssertTrue(makefile.contains("--max-raster $(TRACE_MAX_RASTER)"))
        XCTAssertTrue(makefile.contains("run-debug: prepare-debug-dh0"))
        XCTAssertTrue(makefile.contains("run-showcase: prepare-showcase-dh0"))
        XCTAssertTrue(makefile.contains("parity-showcase: prepare-showcase-trace-dh0"))
        XCTAssertTrue(makefile.contains("-DPAULINCHE_DISPLAY_SHOWCASE"))

        let traceChecker = try String(contentsOf: outputURL.appendingPathComponent("tools/check_trace.py"), encoding: .utf8)
        XCTAssertTrue(traceChecker.contains("PCHTRC2"))
        XCTAssertTrue(traceChecker.contains("PCHTRC3"))
        XCTAssertTrue(traceChecker.contains("--dump-sprites"))
        XCTAssertTrue(traceChecker.contains("max_y_step"))
        XCTAssertTrue(traceChecker.contains("--max-raster"))
        XCTAssertTrue(traceChecker.contains("TARGET_RASTER = 20"))
        XCTAssertTrue(traceChecker.contains("HARD_MAX_RASTER = 30"))
        XCTAssertTrue(traceChecker.contains("outside the hard range"))

        let startupSequence = try String(contentsOf: outputURL.appendingPathComponent("dh0/S/startup-sequence"), encoding: .utf8)
        XCTAssertTrue(startupSequence.contains("C:Echo"))
        XCTAssertTrue(startupSequence.contains("SYS:paulinche_test"))

        let scriptURL = outputURL.appendingPathComponent("run-emulator.sh")
        let scriptValues = try scriptURL.resourceValues(forKeys: [.isExecutableKey])
        XCTAssertEqual(scriptValues.isExecutable, true)
    }

    func testDebugAndShowcaseExportsUseByteIdenticalPlayerSource() throws {
        let baseURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("paulinche-ocs-display-skins-\(UUID().uuidString)")
        let debugURL = baseURL.appendingPathComponent("debug.ocs-test")
        let showcaseURL = baseURL.appendingPathComponent("showcase.ocs-test")
        defer { try? FileManager.default.removeItem(at: baseURL) }

        let sample = SampleInstrument(
            name: "Pulse",
            metadata: SampleMetadata(frameCount: 64, sampleRate: 11_025, channelCount: 1),
            frames: (0..<64).map { $0 < 32 ? 0.75 : -0.75 },
            source: SampleSource(kind: .created),
            rootNote: Note(.c, octave: 4)
        )
        let song = makeSong(instrument: .sample(sample), note: Note(.c, octave: 4))
        let result = TargetLabCompiler.compileWithAutoFixes(
            song: song,
            profile: .amiga500OCSPAL512K
        )

        let debugManifest = try OCSTestProjectExporter.export(
            result,
            to: debugURL,
            displayMode: .debug
        )
        let showcaseManifest = try OCSTestProjectExporter.export(
            result,
            to: showcaseURL,
            displayMode: .showcase
        )

        XCTAssertEqual(debugManifest.displayMode, .debug)
        XCTAssertEqual(showcaseManifest.displayMode, .showcase)
        XCTAssertEqual(
            try Data(contentsOf: debugURL.appendingPathComponent("asm/player.asm")),
            try Data(contentsOf: showcaseURL.appendingPathComponent("asm/player.asm"))
        )

        let debugMakefile = try String(
            contentsOf: debugURL.appendingPathComponent("Makefile"),
            encoding: .utf8
        )
        let showcaseMakefile = try String(
            contentsOf: showcaseURL.appendingPathComponent("Makefile"),
            encoding: .utf8
        )
        XCTAssertTrue(debugMakefile.contains("DEFAULT_DISPLAY_FLAGS := \n"))
        XCTAssertTrue(
            showcaseMakefile.contains(
                "DEFAULT_DISPLAY_FLAGS := -DPAULINCHE_DISPLAY_SHOWCASE"
            )
        )
    }

    func testExportsWaveMacroForModulatedChipWavetable() throws {
        let outputURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("paulinche-ocs-wavemacro-\(UUID().uuidString)")
            .appendingPathExtension("ocs-test")
        defer { try? FileManager.default.removeItem(at: outputURL) }

        let wavetable = WavetableInstrument(
            name: "Resonant Sweep",
            waveform: .saw,
            frameCount: 16,
            frameSize: 64,
            timbre: WavetableTimbre(
                filter: WavetableFilterBank(isEnabled: true, type: .lowpass, cutoffStart: 1, cutoffEnd: 0.08, resonance: 0.7)
            ),
            synthProgram: WavetableSynthProgram(
                timbreSweep: WavetableTimbreSweep(isEnabled: true, startPosition: 0, endPosition: 1, duration: 0.5),
                amplitudeEnvelope: WavetableAmplitudeEnvelope(isEnabled: true, attack: 0, decay: 0.4, sustain: 0.3)
            )
        )
        let song = makeSong(instrument: .wavetable(wavetable), note: Note(.c, octave: 4))
        let result = TargetLabCompiler.compileWithAutoFixes(song: song, profile: .amiga500OCSPAL512K)

        _ = try OCSTestProjectExporter.export(result, to: outputURL)

        let playerASM = try String(contentsOf: outputURL.appendingPathComponent("asm/player.asm"), encoding: .utf8)
        XCTAssertTrue(playerASM.contains("Paulinche_ApplyWaveMacros"))
        XCTAssertTrue(playerASM.contains("Paulinche_ChannelMacroPtr"))
        XCTAssertTrue(playerASM.contains("Paulinche_ChannelMacroBase"))
        XCTAssertTrue(playerASM.contains("Paulinche_ChannelMacroPos"))
        XCTAssertTrue(playerASM.contains("Paulinche_ChannelMacroCache"))

        let songData = try String(contentsOf: outputURL.appendingPathComponent("asm/song_data.i"), encoding: .utf8)
        XCTAssertTrue(songData.contains("Paulinche_WaveMacro_0:"))
        XCTAssertTrue(songData.contains("dc.l    Paulinche_WaveMacro_0"), "row event must reference the macro")
        // The trigger payload plays and loops the first 64-byte bank frame
        // (32 words); the macro rides the pointer from there.
        XCTAssertTrue(songData.contains("dc.l    32"))

        let macro = WavetableMacroCompiler.compile(wavetable)
        XCTAssertTrue(songData.contains("dc.w    \(macro.entries.count),\(macro.loopStart),32,\(macro.ticksPerEntry)"))
    }

    func testWindowBankExportsSharedSpanAndWindowOffsets() throws {
        let outputURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("paulinche-ocs-window-bank-\(UUID().uuidString)")
            .appendingPathExtension("ocs-test")
        defer { try? FileManager.default.removeItem(at: outputURL) }

        let source = (0..<1_024).map { Float(sin(Double($0) / 9)) }
        let bank = WavetableWindowBank.linearScan(sourceName: "Tone", source: source, windowLength: 64, stride: 16)
        let wavetable = WavetableInstrument(
            name: "Scan", waveform: .custom, frameCount: bank.frameOffsets.count, frameSize: 64,
            synthProgram: WavetableSynthProgram(
                timbreSweep: WavetableTimbreSweep(isEnabled: true, startPosition: 0, endPosition: 1,
                                                  duration: Double(bank.frameOffsets.count - 1) / 50)
            ),
            windowBank: bank
        )
        let song = makeSong(instrument: .wavetable(wavetable), note: Note(.c, octave: 3))
        let result = TargetLabCompiler.compileWithAutoFixes(song: song, profile: .amiga500OCSPAL512K)

        let manifest = try OCSTestProjectExporter.export(result, to: outputURL)

        let sampleFile = try XCTUnwrap(manifest.package.sampleFiles.first)
        XCTAssertEqual(sampleFile.byteCount, source.count, "the bank ships the source span, not 61 copies")
        XCTAssertEqual(sampleFile.wavetableFrameOffsets, bank.frameOffsets)
        let songData = try String(contentsOf: outputURL.appendingPathComponent("asm/song_data.i"), encoding: .utf8)
        XCTAssertTrue(songData.contains("dc.w    16,256,64"), "frame 1 sits 16 bytes into the span")
        XCTAssertTrue(songData.contains("dc.w    \(bank.frameOffsets.last!),256,64"))
    }

    func testWindowBankTriggerStaysOnTheBankBaseWhenFrameZeroIsNot() throws {
        let outputURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("paulinche-ocs-window-base-\(UUID().uuidString)")
            .appendingPathExtension("ocs-test")
        defer { try? FileManager.default.removeItem(at: outputURL) }

        let source = (0..<1_024).map { Float(sin(Double($0) / 9)) }
        let offsets = Array(stride(from: 512, through: 0, by: -16))
        let bank = WavetableWindowBank(sourceName: "Backwards", source: source, frameOffsets: offsets, windowLength: 64)
        let wavetable = WavetableInstrument(
            name: "Reverse Scan", waveform: .custom, frameCount: offsets.count, frameSize: 64,
            synthProgram: WavetableSynthProgram(
                timbreSweep: WavetableTimbreSweep(isEnabled: true, startPosition: 0, endPosition: 1, duration: 0.6)
            ),
            windowBank: bank
        )
        let song = makeSong(instrument: .wavetable(wavetable), note: Note(.c, octave: 3))
        let result = TargetLabCompiler.compileWithAutoFixes(song: song, profile: .amiga500OCSPAL512K)

        _ = try OCSTestProjectExporter.export(result, to: outputURL)

        let songData = try String(contentsOf: outputURL.appendingPathComponent("asm/song_data.i"), encoding: .utf8)
        XCTAssertTrue(songData.contains("dc.w    512,256,64"), "macro entry 0 points at frame 0's window")
        XCTAssertTrue(songData.contains("dc.l    Paulinche_Sample_0\n"), "the trigger keeps the bank base so no prelude delay is armed")
    }

    /// A slow sweep no longer truncates: the macro holds each entry for
    /// several ticks so the full ride fits, and the player gets the countdown
    /// block only when a song actually needs it.
    func testSlowSweepExportsDecimatedMacroAndTickHoldBlock() throws {
        let outputURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("paulinche-slow-sweep-\(UUID().uuidString)")
            .appendingPathExtension("ocs-test")
        defer { try? FileManager.default.removeItem(at: outputURL) }

        let wavetable = WavetableInstrument(
            name: "Slow Sweep",
            waveform: .saw,
            frameCount: 16,
            frameSize: 64,
            synthProgram: WavetableSynthProgram(
                timbreSweep: WavetableTimbreSweep(
                    isEnabled: true,
                    startPosition: 0,
                    endPosition: 1,
                    duration: 4,
                    loopMode: .pingPong
                )
            )
        )
        let song = makeSong(instrument: .wavetable(wavetable), note: Note(.c, octave: 4))
        let result = TargetLabCompiler.compileWithAutoFixes(song: song, profile: .amiga500OCSPAL512K)

        _ = try OCSTestProjectExporter.export(result, to: outputURL)

        let macro = WavetableMacroCompiler.compile(wavetable)
        XCTAssertGreaterThan(macro.ticksPerEntry, 1, "a 4 s ping-pong cannot fit at one entry per tick")

        let songData = try String(contentsOf: outputURL.appendingPathComponent("asm/song_data.i"), encoding: .utf8)
        XCTAssertTrue(songData.contains("dc.w    \(macro.entries.count),\(macro.loopStart),32,\(macro.ticksPerEntry)"))

        let playerASM = try String(contentsOf: outputURL.appendingPathComponent("asm/player.asm"), encoding: .utf8)
        XCTAssertTrue(playerASM.contains("Paulinche_ChannelMacroHold"), "the countdown state must exist")
        XCTAssertTrue(playerASM.contains(".advance_pos"), "the hold block must be emitted for this song")
    }

    func testFastModulationKeepsThePlayerFreeOfTheTickHoldBlock() throws {
        let outputURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("paulinche-fast-sweep-\(UUID().uuidString)")
            .appendingPathExtension("ocs-test")
        defer { try? FileManager.default.removeItem(at: outputURL) }

        let wavetable = WavetableInstrument(
            name: "Fast Sweep",
            waveform: .saw,
            frameCount: 16,
            frameSize: 64,
            synthProgram: WavetableSynthProgram(
                timbreSweep: WavetableTimbreSweep(isEnabled: true, startPosition: 0, endPosition: 1, duration: 0.5)
            )
        )
        let song = makeSong(instrument: .wavetable(wavetable), note: Note(.c, octave: 4))
        let result = TargetLabCompiler.compileWithAutoFixes(song: song, profile: .amiga500OCSPAL512K)

        _ = try OCSTestProjectExporter.export(result, to: outputURL)

        XCTAssertEqual(WavetableMacroCompiler.compile(wavetable).ticksPerEntry, 1)
        let playerASM = try String(contentsOf: outputURL.appendingPathComponent("asm/player.asm"), encoding: .utf8)
        XCTAssertFalse(
            playerASM.contains(".advance_pos"),
            "songs without slow modulation must not pay the per-tick countdown"
        )
    }

    func testHybridTriggerUsesPCMPreludeThenBodyAsLoopAndMacroBase() throws {
        let outputURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("paulinche-ocs-hybrid-\(UUID().uuidString)")
            .appendingPathExtension("ocs-test")
        defer { try? FileManager.default.removeItem(at: outputURL) }

        var wavetable = WavetableInstrument(
            name: "Hybrid Sweep",
            waveform: .custom,
            frameCount: 2,
            frameSize: 16,
            frames: Array(repeating: 1, count: 32),
            synthProgram: WavetableSynthProgram(
                frameScan: WavetableFrameScanModulation(isEnabled: true, rate: 1, depthFrames: 1)
            )
        )
        wavetable.attack = WavetableAttack(
            name: "Pick",
            metadata: SampleMetadata(frameCount: 20, sampleRate: 16 * 261.625_565, channelCount: 1),
            frames: Array(repeating: -1, count: 20),
            rootNote: Note(.c, octave: 4),
            crossfadeCycles: 1
        )
        let song = makeSong(instrument: .wavetable(wavetable), note: Note(.c, octave: 4))
        let result = TargetLabCompiler.compileWithAutoFixes(song: song, profile: .amiga500OCSPAL512K)

        _ = try OCSTestProjectExporter.export(result, to: outputURL)

        let songData = try String(contentsOf: outputURL.appendingPathComponent("asm/song_data.i"), encoding: .utf8)
        XCTAssertTrue(songData.contains("dc.l    10"), "20-byte PCM prelude must be the one-shot length")
        XCTAssertTrue(songData.contains("Paulinche_Sample_0+20"), "repeat pointer must start at wavetable frame zero")
        XCTAssertTrue(songData.contains("dc.l    8"), "16-byte body frame must loop as eight Paula words")
        XCTAssertTrue(songData.contains("dc.l    Paulinche_WaveMacro_0"))

        let playerASM = try String(contentsOf: outputURL.appendingPathComponent("asm/player.asm"), encoding: .utf8)
        XCTAssertTrue(playerASM.contains("Paulinche_ChannelMacroDelay"))
        XCTAssertTrue(playerASM.contains("PCM attack still owns the channel"))
        XCTAssertTrue(playerASM.contains("frame-bank base (after a hybrid prelude)"))
    }

    func testExportsPreciseGlideRateForNativeOCSPlayback() throws {
        let outputURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("paulinche-ocs-precise-glide-\(UUID().uuidString)")
            .appendingPathExtension("ocs-test")
        defer { try? FileManager.default.removeItem(at: outputURL) }

        let sample = SampleInstrument(
            name: "Glide",
            metadata: SampleMetadata(frameCount: 64, sampleRate: 8_000, channelCount: 1),
            frames: (0..<64).map { Float(sin(Double($0) / 6.0)) },
            source: SampleSource(kind: .created),
            loop: SampleLoop(startFrame: 0, endFrame: 64)
        )
        var song = makeSong(instrument: .sample(sample), note: Note(.aSharp, octave: 4))
        song.patterns[0].rows[0].cells[0].effect = .preciseTonePortamento(rate: 0.26)
        let result = TargetLabCompiler.compileWithAutoFixes(song: song, profile: .amiga500OCSPAL512K)

        _ = try OCSTestProjectExporter.export(result, to: outputURL)

        let songData = try String(contentsOf: outputURL.appendingPathComponent("asm/song_data.i"), encoding: .utf8)
        XCTAssertTrue(songData.contains("dc.b    0,23"), "note + instrument + period + native effect flags")
        XCTAssertTrue(songData.contains("dc.b    0,16,97,"), "G61 maps to native OCS effect ID 16")
        XCTAssertTrue(songData.contains("dc.l    17040"), "0.26 periods/tick encoded as arrival-safe 16.16")
        XCTAssertLessThan(49 * 17_040, 13 * 65_536)
        XCTAssertGreaterThanOrEqual(50 * 17_040, 13 * 65_536)

        let playerASM = try String(contentsOf: outputURL.appendingPathComponent("asm/player.asm"), encoding: .utf8)
        XCTAssertTrue(playerASM.contains("Paulinche_ChannelPreciseGlideSpeed"))
        XCTAssertTrue(playerASM.contains("Paulinche_ChannelPreciseGlidePeriod"))
        XCTAssertTrue(playerASM.contains(".fx_precise_tone:"))
        XCTAssertTrue(playerASM.contains("cmp.b   #16,0(a2,d5.w)"))
    }

    func testExportsLegatoTieWithoutRowRetrigger() throws {
        let outputURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("paulinche-ocs-legato-tie-\(UUID().uuidString)")
            .appendingPathExtension("ocs-test")
        defer { try? FileManager.default.removeItem(at: outputURL) }

        let sample = SampleInstrument(
            name: "Tie",
            metadata: SampleMetadata(frameCount: 64, sampleRate: 8_000, channelCount: 1),
            frames: (0..<64).map { Float(sin(Double($0) / 6.0)) },
            source: SampleSource(kind: .created),
            loop: SampleLoop(startFrame: 0, endFrame: 64)
        )
        var song = makeSong(instrument: .sample(sample), note: Note(.c, octave: 3))
        song.patterns[0].setRowCount(2, channelCount: 4)
        song.patterns[0].rows[1].cells[0] = PatternCell(note: Note(.g, octave: 3), effect: .legato())
        let result = TargetLabCompiler.compileWithAutoFixes(song: song, profile: .amiga500OCSPAL512K)

        _ = try OCSTestProjectExporter.export(result, to: outputURL)

        let songData = try String(contentsOf: outputURL.appendingPathComponent("asm/song_data.i"), encoding: .utf8)
        let tieRow = try XCTUnwrap(songData.components(separatedBy: "_Row_1:").last)
        XCTAssertTrue(tieRow.contains("dc.b    1,0"), "one event, no row DMA stop")
        XCTAssertTrue(tieRow.contains("dc.b    0,21"), "note + period + effect flags")
        XCTAssertTrue(tieRow.contains("dc.b    0,19,0,"), "L00 maps to native OCS effect ID 19")

        let playerASM = try String(contentsOf: outputURL.appendingPathComponent("asm/player.asm"), encoding: .utf8)
        XCTAssertTrue(playerASM.contains("cmp.b   #19,0(a2,d5.w)        ; Lxx legato tie?"))
    }

    func testPatternEntryTieUsesTheInstrumentEveryPlayAgreesOn() throws {
        let outputURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("paulinche-ocs-entry-tie-\(UUID().uuidString)")
            .appendingPathExtension("ocs-test")
        defer { try? FileManager.default.removeItem(at: outputURL) }

        let wavetable = WavetableInstrument(name: "Tuned", waveform: .saw, frameSize: 16, fineTuneCents: -18)
        var first = Pattern(id: 0, rowCount: 16)
        first.rows[0].cells[0] = PatternCell(note: Note(.c, octave: 5), instrument: 0)
        var second = Pattern(id: 1, rowCount: 16)
        second.rows[0].cells[0] = PatternCell(note: Note(.g, octave: 5), effect: .legato())
        let song = PaulincheSong(orders: [OrderEntry(patternID: 0), OrderEntry(patternID: 1)],
                                 patterns: [first, second], instruments: [.wavetable(wavetable)])
        let result = TargetLabCompiler.compileWithAutoFixes(song: song, profile: .amiga500OCSPAL512K)

        _ = try OCSTestProjectExporter.export(result, to: outputURL)

        let songData = try String(contentsOf: outputURL.appendingPathComponent("asm/song_data.i"), encoding: .utf8)
        let entryRow = try XCTUnwrap(songData.components(separatedBy: "Paulinche_Pattern_1_Row_0:").last)
        let untuned = Int(Note(.g, octave: 5).amigaPeriod)
        let tuned = Int((Double(untuned) * pow(2, 0.18 / 12) * 4).rounded())
        XCTAssertTrue(entryRow.contains("dc.w    \(tuned)"), "tie period carries the 16-sample frame scale and fine tune")
        XCTAssertFalse(entryRow.prefix(200).contains("dc.w    \(untuned)\n"))
    }

    func testExportsFastRhythmicGateForNativeOCSPlayback() throws {
        let outputURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("paulinche-ocs-fast-gate-\(UUID().uuidString)")
            .appendingPathExtension("ocs-test")
        defer { try? FileManager.default.removeItem(at: outputURL) }

        let sample = SampleInstrument(
            name: "Fast Gate",
            metadata: SampleMetadata(frameCount: 64, sampleRate: 8_000, channelCount: 1),
            frames: (0..<64).map { Float(sin(Double($0) / 6.0)) },
            source: SampleSource(kind: .created),
            loop: SampleLoop(startFrame: 0, endFrame: 64)
        )
        var song = makeSong(instrument: .sample(sample), note: Note(.c, octave: 4))
        song.patterns[0].rows[0].cells[0].volume = 48
        song.patterns[0].rows[0].cells[0].effect = .rhythmicGate(multiplier: 3, mask: 0b101)
        let result = TargetLabCompiler.compileWithAutoFixes(song: song, profile: .amiga500OCSPAL512K)

        _ = try OCSTestProjectExporter.export(result, to: outputURL)

        let songData = try String(contentsOf: outputURL.appendingPathComponent("asm/song_data.i"), encoding: .utf8)
        XCTAssertTrue(songData.contains("dc.b    0,31"), "note + instrument + period + volume + effect flags")
        XCTAssertTrue(songData.contains("dc.b    48,17,53,"), "H35 maps to native OCS effect ID 17")

        let playerASM = try String(contentsOf: outputURL.appendingPathComponent("asm/player.asm"), encoding: .utf8)
        XCTAssertTrue(playerASM.contains("Paulinche_ApplyNativeGates"))
        XCTAssertTrue(playerASM.contains("Paulinche_ActiveGateMask"))
        XCTAssertTrue(playerASM.contains("floor(tick*x/rowTicks)"))
        XCTAssertFalse(playerASM.contains("divu    d3,d2"))
    }

    func testExportsNativeNoteOffForOCSPlayback() throws {
        let outputURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("paulinche-ocs-native-note-off-\(UUID().uuidString)")
            .appendingPathExtension("ocs-test")
        defer { try? FileManager.default.removeItem(at: outputURL) }

        let sample = SampleInstrument(
            name: "Release",
            metadata: SampleMetadata(frameCount: 64, sampleRate: 8_000, channelCount: 1),
            frames: (0..<64).map { Float(sin(Double($0) / 6.0)) },
            source: SampleSource(kind: .created),
            loop: SampleLoop(startFrame: 0, endFrame: 64)
        )
        var song = makeSong(instrument: .sample(sample), note: Note(.c, octave: 4))
        song.patterns[0].rows[0].cells[0].effect = .nativeNoteOff(releaseSeconds: 0.2)
        let result = TargetLabCompiler.compileWithAutoFixes(
            song: song,
            profile: .amiga500OCSPAL512K
        )

        _ = try OCSTestProjectExporter.export(result, to: outputURL)

        let songData = try String(
            contentsOf: outputURL.appendingPathComponent("asm/song_data.i"),
            encoding: .utf8
        )
        XCTAssertTrue(songData.contains("dc.b    0,23"))
        XCTAssertTrue(songData.contains("dc.b    0,18,10,"), "I0A maps to native OCS effect ID 18")
        XCTAssertTrue(songData.contains("dc.l    26"), "10 release ticks use ceil(256 / 10)")

        let playerASM = try String(
            contentsOf: outputURL.appendingPathComponent("asm/player.asm"),
            encoding: .utf8
        )
        XCTAssertTrue(playerASM.contains("Paulinche_AdvanceNativeReleases"))
        XCTAssertTrue(playerASM.contains("Paulinche_ApplyNativeReleases"))
        XCTAssertTrue(playerASM.contains("Paulinche_ActiveNativeReleaseMask"))
    }

    func testStaticWavetableExportsWithoutWaveMacro() throws {
        let outputURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("paulinche-ocs-staticwave-\(UUID().uuidString)")
            .appendingPathExtension("ocs-test")
        defer { try? FileManager.default.removeItem(at: outputURL) }

        let wavetable = WavetableInstrument(name: "Plain Pulse", waveform: .pulse, frameSize: 64)
        let song = makeSong(instrument: .wavetable(wavetable), note: Note(.c, octave: 4))
        let result = TargetLabCompiler.compileWithAutoFixes(song: song, profile: .amiga500OCSPAL512K)

        _ = try OCSTestProjectExporter.export(result, to: outputURL)

        let songData = try String(contentsOf: outputURL.appendingPathComponent("asm/song_data.i"), encoding: .utf8)
        XCTAssertFalse(songData.contains("Paulinche_WaveMacro_"))
    }

    func testReducedWavetableBankCompensatesPeriodAndReferenceTrace() throws {
        let outputURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("paulinche-ocs-reduced-wave-\(UUID().uuidString)")
            .appendingPathExtension("ocs-test")
        defer { try? FileManager.default.removeItem(at: outputURL) }

        let wavetable = WavetableInstrument(
            name: "High Pulse",
            waveform: .pulse,
            frameSize: 64
        )
        let song = makeSong(
            instrument: .wavetable(wavetable),
            note: Note(.c, octave: 5)
        )
        let result = TargetLabCompiler.compileWithAutoFixes(
            song: song,
            profile: .amiga500OCSPAL512K
        )

        _ = try OCSTestProjectExporter.export(result, to: outputURL)

        let songData = try String(
            contentsOf: outputURL.appendingPathComponent("asm/song_data.i"),
            encoding: .utf8
        )
        XCTAssertTrue(
            songData.contains("dc.b    0,7\n        dc.w    214"),
            "C-5 keeps pitch by doubling period while the bank shrinks 64 -> 32"
        )
        XCTAssertTrue(
            songData.contains("dc.l    16"),
            "the reduced 32-byte cycle must loop as 16 Paula words"
        )

        let traceData = try Data(
            contentsOf: outputURL.appendingPathComponent("reference-trace.json")
        )
        let trace = try JSONDecoder().decode(
            OCSPlaybackReferenceTrace.self,
            from: traceData
        )
        XCTAssertEqual(trace.ticks.first?.channels.first?.basePeriod, 214)
        XCTAssertEqual(trace.ticks.first?.channels.first?.effectivePeriod, 214)
    }

    func testNonCanonicalWavetableFrameSizeAlwaysCompensatesPitch() throws {
        let outputURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("paulinche-ocs-compact-wave-\(UUID().uuidString)")
            .appendingPathExtension("ocs-test")
        defer { try? FileManager.default.removeItem(at: outputURL) }

        let wavetable = WavetableInstrument(
            name: "Compact Pulse",
            waveform: .pulse,
            frameSize: 16
        )
        let song = makeSong(
            instrument: .wavetable(wavetable),
            note: Note(.c, octave: 4)
        )
        let result = TargetLabCompiler.compileWithAutoFixes(
            song: song,
            profile: .amiga500OCSPAL512K
        )

        _ = try OCSTestProjectExporter.export(result, to: outputURL)
        let songData = try String(
            contentsOf: outputURL.appendingPathComponent("asm/song_data.i"),
            encoding: .utf8
        )

        XCTAssertTrue(
            songData.contains("dc.b    0,7\n        dc.w    856"),
            "a 16-sample C-4 cycle needs 4x the canonical 64-sample period"
        )
    }

    /// A static (unmodulated) wavetable exports without a tick macro — see
    /// `testStaticWavetableExportsWithoutWaveMacro` — so octave/fine tuning
    /// can only reach the Amiga by being baked into the note's period
    /// constant and compiled frame geometry at export time. This confirms the
    /// effective oscillator pitch lands there, with no macro and thus no extra
    /// 68k instructions at playback.
    func testWavetableTuningBendsBakedPeriodWithoutMacro() throws {
        func bakedGeometry(octaveOffset: Int) throws -> (
            period: Int,
            frameSize: Int
        ) {
            let outputURL = FileManager.default.temporaryDirectory
                .appendingPathComponent("paulinche-ocs-tuning-\(UUID().uuidString)")
                .appendingPathExtension("ocs-test")
            defer { try? FileManager.default.removeItem(at: outputURL) }

            var wavetable = WavetableInstrument(name: "Plain Pulse", waveform: .pulse, frameSize: 64)
            wavetable.octaveOffset = octaveOffset
            let song = makeSong(instrument: .wavetable(wavetable), note: Note(.c, octave: 4))
            let result = TargetLabCompiler.compileWithAutoFixes(song: song, profile: .amiga500OCSPAL512K)
            let manifest = try OCSTestProjectExporter.export(result, to: outputURL)

            let songData = try String(contentsOf: outputURL.appendingPathComponent("asm/song_data.i"), encoding: .utf8)
            // Channel 0, flags 7 (note + instrument + period, no volume/effect)
            // uniquely identifies this row's baked period among song_data.i's
            // other bare `dc.w` constants (order/groove/instrument tables).
            let regex = try NSRegularExpression(pattern: #"dc\.b\s+0,7\s*\n\s*dc\.w\s+(\d+)"#)
            let match = try XCTUnwrap(regex.firstMatch(in: songData, range: NSRange(songData.startIndex..., in: songData)))
            let valueRange = try XCTUnwrap(Range(match.range(at: 1), in: songData))
            let period = try XCTUnwrap(Int(songData[valueRange]))
            let frameSize = try XCTUnwrap(
                manifest.package.sampleFiles.first?.wavetableFrameSize
            )
            return (period, frameSize)
        }

        let untuned = try bakedGeometry(octaveOffset: 0)
        let tunedUp = try bakedGeometry(octaveOffset: 1)

        // Paula oscillator pitch is clock / (period x samples-per-cycle). One
        // octave up therefore halves that product. Target Lab may achieve the
        // safe rate by reducing the cycle as well as changing the period.
        XCTAssertEqual(
            Double(tunedUp.period * tunedUp.frameSize),
            Double(untuned.period * untuned.frameSize) / 2,
            accuracy: Double(untuned.frameSize)
        )
    }

    func testExportsGrooveTableAndDrivesRowTicks() throws {
        let outputURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("paulinche-ocs-groove-\(UUID().uuidString)")
            .appendingPathExtension("ocs-test")
        defer { try? FileManager.default.removeItem(at: outputURL) }

        let sample = SampleInstrument(
            name: "Lead",
            metadata: SampleMetadata(frameCount: 64, sampleRate: 8_000, channelCount: 1),
            frames: (0..<64).map { Float(sin(Double($0) / 6.0)) },
            source: SampleSource(kind: .created),
            defaultVolume: 44,
            loop: SampleLoop(startFrame: 0, endFrame: 64)
        )
        var song = makeSong(instrument: .sample(sample), note: Note(.c, octave: 4))
        song.groove = [7, 5]
        let result = TargetLabCompiler.compileWithAutoFixes(song: song, profile: .amiga500OCSPAL512K)

        _ = try OCSTestProjectExporter.export(result, to: outputURL)

        let config = try String(contentsOf: outputURL.appendingPathComponent("asm/player_config.i"), encoding: .utf8)
        XCTAssertTrue(config.contains("PAULINCHE_GROOVE_LENGTH  equ 2"))

        let songData = try String(contentsOf: outputURL.appendingPathComponent("asm/song_data.i"), encoding: .utf8)
        XCTAssertTrue(songData.contains("Paulinche_GrooveLength:"))
        XCTAssertTrue(songData.contains("Paulinche_GrooveTable:"))
        // The two groove steps must be emitted in order.
        let table = songData.range(of: "Paulinche_GrooveTable:").map { songData[$0.upperBound...] } ?? ""
        XCTAssertTrue(table.contains("dc.w    7"))
        XCTAssertTrue(table.contains("dc.w    5"))

        let playerASM = try String(contentsOf: outputURL.appendingPathComponent("asm/player.asm"), encoding: .utf8)
        XCTAssertTrue(playerASM.contains("Paulinche_AdvanceRowTicks"))
        XCTAssertTrue(playerASM.contains("Paulinche_RowTicks"))
        XCTAssertTrue(playerASM.contains("cmp.w   Paulinche_RowTicks,d0"))
    }

    func testExportsWithoutGrooveWhenEmpty() throws {
        let outputURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("paulinche-ocs-nogroove-\(UUID().uuidString)")
            .appendingPathExtension("ocs-test")
        defer { try? FileManager.default.removeItem(at: outputURL) }

        let sample = SampleInstrument(
            name: "Lead",
            metadata: SampleMetadata(frameCount: 32, sampleRate: 8_000, channelCount: 1),
            frames: (0..<32).map { Float(sin(Double($0) / 6.0)) },
            source: SampleSource(kind: .created),
            loop: SampleLoop(startFrame: 0, endFrame: 32)
        )
        let song = makeSong(instrument: .sample(sample), note: Note(.c, octave: 4))
        let result = TargetLabCompiler.compileWithAutoFixes(song: song, profile: .amiga500OCSPAL512K)

        _ = try OCSTestProjectExporter.export(result, to: outputURL)

        let config = try String(contentsOf: outputURL.appendingPathComponent("asm/player_config.i"), encoding: .utf8)
        XCTAssertTrue(config.contains("PAULINCHE_GROOVE_LENGTH  equ 0"))
    }

    func testBeatSyncedWavetableEmitsAnchoredLoopReentryWords() throws {
        let outputURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("paulinche-ocs-anchor-\(UUID().uuidString)")
            .appendingPathExtension("ocs-test")
        defer { try? FileManager.default.removeItem(at: outputURL) }

        let wavetable = WavetableInstrument(
            name: "Synced PWM",
            waveform: .pulse,
            frameCount: 16,
            frameSize: 64,
            synthProgram: WavetableSynthProgram(
                pwm: WavetablePWMModulation(isEnabled: true, shape: .triangle, rate: 1, depth: 0.25, beatSyncPeriod: 2)
            )
        )
        var pattern = Pattern(id: Pattern.defaultID, rowCount: 8)
        pattern.rows[0].cells[0] = PatternCell(note: Note(.c, octave: 4), instrument: 0)
        // Note-only cell: the channel instrument memory within the pattern
        // must still anchor it.
        pattern.rows[3].cells[0] = PatternCell(note: Note(.e, octave: 4))
        let song = PaulincheSong(
            orders: [OrderEntry(patternID: pattern.id)],
            patterns: [pattern],
            instruments: [.wavetable(wavetable)]
        )
        let result = TargetLabCompiler.compileWithAutoFixes(song: song, profile: .amiga500OCSPAL512K)

        _ = try OCSTestProjectExporter.export(result, to: outputURL)

        let songData = try String(
            contentsOf: outputURL.appendingPathComponent("asm/song_data.i"),
            encoding: .utf8
        )
        let macro = WavetableMacroCompiler.compile(wavetable.resolvingBeatSyncedRates(
            ticksPerBeat: PlaybackTiming.ticksPerBeat(baseSpeed: song.speed, groove: song.groove)
        ))
        // The event word must equal the host's first-wrap lookup with the
        // grid seed patternRow x base speed. Row 0 carries the instrument
        // column (sample pointer follows); row 3 is note-only and resolves
        // through the in-pattern channel memory (null sample payload).
        let expectedRow0 = macro.entryIndex(atTick: macro.entries.count, anchorTick: 0)
        XCTAssertTrue(
            songData.contains("dc.w    \(expectedRow0)\n        dc.l    Paulinche_Sample_0"),
            "row 0 should anchor at entry \(expectedRow0)"
        )
        let expectedRow3 = macro.entryIndex(atTick: macro.entries.count, anchorTick: 3 * song.speed)
        XCTAssertTrue(
            songData.contains("dc.w    \(expectedRow3)\n        dc.l    0\n"),
            "note-only row 3 should anchor at entry \(expectedRow3) via channel memory"
        )
        XCTAssertNotEqual(expectedRow0, expectedRow3)

        let playerASM = try String(
            contentsOf: outputURL.appendingPathComponent("asm/player.asm"),
            encoding: .utf8
        )
        XCTAssertTrue(playerASM.contains("Paulinche_ChannelMacroLoopReentry"))
    }

    func testFreeRunningWavetableEmitsUnanchoredReentrySentinel() throws {
        let outputURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("paulinche-ocs-unanchored-\(UUID().uuidString)")
            .appendingPathExtension("ocs-test")
        defer { try? FileManager.default.removeItem(at: outputURL) }

        let wavetable = WavetableInstrument(
            name: "Free PWM",
            waveform: .pulse,
            frameCount: 16,
            frameSize: 64,
            synthProgram: WavetableSynthProgram(
                pwm: WavetablePWMModulation(isEnabled: true, shape: .triangle, rate: 1, depth: 0.25)
            )
        )
        let song = makeSong(instrument: .wavetable(wavetable), note: Note(.c, octave: 4))
        let result = TargetLabCompiler.compileWithAutoFixes(song: song, profile: .amiga500OCSPAL512K)

        _ = try OCSTestProjectExporter.export(result, to: outputURL)

        let songData = try String(
            contentsOf: outputURL.appendingPathComponent("asm/song_data.i"),
            encoding: .utf8
        )
        XCTAssertTrue(songData.contains("dc.w    65535\n        dc.l    Paulinche_Sample_0"))
    }

    func testRetriggerResetSpecializationDistinguishesSynthAndPatternVibrato() throws {
        let output = FileManager.default.temporaryDirectory.appendingPathComponent("ocs-reset-\(UUID())")
        defer { try? FileManager.default.removeItem(at: output) }
        let wavetable = WavetableSynthPreset.vibratoLead.instrument(name: "Internal vibrato")
        for code in [nil, "4", "7"] as [String?] {
            var song = makeSong(instrument: .wavetable(wavetable), note: Note(.c, octave: 3))
            // A later pattern, including one outside the order list, must keep
            // both retrigger paths ready to clear the tracker effect memory.
            var later = Pattern(id: 1, rowCount: 1)
            later.rows[0].cells[0].effect = code.map { EffectCommand(code: $0, argument: 0x42) }
            song.patterns.append(later)
            let result = TargetLabCompiler.compileWithAutoFixes(song: song, profile: .amiga500OCSPAL512K)
            _ = try OCSTestProjectExporter.export(result, to: output)
            let assembly = try String(contentsOf: output.appendingPathComponent("asm/player.asm"), encoding: .utf8)
            XCTAssertEqual(
                assembly.components(separatedBy: "bsr     Paulinche_ResetStaleVibratoTremolo").count - 1,
                code == nil ? 0 : 2
            )
        }
    }

    func testTraceBudgetWarnsAtTwentyOneAndRejectsThirtyOneEvenWhenIgnored() throws {
        let output = FileManager.default.temporaryDirectory.appendingPathComponent("ocs-budget-\(UUID())")
        defer { try? FileManager.default.removeItem(at: output) }
        let wavetable = WavetableSynthPreset.initPulse.instrument(name: "Budget")
        let song = makeSong(instrument: .wavetable(wavetable), note: Note(.c, octave: 3))
        let result = TargetLabCompiler.compileWithAutoFixes(song: song, profile: .amiga500OCSPAL512K)
        _ = try OCSTestProjectExporter.export(result, to: output)
        let traceURL = output.appendingPathComponent("budget.trace")

        let cases: [(raster: UInt16, arguments: [String], status: Int32, warning: Bool)] = [
            (20, [], 0, false),
            (21, [], 0, true),
            (30, [], 0, true),
            (31, [], 1, false),
            (31, ["--ignore-raster"], 1, false),
            (21, ["--max-raster", "20"], 1, false),
            (21, ["--max-raster", "20", "--ignore-raster"], 0, true),
            (20, ["--max-raster", "31", "--ignore-raster"], 1, false),
        ]
        for test in cases {
            var words = Array(repeating: UInt16(0), count: 40)
            words[0] = 1
            words[7] = 6
            words[32] = 1 // Trigger and DMA counters must show real playback.
            words[35] = 1
            words[36] = 1
            words[37] = test.raster
            words[38] = test.raster
            words[39] = 0xCAFE
            var data = Data("PCHTRC2\n".utf8)
            for word in words { data.append(contentsOf: [UInt8(word >> 8), UInt8(word & 255)]) }
            try data.write(to: traceURL)

            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/env")
            process.arguments = ["python3", output.appendingPathComponent("tools/check_trace.py").path, traceURL.path]
                + test.arguments
            let stdout = Pipe()
            let stderr = Pipe()
            process.standardOutput = stdout
            process.standardError = stderr
            try process.run()
            process.waitUntilExit()
            let error = String(decoding: stderr.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
            XCTAssertEqual(process.terminationStatus, test.status, "\(test): \(error)")
            XCTAssertEqual(error.contains("trace warning:"), test.warning, "\(test): \(error)")
        }
    }

    private func makeSong(instrument: Instrument, note: Note) -> PaulincheSong {
        var pattern = Pattern(id: Pattern.defaultID, rowCount: 1)
        pattern.rows[0] = PatternRow(cells: [
            PatternCell(note: note, instrument: 0),
            PatternCell(),
            PatternCell(),
            PatternCell(),
        ])
        return PaulincheSong(
            orders: [OrderEntry(patternID: pattern.id)],
            patterns: [pattern],
            instruments: [instrument]
        )
    }
}
