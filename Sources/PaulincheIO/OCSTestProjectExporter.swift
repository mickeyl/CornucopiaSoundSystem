import Foundation
import PaulincheCore

public enum OCSTestProjectExporter {
    public enum ExportError: Error, CustomStringConvertible {
        case missingPackage
        case instrumentSequenceTooLong(name: String, entries: Int)

        public var description: String {
            switch self {
                case .missingPackage:
                    "missing compiled OCS package"
                case let .instrumentSequenceTooLong(name, entries):
                    "\(name): the instrument sequence and modulation loops need \(entries) entries; OCS supports at most \(WavetableMacroCompiler.maxOCSSequenceEntries). Shorten the loops or use matching periods."
            }
        }
    }

    private struct ResolvedInstrumentPayload {
        var sampleIndex: Int
        var defaultVolume: Int
        var sampleLengthWords: Int
        var loopStartBytes: Int
        var loopLengthWords: Int
        /// Quantized instrument output gain, 0...64. Tracker volume stays a
        /// separate logical 0...64 value in the player and every Paula write
        /// applies this gain afterwards.
        var outputGain: Int
        var macroLabel: String?
        /// Static octave/fine-tune, baked into the pattern cell's period at
        /// export time so it costs nothing at Amiga runtime. Zero for sample
        /// instruments, which tune via `rootNote`/`fineTuneCents` instead.
        var periodTuningSemitones: Double = 0
        /// Target frame-bank compensation. A 64 -> 32 sample/cycle reduction
        /// emits periods and precise-glide rates at 2x while preserving pitch
        /// and glide duration.
        var wavetablePeriodScale: Double = 1
        var wavetableFrameSize: Int?
        /// Compiled macro geometry for the Stufe-2 beat anchor (zero /
        /// false for samples and static wavetables).
        var macroEntryCount: Int = 0
        var macroLoopStart: Int = 0
        var macroTicksPerEntry: Int = 1
        var isBeatSynced: Bool = false
        var patternTimbre: Bool = false
        var macro: WavetableTickMacro?
        var wavetableFrameOffsets: [Int]?

        func frameByteOffset(_ frameIndex: Int) -> Int {
            OCSWavetableExportLayout(
                sourceFrameSize: wavetableFrameSize ?? 2,
                targetFrameSize: wavetableFrameSize ?? 2,
                frameOffsets: wavetableFrameOffsets
            ).frameByteOffset(frameIndex)
        }

        var bakedPeriodScale: Double {
            pow(2.0, -periodTuningSemitones / 12.0)
                * wavetablePeriodScale
        }
    }

    /// Sentinel for "no beat anchor" in the per-event loop re-entry word:
    /// the player wraps to the macro's own loop start, exactly as before.
    private static let unanchoredReentryWord = 0xFFFF

    public static func export(
        _ result: TargetLabCompilationResult,
        to outputURL: URL,
        traceFileName: String = "paulinche.trace",
        displayMode: OCSDisplayMode = .debug,
        wavetableHeadroom: Double = WavetableInstrument.defaultOscillatorHeadroom
    ) throws -> OCSTestProjectManifest {
        try OCSPackageExporter.validateSoundTarget(result)
        try OCSPackageExporter.validateChannelCount(result)
        guard let package = result.package else { throw ExportError.missingPackage }
        let usedInstruments = Set(package.sampleAssets.map(\.sourceInstrumentIndex))
        for (index, instrument) in result.preparedSong.instruments.enumerated() where usedInstruments.contains(index) {
            guard case let .wavetable(wave) = instrument else { continue }
            let resolved = wave.resolvingBeatSyncedRates(ticksPerBeat: PlaybackTiming.ticksPerBeat(
                baseSpeed: result.preparedSong.speed, groove: result.preparedSong.groove))
            let entries = WavetableMacroCompiler.sequenceEntryCount(for: resolved)
            guard entries <= WavetableMacroCompiler.maxOCSSequenceEntries else {
                throw ExportError.instrumentSequenceTooLong(name: wave.name, entries: entries)
            }
        }

        let fileManager = FileManager.default
        let stagingURL = outputURL
            .deletingLastPathComponent()
            .appendingPathComponent(".\(outputURL.lastPathComponent).tmp-\(UUID().uuidString)")
        defer { try? fileManager.removeItem(at: stagingURL) }

        try fileManager.createDirectory(at: stagingURL, withIntermediateDirectories: true)
        let packageURL = stagingURL.appendingPathComponent("package", isDirectory: true)
        let asmURL = stagingURL.appendingPathComponent("asm", isDirectory: true)
        let assetsURL = stagingURL.appendingPathComponent("assets", isDirectory: true)
        let toolsURL = stagingURL.appendingPathComponent("tools", isDirectory: true)
        let startupURL = stagingURL
            .appendingPathComponent("dh0", isDirectory: true)
            .appendingPathComponent("S", isDirectory: true)
        try fileManager.createDirectory(at: asmURL, withIntermediateDirectories: true)
        try fileManager.createDirectory(at: assetsURL, withIntermediateDirectories: true)
        try fileManager.createDirectory(at: toolsURL, withIntermediateDirectories: true)
        try fileManager.createDirectory(at: startupURL, withIntermediateDirectories: true)

        let packageManifest = try OCSPackageExporter.export(result, to: packageURL)
        let wavetableLayouts = Dictionary(
            uniqueKeysWithValues: package.sampleAssets.compactMap { asset in
                asset.wavetableLayout.map { (asset.sourceInstrumentIndex, $0) }
            }
        )
        let referenceTrace = OCSPlaybackReferencePlayer.traceOnePass(
            song: result.preparedSong,
            oscillatorHeadroom: wavetableHeadroom,
            wavetableLayouts: wavetableLayouts
        )
        let manifest = OCSTestProjectManifest(
            formatVersion: 2,
            packagePath: "package",
            assemblerPath: "asm/player.asm",
            playerConfigPath: "asm/player_config.i",
            songDataPath: "asm/song_data.i",
            emulatorConfigPath: "fs-uae.conf",
            runScriptPath: "run-emulator.sh",
            displayMode: displayMode,
            showcaseAssetPath: "assets/showcase-hero.planes",
            package: packageManifest
        )

        try writeText(
            playerAssembly(
                package: package,
                usesMacroTickHold: usesMacroTickHold(song: result.preparedSong),
                usesSongModulation: !SongBankModulationPlan(song: result.preparedSong).isEmpty,
                usesOrderRepeats: result.preparedSong.orders.contains { $0.repeatCount > 1 },
                usesPatternTimbre: result.preparedSong.instruments.contains {
                    if case let .wavetable(wave) = $0 { return wave.synthProgram.timbreClock == .pattern }
                    return false
                },
                usesPatternVibratoTremolo: result.preparedSong.patterns.contains { pattern in
                    pattern.rows.contains { row in
                        row.cells.contains { ["4", "7"].contains($0.effect?.code.uppercased() ?? "") }
                    }
                },
                traceFileName: traceFileName
            ),
            to: asmURL.appendingPathComponent("player.asm")
        )
        try OCSShowcaseArtwork.planarData(songTitle: result.preparedSong.title)
            .write(
                to: assetsURL.appendingPathComponent("showcase-hero.planes"),
                options: [.atomic]
            )
        try writeText(echoAssembly(), to: asmURL.appendingPathComponent("echo.asm"))
        try writeText(playerConfig(song: result.preparedSong, package: packageManifest), to: asmURL.appendingPathComponent("player_config.i"))
        try writeText(songDataAssembly(song: result.preparedSong, packageManifest: packageManifest, wavetableHeadroom: wavetableHeadroom, referenceTrace: referenceTrace), to: asmURL.appendingPathComponent("song_data.i"))
        try writeText(traceCheckerScript(), to: toolsURL.appendingPathComponent("check_trace.py"))
        try writeText(parityComparatorScript(), to: toolsURL.appendingPathComponent("compare_parity.py"))
        try writeText(
            makefile(
                traceFileName: traceFileName,
                parityFrames: referenceTrace.ticks.count,
                displayMode: displayMode
            ),
            to: stagingURL.appendingPathComponent("Makefile")
        )
        try writeText(fsUAEConfig(package: package), to: stagingURL.appendingPathComponent("fs-uae.conf"))
        try writeText(startupSequence(), to: startupURL.appendingPathComponent("startup-sequence"))
        try writeText(runEmulatorScript(), to: stagingURL.appendingPathComponent("run-emulator.sh"))
        try fileManager.setAttributes([.posixPermissions: 0o755], ofItemAtPath: stagingURL.appendingPathComponent("run-emulator.sh").path)
        try fileManager.setAttributes([.posixPermissions: 0o755], ofItemAtPath: toolsURL.appendingPathComponent("check_trace.py").path)
        try fileManager.setAttributes([.posixPermissions: 0o755], ofItemAtPath: toolsURL.appendingPathComponent("compare_parity.py").path)
        try writeText(
            readme(
                package: package,
                packageManifest: packageManifest,
                displayMode: displayMode
            ),
            to: stagingURL.appendingPathComponent("README.md")
        )
        try writeJSON(manifest, to: stagingURL.appendingPathComponent("test-project.json"))
        try writeJSON(referenceTrace, to: stagingURL.appendingPathComponent("reference-trace.json"))

        if fileManager.fileExists(atPath: outputURL.path) {
            try fileManager.removeItem(at: outputURL)
        }
        try fileManager.moveItem(at: stagingURL, to: outputURL)
        return manifest
    }

    private static func writeJSON<T: Encodable>(_ value: T, to url: URL) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(value).write(to: url, options: [.atomic])
    }

    private static func writeText(_ text: String, to url: URL) throws {
        try text.data(using: .utf8)?.write(to: url, options: [.atomic])
    }

    /// Per-tick entry hold for decimated macros. `ticksPerEntry == 1` short-
    /// circuits before touching the counter, so a mixed song only pays on the
    /// channels that actually run a slow modulation. The entry itself is
    /// still applied on every tick — the tracker effects and
    /// RestoreBaseOutputs reset period and volume each tick, so skipping the
    /// application would drop the macro's scaling.
    private static let macroTickHoldAssembly = """
                move.w  6(a3),d3              ; ticksPerEntry
                subq.w  #1,d3
                beq.s   .advance_pos          ; 1 tick per entry: no bookkeeping
                subq.w  #1,Paulinche_ChannelMacroHold-Paulinche_ChannelMacroPtr(a4,d2.w)
                bgt.s   .hold_pos
                move.w  6(a3),Paulinche_ChannelMacroHold-Paulinche_ChannelMacroPtr(a4,d2.w)
                bra.s   .advance_pos
        .hold_pos:
                move.w  Paulinche_ChannelMacroPos-Paulinche_ChannelMacroPtr(a4,d2.w),d1
                bra     .pos_loaded
        .advance_pos:
    """

    /// Whether any instrument's macro holds its entries for more than one
    /// tick. Songs without slow modulation must not pay for the countdown, so
    /// the per-tick hold block is emitted only when it is actually needed —
    /// the same compile-time specialization the row DMA stop mask uses.
    static func usesMacroTickHold(song: PaulincheSong) -> Bool {
        let ticksPerBeat = PlaybackTiming.ticksPerBeat(baseSpeed: song.speed, groove: song.groove)
        return song.instruments.contains { instrument in
            guard case let .wavetable(wavetable) = instrument else { return false }
            // Pattern-clock variants expand held entries to one entry per
            // tick, so they never need the 68000 hold countdown.
            guard wavetable.synthProgram.timbreClock == .note else { return false }
            let resolved = wavetable.resolvingBeatSyncedRates(ticksPerBeat: ticksPerBeat)
            return WavetableMacroCompiler.compile(resolved).ticksPerEntry > 1
        }
    }

    // The hardware always has four channels. Expand these tiny unconditional
    // loops on the host, keeping their instruction order but removing runtime
    // loop counters and AUDx pointer increments on every PAL tick.
    private static let volumeCommitAssembly = (0..<4).map { channel in
        """
                moveq   #0,d1
                move.b  (a2)+,d1
                move.w  d1,\(8 + channel * 16)(a1)
                IFD     PAULINCHE_TRACE
                move.b  d1,(a0)+
                ENDC
        """
    }.joined(separator: "\n")

    private static let baseOutputRestoreAssembly = (0..<4).map { channel in
        """
                move.w  (a0)+,d1
                move.w  d1,\(6 + channel * 16)(a1)
                move.w  d1,(a2)+
                moveq   #0,d1
                move.b  (a3)+,d1
                moveq   #0,d0
                move.b  (a5)+,d0
                cmp.w   #64,d0
                beq.s   .restore_vu\(channel)
                mulu    d0,d1
                lsr.l   #6,d1
        .restore_vu\(channel):
                move.b  d1,(a4)+
        """
    }.joined(separator: "\n")

    private static func retriggerModulationResetAssembly(prefix: String) -> String {
        """
                lea     Paulinche_ChannelVibratoDepth,a3
                tst.b   0(a3,d5.w)
                bne.s   .\(prefix)_vibtrem_reset
                tst.b   Paulinche_ChannelTremoloDepth-Paulinche_ChannelVibratoDepth(a3,d5.w)
                beq.s   .\(prefix)_vibtrem_skip
        .\(prefix)_vibtrem_reset:
                bsr     Paulinche_ResetStaleVibratoTremolo
        .\(prefix)_vibtrem_skip:
        """
    }

    /// Pattern-clock pure wavetables start on their current bank frame,
    /// rather than at bank byte zero. $fffe marks that start so it cannot be
    /// mistaken for a hybrid attack. Normalize to the regular unanchored
    /// loop sentinel before saving a4; amplitude still restarts at entry 0.
    private static func patternTimbrePreludeBypassAssembly(prefix: String) -> String {
        """
                cmpa.w  #-2,a4
                bne.s   .\(prefix)macro_check_prelude
                movea.w #-1,a4
                bra.s   .\(prefix)macro_delay_done
        .\(prefix)macro_check_prelude:
        """
    }

    private static func songBankTriggerAssembly(prefix: String) -> String {
        """
                ; Seed the very first DMA cycle from the song position too.
                ; d0 is channel*2, d1 still owns sample length; a2/d4 are scratch.
                movea.l Paulinche_SongBankCursor,a2
                moveq   #0,d4
                move.w  0(a2,d0.w),d4
                cmp.w   #$ffff,d4
                beq.s   .\(prefix)song_trigger_keep
                add.w   d0,d0
                lea     Paulinche_ChannelMacroBase,a2
                move.l  0(a2,d0.w),d2
                lsr.w   #1,d0
                add.l   d4,d2
        .\(prefix)song_trigger_keep:
        """
    }

    private static func playerAssembly(
        package: CompiledOCSPackage,
        usesMacroTickHold: Bool = false,
        usesSongModulation: Bool = false,
        usesOrderRepeats: Bool = false,
        usesPatternTimbre: Bool = false,
        usesPatternVibratoTremolo: Bool = false,
        traceFileName: String = "paulinche.trace"
    ) -> String {
        """
        \(ExportedPlayerLicense.assemblyHeader)
        ;
        ; Paulinche OCS player harness
        ; Generated target: \(package.profile.title)
        ; Song: \(package.songTitle)
        ;
        ; This is the fixed integration surface for the real player work:
        ; - Paulinche_Init sets Paula into a known silent state.
        ; - Paulinche_Tick is the per-frame entry point that must stay inside
        ;   the target raster budget.
        ; - Paulinche_Stop is the panic/silence path.
        ;
        ; The current file is an assembler-valid scaffold. The next slice
        ; replaces Tick with event decoding and Paula DMA writes.

                include "asm/player_config.i"

        CUSTOM          equ     $dff000
        VPOSR           equ     CUSTOM+$004
        VHPOSR          equ     CUSTOM+$006
        DMACON          equ     CUSTOM+$096
        INTENA          equ     CUSTOM+$09a
        COLOR00         equ     CUSTOM+$180
        COLOR01         equ     CUSTOM+$182
        COLOR02         equ     CUSTOM+$184
        COLOR03         equ     CUSTOM+$186
        COLOR04         equ     CUSTOM+$188
        COLOR05         equ     CUSTOM+$18a
        COLOR06         equ     CUSTOM+$18c
        COLOR07         equ     CUSTOM+$18e
        BPLCON0         equ     CUSTOM+$100
        BPLCON1         equ     CUSTOM+$102
        BPLCON2         equ     CUSTOM+$104
        BPL1MOD         equ     CUSTOM+$108
        DIWSTRT         equ     CUSTOM+$08e
        DIWSTOP         equ     CUSTOM+$090
        DDFSTRT         equ     CUSTOM+$092
        DDFSTOP         equ     CUSTOM+$094
        BPL1PTH         equ     CUSTOM+$0e0
        BPL1PTL         equ     CUSTOM+$0e2
        BPL2PTH         equ     CUSTOM+$0e4
        BPL2PTL         equ     CUSTOM+$0e6
        BPL3PTH         equ     CUSTOM+$0e8
        BPL3PTL         equ     CUSTOM+$0ea
        SPR0PTH         equ     CUSTOM+$120
        COLOR17         equ     CUSTOM+$1a2
        COLOR18         equ     CUSTOM+$1a4
        COLOR19         equ     CUSTOM+$1a6
        COLOR21         equ     CUSTOM+$1aa
        COLOR22         equ     CUSTOM+$1ac
        COLOR23         equ     CUSTOM+$1ae
        COLOR25         equ     CUSTOM+$1b2
        COLOR26         equ     CUSTOM+$1b4
        COLOR27         equ     CUSTOM+$1b6
        COLOR29         equ     CUSTOM+$1ba
        COLOR30         equ     CUSTOM+$1bc
        COLOR31         equ     CUSTOM+$1be
        AUD0LCH         equ     CUSTOM+$0a0
        AUD0LCL         equ     CUSTOM+$0a2
        AUD0LEN         equ     CUSTOM+$0a4
        AUD0PER         equ     CUSTOM+$0a6
        AUD0VOL         equ     CUSTOM+$0a8
        AUD1LCH         equ     CUSTOM+$0b0
        AUD1LCL         equ     CUSTOM+$0b2
        AUD1LEN         equ     CUSTOM+$0b4
        AUD1PER         equ     CUSTOM+$0b6
        AUD1VOL         equ     CUSTOM+$0b8
        AUD2LCH         equ     CUSTOM+$0c0
        AUD2LCL         equ     CUSTOM+$0c2
        AUD2LEN         equ     CUSTOM+$0c4
        AUD2PER         equ     CUSTOM+$0c6
        AUD2VOL         equ     CUSTOM+$0c8
        AUD3LCH         equ     CUSTOM+$0d0
        AUD3LCL         equ     CUSTOM+$0d2
        AUD3LEN         equ     CUSTOM+$0d4
        AUD3PER         equ     CUSTOM+$0d6
        AUD3VOL         equ     CUSTOM+$0d8
        CIAAPRA         equ     $bfe001
        CIAADDRA        equ     $bfe201
        EXECBASE        equ     4
        LVOOldOpenLibrary equ   -408
        LVOOpen         equ     -30
        LVOClose        equ     -36
        LVOWrite        equ     -48
        MODE_NEWFILE    equ     1006
        ; PCHTRC2 uses a fixed 80-byte record containing the complete musical
        ; output contract plus aggregate runtime counters. A full 3264-tick
        ; song remains just below Kickstart 1.x's 256 KiB BSS-section limit.
        ; Trace instrumentation is compiled out of the interactive player.
        PAULINCHE_TRACE_RECORD_BYTES equ 80

                section code,code
                xdef    _start
                xdef    Paulinche_Init
                xdef    Paulinche_Tick
                xdef    Paulinche_Stop

        _start:
                ; /LED is also the switchable Amiga audio low-pass control.
                ; Prime the output latch high before making the pin an output,
                ; so the very first player action bypasses the filter without
                ; a transient low pulse that would briefly enable it.
                bset.b  #1,CIAAPRA
                bset.b  #1,CIAADDRA
                bsr     Paulinche_Init
                IFD     PAULINCHE_TRACE
        .main_trace:
                bsr     Paulinche_WaitFrame
                IFD     PAULINCHE_DISPLAY_SHOWCASE
                bsr     Paulinche_PrepareShowcaseFrame
                ELSE
                bsr     Paulinche_SetBitplanePointer
                ENDC
                ; Trace mode keeps OS interrupts alive for the DH0 write, but a
                ; VERTB landing inside the measured window inflated long ticks
                ; by 6..50 raster lines. Master-disable around the tick keeps
                ; the measurement deterministic; latched requests fire right
                ; after re-enable.
                move.w  #$4000,INTENA
                bsr     Paulinche_Tick
                move.w  #$c000,INTENA
                IFD     PAULINCHE_DISPLAY_SHOWCASE
                bsr     Paulinche_RenderShowcaseFrame
                ELSE
                bsr     Paulinche_DrawDebugUI
                ENDC
                bsr     Paulinche_TraceFrame
                cmp.w   #PAULINCHE_TRACE_FRAMES,Paulinche_TraceFrameCount
                blo     .main_trace
                bsr     Paulinche_Stop
                bsr     Paulinche_PrepareDOSReturn
                bsr     Paulinche_WriteTraceFile
                rts
                ELSE
        .main:
                bsr     Paulinche_WaitFrame
                IFD     PAULINCHE_DISPLAY_SHOWCASE
                bsr     Paulinche_PrepareShowcaseFrame
                ELSE
                bsr     Paulinche_SetBitplanePointer
                ENDC
                bsr     Paulinche_Tick
                IFD     PAULINCHE_DISPLAY_SHOWCASE
                bsr     Paulinche_RenderShowcaseFrame
                ELSE
                bsr     Paulinche_DrawDebugUI
                ENDC
                bra     .main
                ENDC

        Paulinche_Init:
                bsr     Paulinche_Stop
                clr.w   Paulinche_FrameCounter
                clr.w   Paulinche_CurrentRow
                clr.w   Paulinche_PlayedRow
                clr.w   Paulinche_PendingDMAMask
                clr.w   Paulinche_TrigCount
                clr.w   Paulinche_DropCount
                clr.w   Paulinche_DMAEnableCount
                clr.w   Paulinche_LoopRefreshCount
                move.w  #-1,Paulinche_PendingJumpOrder
                move.w  #-1,Paulinche_PendingJumpRow
                IFD     PAULINCHE_DISPLAY_SHOWCASE
                clr.w   Paulinche_ShowcaseSpritePixel
                clr.w   Paulinche_ShowcaseSpriteMessageOffset
                clr.w   Paulinche_ShowcaseSpriteSinePhase
                move.w  #1,Paulinche_ShowcaseSpriteGlyphDirty
                clr.w   Paulinche_ShowcaseUIPhase
                ENDC
                IFND    PAULINCHE_TRACE
                move.w  #$7fff,INTENA
                ENDC
                move.w  #$03f0,DMACON
                bsr     Paulinche_SetupDisplay
                move.w  #PAULINCHE_SPEED,Paulinche_Speed
                move.w  #PAULINCHE_SPEED,Paulinche_RowTicks
                move.w  #PAULINCHE_SPEED,Paulinche_TickInRow   ; force row 0 on the first tick
                move.w  #-1,Paulinche_GrooveIndex             ; first advance wraps to step 0
                IFD     PAULINCHE_TRACE
                move.l  #-1,Paulinche_TraceFrameOffset
                move.l  #-1,Paulinche_TraceFrameOffset+4
                move.l  #-1,Paulinche_TraceGateSubstep
                clr.w   Paulinche_TraceGateOpenMask
                clr.l   Paulinche_TraceEffectiveVolume
                ENDC
                rts

        Paulinche_SetupDisplay:
                IFD     PAULINCHE_DISPLAY_SHOWCASE
                bsr     Paulinche_SetShowcaseBitplanePointers
                move.w  #$3200,BPLCON0
                move.w  #$0000,BPLCON1
                ; In this single-playfield setup PF1P2..0 control sprite
                ; priority. Value four places all sprite pairs over the art.
                move.w  #$0004,BPLCON2
                move.w  #$0000,BPL1MOD
                move.w  #$2c81,DIWSTRT
                move.w  #$2cc1,DIWSTOP
                move.w  #$0038,DDFSTRT
                move.w  #$00d0,DDFSTOP
                move.w  #$0000,COLOR00
                move.w  #$012,COLOR01
                move.w  #$036,COLOR02
                move.w  #$0af,COLOR03
                move.w  #$d81,COLOR04
                move.w  #$fc6,COLOR05
                move.w  #$c12,COLOR06
                move.w  #$fdb,COLOR07
                move.w  #$fff,COLOR17
                move.w  #$002,COLOR18
                move.w  #$0df,COLOR19
                move.w  #$fff,COLOR21
                move.w  #$002,COLOR22
                move.w  #$0df,COLOR23
                move.w  #$fff,COLOR25
                move.w  #$002,COLOR26
                move.w  #$0df,COLOR27
                move.w  #$fff,COLOR29
                move.w  #$002,COLOR30
                move.w  #$0df,COLOR31
                move.w  #$8320,DMACON
                ELSE
                bsr     Paulinche_SetBitplanePointer
                move.w  #$1200,BPLCON0
                move.w  #$0000,BPLCON1
                move.w  #$0000,BPLCON2
                move.w  #$0000,BPL1MOD
                move.w  #$2c81,DIWSTRT
                move.w  #$2cc1,DIWSTOP
                move.w  #$0038,DDFSTRT
                move.w  #$00d0,DDFSTOP
                move.w  #$0000,COLOR00
                move.w  #$0f0f,COLOR01
                bsr     Paulinche_ClearScreen
                move.w  #$8300,DMACON
                ENDC
                rts

                IFD     PAULINCHE_DISPLAY_SHOWCASE
        ; The display side is a strict caller: neither pointer maintenance nor
        ; sprite generation may leak a CPU register into the replayer.
        Paulinche_PrepareShowcaseFrame:
                movem.l d0-d7/a0-a6,-(sp)
                bsr     Paulinche_SetShowcaseBitplanePointers
                bsr     Paulinche_UpdateShowcaseSprites
                movem.l (sp)+,d0-d7/a0-a6
                rts

        Paulinche_RenderShowcaseFrame:
                movem.l d0-d7/a0-a6,-(sp)
                bsr     Paulinche_DrawShowcaseUI
                movem.l (sp)+,d0-d7/a0-a6
                rts

        Paulinche_SetShowcaseBitplanePointers:
                lea     Paulinche_ShowcaseBitplanes,a0
                move.l  a0,d0
                swap    d0
                move.w  d0,BPL1PTH
                swap    d0
                move.w  d0,BPL1PTL
                lea     10240(a0),a0
                move.l  a0,d0
                swap    d0
                move.w  d0,BPL2PTH
                swap    d0
                move.w  d0,BPL2PTL
                lea     10240(a0),a0
                move.l  a0,d0
                swap    d0
                move.w  d0,BPL3PTH
                swap    d0
                move.w  d0,BPL3PTL
                bsr     Paulinche_SetShowcaseSpritePointers
                rts

        Paulinche_SetShowcaseSpritePointers:
                movem.l d0-d1/a0-a1,-(sp)
                lea     SPR0PTH,a0
                lea     Paulinche_ShowcaseSprites,a1
                moveq   #8-1,d1
        .sprite_pointer_loop:
                move.l  a1,d0
                swap    d0
                move.w  d0,(a0)
                swap    d0
                move.w  d0,2(a0)
                addq.l  #4,a0
                lea     \(OCSShowcaseSpriteFont.spriteBytes)(a1),a1
                dbra    d1,.sprite_pointer_loop
                movem.l (sp)+,d0-d1/a0-a1
                rts
                ENDC

        ; The copper is disabled, so nothing reloads BPL1PT at the top of a
        ; frame. Without this the bitplane DMA pointer runs off into chip RAM
        ; after frame one and renders garbage. Rewrite it every VBlank.
                IFND    PAULINCHE_DISPLAY_SHOWCASE
        Paulinche_SetBitplanePointer:
                lea     Paulinche_Bitplane,a0
                move.l  a0,d0
                swap    d0
                move.w  d0,BPL1PTH
                swap    d0
                move.w  d0,BPL1PTL
                rts

        Paulinche_ClearScreen:
                lea     Paulinche_Bitplane,a0
                move.w  #5120-1,d0
        .clear:
                clr.w   (a0)+
                dbra    d0,.clear
                rts
                ENDC

        Paulinche_Tick:
                ; Budget target: \(String(format: "%.1f", package.profile.playerRasterLineBudget)) raster lines per frame.
                move.w  #$0f00,COLOR00
                bsr     Paulinche_RasterLine
                move.w  d0,Paulinche_TickStartLine
                addq.w  #1,Paulinche_FrameCounter
                move.w  Paulinche_TickInRow,d0
                addq.w  #1,d0
                cmp.w   Paulinche_RowTicks,d0
                blo.s   .effect_tick
                moveq   #0,d0                 ; new row: tick 0
                move.w  d0,Paulinche_TickInRow
                bsr     Paulinche_AdvanceRowTicks
                bsr     Paulinche_ProcessRow
                ; Row events update logical state only. Resolve gain once per
                ; channel after the complete row, instead of scaling old state
                ; here and then scaling each changed volume a second time.
                bsr     Paulinche_RestoreBaseOutputs
                bra.s   .done
        .effect_tick:
                move.w  d0,Paulinche_TickInRow
                ; Effect ticks still need the unmodulated base before their
                ; transient arpeggio/vibrato/tremolo, macros, release and gate.
                bsr     Paulinche_RestoreBaseOutputs
                bsr     Paulinche_ApplyTickEffects
        .done:
                ; Finish note restarts in this tick. Leaving DMA disabled until
                ; the next VBlank punched a full ~20 ms hole into every attack.
                ; The restart is split around the macro work: Begin settles and
                ; re-enables DMA, Paula's pointer-latch window then elapses
                ; while Paulinche_ApplyWaveMacros does real work, and Finish
                ; only tops up whatever latch time remains before touching the
                ; repeat registers — the former second busy-wait was exactly
                ; the raster headroom dense trigger rows were missing.
                ; Begin/volume-commit/finish/stats are inlined: each had this
                ; one caller, and four bsr/rts pairs on the unconditional
                ; per-tick path were measurable raster in the budget build.
                ; --- begin DMA restarts (settle window credit, then enable) ---
                move.w  Paulinche_PendingDMAMask,d0
                beq.s   .no_dma_begin
                bsr     Paulinche_WaitDMASlot
                move.w  Paulinche_PendingDMAMask,d0
                or.w    #$8200,d0             ; SET/CLR + DMA master + queued audio channels
                move.w  d0,DMACON
                addq.w  #1,Paulinche_DMAEnableCount
                bsr     Paulinche_RasterLine
                move.w  d0,Paulinche_DMAOnLine
        .no_dma_begin:
                bsr     Paulinche_ApplyWaveMacros
                \(usesSongModulation ? "addq.l  #8,Paulinche_SongBankCursor" : "")
                ; Volume layers compose in ChannelVU. Commit once only after
                ; release/gate processing, so a final zero is never preceded
                ; by a short base- or macro-volume leak within this VBlank.
                lea     Paulinche_ChannelVU,a2
                lea     AUD0LCH,a1
                IFD     PAULINCHE_TRACE
                lea     Paulinche_TraceEffectiveVolume,a0
                ENDC
        \(volumeCommitAssembly)
                ; --- finish DMA restarts (pointer-latch top-up + loop regs) ---
                move.w  Paulinche_PendingDMAMask,d0
                beq.s   .no_dma_finish
                move.w  Paulinche_DMAOnLine,d3
        .latch:
                bsr     Paulinche_RasterLine
                sub.w   d3,d0
                bpl.s   .latch_delta
                add.w   #312,d0
        .latch_delta:
                cmp.w   #2,d0
                blo.s   .latch
                bsr     Paulinche_RefreshLoops
                clr.l   Paulinche_ChannelDMADelay
        .no_dma_finish:
                ; --- raster stats (measurement window ends here) ---
                bsr     Paulinche_RasterLine
                move.w  d0,d1
                move.w  Paulinche_TickStartLine,d0
                sub.w   d0,d1
                bpl.s   .raster_positive
                add.w   #312,d1
        .raster_positive:
                move.w  d1,Paulinche_LastRasterLines
                cmp.w   Paulinche_MaxRasterLines,d1
                bls.s   .raster_done
                move.w  d1,Paulinche_MaxRasterLines
        .raster_done:
                clr.w   Paulinche_PendingDMAMask
                move.w  #$0000,COLOR00
                rts

        ; Logical tracker volume and instrument output gain are separate state.
        ; in: d1 = logical volume 0..64, d5 = channel
        ; out: d1 = Paula volume 0..64, d0/a2 preserved
        Paulinche_ScaleVolume:
                movem.l d0/a2,-(sp)
                moveq   #0,d0
                lea     Paulinche_ChannelInstrumentGain,a2
                move.b  0(a2,d5.w),d0
                mulu    d0,d1
                lsr.l   #6,d1
                movem.l (sp)+,d0/a2
                rts

        Paulinche_StoreOutputPeriodD0:
                movem.l d0-d1/a0,-(sp)
                bra.s   Paulinche_StoreOutputPeriod
        Paulinche_StoreOutputPeriodD1:
                movem.l d0-d1/a0,-(sp)
                move.w  d1,d0
                bra.s   Paulinche_StoreOutputPeriod
        Paulinche_StoreOutputPeriodD3:
                movem.l d0-d1/a0,-(sp)
                move.w  d3,d0
        Paulinche_StoreOutputPeriod:
                move.w  d5,d1
                add.w   d1,d1
                lea     Paulinche_ChannelOutputPeriod,a0
                move.w  d0,0(a0,d1.w)
                movem.l (sp)+,d0-d1/a0
                rts

        ; Fully inlined: this restore runs for all four channels on every
        ; tick, so the former ScaleVolume/StoreOutputPeriodD1 subroutine
        ; pairs (bsr + movem save/restore each) were ~2 raster lines of
        ; unconditional per-tick baseline. All five arrays walk
        ; sequentially, so post-increment replaces every indexed access.
        Paulinche_RestoreBaseOutputs:
                lea     Paulinche_ChannelPeriod,a0
                lea     Paulinche_ChannelOutputPeriod,a2
                lea     Paulinche_ChannelVolume,a3
                lea     Paulinche_ChannelInstrumentGain,a5
                lea     Paulinche_ChannelVU,a4
                lea     AUD0LCH,a1
        \(baseOutputRestoreAssembly)
                rts

        ; Sync once per frame deep inside vertical blank (~300). The raster
        ; reader below retries transitions of V8, including the PAL frame wrap.
        Paulinche_WaitFrame:
        .wait_active:
                bsr     Paulinche_RasterLine
                cmp.w   #300,d0
                bhs.s   .wait_active
        .wait_blank:
                bsr     Paulinche_RasterLine
                cmp.w   #300,d0
                blo.s   .wait_blank
                rts

        Paulinche_RasterLine:
        .raster_retry:
                ; A 68000 long read uses two 16-bit bus cycles. Check V8 again
                ; after VHPOSR so neither 255->256 nor 311->0 can mix frames.
                move.l  VPOSR,d0
                swap    d0
                cmp.w   VPOSR,d0
                bne.s   .raster_retry
                and.w   #1,d0
                rol.l   #8,d0                 ; V8 at bit 8, VHPOSR's Y at 0..7
                move.w  d0,d1
                rts

        ; Pick the tick count for the row we are about to play. With no groove
        ; the row length is the fixed song speed. A groove is a small per-row
        ; tick pattern (Paulinche_GrooveTable); stepping through it makes the
        ; average row length land between two whole-frame speeds and yields
        ; swing -- all on the fixed 50 Hz VBlank tick, no CIA timer. The groove
        ; supersedes Fxx set-speed while it is active.
        Paulinche_AdvanceRowTicks:
                move.w  Paulinche_GrooveLength,d0
                beq.s   .use_speed
                move.w  Paulinche_GrooveIndex,d1
                addq.w  #1,d1
                cmp.w   d0,d1
                blo.s   .index_ok
                moveq   #0,d1
        .index_ok:
                move.w  d1,Paulinche_GrooveIndex
                add.w   d1,d1                 ; word index into the groove table
                lea     Paulinche_GrooveTable,a0
                move.w  0(a0,d1.w),Paulinche_RowTicks
                rts
        .use_speed:
                move.w  Paulinche_Speed,Paulinche_RowTicks
                rts

        Paulinche_ProcessRow:
                ; empty cells carry no effect, so reset all four channels first;
                ; events below re-arm the effect for the channels they touch.
                lea     Paulinche_ChannelEffect,a1
                clr.l   (a1)
                lea     Paulinche_ChannelEffectArg,a1
                clr.l   (a1)
                clr.b   Paulinche_ActiveGateMask
                IFD     PAULINCHE_TRACE
                move.l  #-1,Paulinche_TraceGateSubstep
                clr.w   Paulinche_TraceGateOpenMask
                ENDC
                move.b  Paulinche_ActiveNativeReleaseMask,Paulinche_ActiveNativeVolumeMask
                move.w  #-1,Paulinche_PendingJumpOrder
                move.w  #-1,Paulinche_PendingJumpRow
                move.w  Paulinche_CurrentRow,d0
                cmp.w   #PAULINCHE_PLAY_ROWS,d0
                blo.s   .row_in_range
                clr.w   Paulinche_CurrentRow
                moveq   #0,d0
        .row_in_range:
                move.w  d0,Paulinche_PlayedRow    ; row about to play, before the +1 below
                ; The order/pattern/local-row resolution for the trace record
                ; moved into Paulinche_TraceFrame: it is pure trace bookkeeping
                ; derived from Paulinche_PlayedRow, and its FindOrderForRow
                ; scan plus a seven-register movem pair was charged to every
                ; row tick inside the measured raster window.
                addq.w  #1,Paulinche_CurrentRow
                lsl.w   #2,d0
                \(usesSongModulation ? "lea     Paulinche_SongBankRows,a0\n        move.l  0(a0,d0.w),Paulinche_SongBankCursor" : "")
                lea     Paulinche_PlayRowTable,a0
                move.l  0(a0,d0.w),a0
                moveq   #0,d7
                move.b  (a0)+,d7              ; event count
                ; The former alignment pad now carries the compile-time DMA
                ; stop mask: one DMACON write stops every certainly-
                ; retriggering channel before any event is decoded, so the
                ; whole row's processing pays into Paula's settle window.
                moveq   #0,d0
                move.b  (a0)+,d0
                move.b  d0,Paulinche_RowStopMask
                beq.s   .no_row_stops
                move.w  d0,DMACON             ; CLR-mode: stop the masked channels
                move.l  VPOSR,Paulinche_DMAOffVPos
        .no_row_stops:
                tst.w   d7
                beq     .row_done
                subq.w  #1,d7
        ; Paulinche_ApplyEvent is inlined here: one bsr/rts pair per cell on
        ; the row tick was measurable raster on dense four-trigger rows.
        .event_loop:
                moveq   #0,d5
                move.b  (a0)+,d5              ; channel
                cmp.w   #4,d5
                bhs     .skip_payload
                moveq   #0,d6
                move.b  (a0)+,d6              ; flags
                move.w  (a0)+,d3              ; period
                moveq   #0,d4
                move.b  (a0)+,d4              ; volume
                moveq   #0,d0
                move.b  (a0)+,d0              ; effect number
                moveq   #0,d1
                move.b  (a0)+,d1              ; effect argument
                moveq   #0,d2
                move.b  (a0)+,d2              ; pre-resolved instrument default volume
                lsl.w   #8,d2
                move.b  (a0)+,d2              ; quantized instrument output gain
                addq.l  #1,a0                 ; alignment pad before native long
                btst    #4,d6
                beq     .effect_loaded
                lea     Paulinche_ChannelEffect,a2
                move.b  d0,0(a2,d5.w)
                lea     Paulinche_ChannelEffectArg,a2
                move.b  d1,0(a2,d5.w)
                cmp.b   #17,d0               ; Hxx native rhythmic gate
                bne.s   .gate_flag_loaded
                bset    d5,Paulinche_ActiveGateMask
                bset    d5,Paulinche_ActiveNativeVolumeMask
        .gate_flag_loaded:
                ; 4xy/7xy speed/depth persist across rows (ProTracker "0 =
                ; continue" memory). Volume-slide memory for A00/600 is
                ; updated in the same row decoder below; tone-portamento
                ; continuation remains separate. Update memory only on the nonzero
                ; nibble(s) this row actually specifies.
                cmp.b   #4,d0
                beq.s   .fx_vibrato_param
                cmp.b   #7,d0
                beq.s   .fx_tremolo_param
                cmp.b   #6,d0
                beq.s   .fx_volume_slide_param
                cmp.b   #10,d0
                beq.s   .fx_volume_slide_param
                bra     .effect_loaded
        .fx_vibrato_param:
                move.w  d1,d0
                lsr.w   #4,d0
                beq.s   .fx_vib_depth
                lea     Paulinche_ChannelVibratoSpeed,a2
                move.b  d0,0(a2,d5.w)
        .fx_vib_depth:
                move.w  d1,d0
                and.w   #$0f,d0
                beq.s   .effect_loaded
                lea     Paulinche_ChannelVibratoDepth,a2
                move.b  d0,0(a2,d5.w)
                bra     .effect_loaded
        .fx_tremolo_param:
                move.w  d1,d0
                lsr.w   #4,d0
                beq.s   .fx_trem_depth
                lea     Paulinche_ChannelTremoloSpeed,a2
                move.b  d0,0(a2,d5.w)
        .fx_trem_depth:
                move.w  d1,d0
                and.w   #$0f,d0
                beq.s   .effect_loaded
                lea     Paulinche_ChannelTremoloDepth,a2
                move.b  d0,0(a2,d5.w)
                bra.s   .effect_loaded
        .fx_volume_slide_param:
                tst.b   d1
                beq.s   .effect_loaded
                lea     Paulinche_ChannelVolumeSlideArg,a2
                move.b  d1,0(a2,d5.w)
        .effect_loaded:
                move.l  (a0)+,d0              ; native 16.16 effect parameter
                btst    #4,d6
                beq.s   .native_effect_loaded
                lea     Paulinche_ChannelEffect,a2
                cmp.b   #16,0(a2,d5.w)        ; Gxx precise tone portamento
                beq.s   .native_precise_glide
                cmp.b   #18,0(a2,d5.w)        ; Ixx native note off
                beq.s   .native_note_off
                bra.s   .native_effect_loaded
        .native_precise_glide:
                tst.l   d0
                beq.s   .native_effect_loaded ; G00 without metadata continues the previous rate
                move.w  d5,d1
                lsl.w   #2,d1                 ; channel * 4
                lea     Paulinche_ChannelPreciseGlideSpeed,a2
                move.l  d0,0(a2,d1.w)
                btst    #0,d6
                beq.s   .native_effect_loaded ; continuation row: preserve the fractional position
                move.w  d5,d1
                add.w   d1,d1                 ; channel * 2
                lea     Paulinche_ChannelPeriod,a2
                moveq   #0,d0
                move.w  0(a2,d1.w),d0
                swap    d0                    ; current integer period -> 16.16
                add.w   d1,d1                 ; channel * 4
                lea     Paulinche_ChannelPreciseGlidePeriod,a2
                move.l  d0,0(a2,d1.w)
                bra.s   .native_effect_loaded
        .native_note_off:
                move.w  d5,d1
                add.w   d1,d1                 ; channel * 2
                lea     Paulinche_ChannelNativeReleaseScale,a2
                move.w  #256,0(a2,d1.w)
                lea     Paulinche_ChannelNativeReleaseStep,a2
                move.w  d0,0(a2,d1.w)
                bset    d5,Paulinche_ActiveNativeReleaseMask
                bset    d5,Paulinche_ActiveNativeVolumeMask
        .native_effect_loaded:
                ; Stufe-2 beat anchor: every event carries the precomputed
                ; loop re-entry word ($ffff = unanchored); a4 hands it to the
                ; note-trigger paths below without touching memory.
                movea.w (a0)+,a4

                move.w  d5,d0
                lsl.w   #4,d0
                lea     AUD0LCH,a1
                adda.w  d0,a1                 ; a1 = AUDx base
                btst    #1,d6
                beq.s   .gain_loaded
                lea     Paulinche_ChannelInstrumentGain,a2
                move.b  d2,0(a2,d5.w)
        .gain_loaded:
                cmp.b   #15,d6                ; note + instrument + period + volume, no effect
                beq     .fast_note_instrument_volume
                cmp.b   #31,d6                ; same note with an effect
                bne.s   .explicit_volume
                lea     Paulinche_ChannelEffect,a2
                tst.b   0(a2,d5.w)           ; 0xy has no tick-0 action
                beq     .fast_note_instrument_volume

                ; --- explicit volume column (overrides the instrument default) ---
        .explicit_volume:
                btst    #3,d6
                beq.s   .sel_instrument
                lea     Paulinche_ChannelVolume,a2
                move.b  d4,0(a2,d5.w)

                ; --- instrument column SELECTS the channel's sample (ProTracker
                ; does not retrigger here; a later note does). Updates the cached
                ; sample pointer/length, the deferred loop registers, and, unless
                ; an explicit volume was given this row, the default volume. ---
        .sel_instrument:
                btst    #1,d6
                beq     .skip_sample_payload
                btst    #3,d6
                bne.s   .have_volume
                move.w  d2,d4                 ; default volume in the high byte
                lsr.w   #8,d4
                lea     Paulinche_ChannelVolume,a2
                move.b  d4,0(a2,d5.w)
        .have_volume:
                move.w  d5,d0
                lsl.w   #2,d0                 ; channel * 4 (long index for all caches)

                lea     Paulinche_ChannelSamplePtr,a3
                move.l  (a0)+,d2              ; sample start
                move.l  d2,0(a3,d0.w)
                lea     Paulinche_ChannelSampleLen,a3
                move.l  (a0)+,d1              ; sample length in words
                move.l  d1,0(a3,d0.w)
                lea     Paulinche_ChannelLoopPtr,a3
                move.l  (a0)+,d4              ; repeat pointer
                move.l  d4,0(a3,d0.w)
                lea     Paulinche_ChannelMacroBase,a3
                move.l  d4,0(a3,d0.w)         ; frame-bank base (after a hybrid prelude)
                lea     Paulinche_ChannelLoopLen,a3
                move.l  (a0)+,d4              ; repeat length in words
                move.l  d4,0(a3,d0.w)
                lea     Paulinche_ChannelMacroCache,a3
                move.l  (a0)+,d4              ; wave macro (0 = plain sample)
                move.l  d4,0(a3,d0.w)
                bra.s   .effect_tick0
        .skip_sample_payload:
                \(usesPatternTimbre ? """
                btst    #5,d6               ; note-only pattern-clock macro override
                beq.s   .skip_timbre_macro
                move.w  d5,d0
                lsl.w   #2,d0
                lea     Paulinche_ChannelMacroCache,a3
                move.l  16(a0),0(a3,d0.w)
                lea     Paulinche_ChannelSamplePtr,a3
                move.l  (a0),0(a3,d0.w)
        .skip_timbre_macro:
        """ : "")
                lea     20(a0),a0

                ; --- tick-0 effect actions that need no note: Cxx sets the
                ; channel volume, Fxx (xx < $20) sets the song speed. Everything
                ; else acts on the in-between ticks (Paulinche_ApplyTickEffects).
                ; These handlers must stay off d1: it still holds the payload
                ; sample length that the note trigger below relies on. Clobbering
                ; it dropped (arg 0) or truncated (arg as AUDxLEN) any note that
                ; shared its row with a Cxx/Fxx command. ---
        .effect_tick0:
                btst    #4,d6
                beq   .do_period
                lea     Paulinche_ChannelEffect,a2
                move.b  0(a2,d5.w),d0
                cmp.b   #12,d0                ; Cxx set volume
                bne.s   .fx0_speed
                lea     Paulinche_ChannelEffectArg,a2
                moveq   #0,d0
                move.b  0(a2,d5.w),d0
                cmp.w   #64,d0
                bls.s   .fx0_vol_ok
                moveq   #64,d0
        .fx0_vol_ok:
                lea     Paulinche_ChannelVolume,a2
                move.b  d0,0(a2,d5.w)
                bra   .do_period
        .fx0_speed:
                cmp.b   #15,d0                ; Fxx
                bne.s   .fx0_posjump
                lea     Paulinche_ChannelEffectArg,a2
                moveq   #0,d0
                move.b  0(a2,d5.w),d0
                beq   .do_period            ; F00 -> ignore
                cmp.w   #$20,d0
                bhs   .do_period            ; >= $20 is tempo (CIA driven) -> unhandled
                move.w  d0,Paulinche_Speed
                bra   .do_period

        ; Bxx/Dxx only ARM a request here (Paulinche_PendingJumpOrder/Row);
        ; Paulinche_ResolveSongFlow (called once at the end of
        ; Paulinche_ProcessRow, after every channel's event this row) does the
        ; actual jump. Like Cxx/Fxx above, these stay off d1/d2: both still
        ; hold payload the note-trigger path below depends on.
        .fx0_posjump:
                cmp.b   #11,d0                ; Bxx position jump
                bne.s   .fx0_patbreak
                lea     Paulinche_ChannelEffectArg,a2
                moveq   #0,d0
                move.b  0(a2,d5.w),d0
                move.w  d0,Paulinche_PendingJumpOrder
                bra   .do_period
        .fx0_patbreak:
                cmp.b   #13,d0                ; Dxx pattern break
                bne   .do_period
                lea     Paulinche_ChannelEffectArg,a2
                moveq   #0,d0
                move.b  0(a2,d5.w),d0
                move.w  d0,-(sp)               ; raw BCD byte, decoded without a second data register
                lsr.w   #4,d0                  ; tens nibble
                mulu    #10,d0
                and.w   #$0f,(sp)               ; ones nibble, in place on the stack
                add.w   (sp)+,d0                ; d0 = tens*10 + ones (target pattern's row count clamps it later)
                move.w  d0,Paulinche_PendingJumpRow

                ; --- note column: tone portamento (3xx) only retargets the slide;
                ; every other case sets the pitch and RETRIGGERS the channel's
                ; current sample from the start (with or without a new instrument).
                ; Paula plays the whole sample once; Paulinche_RefreshLoops swaps
                ; in the loop or silent point on the next tick. ---
        .do_period:
                btst    #2,d6
                beq     .event_next
                tst.w   d3
                beq     .event_next
                move.w  d5,d0
                add.w   d0,d0                 ; channel * 2 (word caches)
                btst    #4,d6
                beq.s   .note_trigger
                lea     Paulinche_ChannelEffect,a2
                cmp.b   #3,0(a2,d5.w)         ; classic tone portamento?
                beq.s   .tone_target
                cmp.b   #16,0(a2,d5.w)        ; precise Gxx tone portamento?
                beq.s   .tone_target
                cmp.b   #19,0(a2,d5.w)        ; Lxx legato tie?
                bne.s   .note_trigger
                ; A tie lands on the new pitch on tick 0 and keeps DMA, the
                ; macro position and every envelope of the running note.
                lea     Paulinche_ChannelPeriod,a2
                move.w  d3,0(a2,d0.w)
                move.w  d3,Paulinche_ChannelOutputPeriod-Paulinche_ChannelPeriod(a2,d0.w)
                move.w  d3,Paulinche_ChannelTargetPeriod-Paulinche_ChannelPeriod(a2,d0.w)
                moveq   #0,d4
                move.w  d3,d4
                swap    d4                    ; tied period in 16.16
                add.w   d0,d0                 ; channel * 4
                lea     Paulinche_ChannelPreciseGlidePeriod,a2
                move.l  d4,0(a2,d0.w)
                bra     .event_next
        .tone_target:
                lea     Paulinche_ChannelTargetPeriod,a2
                move.w  d3,0(a2,d0.w)         ; slide toward this note, do not retrigger
                bra     .event_next
        .note_trigger:
                ; Period, output mirror, and porta target share the channel
                ; word block — one base register, three displacement stores,
                ; no subroutine on this raster-critical trigger path.
                lea     Paulinche_ChannelPeriod,a2
                move.w  d3,0(a2,d0.w)
                move.w  d3,Paulinche_ChannelOutputPeriod-Paulinche_ChannelPeriod(a2,d0.w)
                move.w  d3,Paulinche_ChannelTargetPeriod-Paulinche_ChannelPeriod(a2,d0.w) ; keep the porta target in sync
                moveq   #0,d4
                move.w  d3,d4
                swap    d4                    ; triggered period in 16.16
                move.w  d5,d0
                lsl.w   #2,d0                 ; channel * 4
                lea     Paulinche_ChannelPreciseGlidePeriod,a2
                move.l  d4,0(a2,d0.w)

                move.w  d5,d0
                lsl.w   #2,d0                 ; channel * 4
                btst    #1,d6
                bne.s   .check_selected_sample
                lea     Paulinche_ChannelSampleLen,a2
                move.l  0(a2,d0.w),d1         ; sample length in words
                beq.s   .drop_sample
                lea     Paulinche_ChannelSamplePtr,a2
                move.l  0(a2,d0.w),d2         ; sample start
                bra.s   .have_sample
        .check_selected_sample:
                tst.l   d1
                bne.s   .have_sample
        .drop_sample:
                addq.w  #1,Paulinche_DropCount    ; note wanted but no sample cached
                bra     .event_next
        .have_sample:
                ; Fallback stop for retriggers the exporter could not prove at
                ; compile time (sample presence unknown): the row-start mask
                ; already stopped every certain channel before event decode.
                move.w  d5,d4
                add.w   d4,d4
                btst    d5,Paulinche_RowStopMask
                bne.s   .row_mask_stopped
                lea     Paulinche_DMAClearTable,a3
                move.w  0(a3,d4.w),DMACON     ; stop channel DMA
                move.l  VPOSR,Paulinche_DMAOffVPos
        .row_mask_stopped:
                addq.w  #1,Paulinche_TrigCount    ; a real DMA retrigger was queued
                IFD     PAULINCHE_TRACE
                ; d4 still holds channel*2 from the stop block; a3 is
                ; re-loaded right below — no register save needed.
                lea     Paulinche_TraceFrameOffset,a3
                move.w  #-1,0(a3,d4.w)
                ENDC
                lea     Paulinche_ChannelNoteCutStep,a3
                clr.b   0(a3,d5.w)                ; a fresh note cancels any note-cut fade
                ; Songs that never use 4xy/7xy -- the common case -- never pay
                ; the bsr/movem cost below: only call through when this channel
                ; actually has stale vibrato/tremolo depth to clear.
        \(usesPatternVibratoTremolo ? retriggerModulationResetAssembly(prefix: "slow") : "        ; no pattern vibrato/tremolo can leave stale depth in this song")

                ; arm the selected wave macro (0 for plain samples) and rewind
                ; it; entry 0 is applied by Paulinche_ApplyWaveMacros in this
                ; same tick, so pitch/timbre envelopes start on the note.
                ; One base register serves the whole contiguous macro state
                ; block (Cache/Ptr/Base/Delay/Pos/LoopReentry) — dense trigger
                ; frames have no raster headroom for a lea per array.
                lea     Paulinche_ChannelMacroPtr,a3
                move.l  Paulinche_ChannelMacroCache-Paulinche_ChannelMacroPtr(a3,d0.w),d4
                move.l  d4,0(a3,d0.w)
                clr.w   Paulinche_ChannelMacroDelay-Paulinche_ChannelMacroPtr(a3,d0.w)
                tst.l   d4
                beq.s   .macro_delay_done
        \(usesPatternTimbre ? patternTimbrePreludeBypassAssembly(prefix: "") : "")
                cmp.l   Paulinche_ChannelMacroBase-Paulinche_ChannelMacroPtr(a3,d0.w),d2 ; pure WT: trigger and frame-bank base match
                beq.s   .macro_delay_done
                move.w  d1,d4                 ; hybrid PCM length in words
                mulu    d3,d4                 ; Paula time is proportional to LEN * PERIOD
                cmp.l   #2324460915,d4         ; maximum safe 16-bit PAL tick quotient
                bhi.s   .macro_delay_cap
                add.l   #35468,d4             ; ceil((LEN * PERIOD) / 35469)
                divu    #35469,d4              ; PAL 50 Hz tick count
                bra.s   .macro_delay_store
        .macro_delay_cap:
                move.w  #-1,d4
        .macro_delay_store:
                move.w  d4,Paulinche_ChannelMacroDelay-Paulinche_ChannelMacroPtr(a3,d0.w)
        .macro_delay_done:
                move.w  d5,d4
                add.w   d4,d4
                move.w  #-1,Paulinche_ChannelMacroPos-Paulinche_ChannelMacroPtr(a3,d4.w)
                \(usesMacroTickHold ? "clr.w   Paulinche_ChannelMacroHold-Paulinche_ChannelMacroPtr(a3,d4.w)" : "")
                move.w  a4,Paulinche_ChannelMacroLoopReentry-Paulinche_ChannelMacroPtr(a3,d4.w)

                move.w  d5,d0
                add.w   d0,d0                 ; channel * 2 (DMA tables)
        \(usesSongModulation ? songBankTriggerAssembly(prefix: "slow_") : "")
                lea     Paulinche_DMAClearTable,a3
                move.w  d1,4(a1)              ; AUDxLEN = whole sample, words
                move.l  d2,d4
                swap    d4
                move.w  d4,(a1)               ; AUDxLCH
                move.w  d2,2(a1)              ; AUDxLCL
                move.w  Paulinche_DMABitTable-Paulinche_DMAClearTable(a3,d0.w),d1
                or.w    d1,Paulinche_PendingDMAMask
                lea     Paulinche_ChannelLoopDelay,a3
                move.b  #1,Paulinche_ChannelDMADelay-Paulinche_ChannelLoopDelay(a3,d5.w) ; queued for the shared same-tick restart
                move.b  #1,0(a3,d5.w)         ; refresh repeat regs after DMA latched the start
                bra     .event_next           ; slow-path event complete (former routine end)

                ; Common authored hot path: note + instrument + volume, with
                ; no effect or tick arpeggio. The row decoder already cached
                ; 0xy, whose pitch changes start on tick 1.
        .fast_note_instrument_volume:
                lea     Paulinche_ChannelVolume,a2
                move.b  d4,0(a2,d5.w)

                move.w  d5,d0
                lsl.w   #2,d0                 ; channel * 4 (long caches)
                lea     Paulinche_ChannelSamplePtr,a3
                move.l  (a0)+,d2              ; sample start
                move.l  d2,0(a3,d0.w)
                move.l  (a0)+,d1              ; sample length in words
                move.l  d1,Paulinche_ChannelSampleLen-Paulinche_ChannelSamplePtr(a3,d0.w)
                move.l  (a0)+,d4              ; repeat pointer
                move.l  d4,Paulinche_ChannelLoopPtr-Paulinche_ChannelSamplePtr(a3,d0.w)
                move.l  d4,Paulinche_ChannelMacroBase-Paulinche_ChannelSamplePtr(a3,d0.w)
                move.l  (a0)+,d4              ; repeat length in words
                move.l  d4,Paulinche_ChannelLoopLen-Paulinche_ChannelSamplePtr(a3,d0.w)
                move.l  (a0)+,d4              ; wave macro (0 = plain sample)
                move.l  d4,Paulinche_ChannelMacroCache-Paulinche_ChannelSamplePtr(a3,d0.w)
                tst.l   d1
                beq     .fast_drop
                ; Fallback stop, same reasoning as .have_sample in the slow
                ; path; the row-start mask covers every provable retrigger.
                btst    d5,Paulinche_RowStopMask
                bne.s   .fast_mask_stopped
                move.l  d4,-(sp)
                move.w  d5,d4
                add.w   d4,d4
                lea     Paulinche_DMAClearTable,a3
                move.w  0(a3,d4.w),DMACON     ; stop channel DMA
                move.l  VPOSR,Paulinche_DMAOffVPos
                move.l  (sp)+,d4
        .fast_mask_stopped:

                ; a2 still points at ChannelVolume; NoteCutStep is within indexed
                ; byte-displacement range, saving one LEA on this critical path.
                clr.b   Paulinche_ChannelNoteCutStep-Paulinche_ChannelVolume(a2,d5.w)
        \(usesPatternVibratoTremolo ? retriggerModulationResetAssembly(prefix: "fast") : "        ; no pattern vibrato/tremolo can leave stale depth in this song")
                lea     Paulinche_ChannelMacroPtr,a3
                move.l  d4,0(a3,d0.w)
                clr.w   Paulinche_ChannelMacroDelay-Paulinche_ChannelMacroPtr(a3,d0.w)
                tst.l   d4
                beq.s   .fast_macro_delay_done
        \(usesPatternTimbre ? patternTimbrePreludeBypassAssembly(prefix: "fast_") : "")
                cmp.l   Paulinche_ChannelMacroBase-Paulinche_ChannelMacroPtr(a3,d0.w),d2
                beq.s   .fast_macro_delay_done
                move.w  d1,d4
                mulu    d3,d4
                cmp.l   #2324460915,d4
                bhi.s   .fast_macro_delay_cap
                add.l   #35468,d4
                divu    #35469,d4
                bra.s   .fast_macro_delay_store
        .fast_macro_delay_cap:
                move.w  #-1,d4
        .fast_macro_delay_store:
                move.w  d4,Paulinche_ChannelMacroDelay-Paulinche_ChannelMacroPtr(a3,d0.w)
        .fast_macro_delay_done:
                move.w  d5,d4
                add.w   d4,d4
                move.w  #-1,Paulinche_ChannelMacroPos-Paulinche_ChannelMacroPtr(a3,d4.w)
                \(usesMacroTickHold ? "clr.w   Paulinche_ChannelMacroHold-Paulinche_ChannelMacroPtr(a3,d4.w)" : "")
                move.w  a4,Paulinche_ChannelMacroLoopReentry-Paulinche_ChannelMacroPtr(a3,d4.w)

                move.w  d5,d0
                add.w   d0,d0                 ; channel * 2 (word caches)
                ; Same three-displacement-store shape as .note_trigger: no
                ; subroutine and no second lea on the dense-row hot path.
                lea     Paulinche_ChannelPeriod,a2
                move.w  d3,0(a2,d0.w)
                move.w  d3,Paulinche_ChannelOutputPeriod-Paulinche_ChannelPeriod(a2,d0.w)
                move.w  d3,Paulinche_ChannelTargetPeriod-Paulinche_ChannelPeriod(a2,d0.w)
                moveq   #0,d4
                move.w  d3,d4
                swap    d4                    ; triggered period in 16.16
                move.w  d5,d0
                lsl.w   #2,d0                 ; channel * 4
                lea     Paulinche_ChannelPreciseGlidePeriod,a2
                move.l  d4,0(a2,d0.w)

                addq.w  #1,Paulinche_TrigCount
                move.w  d5,d0
                add.w   d0,d0                 ; channel * 2 (trace marker + DMA tables)
        \(usesSongModulation ? songBankTriggerAssembly(prefix: "fast_") : "")
                IFD     PAULINCHE_TRACE
                lea     Paulinche_TraceFrameOffset,a3
                move.w  #-1,0(a3,d0.w)
                ENDC
                lea     Paulinche_DMAClearTable,a3
                move.w  d1,4(a1)
                move.l  d2,d4
                swap    d4
                move.w  d4,(a1)
                move.w  d2,2(a1)
                move.w  Paulinche_DMABitTable-Paulinche_DMAClearTable(a3,d0.w),d1
                or.w    d1,Paulinche_PendingDMAMask
                lea     Paulinche_ChannelLoopDelay,a3
                move.b  #1,Paulinche_ChannelDMADelay-Paulinche_ChannelLoopDelay(a3,d5.w)
                move.b  #1,0(a3,d5.w)
                bra     .event_next
        .fast_drop:
                addq.w  #1,Paulinche_DropCount
                bra     .event_next

        .skip_payload:
                lea     35(a0),a0
                bra     .event_next
        .event_next:
                dbra    d7,.event_loop
        .row_done:
                ; Bxx/Dxx (if any channel's event armed one, see .effect_tick0)
                ; override Paulinche_CurrentRow here, after every channel's
                ; event for this row has had a chance to set it. Nothing after
                ; this call relies on any register, so it is free to clobber.
                bsr     Paulinche_ResolveSongFlow
                rts



        ; Called only on a genuine note retrigger (channel d5). Vibrato/tremolo
        ; speed/depth/phase mirror RealtimeChannelVoice's implicit reset to 0 on
        ; every fresh voice -- but if THIS row also just armed a fresh 4xy/7xy
        ; (Paulinche_ChannelEffect already holds it, set above this call in
        ; Paulinche_ApplyEvent), its speed/depth must survive while its phase
        ; still restarts at zero. Callers only bsr here after
        ; confirming this channel has nonzero vibrato/tremolo depth to clear
        ; (cheap inline check, no register save needed there); this routine
        ; still needs to save/restore its own d0/a3 since both call sites
        ; need theirs intact right after it returns.
        Paulinche_ResetStaleVibratoTremolo:
                movem.l d0/a3,-(sp)
                lea     Paulinche_ChannelEffect,a3
                move.b  0(a3,d5.w),d0
                cmp.b   #4,d0
                bne.s   .clear_vibrato
                lea     Paulinche_ChannelVibratoPhase,a3
                clr.b   0(a3,d5.w)             ; every genuine note retrigger restarts phase
                lea     Paulinche_ChannelTremoloDepth,a3
                tst.b   0(a3,d5.w)
                beq.s   .vibtrem_reset_done    ; common fresh 4xy: nothing stale beyond phase
                bra.s   .check_tremolo
        .clear_vibrato:
                lea     Paulinche_ChannelVibratoSpeed,a3
                clr.b   0(a3,d5.w)
                lea     Paulinche_ChannelVibratoDepth,a3
                clr.b   0(a3,d5.w)
                lea     Paulinche_ChannelVibratoPhase,a3
                clr.b   0(a3,d5.w)
        .check_tremolo:
                cmp.b   #7,d0                  ; d0 still holds ChannelEffect
                bne.s   .clear_tremolo
                lea     Paulinche_ChannelTremoloPhase,a3
                clr.b   0(a3,d5.w)
                bra.s   .vibtrem_reset_done
        .clear_tremolo:
                lea     Paulinche_ChannelTremoloSpeed,a3
                clr.b   0(a3,d5.w)
                lea     Paulinche_ChannelTremoloDepth,a3
                clr.b   0(a3,d5.w)
                lea     Paulinche_ChannelTremoloPhase,a3
                clr.b   0(a3,d5.w)
        .vibtrem_reset_done:
                movem.l (sp)+,d0/a3
                rts

        ; Paula needs a DMA-off settling window before a reliable audio restart,
        ; then another slot before AUDxLC/AUDxLEN can safely become the repeat
        ; registers. A whole VBlank is far too long: it creates an audible 20 ms
        ; dropout at every retrigger. Two raster-line transitions on either side
        ; guarantee an audio DMA slot on PAL OCS while keeping the restart in the
        ; same tracker tick, like a conventional Amiga replayer. The begin and
        ; finish halves of that restart live inlined in Paulinche_Tick.

        ; Tops the DMA-off settle window up from the raw VPOSR snapshot the
        ; last channel stop recorded, mirroring how FinishDMARestarts tops up
        ; the pointer-latch window from the DMACON write: the trigger and row
        ; work since the stop already paid into the two-line window, so dense
        ; rows no longer burn a fresh two-transition busy-wait on top of it.
        Paulinche_WaitDMASlot:
                move.l  Paulinche_DMAOffVPos,d0
                move.w  d0,d3
                lsr.w   #8,d3
                swap    d0
                and.w   #1,d0
                lsl.w   #8,d0
                or.w    d0,d3                 ; d3 = raster line of the last stop
        .line:
                bsr     Paulinche_RasterLine
                sub.w   d3,d0
                bpl.s   .delta
                add.w   #312,d0
        .delta:
                cmp.w   #2,d0
                blo.s   .line
                rts

        ; Bxx/Dxx song flow. The player has no runtime order-list indirection --
        ; Paulinche_PlayRowTable is one flat, precompiled row stream for the
        ; whole song (all patterns already concatenated in order-list order at
        ; export time), and Paulinche_CurrentRow is a single index into it. So
        ; a "jump" is just overwriting that index; the work is computing the
        ; right target: Paulinche_OrderRowBase/RowCount (one entry per order,
        ; parallel to Paulinche_OrderTable, built the same way
        ; Paulinche_PlayRowTable's flat layout is) give the flat-row offset and
        ; length of each order's pattern. Called from Paulinche_ProcessRow after
        ; every channel's event this row -- nothing here needs to preserve any
        ; register for the caller.
        Paulinche_ResolveSongFlow:
                move.w  Paulinche_PendingJumpRow,d1
                move.w  Paulinche_PendingJumpOrder,d0
                bpl.s   .have_order            ; Bxx present (>=0): its order wins outright
                tst.w   d1
                bmi     .rsf_done               ; neither Bxx nor Dxx this row
                bsr     Paulinche_FindOrderForRow  ; Dxx alone: order after the one that just played
                addq.w  #1,d0
        .have_order:
                cmp.w   #PAULINCHE_ORDERS,d0
                blo.s   .order_ok
                moveq   #PAULINCHE_ORDERS-1,d0  ; out-of-range target -> clamp to the last order
        .order_ok:
                add.w   d0,d0                   ; word index
                move.w  d0,d3
                lea     Paulinche_OrderRowBase,a2
                move.w  0(a2,d3.w),d0           ; flat row index at the start of the target order
                tst.w   d1
                bmi.s   .rsf_row_zero            ; Bxx alone -> row 0 of the target order
                lea     Paulinche_OrderRowCount,a2
                move.w  0(a2,d3.w),d2
                subq.w  #1,d2
                cmp.w   d2,d1
                bls.s   .rsf_row_ok
                move.w  d2,d1                    ; clamp the break row to the target pattern's last row
        .rsf_row_ok:
                add.w   d1,d0
                bra.s   .rsf_store
        .rsf_row_zero:
                moveq   #0,d1
        .rsf_store:
                move.w  d0,Paulinche_CurrentRow
        .rsf_done:
                rts

        ; Dxx-alone needs "the order after the one currently playing", but the
        ; player tracks no persistent order index -- only the flat row. Finds
        ; the highest order index k such that OrderRowBase[k] <= PlayedRow, by
        ; scanning the small (typically a few dozen entries) order table; this
        ; runs at most once per row, never per tick, so it is not raster-budget
        ; sensitive the way Paulinche_ApplyTickEffects is. Its only caller
        ; (Paulinche_ResolveSongFlow) still needs its own d1
        ; (Paulinche_PendingJumpRow) intact after this returns, so this stays
        ; off d1 -- bench-confirmed the hard way: an earlier version used d1
        ; for the scan and silently corrupted the pending break-row value,
        ; landing Dxx on the wrong row every time (12+3 instead of 12+2 in the
        ; 13-song-flow-jumps fixture) with no crash to signal it, unlike the
        ; audition-engine's d0-clobber the day before, which crashed FS-UAE
        ; outright -- a register clobber that lands on a data register the
        ; caller reads again, rather than one it uses as an index right after,
        ; can silently miscompute instead of crashing.
        ; in: Paulinche_PlayedRow   out: d0 = 0-based order index owning that row
        Paulinche_FindOrderForRow:
                moveq   #0,d0
                lea     Paulinche_OrderRowBase,a1
                move.w  Paulinche_PlayedRow,d3
        .ffr_loop:
                move.w  d0,d2
                addq.w  #1,d2
                cmp.w   #PAULINCHE_ORDERS,d2
                bhs.s   .ffr_done                ; d0 is the last order -> it owns this row
                add.w   d2,d2                    ; word index for order d0+1
                cmp.w   0(a1,d2.w),d3
                blo.s   .ffr_done                 ; PlayedRow < OrderRowBase[d0+1] -> d0 still owns it
                addq.w  #1,d0
                bra.s   .ffr_loop
        .ffr_done:
                rts

        ; Per-tick effect engine, run on every tick except the row tick. Walks
        ; the four channels and applies each one's currently armed command. Pitch
        ; slides, tone portamento and arpeggio rewrite AUDxPER; the volume slide
        ; and the note-cut fade (see .fx_extended/.fx_ramp_check below) rewrite
        ; AUDxVOL. Periods are clamped to the ProTracker range 113..856.
        Paulinche_ApplyTickEffects:
                ; d6 is a once-per-tick snapshot of all 4 note-cut fade steps as
                ; one longword: zero iff no channel is fading. .fx_ramp_gate uses
                ; it to skip the per-channel fade check in two instructions
                ; instead of four when nothing is fading — the common case, paid
                ; by every channel on every tick regardless of row content, so it
                ; must stay near-free (06-dense-four-trigger's raster budget is
                ; only ~1 line of slack). Safe across the whole routine: nothing
                ; else here uses d6, and Paulinche_ApplyWaveMacros (the next
                ; bsr in Paulinche_Tick) doesn't read it either.
                move.l  Paulinche_ChannelNoteCutStep,d6
                moveq   #0,d5                 ; channel
        .chan_loop:
                lea     Paulinche_ChannelEffect,a2
                moveq   #0,d0
                move.b  0(a2,d5.w),d0         ; effect number
                lea     Paulinche_ChannelEffectArg,a2
                moveq   #0,d4
                move.b  0(a2,d5.w),d4         ; argument
                move.w  d5,d1
                lsl.w   #4,d1
                lea     AUD0LCH,a1
                adda.w  d1,a1                 ; a1 = AUDx base
                move.w  d5,d3
                add.w   d3,d3                 ; channel * 2 (word caches)

                ; Indexed jump table instead of a linear compare chain: this
                ; dispatch runs for all 4 channels on every tick regardless of
                ; row content, so its cost must stay flat as more effects are
                ; added -- raster headroom is thin (10-wavetable-macro-quartet
                ; measured max_raster=19/20 before this change; adding 4xy/7xy
                ; dispatch plus the note-retrigger reset in
                ; Paulinche_ResetStaleVibratoTremolo -- with its call sites'
                ; inline "nothing to clear" fast path -- brought it to exactly
                ; 20/20: zero slack left. Re-measure with `make ocs-smoke-trace`
                ; before adding anything else to this routine or the retrigger
                ; path). Unmapped
                ; effect numbers route straight to .fx_ramp_gate: 5 is the
                ; tone-porta + volume-slide combo command, 8 is
                ; unused, 9/11/12/13/15 only ever act at tick 0 (sample
                ; offset, position jump, set volume, pattern break, set
                ; speed) and have no tick-effect body. Hxx is applied after
                ; wavetable macros by Paulinche_ApplyNativeGates instead of
                ; through this mutually exclusive effect dispatch.
                cmp.b   #17,d0
                bhi     .fx_ramp_gate
                moveq   #0,d1
                move.b  d0,d1
                add.w   d1,d1
                lea     .fx_jump(pc),a2
                move.w  0(a2,d1.w),d0
                jmp     0(a2,d0.w)
        .fx_jump:
                dc.w    .fx_arpeggio-.fx_jump
                dc.w    .fx_slide_up-.fx_jump
                dc.w    .fx_slide_down-.fx_jump
                dc.w    .fx_tone-.fx_jump
                dc.w    .fx_vibrato-.fx_jump
                dc.w    .fx_ramp_gate-.fx_jump
                dc.w    .fx_vibrato_volume-.fx_jump
                dc.w    .fx_tremolo-.fx_jump
                dc.w    .fx_ramp_gate-.fx_jump
                dc.w    .fx_ramp_gate-.fx_jump
                dc.w    .fx_volslide-.fx_jump
                dc.w    .fx_ramp_gate-.fx_jump
                dc.w    .fx_ramp_gate-.fx_jump
                dc.w    .fx_ramp_gate-.fx_jump
                dc.w    .fx_extended-.fx_jump
                dc.w    .fx_ramp_gate-.fx_jump
                dc.w    .fx_precise_tone-.fx_jump
                dc.w    .fx_ramp_gate-.fx_jump

        .fx_slide_up:
                lea     Paulinche_ChannelPeriod,a2
                move.w  0(a2,d3.w),d1
                sub.w   d4,d1
                cmp.w   #113,d1
                bge.s   .fx_up_store
                move.w  #113,d1
        .fx_up_store:
                move.w  d1,0(a2,d3.w)
                move.w  d1,6(a1)
                bsr     Paulinche_StoreOutputPeriodD1
                bra     .fx_ramp_gate

        .fx_slide_down:
                lea     Paulinche_ChannelPeriod,a2
                move.w  0(a2,d3.w),d1
                add.w   d4,d1
                cmp.w   #856,d1
                ble.s   .fx_down_store
                move.w  #856,d1
        .fx_down_store:
                move.w  d1,0(a2,d3.w)
                move.w  d1,6(a1)
                bsr     Paulinche_StoreOutputPeriodD1
                bra     .fx_ramp_gate

        .fx_tone:
                lea     Paulinche_ChannelPeriod,a2
                move.w  0(a2,d3.w),d1         ; current period
                lea     Paulinche_ChannelTargetPeriod,a3
                move.w  0(a3,d3.w),d2         ; target period
                cmp.w   d2,d1
                beq     .fx_ramp_gate
                bcs.s   .fx_tone_up           ; current < target -> raise period
                sub.w   d4,d1                 ; current > target -> lower period
                cmp.w   d2,d1
                bgt.s   .fx_tone_store
                move.w  d2,d1
                bra.s   .fx_tone_store
        .fx_tone_up:
                add.w   d4,d1
                cmp.w   d2,d1
                blt.s   .fx_tone_store
                move.w  d2,d1
        .fx_tone_store:
                move.w  d1,0(a2,d3.w)
                move.w  d1,6(a1)
                bsr     Paulinche_StoreOutputPeriodD1
                bra     .fx_ramp_gate

        ; Paulinche-native Gxx uses a 16.16 period-per-tick rate. Keeping the
        ; current period in the same fixed-point domain distributes sub-period
        ; motion across the whole glide instead of spending it at the start.
        ; Paula still receives its integer AUDxPER value on every tick.
        .fx_precise_tone:
                move.w  d5,d0
                lsl.w   #2,d0                 ; channel * 4
                lea     Paulinche_ChannelPreciseGlidePeriod,a2
                move.l  0(a2,d0.w),d1         ; current period, 16.16
                lea     Paulinche_ChannelTargetPeriod,a3
                moveq   #0,d2
                move.w  0(a3,d3.w),d2
                swap    d2                    ; target period, 16.16
                cmp.l   d2,d1
                beq     .fx_ramp_gate
                bcs.s   .fx_precise_tone_up   ; current < target -> raise period
                lea     Paulinche_ChannelPreciseGlideSpeed,a3
                move.l  0(a3,d0.w),d4
                beq     .fx_ramp_gate
                sub.l   d4,d1                 ; current > target -> lower period
                cmp.l   d2,d1
                bhi.s   .fx_precise_tone_store
                move.l  d2,d1
                bra.s   .fx_precise_tone_store
        .fx_precise_tone_up:
                lea     Paulinche_ChannelPreciseGlideSpeed,a3
                move.l  0(a3,d0.w),d4
                beq     .fx_ramp_gate
                add.l   d4,d1
                cmp.l   d2,d1
                blo.s   .fx_precise_tone_store
                move.l  d2,d1
        .fx_precise_tone_store:
                move.l  d1,0(a2,d0.w)
                swap    d1
                lea     Paulinche_ChannelPeriod,a2
                move.w  d1,0(a2,d3.w)
                move.w  d1,6(a1)
                bsr     Paulinche_StoreOutputPeriodD1
                bra     .fx_ramp_gate

        .fx_volslide:
                lea     Paulinche_ChannelVolumeSlideArg,a2
                moveq   #0,d4
                move.b  0(a2,d5.w),d4         ; A00/600 continue the previous slide
                lea     Paulinche_ChannelVolume,a2
                moveq   #0,d1
                move.b  0(a2,d5.w),d1         ; current volume
                move.w  d4,d2
                lsr.w   #4,d2                 ; up nibble
                add.w   d2,d1
                move.w  d4,d2
                and.w   #$0f,d2               ; down nibble
                sub.w   d2,d1
                bpl.s   .fx_vol_hi
                moveq   #0,d1
        .fx_vol_hi:
                cmp.w   #64,d1
                bls.s   .fx_vol_store
                moveq   #64,d1
        .fx_vol_store:
                move.b  d1,0(a2,d5.w)
                bsr     Paulinche_ScaleVolume
                lea     Paulinche_ChannelVU,a2
                move.b  d1,0(a2,d5.w)
                bra     .fx_ramp_gate

        ; ECy note-cut: once Paulinche_TickInRow reaches y, arm a fixed 4-tick
        ; fade-to-0 (Paulinche_ChannelNoteCutStep) instead of slamming AUDxVOL
        ; straight to 0 — the instant jump was an audible click, worst on a
        ; wavetable voice sustaining near full volume. Sub-commands other than
        ; 0x0C (note cut) are still unhandled and just fall through to the fade
        ; continuation below. Every exit here except the fresh-arm at the
        ; bottom goes through the d6 gate — none of them just changed
        ; Paulinche_ChannelNoteCutStep, so the once-per-tick snapshot is still
        ; accurate for them.
        .fx_extended:
                move.w  d4,d1
                lsr.w   #4,d1                 ; sub-command nibble
                cmp.w   #12,d1                ; 0x0C = note cut (ECy)
                bne     .fx_ramp_gate
                lea     Paulinche_ChannelNoteCutStep,a2
                tst.b   0(a2,d5.w)
                bne     .fx_ramp_gate          ; already fading this row
                move.w  d4,d1
                and.w   #$0f,d1                ; y = cut tick within the row
                cmp.w   Paulinche_TickInRow,d1
                bhi     .fx_ramp_gate           ; not yet reached the cut tick
                lea     Paulinche_ChannelVolume,a3
                moveq   #0,d1
                move.b  0(a3,d5.w),d1          ; current volume 0..64
                beq     .fx_ramp_gate           ; already silent, nothing to fade
                lsr.w   #2,d1                  ; 4-tick fade -> per-tick step
                bne.s   .fx_extended_step_ok
                moveq   #1,d1                  ; guarantee progress even from a low volume
        .fx_extended_step_ok:
                move.b  d1,0(a2,d5.w)
                ; Freshly armed this instant: d6's snapshot predates this write,
                ; so skip the gate and apply the first decrement immediately
                ; rather than waiting a tick for d6 to catch up on the next row.
                bra     .fx_ramp_check

        .fx_arpeggio:
                tst.b   d4
                beq     .fx_ramp_gate          ; 000 -> no arpeggio
                moveq   #0,d1
                move.w  Paulinche_TickInRow,d1
                divu    #3,d1
                swap    d1                    ; d1 = tick mod 3
                tst.w   d1
                beq.s   .arp_base
                subq.w  #1,d1
                beq.s   .arp_x
                move.w  d4,d1
                and.w   #$0f,d1               ; phase 2 -> y semitones
                bra.s   .arp_apply
        .arp_x:
                move.w  d4,d1
                lsr.w   #4,d1                 ; phase 1 -> x semitones
        .arp_apply:
                add.w   d1,d1                 ; * 2 word index
                lea     Paulinche_ArpTable,a2
                move.w  0(a2,d1.w),d1         ; 8.8 fixed-point multiplier
                lea     Paulinche_ChannelPeriod,a2
                move.w  0(a2,d3.w),d0         ; base period
                mulu    d1,d0
                lsr.l   #8,d0
                move.w  d0,6(a1)
                bsr     Paulinche_StoreOutputPeriodD0
                bra     .fx_ramp_gate
        .arp_base:
                lea     Paulinche_ChannelPeriod,a2
                move.w  0(a2,d3.w),d1
                move.w  d1,6(a1)
                bsr     Paulinche_StoreOutputPeriodD1
                bra     .fx_ramp_gate

        ; ProTracker-style vibrato: a transient AUDxPER offset from a 64-step
        ; sine table, mirroring RealtimeSongRenderer's vibratoPeriodOffset --
        ; never written back to Paulinche_ChannelPeriod (same "base stays
        ; untouched, only the hardware register moves" shape as .fx_arpeggio
        ; above), so slides/tone-porta continue from the true base period
        ; once vibrato stops. Clamped to the same 113..856 PAL period range
        ; .fx_slide_up/.fx_slide_down already enforce. Waveform is always
        ; sine here (E4y waveform-select is unimplemented, as is E7y for
        ; tremolo below) -- the default nearly all real content uses anyway.
        .fx_vibrato_volume:
                bset    #8,d4                 ; remember 6xy while reusing 4xy
        .fx_vibrato:
                lea     Paulinche_ChannelVibratoPhase,a2
                moveq   #0,d1
                move.b  0(a2,d5.w),d1
                and.w   #$3f,d1
                lea     Paulinche_VibratoSine,a2
                moveq   #0,d2
                move.b  0(a2,d1.w),d2
                ext.w   d2
                lea     Paulinche_ChannelVibratoDepth,a2
                moveq   #0,d0
                move.b  0(a2,d5.w),d0
                muls    d0,d2                 ; sine(-127..127) * depth(0..15)
                asr.w   #6,d2                 ; -> period-offset units, max ~depth*2
                lea     Paulinche_ChannelPeriod,a2
                move.w  0(a2,d3.w),d0          ; base period, untouched
                add.w   d2,d0
                cmp.w   #113,d0
                bge.s   .vib_hi
                move.w  #113,d0
        .vib_hi:
                cmp.w   #856,d0
                ble.s   .vib_store
                move.w  #856,d0
        .vib_store:
                move.w  d0,6(a1)              ; AUDxPER
                bsr     Paulinche_StoreOutputPeriodD0

                lea     Paulinche_ChannelVibratoSpeed,a2
                moveq   #0,d0
                move.b  0(a2,d5.w),d0
                lea     Paulinche_ChannelVibratoPhase,a2
                moveq   #0,d1
                move.b  0(a2,d5.w),d1
                add.w   d0,d1
                and.w   #$3f,d1
                move.b  d1,0(a2,d5.w)
                btst    #8,d4
                beq     .fx_ramp_gate
                and.w   #$00ff,d4             ; 6xy argument is the volume slide
                bra     .fx_volslide

        ; Tremolo: the same shape against AUDxVOL/Paulinche_ChannelVolume --
        ; never persisted, so a stopped tremolo leaves the true set/sliding
        ; volume in place. Scaled so depth 15's peak swing is roughly a
        ; quarter of full volume, matching RealtimeSongRenderer's
        ; tremoloVolumeOffset. ChannelVU gets the transient value too, purely
        ; for debug-trace visibility of the wobble; it feeds no other logic.
        .fx_tremolo:
                lea     Paulinche_ChannelTremoloPhase,a2
                moveq   #0,d1
                move.b  0(a2,d5.w),d1
                and.w   #$3f,d1
                lea     Paulinche_VibratoSine,a2
                moveq   #0,d2
                move.b  0(a2,d1.w),d2
                ext.w   d2
                lea     Paulinche_ChannelTremoloDepth,a2
                moveq   #0,d0
                move.b  0(a2,d5.w),d0
                muls    d0,d2
                asr.w   #7,d2                 ; smaller max swing than vibrato's period offset
                lea     Paulinche_ChannelVolume,a2
                moveq   #0,d0
                move.b  0(a2,d5.w),d0          ; base volume, untouched
                add.w   d2,d0
                bpl.s   .trem_hi
                moveq   #0,d0
        .trem_hi:
                cmp.w   #64,d0
                bls.s   .trem_store
                moveq   #64,d0
        .trem_store:
                move.w  d0,d1
                bsr     Paulinche_ScaleVolume
                lea     Paulinche_ChannelVU,a2
                move.b  d1,0(a2,d5.w)

                lea     Paulinche_ChannelTremoloSpeed,a2
                moveq   #0,d0
                move.b  0(a2,d5.w),d0
                lea     Paulinche_ChannelTremoloPhase,a2
                moveq   #0,d1
                move.b  0(a2,d5.w),d1
                add.w   d0,d1
                and.w   #$3f,d1
                move.b  d1,0(a2,d5.w)
                bra     .fx_ramp_gate

        .fx_ramp_gate:
                tst.l   d6
                beq     .fx_next               ; nobody anywhere is fading

        ; Continues an armed note-cut fade regardless of which effect (if any)
        ; this tick's dispatch matched above — a fade started by an EC0/ECy on
        ; an earlier row must keep decaying even once that row's effect slot
        ; has been overwritten or cleared.
        .fx_ramp_check:
                lea     Paulinche_ChannelNoteCutStep,a2
                moveq   #0,d1
                move.b  0(a2,d5.w),d1
                beq     .fx_next               ; not fading
                lea     Paulinche_ChannelVolume,a3
                moveq   #0,d2
                move.b  0(a3,d5.w),d2
                sub.w   d1,d2
                bgt.s   .fx_ramp_store          ; still above zero, keep fading next tick
                moveq   #0,d2
                clr.b   0(a2,d5.w)              ; reached zero, stop fading
        .fx_ramp_store:
                move.b  d2,0(a3,d5.w)
                move.w  d2,d1
                bsr     Paulinche_ScaleVolume
                lea     Paulinche_ChannelVU,a3
                move.b  d1,0(a3,d5.w)

        .fx_next:
                addq.w  #1,d5
                cmp.w   #4,d5
                blo     .chan_loop
                bra     Paulinche_AdvanceNativeReleases

        ; Ixx keeps a channel-local 8.8 release scale. Tick 0 starts at 1.0;
        ; each later tick subtracts the precomputed step until the scale reaches
        ; zero. The active bit deliberately stays set at zero so a looping voice
        ; cannot reappear before the next note trigger clears it.
        Paulinche_AdvanceNativeReleases:
                tst.b   Paulinche_ActiveNativeReleaseMask
                beq.s   .done
                moveq   #0,d5
        .channel:
                btst    d5,Paulinche_ActiveNativeReleaseMask
                beq.s   .next
                move.w  d5,d0
                add.w   d0,d0
                lea     Paulinche_ChannelNativeReleaseScale,a2
                move.w  0(a2,d0.w),d1
                beq.s   .next
                lea     Paulinche_ChannelNativeReleaseStep,a3
                sub.w   0(a3,d0.w),d1
                bpl.s   .store
                moveq   #0,d1
        .store:
                move.w  d1,0(a2,d0.w)
        .next:
                addq.w  #1,d5
                cmp.w   #4,d5
                blo.s   .channel
        .done:
                rts

        ; Reprogram each Paula channel's repeat pointer/length only after a
        ; queued restart has had time to latch the one-shot start pointer. This
        ; avoids racing short samples by replacing AUDxLC/AUDxLEN too soon.
        Paulinche_RefreshLoops:
                lea     Paulinche_ChannelLoopPtr,a0
                lea     Paulinche_ChannelLoopLen,a1
                lea     AUD0LCH,a2
                lea     Paulinche_ChannelLoopDelay,a3
                lea     Paulinche_ChannelMacroPtr,a4
                moveq   #4-1,d0
        .chan:
                tst.b   (a3)
                beq.s   .next
                subq.b  #1,(a3)
                bne.s   .next
                ; A live macro (armed and past any hybrid PCM delay) owns
                ; AUDxLC — Paulinche_ApplyWaveMacros wrote the bank frame this
                ; very tick, before this refresh runs. Writing the plain loop
                ; base here would tear that frame pointer. Hybrid channels
                ; still inside their prelude take the body pointer from here,
                ; exactly as before.
                tst.l   (a4)
                beq.s   .write_pointer
                tst.w   Paulinche_ChannelMacroDelay-Paulinche_ChannelMacroPtr(a4)
                beq.s   .write_length
        .write_pointer:
                move.l  (a0),d2
                move.w  d2,2(a2)              ; AUDxLCL
                swap    d2
                move.w  d2,(a2)               ; AUDxLCH
        .write_length:
                move.l  (a1),d2               ; loop length (long)
                move.w  d2,4(a2)              ; AUDxLEN
                addq.w  #1,Paulinche_LoopRefreshCount
        .next:
                addq.l  #4,a0
                addq.l  #4,a1
                addq.l  #1,a3
                addq.l  #4,a4
                lea     16(a2),a2
                dbra    d0,.chan
                rts

        ; Wavetable tick macros: one entry per frame per channel. The entry
        ; swaps the Paula sample pointer to another bank frame (latched
        ; click-free at the next loop wrap -- no DMA stop needed), scales the
        ; effect-maintained channel period (8.8 fixed point), and scales the
        ; channel volume (0..64). Host-baked banks make this sound like
        ; resonant filter sweeps and ring modulation for the cost of a few
        ; register writes per channel.
        ; Macro layout: dc.w count,loopStart,frameLenWords,ticksPerEntry then
        ; per entry dc.w frameByteOffset,periodScale,volumeScale.
        Paulinche_ApplyWaveMacros:
                ; a4 carries the contiguous macro-state base for all four
                ; channels; the former lea-per-array pattern cost measurable
                ; raster on dense macro frames (frame 0 of the macro-quartet
                ; fixture sits at the hard budget limit).
                lea     Paulinche_ChannelMacroPtr,a4
                lea     AUD0LCH,a5
                moveq   #0,d5                 ; channel
                moveq   #0,d0                 ; running channel * 4
                moveq   #0,d2                 ; running channel * 2
        .chan_loop:
                move.l  0(a4,d0.w),d1
                beq     .next                 ; no macro on this channel
                tst.w   Paulinche_ChannelMacroDelay-Paulinche_ChannelMacroPtr(a4,d0.w)
                beq.s   .macro_ready
                subq.w  #1,Paulinche_ChannelMacroDelay-Paulinche_ChannelMacroPtr(a4,d0.w)
                bra     .next                 ; PCM attack still owns the channel
        .macro_ready:
                move.l  d1,a3                 ; a3 = macro header
        \(usesMacroTickHold ? macroTickHoldAssembly : "        ; no decimated macro in this song")
                move.w  Paulinche_ChannelMacroPos-Paulinche_ChannelMacroPtr(a4,d2.w),d1
                addq.w  #1,d1                 ; trigger rewinds to -1 -> entry 0
                cmp.w   (a3),d1
                blo.s   .pos_ok
                ; Stufe-2 beat anchor: the first wrap after a trigger re-enters
                ; the loop at the event's precomputed grid phase; afterwards
                ; (and for unanchored $ffff events) at the plain loop start.
                ; Cost: wrap ticks only, never the per-tick hot path.
                move.w  Paulinche_ChannelMacroLoopReentry-Paulinche_ChannelMacroPtr(a4,d2.w),d1
                move.w  2(a3),Paulinche_ChannelMacroLoopReentry-Paulinche_ChannelMacroPtr(a4,d2.w)
                cmp.w   #$ffff,d1
                bne.s   .pos_ok
                move.w  2(a3),d1              ; unanchored: loop start as before
        .pos_ok:
                move.w  d1,Paulinche_ChannelMacroPos-Paulinche_ChannelMacroPtr(a4,d2.w)
        .pos_loaded:
                move.w  d1,d3
                add.w   d1,d1
                add.w   d3,d1
                add.w   d1,d1                 ; entry offset = pos * 6
                lea     8(a3),a2
                adda.w  d1,a2                 ; a2 = macro entry
                movea.l a5,a1                 ; a5 already runs at this channel's AUDx base
                moveq   #0,d1
                move.w  (a2)+,d1              ; frame byte offset in the bank
                \(usesSongModulation ? "movea.l Paulinche_SongBankCursor,a3\n        move.w  0(a3,d2.w),d3\n        cmp.w   #$ffff,d3\n        beq.s   .song_bank_keep\n        move.w  d3,d1\n.song_bank_keep:" : "")
                IFD     PAULINCHE_TRACE
                ; a3 (macro header) is dead from here on and d2 already holds
                ; channel*2 — the former movem-saved recompute block was per
                ; channel per tick on every macro-driven song.
                lea     Paulinche_TraceFrameOffset,a3
                move.w  d1,0(a3,d2.w)
                ENDC
                add.l   Paulinche_ChannelMacroBase-Paulinche_ChannelMacroPtr(a4,d0.w),d1 ; d1 = frame address
                move.l  d1,d3
                swap    d3
                move.w  d3,(a1)               ; AUDxLCH
                move.w  d1,2(a1)              ; AUDxLCL
                ; Compose the wavetable scale onto the period already produced
                ; by this tick's tracker effect (for example arpeggio or Gxx).
                ; Unity scales short-circuit: pure timbre-scan banks carry
                ; $0100/64 in almost every entry, and AUDxPER/VU already hold
                ; exactly this tick's pre-macro values then — the mulu, clamp,
                ; and rewrites would reproduce them bit-identically.
                move.w  (a2)+,d3              ; period scale (8.8)
                cmp.w   #256,d3
                beq.s   .period_keep
                lea     Paulinche_ChannelOutputPeriod,a3
                move.w  0(a3,d2.w),d1
                mulu    d3,d1
                lsr.l   #8,d1
                cmp.w   #113,d1
                bhs.s   .period_ok
                move.w  #113,d1
        .period_ok:
                move.w  d1,6(a1)              ; AUDxPER
                move.w  d1,0(a3,d2.w)         ; output mirror in place
        .period_keep:
                ; RestoreBaseOutputs and the regular tracker effects keep VU
                ; at the effective pre-macro volume for the current tick.
                move.w  (a2)+,d3              ; macro volume scale (0..64)
                cmp.w   #64,d3
                beq.s   .volume_keep
                lea     Paulinche_ChannelVU,a3
                moveq   #0,d1
                move.b  0(a3,d5.w),d1
                mulu    d3,d1
                lsr.w   #6,d1
                move.b  d1,0(a3,d5.w)
        .volume_keep:
        .next:
                addq.w  #4,d0                 ; advance running channel * 4
                addq.w  #2,d2                 ; advance running channel * 2
                lea     16(a5),a5             ; advance running AUDx base
                addq.w  #1,d5
                cmp.w   #4,d5
                blo     .chan_loop
                bra     Paulinche_ApplyNativeVolumeEffects

        ; Apply Ixx after wavetable macros so both static samples and live
        ; macro volumes share the same tick-quantized release envelope.
        Paulinche_ApplyNativeReleases:
                tst.b   Paulinche_ActiveNativeReleaseMask
                beq     .done
                move.w  Paulinche_PendingDMAMask,d4
                moveq   #0,d5
        .channel:
                btst    d5,Paulinche_ActiveNativeReleaseMask
                beq.s   .next
                btst    d5,d4
                beq.s   .apply
                lea     Paulinche_ChannelEffect,a2
                cmp.b   #18,0(a2,d5.w)        ; note + Ixx starts a fresh release
                beq.s   .apply
                bclr    d5,Paulinche_ActiveNativeReleaseMask
                bra.s   .next                 ; any other fresh note cancels it
        .apply:
                move.w  d5,d3
                lsl.w   #2,d3
                lea     Paulinche_ChannelMacroPtr,a2
                tst.l   0(a2,d3.w)
                beq.s   .plain_volume
                lea     Paulinche_ChannelVU,a2
                moveq   #0,d1
                move.b  0(a2,d5.w),d1
                bra.s   .scale
        .plain_volume:
                lea     Paulinche_ChannelVolume,a2
                moveq   #0,d1
                move.b  0(a2,d5.w),d1
                bsr     Paulinche_ScaleVolume
        .scale:
                move.w  d5,d3
                add.w   d3,d3
                lea     Paulinche_ChannelNativeReleaseScale,a2
                mulu    0(a2,d3.w),d1
                lsr.l   #8,d1
                lea     Paulinche_ChannelVU,a2
                move.b  d1,0(a2,d5.w)
        .next:
                addq.w  #1,d5
                cmp.w   #4,d5
                blo.s   .channel
        .done:
                rts

        ; Keep the no-native-effect path identical in cost to the former H-only
        ; gate: one mask test and one taken branch. Release work is entered only
        ; while Ixx is active on at least one channel.
        Paulinche_ApplyNativeVolumeEffects:
                tst.b   Paulinche_ActiveNativeVolumeMask
                beq     Paulinche_NativeVolumeDone
                tst.b   Paulinche_ActiveNativeReleaseMask
                beq.s   .gate
                bsr     Paulinche_ApplyNativeReleases
        .gate:
        ; Paulinche-native Hxy gates the already-computed channel volume after
        ; regular effects and wavetable macros. x is the number of rhythmic
        ; subdivisions per row (2..4), while the low nibble stores one open/
        ; closed bit per subdivision. floor(tick*x/rowTicks) keeps the phase
        ; anchored to every row and gives host/OCS-identical rational spacing
        ; when the tick count is not divisible by x.
        Paulinche_ApplyNativeGates:
                tst.b   Paulinche_ActiveGateMask
                beq     Paulinche_NativeVolumeDone
                moveq   #0,d5
        .channel:
                btst    d5,Paulinche_ActiveGateMask
                beq     .next_channel
                lea     Paulinche_ChannelEffectArg,a2
                moveq   #0,d0
                move.b  0(a2,d5.w),d0         ; Hxy argument
                move.w  d0,d1
                lsr.w   #4,d1                 ; x = subdivisions per row
                move.w  Paulinche_TickInRow,d2
                cmp.w   #2,d1
                beq.s   .scale_double
                cmp.w   #3,d1
                beq.s   .scale_triple
                lsl.w   #2,d2                 ; tick * 4
                bra.s   .scaled_tick
        .scale_double:
                lsl.w   #1,d2                 ; tick * 2
                bra.s   .scaled_tick
        .scale_triple:
                move.w  d2,d4
                add.w   d2,d2
                add.w   d4,d2                 ; tick * 3
        .scaled_tick:
                move.w  Paulinche_RowTicks,d3
                moveq   #0,d4                 ; current subdivision
                cmp.w   d3,d2
                blo.s   .have_subdivision
                addq.w  #1,d4
                add.w   d3,d3                 ; rowTicks * 2
                cmp.w   d3,d2
                blo.s   .have_subdivision
                addq.w  #1,d4
                move.w  Paulinche_RowTicks,d1
                add.w   d1,d3                 ; rowTicks * 3
                cmp.w   d3,d2
                blo.s   .have_subdivision
                addq.w  #1,d4
        .have_subdivision:
                IFD     PAULINCHE_TRACE
                movem.l d0-d1/a2,-(sp)
                lea     Paulinche_TraceGateSubstep,a2
                move.b  d4,0(a2,d5.w)
                movem.l (sp)+,d0-d1/a2
                ENDC
                and.w   #$000f,d0             ; y = open/closed substep mask
                btst    d4,d0
                beq.s   .closed
                IFD     PAULINCHE_TRACE
                bset    d5,Paulinche_TraceGateOpenMask+1
                ENDC

                ; Wavetable macros have just written their scaled output to VU.
                ; Plain sample channels use the persistent base volume instead,
                ; because a closed previous tick intentionally stored VU = 0.
                move.w  d5,d3
                lsl.w   #2,d3
                lea     Paulinche_ChannelMacroPtr,a2
                tst.l   0(a2,d3.w)
                bne.s   .processed_volume
                btst    d5,Paulinche_ActiveNativeReleaseMask
                bne.s   .processed_volume
                bra.s   .plain_volume
        .processed_volume:
                lea     Paulinche_ChannelVU,a2
                moveq   #0,d1
                move.b  0(a2,d5.w),d1
                bra.s   .write_volume
        .plain_volume:
                lea     Paulinche_ChannelVolume,a2
                moveq   #0,d1
                move.b  0(a2,d5.w),d1
                bsr     Paulinche_ScaleVolume
                bra.s   .write_volume
        .closed:
                moveq   #0,d1
                IFD     PAULINCHE_TRACE
                bclr    d5,Paulinche_TraceGateOpenMask+1
                ENDC
        .write_volume:
                lea     Paulinche_ChannelVU,a2
                move.b  d1,0(a2,d5.w)
        .next_channel:
                addq.w  #1,d5
                cmp.w   #4,d5
                blo     .channel
        Paulinche_NativeVolumeDone:
                rts

        ; Sole regular per-tick AUDxVOL commit. Every earlier stage writes only
        ; Paulinche_ChannelVU, so a final zero can never be preceded by a few
        ; audible CPU instructions at the base or macro volume.
        ; The final volume commit is inlined in Paulinche_Tick (sequential
        ; walk with the trace shadow written in place); the write-only Paula
        ; volume registers are mirrored there because reading them back is
        ; not a reliable correctness oracle.

                IFD     PAULINCHE_TRACE
        ; Store one fixed-width big-endian state record per rendered frame.
        ; PCHTRC2 distinguishes persistent tracker state from the effective
        ; period, volume, frame, and gate values.
        Paulinche_TraceFrame:
                move.w  Paulinche_TraceFrameCount,d0
                mulu    #PAULINCHE_TRACE_RECORD_BYTES,d0
                lea     Paulinche_TraceBuffer,a0
                adda.l  d0,a0
                ; Resolve order/pattern/local row from the persistent
                ; PlayedRow here, outside the measured tick window (this
                ; whole serializer runs after Paulinche_UpdateRasterStats).
                bsr     Paulinche_FindOrderForRow ; d0 = order owning PlayedRow
                move.w  d0,d1
                add.w   d1,d1
                lea     Paulinche_OrderTable,a1
                move.w  0(a1,d1.w),d2         ; pattern id
                lea     Paulinche_OrderRowBase,a1
                move.w  Paulinche_PlayedRow,d3
                sub.w   0(a1,d1.w),d3         ; local row within the order
                \(usesOrderRepeats ? "and.l   #$ffff,d3\n        lea     Paulinche_OrderPatternRows,a1\n        divu.w  0(a1,d1.w),d3\n        swap    d3" : "")
                move.w  Paulinche_FrameCounter,(a0)+
                move.w  Paulinche_PlayedRow,(a0)+
                move.w  Paulinche_CurrentRow,(a0)+
                move.w  d0,(a0)+
                move.w  d2,(a0)+
                move.w  d3,(a0)+
                move.w  Paulinche_TickInRow,(a0)+
                move.w  Paulinche_RowTicks,(a0)+   ; effective row length (groove-aware)
                move.w  Paulinche_ChannelPeriod,(a0)+
                move.w  Paulinche_ChannelPeriod+2,(a0)+
                move.w  Paulinche_ChannelPeriod+4,(a0)+
                move.w  Paulinche_ChannelPeriod+6,(a0)+
                move.w  Paulinche_ChannelOutputPeriod,(a0)+
                move.w  Paulinche_ChannelOutputPeriod+2,(a0)+
                move.w  Paulinche_ChannelOutputPeriod+4,(a0)+
                move.w  Paulinche_ChannelOutputPeriod+6,(a0)+
                moveq   #0,d0
                move.b  Paulinche_ChannelVolume,d0
                lsl.w   #8,d0
                move.b  Paulinche_ChannelVolume+1,d0
                move.w  d0,(a0)+
                moveq   #0,d0
                move.b  Paulinche_ChannelVolume+2,d0
                lsl.w   #8,d0
                move.b  Paulinche_ChannelVolume+3,d0
                move.w  d0,(a0)+
                moveq   #0,d0
                move.b  Paulinche_TraceEffectiveVolume,d0
                lsl.w   #8,d0
                move.b  Paulinche_TraceEffectiveVolume+1,d0
                move.w  d0,(a0)+
                moveq   #0,d0
                move.b  Paulinche_TraceEffectiveVolume+2,d0
                lsl.w   #8,d0
                move.b  Paulinche_TraceEffectiveVolume+3,d0
                move.w  d0,(a0)+
                move.w  Paulinche_TraceFrameOffset,(a0)+
                move.w  Paulinche_TraceFrameOffset+2,(a0)+
                move.w  Paulinche_TraceFrameOffset+4,(a0)+
                move.w  Paulinche_TraceFrameOffset+6,(a0)+
                move.w  Paulinche_ChannelMacroPos,(a0)+
                move.w  Paulinche_ChannelMacroPos+2,(a0)+
                move.w  Paulinche_ChannelMacroPos+4,(a0)+
                move.w  Paulinche_ChannelMacroPos+6,(a0)+
                moveq   #0,d0
                move.b  Paulinche_TraceGateSubstep,d0
                lsl.w   #8,d0
                move.b  Paulinche_TraceGateSubstep+1,d0
                move.w  d0,(a0)+
                moveq   #0,d0
                move.b  Paulinche_TraceGateSubstep+2,d0
                lsl.w   #8,d0
                move.b  Paulinche_TraceGateSubstep+3,d0
                move.w  d0,(a0)+
                move.w  Paulinche_TraceGateOpenMask,(a0)+
                IFD     PAULINCHE_DISPLAY_SHOWCASE
                move.w  Paulinche_ShowcaseSpriteTraceCoords,(a0)+
                move.w  Paulinche_ShowcaseSpriteTraceCoords+2,(a0)+
                move.w  Paulinche_ShowcaseSpriteTraceCoords+4,(a0)+
                move.w  Paulinche_ShowcaseSpriteTraceCoords+6,(a0)+
                move.w  Paulinche_ShowcaseSpriteTraceCoords+8,(a0)+
                move.w  Paulinche_ShowcaseSpriteTraceCoords+10,(a0)+
                move.w  Paulinche_ShowcaseSpriteTraceCoords+12,(a0)+
                move.w  Paulinche_ShowcaseSpriteTraceCoords+14,(a0)+
                ELSE
                moveq   #0,d0
                move.b  Paulinche_ActiveGateMask,d0
                move.w  d0,(a0)+
                move.w  Paulinche_TrigCount,(a0)+
                move.w  Paulinche_DropCount,(a0)+
                move.w  Paulinche_PendingDMAMask,(a0)+
                move.w  Paulinche_DMAEnableCount,(a0)+
                move.w  Paulinche_LoopRefreshCount,(a0)+
                move.w  Paulinche_LastRasterLines,(a0)+
                move.w  Paulinche_MaxRasterLines,(a0)+
                ENDC
                move.w  #$cafe,(a0)+
                addq.w  #1,Paulinche_TraceFrameCount
                rts

        Paulinche_WriteTraceFile:
                move.l  EXECBASE,a6
                lea     Paulinche_DOSName(pc),a1
                moveq   #0,d0
                jsr     LVOOldOpenLibrary(a6)
                tst.l   d0
                beq     .done
                move.l  d0,Paulinche_DOSBase
                move.l  d0,a6
                lea     Paulinche_TraceFileName(pc),a0
                move.l  a0,d1
                move.l  #MODE_NEWFILE,d2
                jsr     LVOOpen(a6)
                tst.l   d0
                beq     .done
                move.l  d0,Paulinche_TraceFileHandle

                move.l  d0,d1
                lea     Paulinche_TraceHeader(pc),a0
                move.l  a0,d2
                move.l  #Paulinche_TraceHeaderEnd-Paulinche_TraceHeader,d3
                jsr     LVOWrite(a6)

                move.l  Paulinche_TraceFileHandle,d1
                lea     Paulinche_TraceBuffer,a0
                move.l  a0,d2
                move.w  Paulinche_TraceFrameCount,d3
                mulu    #PAULINCHE_TRACE_RECORD_BYTES,d3
                jsr     LVOWrite(a6)

                move.l  Paulinche_TraceFileHandle,d1
                jsr     LVOClose(a6)
        .done:
                rts

        Paulinche_DOSName:
                dc.b    "dos.library",0
        Paulinche_TraceFileName:
                dc.b    "SYS:\(traceFileName)",0
        Paulinche_TraceHeader:
                IFD     PAULINCHE_DISPLAY_SHOWCASE
                dc.b    "PCHTRC3",10
                ELSE
                dc.b    "PCHTRC2",10
                ENDC
        Paulinche_TraceHeaderEnd:
                even

        Paulinche_PrepareDOSReturn:
                move.w  #$0000,BPLCON0
                move.w  #$0000,COLOR00
                move.w  #$0000,COLOR01
                move.w  #$0000,COLOR02
                move.w  #$0000,COLOR03
                move.w  #$0000,COLOR04
                move.w  #$0000,COLOR05
                move.w  #$0000,COLOR06
                move.w  #$0000,COLOR07
                rts
                ENDC

                IFD     PAULINCHE_DISPLAY_SHOWCASE
        ; The showcase is a display skin around the same Paulinche_Tick entry
        ; point as the naked diagnostic screen. Everything below runs after
        ; Tick and therefore cannot change musical state or Paula writes.
        Paulinche_DrawShowcaseUI:
                movem.l d0-d7/a0-a6,-(sp)
                bsr     Paulinche_RasterLine
                move.w  d0,Paulinche_ShowcaseStartLine
                addq.w  #1,Paulinche_ShowcaseFrameCount

                ; A tiny eight-frame palette shimmer keeps the hero art alive
                ; while all bitmap work remains confined to the lower HUD.
                move.w  Paulinche_FrameCounter,d1
                and.w   #7,d1
                add.w   d1,d1
                lea     Paulinche_ShowcaseCyanCycle,a0
                move.w  0(a0,d1.w),COLOR03
                lea     Paulinche_ShowcaseGoldCycle,a0
                move.w  0(a0,d1.w),COLOR05

                bsr     Paulinche_UpdateShowcaseVU

                ; Spread HUD writes over three frames. The meters still sample
                ; every tick, while each pair and the status line redraw at
                ; 16.7 Hz. This bounds display work on dense four-channel rows
                ; instead of letting it delay the following player tick.
                move.w  Paulinche_ShowcaseUIPhase,d0
                beq.s   .showcase_meters_12
                cmp.w   #1,d0
                beq.s   .showcase_meters_34
                bra     .showcase_status

        .showcase_meters_12:
                moveq   #0,d0
                move.b  Paulinche_ShowcaseVU,d0
                moveq   #0,d1
                move.b  Paulinche_ShowcasePeak,d1
                lea     Paulinche_ShowcaseBitplanes+7764,a1
                bsr     Paulinche_DrawShowcaseMeter

                moveq   #0,d0
                move.b  Paulinche_ShowcaseVU+1,d0
                moveq   #0,d1
                move.b  Paulinche_ShowcasePeak+1,d1
                lea     Paulinche_ShowcaseBitplanes+7784,a1
                bsr     Paulinche_DrawShowcaseMeter
                bra     .showcase_measure

        .showcase_meters_34:
                moveq   #0,d0
                move.b  Paulinche_ShowcaseVU+2,d0
                moveq   #0,d1
                move.b  Paulinche_ShowcasePeak+2,d1
                lea     Paulinche_ShowcaseBitplanes+8204,a1
                bsr     Paulinche_DrawShowcaseMeter

                moveq   #0,d0
                move.b  Paulinche_ShowcaseVU+3,d0
                moveq   #0,d1
                move.b  Paulinche_ShowcasePeak+3,d1
                lea     Paulinche_ShowcaseBitplanes+8224,a1
                bsr     Paulinche_DrawShowcaseMeter
                bra.s   .showcase_measure

        .showcase_status:
                ; Resolve display-only order/pattern/local-row values after
                ; Tick. This deliberately does not move the trace scan into
                ; the real-time player path.
                bsr     Paulinche_FindOrderForRow
                move.w  d0,d6
                add.w   d0,d0
                lea     Paulinche_OrderTable,a0
                move.w  0(a0,d0.w),d7
                lea     Paulinche_OrderRowBase,a0
                move.w  Paulinche_PlayedRow,d5
                sub.w   0(a0,d0.w),d5
                \(usesOrderRepeats ? "and.l   #$ffff,d5\n        lea     Paulinche_OrderPatternRows,a0\n        divu.w  0(a0,d0.w),d5\n        swap    d5" : "")

                move.w  d6,d0
                lea     Paulinche_ShowcaseBitplanes+29204,a1
                bsr     Paulinche_DrawShowcaseHexByte
                move.w  d7,d0
                lea     Paulinche_ShowcaseBitplanes+29210,a1
                bsr     Paulinche_DrawShowcaseHexByte
                move.w  d5,d0
                lea     Paulinche_ShowcaseBitplanes+29216,a1
                bsr     Paulinche_DrawShowcaseHexByte
                move.w  Paulinche_TickInRow,d0
                lea     Paulinche_ShowcaseBitplanes+29225,a1
                bsr     Paulinche_DrawShowcaseHexByte
                move.w  Paulinche_ShowcaseLastFrameLines,d0
                lea     Paulinche_ShowcaseBitplanes+29232,a1
                bsr     Paulinche_DrawShowcaseHexByte

                bsr     Paulinche_DrawShowcaseProgress
        .showcase_measure:
                addq.w  #1,Paulinche_ShowcaseUIPhase
                cmp.w   #3,Paulinche_ShowcaseUIPhase
                blo.s   .showcase_phase_ready
                clr.w   Paulinche_ShowcaseUIPhase
        .showcase_phase_ready:
                bsr     Paulinche_RasterLine
                move.w  d0,d1
                sub.w   Paulinche_ShowcaseStartLine,d1
                bpl.s   .showcase_delta_ok
                add.w   #312,d1
        .showcase_delta_ok:
                move.w  d1,Paulinche_ShowcaseLastRasterLines
                cmp.w   Paulinche_ShowcaseMaxRasterLines,d1
                bls.s   .showcase_max_ok
                move.w  d1,Paulinche_ShowcaseMaxRasterLines
        .showcase_max_ok:
                move.w  d0,d1
                sub.w   Paulinche_TickStartLine,d1
                bpl.s   .frame_delta_ok
                add.w   #312,d1
        .frame_delta_ok:
                move.w  d1,Paulinche_ShowcaseLastFrameLines
                cmp.w   Paulinche_ShowcaseMaxFrameLines,d1
                bls.s   .frame_max_ok
                move.w  d1,Paulinche_ShowcaseMaxFrameLines
        .frame_max_ok:
                movem.l (sp)+,d0-d7/a0-a6
                rts

        ; Eight OCS hardware sprites carry eight independent letters over the
        ; hero artwork. The CPU only updates control words and copies eleven
        ; font rows per sprite; no bitplane, blitter, or audio state is touched.
        Paulinche_UpdateShowcaseSprites:
                movem.l d0-d7/a0-a6,-(sp)
                addq.w  #1,Paulinche_ShowcaseSpriteSinePhase
                and.w   #255,Paulinche_ShowcaseSpriteSinePhase
                addq.w  #2,Paulinche_ShowcaseSpritePixel
                cmp.w   #24,Paulinche_ShowcaseSpritePixel
                blo.s   .sprite_scroll_ready
                sub.w   #24,Paulinche_ShowcaseSpritePixel
                move.w  #1,Paulinche_ShowcaseSpriteGlyphDirty
                addq.w  #1,Paulinche_ShowcaseSpriteMessageOffset
                cmp.w   #OCS_SPRITE_MESSAGE_LENGTH,Paulinche_ShowcaseSpriteMessageOffset
                blo.s   .sprite_scroll_ready
                clr.w   Paulinche_ShowcaseSpriteMessageOffset
        .sprite_scroll_ready:
                lea     Paulinche_ShowcaseSprites,a6
                lea     Paulinche_ShowcaseSpriteMessage,a5
                moveq   #0,d7
        .sprite_update_loop:
                ; Rotate physical sprite ownership with the character offset.
                ; A sprite that was at X=170..168 therefore continues at
                ; X=168..166 after the next glyph boundary instead of jumping
                ; back to X=0.
                move.w  Paulinche_ShowcaseSpriteMessageOffset,d3
                and.w   #7,d3
                move.w  d7,d0
                sub.w   d3,d0
                and.w   #7,d0                 ; logical on-screen slot
                move.w  d0,d3
                mulu    #24,d0
                sub.w   Paulinche_ShowcaseSpritePixel,d0
                move.w  Paulinche_ShowcaseSpriteMessageOffset,d6
                add.w   d3,d6
                tst.w   d0
                bpl.s   .sprite_x_ready
                add.w   #192,d0
                addq.w  #8,d6
        .sprite_x_ready:
                cmp.w   #OCS_SPRITE_MESSAGE_LENGTH,d6
                blo.s   .sprite_message_ready
                sub.w   #OCS_SPRITE_MESSAGE_LENGTH,d6
        .sprite_message_ready:
                moveq   #0,d5
                move.b  0(a5,d6.w),d5

                move.w  Paulinche_ShowcaseSpriteSinePhase,d1
                move.w  d7,d2
                lsl.w   #3,d2
                add.w   d2,d1
                and.w   #255,d1
                lea     Paulinche_ShowcaseSpriteSine,a0
                moveq   #0,d2
                move.b  0(a0,d1.w),d2
                add.w   #42,d2
                IFD     PAULINCHE_TRACE
                move.w  d7,d3
                add.w   d3,d3
                move.w  d0,d4
                and.w   #$00ff,d4
                lsl.w   #8,d4
                move.b  d2,d4
                lea     Paulinche_ShowcaseSpriteTraceCoords,a1
                move.w  d4,0(a1,d3.w)
                ENDC
                bsr     Paulinche_WriteShowcaseSprite

                lea     \(OCSShowcaseSpriteFont.spriteBytes)(a6),a6
                addq.w  #1,d7
                cmp.w   #8,d7
                blo.s   .sprite_update_loop
                clr.w   Paulinche_ShowcaseSpriteGlyphDirty
                movem.l (sp)+,d0-d7/a0-a6
                rts

        ; in: d0 = visible x 0..319, d2 = visible y, d5 = font index,
        ; a6 = 56-byte sprite buffer.
        Paulinche_WriteShowcaseSprite:
                movem.l d0-d4/a0-a1,-(sp)
                add.w   #$80,d0
                move.w  d2,d1
                add.w   #$2c,d1
                move.w  d1,d3
                add.w   #\(OCSShowcaseSpriteFont.height),d3

                move.w  d1,d4
                and.w   #$00ff,d4
                lsl.w   #8,d4
                move.w  d0,d2
                lsr.w   #1,d2
                and.w   #$00ff,d2
                or.w    d2,d4
                move.w  d4,(a6)

                move.w  d3,d4
                and.w   #$00ff,d4
                lsl.w   #8,d4
                btst    #8,d1
                beq.s   .sprite_vstart_low
                or.w    #$0004,d4
        .sprite_vstart_low:
                btst    #8,d3
                beq.s   .sprite_vstop_low
                or.w    #$0002,d4
        .sprite_vstop_low:
                btst    #0,d0
                beq.s   .sprite_hstart_even
                or.w    #$0001,d4
        .sprite_hstart_even:
                move.w  d4,2(a6)

                ; The bitmap changes only when the conveyor advances by one
                ; character. Every other frame updates just the four-byte
                ; control header, keeping animation work away from the player.
                tst.w   Paulinche_ShowcaseSpriteGlyphDirty
                beq.s   .sprite_write_done
                mulu    #\(OCSShowcaseSpriteFont.height * 2),d5
                lea     Paulinche_ShowcaseSpriteFont,a0
                adda.l  d5,a0
                lea     4(a6),a1
                moveq   #\(OCSShowcaseSpriteFont.height)-1,d3
        .sprite_font_row:
                move.w  (a0)+,d4
                move.w  d4,(a1)+
                lsr.w   #1,d4
                move.w  d4,(a1)+
                dbra    d3,.sprite_font_row
                clr.w   (a1)+
                clr.w   (a1)
        .sprite_write_done:
                movem.l (sp)+,d0-d4/a0-a1
                rts

        ; Attack follows the final ChannelVU immediately. Release falls by one
        ; segment every other PAL frame; the held peak waits 12 frames first.
        Paulinche_UpdateShowcaseVU:
                lea     Paulinche_ChannelVU,a0
                lea     Paulinche_ShowcaseVU,a1
                lea     Paulinche_ShowcasePeak,a2
                lea     Paulinche_ShowcasePeakHold,a3
                moveq   #4-1,d7
        .vu_loop:
                moveq   #0,d0
                move.b  (a0)+,d0
                lsr.w   #2,d0
                cmp.w   #12,d0
                bls.s   .target_ok
                moveq   #12,d0
        .target_ok:
                moveq   #0,d1
                move.b  (a1),d1
                cmp.w   d1,d0
                bhs.s   .vu_attack
                btst    #0,Paulinche_FrameCounter+1
                bne.s   .vu_ready
                subq.b  #1,(a1)
                bra.s   .vu_ready
        .vu_attack:
                move.b  d0,(a1)
        .vu_ready:
                moveq   #0,d1
                move.b  (a2),d1
                cmp.w   d1,d0
                blo.s   .peak_release
                move.b  d0,(a2)
                move.b  #12,(a3)
                bra.s   .next_vu
        .peak_release:
                tst.b   (a3)
                beq.s   .peak_fall
                subq.b  #1,(a3)
                bra.s   .next_vu
        .peak_fall:
                btst    #0,Paulinche_FrameCounter+1
                bne.s   .next_vu
                tst.b   (a2)
                beq.s   .next_vu
                subq.b  #1,(a2)
        .next_vu:
                addq.l  #1,a1
                addq.l  #1,a2
                addq.l  #1,a3
                dbra    d7,.vu_loop
                rts

        ; a1 = plane-0 address of a 96x5 meter, d0 = level, d1 = peak.
        ; Plane 0 stays navy from the host-planarized skin. Plane 1 supplies
        ; cyan segments and plane 2 turns the held peak off-white.
        Paulinche_DrawShowcaseMeter:
                movem.l d0-d6/a1-a4,-(sp)
                cmp.w   #12,d0
                bls.s   .meter_level_ok
                moveq   #12,d0
        .meter_level_ok:
                cmp.w   #12,d1
                bls.s   .meter_peak_ok
                moveq   #12,d1
        .meter_peak_ok:
                lea     10240(a1),a2
                lea     20480(a1),a4
                moveq   #5-1,d6
        .meter_row:
                move.l  a2,a3
                moveq   #12-1,d5
        .meter_clear:
                clr.b   (a3)+
                clr.b   (a4)+
                dbra    d5,.meter_clear
                tst.w   d0
                beq.s   .meter_peak
                move.l  a2,a3
                move.w  d0,d5
                subq.w  #1,d5
        .meter_fill:
                move.b  #$fc,(a3)+
                dbra    d5,.meter_fill
        .meter_peak:
                tst.w   d1
                beq.s   .meter_next_row
                move.l  a2,a3
                lea     10240(a3),a3
                move.w  d1,d5
                subq.w  #1,d5
                move.b  #$fc,0(a3,d5.w)
        .meter_next_row:
                lea     40(a2),a2
                lea     28(a4),a4
                dbra    d6,.meter_row
                movem.l (sp)+,d0-d6/a1-a4
                rts

        Paulinche_DrawShowcaseHexByte:
                movem.l d0-d2/a0-a2,-(sp)
                move.w  d0,d2
                move.l  a1,a2
                lsr.w   #4,d0
                and.w   #$000f,d0
                bsr     Paulinche_DrawShowcaseHexNibble
                move.w  d2,d0
                and.w   #$000f,d0
                move.l  a2,a1
                addq.l  #1,a1
                bsr     Paulinche_DrawShowcaseHexNibble
                movem.l (sp)+,d0-d2/a0-a2
                rts

        Paulinche_DrawShowcaseHexNibble:
                mulu    #7,d0
                lea     Paulinche_ShowcaseHexFont,a0
                adda.w  d0,a0
                moveq   #7-1,d1
        .hex_row:
                move.b  (a0)+,(a1)
                lea     40(a1),a1
                dbra    d1,.hex_row
                rts

        Paulinche_DrawShowcaseProgress:
                moveq   #0,d0
                move.w  Paulinche_PlayedRow,d0
                mulu    #34,d0
                divu    #PAULINCHE_PLAY_ROWS,d0
                cmp.w   #34,d0
                bls.s   .progress_ok
                moveq   #34,d0
        .progress_ok:
                move.w  d0,d2
                lea     Paulinche_ShowcaseBitplanes+10240+9285,a1
                moveq   #5-1,d3
        .progress_row:
                move.l  a1,a2
                moveq   #34-1,d1
        .progress_clear:
                clr.b   (a2)+
                dbra    d1,.progress_clear
                tst.w   d2
                beq.s   .progress_next
                move.l  a1,a2
                move.w  d2,d0
                subq.w  #1,d0
        .progress_fill:
                move.b  #$ff,(a2)+
                dbra    d0,.progress_fill
        .progress_next:
                lea     40(a1),a1
                dbra    d3,.progress_row
        .progress_done:
                rts

        Paulinche_ShowcaseCyanCycle:
                dc.w    $08c,$09d,$0ae,$0bf,$0ae,$09d,$08c,$09d
        Paulinche_ShowcaseGoldCycle:
                dc.w    $0e94,$0fa5,$0fc6,$0fd7,$0fc6,$0fa5,$0e94,$0fa5
        Paulinche_ShowcaseSpriteSine:
        \(OCSShowcaseSpriteFont.sineAssembly)
        \(OCSShowcaseSpriteFont.messageAssembly(songTitle: package.songTitle))
        \(OCSShowcaseSpriteFont.fontAssembly)
        Paulinche_ShowcaseHexFont:
                dc.b    $70,$88,$98,$a8,$c8,$88,$70
                dc.b    $20,$60,$20,$20,$20,$20,$70
                dc.b    $70,$88,$08,$10,$20,$40,$f8
                dc.b    $f0,$08,$08,$70,$08,$08,$f0
                dc.b    $10,$30,$50,$90,$f8,$10,$10
                dc.b    $f8,$80,$80,$f0,$08,$08,$f0
                dc.b    $70,$80,$80,$f0,$88,$88,$70
                dc.b    $f8,$08,$10,$20,$40,$40,$40
                dc.b    $70,$88,$88,$70,$88,$88,$70
                dc.b    $70,$88,$88,$78,$08,$08,$70
                dc.b    $70,$88,$88,$f8,$88,$88,$88
                dc.b    $f0,$88,$88,$f0,$88,$88,$f0
                dc.b    $78,$80,$80,$80,$80,$80,$78
                dc.b    $f0,$88,$88,$88,$88,$88,$f0
                dc.b    $f8,$80,$80,$f0,$80,$80,$f8
                dc.b    $f8,$80,$80,$f0,$80,$80,$80
                even
                ENDC

                IFND    PAULINCHE_DISPLAY_SHOWCASE
        ; Draw a 16-bit value as a 16 px wide, 6 px tall binary block: a lit
        ; pixel is a set bit, MSB on the left. Cheap on-screen telemetry.
        Paulinche_DrawWord:
                move.w  d0,d1
                lsr.w   #8,d1
                moveq   #6-1,d2
        .row:
                move.b  d1,(a1)
                move.b  d0,1(a1)
                lea     40(a1),a1
                dbra    d2,.row
                rts

        Paulinche_DrawDebugUI:
                lea     Paulinche_Bitplane,a0

                moveq   #0,d0
                lea     1600(a0),a1
                move.b  Paulinche_ChannelVU,d0
                lsr.w   #3,d0
                bsr     Paulinche_DrawBar

                moveq   #0,d0
                lea     2400(a0),a1
                move.b  Paulinche_ChannelVU+1,d0
                lsr.w   #3,d0
                bsr     Paulinche_DrawBar

                moveq   #0,d0
                lea     3200(a0),a1
                move.b  Paulinche_ChannelVU+2,d0
                lsr.w   #3,d0
                bsr     Paulinche_DrawBar

                moveq   #0,d0
                lea     4000(a0),a1
                move.b  Paulinche_ChannelVU+3,d0
                lsr.w   #3,d0
                bsr     Paulinche_DrawBar

                move.w  Paulinche_LastRasterLines,d0
                lea     5600(a0),a1
                bsr     Paulinche_DrawBar

                move.w  Paulinche_MaxRasterLines,d0
                lea     6400(a0),a1
                bsr     Paulinche_DrawBar

                ; Binary telemetry, top to bottom: frame counter (must tick
                ; every frame), current row (must advance every PAULINCHE_SPEED
                ; frames), then the four channel periods (pitch sanity check).
                move.w  Paulinche_FrameCounter,d0
                lea     7200(a0),a1
                bsr     Paulinche_DrawWord
                move.w  Paulinche_CurrentRow,d0
                lea     7600(a0),a1
                bsr     Paulinche_DrawWord
                move.w  Paulinche_ChannelPeriod,d0
                lea     8000(a0),a1
                bsr     Paulinche_DrawWord
                move.w  Paulinche_ChannelPeriod+2,d0
                lea     8400(a0),a1
                bsr     Paulinche_DrawWord
                move.w  Paulinche_ChannelPeriod+4,d0
                lea     8800(a0),a1
                bsr     Paulinche_DrawWord
                move.w  Paulinche_ChannelPeriod+6,d0
                lea     9200(a0),a1
                bsr     Paulinche_DrawWord
                move.w  Paulinche_DMAEnableCount,d0
                lea     9600(a0),a1
                bsr     Paulinche_DrawWord
                move.w  Paulinche_DropCount,d0
                lea     10000(a0),a1
                bsr     Paulinche_DrawWord
                rts

        Paulinche_DrawBar:
                cmp.w   #20,d0
                bls.s   .count_ok
                moveq   #20,d0
        .count_ok:
                move.l  a1,a2
                moveq   #19,d1
        .clear:
                clr.b   (a2)+
                dbra    d1,.clear
                tst.w   d0
                beq.s   .done
                subq.w  #1,d0
        .fill:
                move.b  #$ff,(a1)+
                dbra    d0,.fill
        .done:
                rts
                ENDC

        Paulinche_Stop:
                move.w  #$000f,DMACON
                move.w  #$0000,AUD0VOL
                move.w  #$0000,AUD1VOL
                move.w  #$0000,AUD2VOL
                move.w  #$0000,AUD3VOL
                rts

        Paulinche_FrameCounter:
                dc.w    0
        Paulinche_CurrentRow:
                dc.w    0
        ; The flat row index Paulinche_ProcessRow is about to play, captured
        ; before Paulinche_CurrentRow advances past it -- Dxx-alone needs to
        ; know which order just played (Paulinche_FindOrderForRow) after the
        ; row's events (and the increment) have already happened.
        Paulinche_PlayedRow:
                dc.w    0
        ; Bxx/Dxx song-flow request for the row currently being processed;
        ; -1 = not requested this row. Reset at the top of Paulinche_ProcessRow,
        ; armed by .effect_tick0, consumed by Paulinche_ResolveSongFlow after
        ; every channel's event for the row has been dispatched.
        Paulinche_PendingJumpOrder:
                dc.w    -1
        Paulinche_PendingJumpRow:
                dc.w    -1
        Paulinche_Speed:
                dc.w    0
        Paulinche_RowTicks:
                dc.w    0
        Paulinche_GrooveIndex:
                dc.w    0
        Paulinche_TickInRow:
                dc.w    0
        Paulinche_TickStartLine:
                dc.w    0
        Paulinche_LastRasterLines:
                dc.w    0
        Paulinche_MaxRasterLines:
                dc.w    0
                IFD     PAULINCHE_DISPLAY_SHOWCASE
        Paulinche_ShowcaseStartLine:
                dc.w    0
        Paulinche_ShowcaseLastRasterLines:
                dc.w    0
        Paulinche_ShowcaseMaxRasterLines:
                dc.w    0
        Paulinche_ShowcaseLastFrameLines:
                dc.w    0
        Paulinche_ShowcaseMaxFrameLines:
                dc.w    0
        Paulinche_ShowcaseFrameCount:
                dc.w    0
        Paulinche_ShowcaseSpritePixel:
                dc.w    0
        Paulinche_ShowcaseSpriteMessageOffset:
                dc.w    0
        Paulinche_ShowcaseSpriteSinePhase:
                dc.w    0
        Paulinche_ShowcaseSpriteGlyphDirty:
                dc.w    0
        Paulinche_ShowcaseUIPhase:
                dc.w    0
                IFD     PAULINCHE_TRACE
        ; Each word is the exact visible coordinate passed to the sprite
        ; control-word writer: high byte X, low byte Y.
        Paulinche_ShowcaseSpriteTraceCoords:
                dc.w    0,0,0,0,0,0,0,0
                ENDC
        Paulinche_ShowcaseVU:
                dc.b    0,0,0,0
        Paulinche_ShowcasePeak:
                dc.b    0,0,0,0
        Paulinche_ShowcasePeakHold:
                dc.b    0,0,0,0
                even
                ENDC
        Paulinche_TrigCount:
                dc.w    0
        Paulinche_DropCount:
                dc.w    0
        Paulinche_DMAEnableCount:
                dc.w    0
        Paulinche_LoopRefreshCount:
                dc.w    0
        Paulinche_PendingDMAMask:
                dc.w    0
                IFD     PAULINCHE_TRACE
        Paulinche_TraceFrameCount:
                dc.w    0
        Paulinche_DOSBase:
                dc.l    0
        Paulinche_TraceFileHandle:
                dc.l    0
        Paulinche_TraceGateOpenMask:
                dc.w    0
        Paulinche_TraceEffectiveVolume:
                dc.b    0,0,0,0
                even
        Paulinche_TraceFrameOffset:
                dc.w    -1,-1,-1,-1
        Paulinche_TraceGateSubstep:
                dc.b    -1,-1,-1,-1
                even
                ENDC
        Paulinche_ChannelVU:
                dc.b    0,0,0,0
                even
        Paulinche_ChannelPeriod:
                dc.w    0,0,0,0
        Paulinche_ChannelOutputPeriod:
                dc.w    0,0,0,0
        Paulinche_ChannelTargetPeriod:
                dc.w    0,0,0,0
        Paulinche_ChannelVolume:
                dc.b    0,0,0,0
        Paulinche_ChannelVolumeSlideArg:
                dc.b    0,0,0,0
        Paulinche_ChannelInstrumentGain:
                dc.b    0,0,0,0
        Paulinche_ChannelEffect:
                dc.b    0,0,0,0
        Paulinche_ChannelEffectArg:
                dc.b    0,0,0,0
        Paulinche_ActiveGateMask:
                dc.b    0
        Paulinche_ActiveNativeReleaseMask:
                dc.b    0
        Paulinche_ActiveNativeVolumeMask:
                dc.b    0
                even
        Paulinche_ChannelNativeReleaseScale:
                dc.w    0,0,0,0
        Paulinche_ChannelNativeReleaseStep:
                dc.w    0,0,0,0
        Paulinche_ChannelPreciseGlideSpeed:
                dc.l    0,0,0,0
        Paulinche_ChannelPreciseGlidePeriod:
                dc.l    0,0,0,0
        ; Nonzero while an EC0/ECy note-cut is fading a channel's volume to 0
        ; (Paulinche_ApplyTickEffects); holds the fixed per-tick decrement. Cleared
        ; when the fade reaches 0 or the channel is retriggered by a new note.
        Paulinche_ChannelNoteCutStep:
                dc.b    0,0,0,0
                even
        ; round(256 * 2^(-n/12)) for n = 0..15: arpeggio semitone -> period scale
        Paulinche_ArpTable:
                dc.w    256,242,228,215,203,192,181,171
                dc.w    161,152,144,136,128,121,114,108
        ; Persisted 4xy/7xy state (0 until a row first arms the effect); phase
        ; wraps 0..63 like RealtimeSongRenderer's vibratoPhase/tremoloPhase.
        Paulinche_ChannelVibratoSpeed:
                dc.b    0,0,0,0
        Paulinche_ChannelVibratoDepth:
                dc.b    0,0,0,0
        Paulinche_ChannelVibratoPhase:
                dc.b    0,0,0,0
                even
        Paulinche_ChannelTremoloSpeed:
                dc.b    0,0,0,0
        Paulinche_ChannelTremoloDepth:
                dc.b    0,0,0,0
        Paulinche_ChannelTremoloPhase:
                dc.b    0,0,0,0
                even
        ; round(127 * sin(2*pi*n/64)) for n = 0..63 -- signed byte, matches
        ; RealtimeSongRenderer.waveformValue's default (sine) case at the same
        ; 64-step phase resolution, so cycle rate/peak timing line up with the
        ; host even though the two engines scale amplitude in different units
        ; (see .fx_vibrato/.fx_tremolo).
        Paulinche_VibratoSine:
                dc.b    0,12,25,37,49,60,71,81,90,98,106,112,117,122,125,126
                dc.b    127,126,125,122,117,112,106,98,90,81,71,60,49,37,25,12
                dc.b    0,-12,-25,-37,-49,-60,-71,-81,-90,-98,-106,-112,-117,-122,-125,-126
                dc.b    -127,-126,-125,-122,-117,-112,-106,-98,-90,-81,-71,-60,-49,-37,-25,-12
                even
        Paulinche_ChannelSamplePtr:
                dc.l    0,0,0,0
        Paulinche_ChannelSampleLen:
                dc.l    0,0,0,0
        Paulinche_ChannelLoopPtr:
                dc.l    Paulinche_Silence,Paulinche_Silence,Paulinche_Silence,Paulinche_Silence
        Paulinche_ChannelLoopLen:
                dc.l    1,1,1,1
        Paulinche_ChannelLoopDelay:
                dc.b    0,0,0,0
        Paulinche_ChannelDMADelay:
                dc.b    0,0,0,0
                even
        Paulinche_ChannelMacroCache:
                dc.l    0,0,0,0
        Paulinche_ChannelMacroPtr:
                dc.l    0,0,0,0
        Paulinche_ChannelMacroBase:
                dc.l    0,0,0,0
        Paulinche_ChannelMacroDelay:
                dc.w    0,0,0,0,0,0,0,0      ; long-strided: offsets 0,4,8,12
        Paulinche_ChannelMacroPos:
                dc.w    0,0,0,0
        ; Ticks left before a decimated macro advances to its next entry.
        ; Cleared on trigger so the first tick always shows entry 0.
        Paulinche_ChannelMacroHold:
                dc.w    0,0,0,0
        ; Stufe-2 beat anchor: loop re-entry index for the channel's next
        ; macro wrap. Armed per note trigger from the event word, reset to the
        ; macro's plain loop start after the first wrap. $ffff = unanchored.
        Paulinche_ChannelMacroLoopReentry:
                dc.w    $ffff,$ffff,$ffff,$ffff
        ; Raster line of the restart's DMACON write; Paulinche_FinishDMARestarts
        ; tops the pointer-latch window up from here.
        Paulinche_DMAOnLine:
                dc.w    0
        ; Raw VPOSR:VHPOSR longword captured at the last channel DMA stop;
        ; Paulinche_WaitDMASlot decodes it to top up the settle window.
        Paulinche_DMAOffVPos:
                dc.l    0
        ; This row's compile-time DMA stop mask (aud bits 0-3), read from the
        ; row stream; the trigger paths skip their fallback stop for channels
        ; it already covered.
        Paulinche_RowStopMask:
                dc.b    0
                even
        Paulinche_Silence:
                dc.w    0
                even
        Paulinche_DMAClearTable:
                dc.w    $0001,$0002,$0004,$0008
        Paulinche_DMASetTable:
                dc.w    $8201,$8202,$8204,$8208
        Paulinche_DMABitTable:
                dc.w    $0001,$0002,$0004,$0008

                IFD     PAULINCHE_TRACE
                section trace,bss
        Paulinche_TraceBuffer:
                ds.b    PAULINCHE_TRACE_FRAMES*PAULINCHE_TRACE_RECORD_BYTES
                ENDC

                IFD     PAULINCHE_DISPLAY_SHOWCASE
                section screen,data_c
        Paulinche_ShowcaseBitplanes:
                incbin  "assets/showcase-hero.planes"
        Paulinche_ShowcaseSprites:
                dcb.w   \(OCSShowcaseSpriteFont.spriteCount * OCSShowcaseSpriteFont.spriteWords),0
                ELSE
                section screen,bss_c
        Paulinche_Bitplane:
                ds.b    10240
                ENDC

                include "asm/song_data.i"
                end
        """
    }

    private static func echoAssembly() -> String {
        """
        \(ExportedPlayerLicense.assemblyHeader)
        ;
        ; Tiny startup status command for the generated AmigaDOS test volume.
        ; It deliberately does not parse arguments; it only proves that our
        ; generated C: directory is active before the player binary starts.

                section code,code
                xdef    _start

        DOSBase         equ     4
        LVOOldOpenLibrary equ   -408
        LVOOutput       equ     -60
        LVOWrite        equ     -48
        LVOCloseLibrary equ     -414

        _start:
                move.l  DOSBase,a6
                lea     DosName(pc),a1
                moveq   #0,d0
                jsr     LVOOldOpenLibrary(a6)
                tst.l   d0
                beq.s   .exit
                move.l  d0,a6
                jsr     LVOOutput(a6)
                move.l  d0,d1
                beq.s   .close
                lea     Message(pc),a0
                move.l  a0,d2
                moveq   #MessageEnd-Message,d3
                jsr     LVOWrite(a6)
        .close:
                move.l  a6,a1
                move.l  DOSBase,a6
                jsr     LVOCloseLibrary(a6)
        .exit:
                moveq   #0,d0
                rts

        DosName:
                dc.b    "dos.library",0
                even
        Message:
                dc.b    "Paulinche OCS test booting",10
        MessageEnd:
                even
                end
        """
    }

    private static func playerConfig(song: PaulincheSong, package manifest: OCSPackageManifest) -> String {
        let package = manifest.package
        let sampleLines = manifest.sampleFiles.enumerated().map { index, sample in
            "PAULINCHE_SAMPLE_\(index)_BYTES equ \(sample.byteCount)"
        }.joined(separator: "\n")
        return """
        ; Generated Paulinche player constants

        PAULINCHE_FORMAT_VERSION equ \(manifest.formatVersion)
        PAULINCHE_CHANNELS       equ \(package.channelCount)
        PAULINCHE_INSTRUMENTS    equ \(package.instruments.count)
        PAULINCHE_SAMPLE_ASSETS  equ \(package.sampleAssets.count)
        PAULINCHE_ROWS           equ \(package.eventStats.rowCount)
        PAULINCHE_NOTE_EVENTS    equ \(package.eventStats.noteTriggerCount)
        PAULINCHE_EFFECT_EVENTS  equ \(package.eventStats.effectCommandCount)
        PAULINCHE_SAFE_HZ        equ \(Int(package.profile.safeMaxSampleRate.rounded(.down)))
        PAULINCHE_SPEED          equ \(max(1, Int(song.speed)))
        PAULINCHE_TEMPO          equ \(max(32, Int(song.tempo)))
        PAULINCHE_ORDERS         equ \(song.orders.count)
        PAULINCHE_PATTERNS       equ \(song.patterns.count)
        PAULINCHE_PLAY_ROWS      equ \(expandedPlayRows(song: song).count)
        PAULINCHE_GROOVE_LENGTH  equ \(song.groove.count)

        \(sampleLines)
        """
    }

    private static func songDataAssembly(song: PaulincheSong, packageManifest: OCSPackageManifest, wavetableHeadroom: Double = WavetableInstrument.defaultOscillatorHeadroom, referenceTrace: OCSPlaybackReferenceTrace) -> String {
        let sampleAssetIndexByID = Dictionary(uniqueKeysWithValues: packageManifest.sampleFiles.enumerated().map { ($0.element.assetID, $0.offset) })
        let resolvedInstruments = resolvedInstrumentPayloads(song: song, packageManifest: packageManifest, sampleAssetIndexByID: sampleAssetIndexByID, wavetableHeadroom: wavetableHeadroom)
        let instrumentSampleMap = packageManifest.package.instruments.map { slot in
            guard let sampleAssetID = slot.sampleAssetID,
                  let sampleAssetIndex = sampleAssetIndexByID[sampleAssetID]
            else { return "        dc.w    -1" }
            return "        dc.w    \(sampleAssetIndex)"
        }.joined(separator: "\n")
        let instrumentVolumeMap = song.instruments.map { instrument in
            switch instrument {
                case let .sample(sample):
                    return "        dc.b    \(sample.defaultVolume)"
                case .wavetable, .sid:
                    return "        dc.b    64"
            }
        }.joined(separator: "\n")

        let sampleTable = packageManifest.sampleFiles.enumerated().map { index, sample in
            let loop = sample.loop
            let loopStart = loop?.startFrame ?? 0
            let loopLength = loop?.lengthFrames ?? 0
            return """
                    dc.l    Paulinche_Sample_\(index)
                    dc.l    \(sample.byteCount)
                    dc.l    \(loopStart)
                    dc.l    \(loopLength)
            """
        }.joined(separator: "\n")

        let samples = packageManifest.sampleFiles.enumerated().map { index, sample in
            // Baked-placeholder assets carry no file; emit a silent word so the
            // label stays valid instead of feeding incbin an empty path.
            guard !sample.path.isEmpty else {
                return """
                Paulinche_Sample_\(index):
                        dc.w    0
                        even
                """
            }
            return """
            Paulinche_Sample_\(index):
                    incbin  "package/\(sample.path)"
                    even
            """
        }.joined(separator: "\n\n")

        let waveMacros = waveMacroAssembly(song: song, resolvedInstruments: resolvedInstruments)

        let orders = song.orders.isEmpty
            ? "        dc.w    0"
            : song.orders.map { "        dc.w    \($0.patternID)" }.joined(separator: "\n")
        let patternLabels = song.patterns
            .sorted { $0.id < $1.id }
            .map { "        dc.l    Paulinche_Pattern_\($0.id)" }
            .joined(separator: "\n")
        let orderRows = orderRowRanges(song: song)
        let orderRowBase = orderRows.isEmpty
            ? "        dc.w    0"
            : orderRows.map { "        dc.w    \($0.base)" }.joined(separator: "\n")
        let orderRowCount = orderRows.isEmpty
            ? "        dc.w    1"
            : orderRows.map { "        dc.w    \(max(1, $0.count))" }.joined(separator: "\n")
        let playRows = expandedPlayRows(song: song)
        let playRowLabels = playRows.isEmpty
            ? "        dc.l    0"
            : playRows.map { "        dc.l    Paulinche_Pattern_\($0.patternID)_Row_\($0.rowIndex)" }.joined(separator: "\n")
        let grooveTable = song.groove.isEmpty
            ? "        dc.w    0"
            : song.groove.map { "        dc.w    \(min(31, max(1, $0)))" }.joined(separator: "\n")
        let entryMemory = patternEntryInstrumentMemory(song: song)
        let patterns = song.patterns
            .sorted { $0.id < $1.id }
            .map {
                patternAssembly(
                    $0,
                    baseSpeed: song.speed,
                    groove: song.groove,
                    resolvedInstruments: resolvedInstruments,
                    entryInstrumentMemory: entryMemory[$0.id] ?? [:]
                )
            }
            .joined(separator: "\n\n")

        return """
                section data,data

        Paulinche_SampleTable:
        \(sampleTable.isEmpty ? "        dc.l    0" : sampleTable)

        Paulinche_OrderTable:
        \(orders)

        ; One entry per order, parallel to Paulinche_OrderTable: the flat row
        ; index (into Paulinche_PlayRowTable) where that order's pattern starts,
        ; and its row count. Bxx/Dxx (Paulinche_ResolveSongFlow) use these to
        ; turn "order xx" into a Paulinche_CurrentRow value -- the player has no
        ; other way to address an order at runtime.
        Paulinche_OrderRowBase:
        \(orderRowBase)
        Paulinche_OrderRowCount:
        \(orderRowCount)

        Paulinche_PatternTable:
        \(patternLabels.isEmpty ? "        dc.l    0" : patternLabels)

        Paulinche_PlayRowTable:
        \(playRowLabels)

        Paulinche_GrooveLength:
                dc.w    \(song.groove.count)
        Paulinche_GrooveTable:
        \(grooveTable)
                even

        Paulinche_InstrumentSampleMap:
        \(instrumentSampleMap.isEmpty ? "        dc.w    -1" : instrumentSampleMap)

        Paulinche_InstrumentVolumeMap:
        \(instrumentVolumeMap.isEmpty ? "        dc.b    0" : instrumentVolumeMap)
                even

        \(patterns)

        \(waveMacros)

        \(song.orders.contains { $0.repeatCount > 1 } ? "Paulinche_OrderPatternRows:\n        dc.w    " + song.orders.map { entry in String(song.patterns.first { $0.id == entry.patternID }?.rows.count ?? 1) }.joined(separator: ",") : "")
        \(songBankAssembly(song: song, trace: referenceTrace, resolvedInstruments: resolvedInstruments))

        \(samples)
        """
    }

    private static func songBankAssembly(
        song: PaulincheSong, trace: OCSPlaybackReferenceTrace,
        resolvedInstruments: [Int: ResolvedInstrumentPayload]
    ) -> String {
        let plan = SongBankModulationPlan(song: song)
        guard !plan.isEmpty else { return "; no song bank modulation" }
        let playRows = expandedPlayRows(song: song)
        let patterns = Dictionary(uniqueKeysWithValues: song.patterns.map { ($0.id, $0) })
        var memory = Array<Int?>(repeating: nil, count: 4)
        // Seed with the final selection so held voices also receive the right
        // bank on an arrangement wrap before their first new note. On the
        // initial pass inactive channels have no macro and ignore these words.
        for row in playRows {
            guard let content = patterns[row.patternID]?.rows[row.rowIndex] else { continue }
            for channel in 0..<min(4, content.cells.count) {
                if let instrument = content.cells[channel].instrument { memory[channel] = instrument }
            }
        }
        var rowLabels: [String] = []
        var ticks: [String] = []
        for tick in trace.ticks {
            if tick.tick == 0 {
                rowLabels.append("        dc.l    Paulinche_SongBankTick_\(tick.frame)")
                ticks.append("Paulinche_SongBankTick_\(tick.frame):")
                let row = playRows[tick.flatRow]
                if let content = patterns[row.patternID]?.rows[row.rowIndex] {
                    for channel in 0..<min(4, content.cells.count) {
                        if let instrument = content.cells[channel].instrument { memory[channel] = instrument }
                    }
                }
            }
            let offsets = (0..<4).map { channel -> String in
                guard let selected = memory[channel], song.instruments.indices.contains(selected),
                      let frame = plan.frameIndex(instrument: song.instruments[selected], atTick: tick.frame - 1),
                      let payload = resolvedInstruments[selected], payload.wavetableFrameSize != nil else { return "65535" }
                return String(payload.frameByteOffset(frame))
            }
            ticks.append("        dc.w    " + offsets.joined(separator: ","))
        }
        return """
        Paulinche_SongBankCursor:
                dc.l    0
        Paulinche_SongBankRows:
        \(rowLabels.joined(separator: "\n"))
        \(ticks.joined(separator: "\n"))
        """
    }

    private static func waveMacroAssembly(
        song: PaulincheSong,
        resolvedInstruments: [Int: ResolvedInstrumentPayload]
    ) -> String {
        let macros = song.instruments.enumerated().compactMap { index, instrument -> String? in
            guard case let .wavetable(instrumentWavetable) = instrument,
                  let payload = resolvedInstruments[index],
                  let macroLabel = payload.macroLabel
            else { return nil }
            // Beat-synced periods resolve against the song's base tick grid;
            // mid-song Fxx speed changes keep the exported macro period (the
            // host renderers re-resolve per note trigger, the exporter emits
            // one macro per instrument).
            let wavetable = instrumentWavetable.resolvingBeatSyncedRates(
                ticksPerBeat: PlaybackTiming.ticksPerBeat(baseSpeed: song.speed, groove: song.groove)
            )
            let macro = WavetableMacroCompiler.compile(wavetable)
            let frameBytes = max(2, payload.wavetableFrameSize ?? wavetable.frameSize)
            var variants: [(labels: [String], macro: WavetableTickMacro)] = [([macroLabel], macro)]
            if wavetable.synthProgram.timbreClock == .pattern {
                for anchor in WavetablePatternTimbre.anchors(song: song, instrumentIndex: index) {
                    let variant = macro.anchoringTimbre(atTick: anchor)
                    let label = "\(macroLabel)_Timbre_\(anchor)"
                    if let match = variants.firstIndex(where: { $0.macro == variant }) {
                        variants[match].labels.append(label)
                    } else {
                        variants.append(([label], variant))
                    }
                }
            }
            return variants.map { variant in
                let entries = variant.macro.entries.map { entry in
                    let offset = payload.frameByteOffset(min(wavetable.frameCount - 1, entry.frameIndex))
                    return "        dc.w    \(offset),\(entry.periodScale),\(entry.volumeScale)"
                }.joined(separator: "\n")
                let labels = variant.labels.map { "\($0):" }.joined(separator: "\n")
                return """
                \(labels)
                        dc.w    \(variant.macro.entries.count),\(variant.macro.loopStart),\(frameBytes / 2),\(variant.macro.ticksPerEntry)
                \(entries)
                """
            }.joined(separator: "\n\n")
        }
        guard !macros.isEmpty else { return "; no wave macros" }
        return macros.joined(separator: "\n\n")
    }

    private static func resolvedInstrumentPayloads(
        song: PaulincheSong,
        packageManifest: OCSPackageManifest,
        sampleAssetIndexByID: [UUID: Int],
        wavetableHeadroom: Double = WavetableInstrument.defaultOscillatorHeadroom
    ) -> [Int: ResolvedInstrumentPayload] {
        var payloads: [Int: ResolvedInstrumentPayload] = [:]
        for slot in packageManifest.package.instruments {
            guard
                let sampleAssetID = slot.sampleAssetID,
                let sampleIndex = sampleAssetIndexByID[sampleAssetID],
                packageManifest.sampleFiles.indices.contains(sampleIndex)
            else { continue }

            let sampleFile = packageManifest.sampleFiles[sampleIndex]
            guard song.instruments.indices.contains(slot.sourceIndex) else { continue }
            switch song.instruments[slot.sourceIndex] {
                case let .sample(sample):
                    let loopStartBytes = sampleFile.loop?.startFrame ?? 0
                    let loopLengthWords = (sampleFile.loop?.lengthFrames ?? 0) / 2
                    payloads[slot.sourceIndex] = ResolvedInstrumentPayload(
                        sampleIndex: sampleIndex,
                        defaultVolume: min(64, Int(sample.defaultVolume)),
                        sampleLengthWords: sampleFile.byteCount / 2,
                        loopStartBytes: loopStartBytes,
                        loopLengthWords: loopLengthWords,
                        outputGain: min(64, max(0, Int((sample.outputLevel * 64).rounded()))),
                        macroLabel: nil
                    )
                case let .wavetable(wavetable):
                    // A wavetable trigger plays (and loops) the first bank
                    // frame; the tick macro then rides the frame pointer
                    // through the bank. Static instruments simply keep frame 0.
                    let bodyOffsetBytes = sampleFile.wavetableBodyOffsetBytes ?? 0
                    let availableBodyBytes = max(0, sampleFile.byteCount - bodyOffsetBytes)
                    let frameSize = sampleFile.wavetableFrameSize ?? wavetable.frameSize
                    let frameWords = max(1, min(frameSize, availableBodyBytes) / 2)
                    let macro = WavetableMacroCompiler.compile(wavetable.resolvingBeatSyncedRates(
                        ticksPerBeat: PlaybackTiming.ticksPerBeat(baseSpeed: song.speed, groove: song.groove)
                    ))
                    payloads[slot.sourceIndex] = ResolvedInstrumentPayload(
                        sampleIndex: sampleIndex,
                        defaultVolume: 64,
                        sampleLengthWords: bodyOffsetBytes > 0 ? bodyOffsetBytes / 2 : frameWords,
                        loopStartBytes: bodyOffsetBytes,
                        loopLengthWords: frameWords,
                        outputGain: min(64, max(0, Int((
                            wavetable.outputLevel
                                * WavetableInstrument.clampedOscillatorHeadroom(wavetableHeadroom)
                                * 64.0
                        ).rounded()))),
                        macroLabel: macro.isStatic && !song.bankModulations.contains(where: { $0.instrumentID == wavetable.id && $0.isEnabled && !$0.points.isEmpty }) ? nil : "Paulinche_WaveMacro_\(slot.sourceIndex)",
                        periodTuningSemitones: wavetable.tuningSemitones,
                        wavetablePeriodScale: sampleFile.wavetablePeriodScale ?? 1,
                        wavetableFrameSize: frameSize,
                        macroEntryCount: macro.entries.count,
                        macroLoopStart: macro.loopStart,
                        macroTicksPerEntry: macro.ticksPerEntry,
                        isBeatSynced: wavetable.hasBeatSyncedRates && wavetable.synthProgram.timbreClock == .note && !wavetable.synthProgram.stepSequence.isEnabled,
                        patternTimbre: wavetable.synthProgram.timbreClock == .pattern,
                        macro: macro,
                        wavetableFrameOffsets: sampleFile.wavetableFrameOffsets
                    )
                case .sid:
                    // Unreachable through `export`, which rejects SID songs.
                    continue
            }
        }
        return payloads
    }

    private static func expandedPlayRows(song: PaulincheSong) -> [(patternID: Int, rowIndex: Int)] {
        let patternsByID = Dictionary(uniqueKeysWithValues: song.patterns.map { ($0.id, $0) })
        return song.orders.flatMap { order -> [(patternID: Int, rowIndex: Int)] in
            guard let pattern = patternsByID[order.patternID] else { return [] }
            return (0..<max(1, order.repeatCount)).flatMap { _ in pattern.rows.indices.map { (pattern.id, $0) } }
        }
    }

    /// Per-order (flat row base, row count) in `song.orders` order, so index N
    /// here matches order N in `Paulinche_OrderTable`/`Bxx`'s argument. Walks
    /// the order list the same way `expandedPlayRows` does (missing pattern ->
    /// zero-length range) so `Paulinche_OrderRowBase`/`RowCount` stay
    /// consistent with what `Paulinche_PlayRowTable` actually contains.
    private static func orderRowRanges(song: PaulincheSong) -> [(base: Int, count: Int)] {
        let patternsByID = Dictionary(uniqueKeysWithValues: song.patterns.map { ($0.id, $0) })
        var cumulativeRow = 0
        return song.orders.map { order in
            let count = (patternsByID[order.patternID]?.rows.count ?? 0) * max(1, order.repeatCount)
            let base = cumulativeRow
            cumulativeRow += count
            return (base, count)
        }
    }

    /// The instrument each channel holds when a pattern starts, for every
    /// channel on which all plays of that pattern agree. Instrument-less
    /// entry notes and ties need it for their tuned, frame-scaled period.
    /// Jumps make the entry order-dependent, so songs with Bxx/Dxx keep the
    /// conservative empty memory.
    private static func patternEntryInstrumentMemory(song: PaulincheSong) -> [Int: [Int: Int]] {
        let patternsByID = Dictionary(uniqueKeysWithValues: song.patterns.map { ($0.id, $0) })
        let hasJumps = song.patterns.contains { pattern in
            pattern.rows.contains { $0.cells.contains { ["B", "D"].contains($0.effect?.code.uppercased() ?? "") } }
        }
        guard !hasJumps else { return [:] }
        let plays = song.orders.flatMap { order in Array(repeating: order.patternID, count: max(1, order.repeatCount)) }
        var memory: [Int: Int] = [:]
        var entries: [Int: [[Int: Int]]] = [:]
        // Two passes: the second sees the memory a song wrap carries into its first orders.
        for pass in 0..<2 {
            for patternID in plays {
                guard let pattern = patternsByID[patternID] else { continue }
                if pass == 1 { entries[patternID, default: []].append(memory) }
                for row in pattern.rows {
                    for (channel, cell) in row.cells.enumerated() {
                        if let instrument = cell.instrument { memory[channel] = instrument }
                    }
                }
            }
            if pass == 0 {
                for patternID in plays.prefix(1) { entries[patternID, default: []].append([:]) }
            }
        }
        return entries.mapValues { seen in
            guard let first = seen.first else { return [:] }
            return first.filter { channel, instrument in seen.allSatisfy { $0[channel] == instrument } }
        }
    }

    private static func patternAssembly(
        _ pattern: Pattern,
        baseSpeed: Int,
        groove: [Int],
        resolvedInstruments: [Int: ResolvedInstrumentPayload],
        entryInstrumentMemory: [Int: Int] = [:]
    ) -> String {
        // Channel instrument memory within this pattern: note-only cells
        // trigger whatever the channel selected on an earlier row, and their
        // beat anchor needs that instrument's macro geometry. At the pattern
        // start the memory is whatever every play of this pattern agrees on;
        // where plays disagree, entry notes stay unanchored ($ffff) and
        // untuned, exactly like pre-anchor playback.
        var channelInstrumentMemory = entryInstrumentMemory
        let rows = pattern.rows.enumerated().map { rowIndex, row in
            var rowStopMask = 0
            let events = row.cells.enumerated().compactMap { channel, cell -> String? in
                guard !cell.isEmpty else { return nil }
                if let instrument = cell.instrument {
                    channelInstrumentMemory[channel] = instrument
                }
                let soundingPayload = (cell.instrument ?? channelInstrumentMemory[channel])
                    .flatMap { resolvedInstruments[$0] }
                // Compile-time DMA stop mask: the player stops every channel
                // that will certainly retrigger this row in one DMACON write
                // at row start, so the whole event processing pays into
                // Paula's DMA-off settle window instead of busy-waiting after
                // it. Only certain retriggers are masked — tone portamento
                // retargets without a restart, and a note whose sample cannot
                // be proven present must keep the old keep-playing drop
                // semantics (the in-path stop remains as their fallback).
                let effectCode = cell.effect.map { effectNumber($0.code) }
                let isTonePortamento = effectCode == 3 || effectCode == 16 || effectCode == 19
                let samplePresent = cell.instrument != nil
                    ? (cell.instrument.flatMap { resolvedInstruments[$0] }?.sampleLengthWords ?? 0) > 0
                    : (soundingPayload?.sampleLengthWords ?? 0) > 0
                if cell.note != nil, !isTonePortamento, samplePresent, channel < 4 {
                    rowStopMask |= 1 << channel
                }
                return rowEventAssembly(
                    channel: channel,
                    cell: cell,
                    resolvedInstruments: resolvedInstruments,
                    soundingPayload: soundingPayload,
                    timbreAnchorTick: WavetableTimbreClock.patternTick(row: rowIndex, baseSpeed: baseSpeed, groove: groove),
                    reentryWord: macroLoopReentryWord(
                        payload: soundingPayload,
                        rowIndex: rowIndex,
                        baseSpeed: baseSpeed
                    )
                )
            }
            let eventCount = min(255, events.count)
            let body = events.isEmpty ? "" : "\n" + events.prefix(255).joined(separator: "\n")
            return """
                    even
            Paulinche_Pattern_\(pattern.id)_Row_\(rowIndex):
                    ; row \(rowIndex)
                    dc.b    \(eventCount),\(rowStopMask)\(body)
            """
        }.joined(separator: "\n")

        return """
        Paulinche_Pattern_\(pattern.id):
        \(rows)
                even
        """
    }

    /// The per-event loop re-entry index the player loads at the first macro
    /// wrap after this trigger — the OCS half of the Stufe-2 beat anchor.
    /// Mirrors `WavetableTickMacro.entryIndex(atTick:anchorTick:)` at the
    /// first wrap tick (`tick == entries.count`) with the host's grid seed
    /// `patternRow x base speed`; the player itself resets to the plain loop
    /// start for every later wrap (each full pass is exactly one loop length).
    private static func macroLoopReentryWord(
        payload: ResolvedInstrumentPayload?,
        rowIndex: Int,
        baseSpeed: Int
    ) -> Int {
        guard let payload,
              payload.isBeatSynced,
              payload.macroLabel != nil,
              payload.macroEntryCount > payload.macroLoopStart,
              payload.macroLoopStart >= 0
        else { return unanchoredReentryWord }
        let count = payload.macroEntryCount
        let loopStart = payload.macroLoopStart
        let loopLength = count - loopStart
        // A decimated macro counts its grid phase in entries, not ticks.
        let anchorTick = (rowIndex * max(1, baseSpeed)) / max(1, payload.macroTicksPerEntry)
        let phase = (anchorTick + count - loopStart) % loopLength
        return loopStart + phase
    }

    private static func rowEventAssembly(
        channel: Int,
        cell: PatternCell,
        resolvedInstruments: [Int: ResolvedInstrumentPayload],
        soundingPayload: ResolvedInstrumentPayload?,
        timbreAnchorTick: Int,
        reentryWord: Int
    ) -> String {
        let resolvedPayload = cell.instrument.flatMap { resolvedInstruments[$0] }
        let period = cell.note.map {
            amigaPeriod(
                rawPeriod: cell.amigaPeriod ?? $0.amigaPeriod,
                tuningSemitones: soundingPayload?.periodTuningSemitones ?? 0,
                periodScale: soundingPayload?.wavetablePeriodScale ?? 1
            )
        }
        var flags = 0
        if cell.note != nil { flags |= 1 }
        if cell.instrument != nil { flags |= 2 }
        if period != nil { flags |= 4 }
        if cell.volume != nil { flags |= 8 }
        if cell.effect != nil { flags |= 16 }

        let patternTimbre = cell.note != nil && soundingPayload?.patternTimbre == true
        if patternTimbre, cell.instrument == nil { flags |= 32 }

        let periodValue = period ?? 0
        let volume = cell.volume.map { min(64, Int($0)) } ?? 0
        let effectCode = cell.effect.map { effectNumber($0.code) } ?? 0
        let effectArgument = cell.effect.map { Int($0.argument) } ?? 0
        let nativeEffectParameter = cell.effect.map {
            Self.nativeEffectParameter(
                $0,
                periodScale: soundingPayload?.bakedPeriodScale ?? 1
            )
        } ?? 0
        let defaultVolume = resolvedPayload?.defaultVolume ?? 0
        let outputGain = resolvedPayload?.outputGain ?? 0
        let initialFrame = patternTimbre ? (soundingPayload?.macro?.entry(atTick: timbreAnchorTick).frameIndex ?? 0) : 0
        let samplePointer = (patternTimbre ? soundingPayload : resolvedPayload).map { payload in
            // Only pattern-clock triggers may start off the bank base: the
            // player tells a hybrid prelude from a pure bank by comparing the
            // trigger pointer with that base, and $fffe bypasses the check.
            let offset = patternTimbre && payload.loopStartBytes == 0 && payload.wavetableFrameSize != nil
                ? payload.frameByteOffset(initialFrame)
                : 0
            return "Paulinche_Sample_\(payload.sampleIndex)" + (offset > 0 ? "+\(offset)" : "")
        } ?? "0"
        let sampleLengthWords = resolvedPayload?.sampleLengthWords ?? 0
        let loopPointer: String
        let loopLengthWords: Int
        if let resolvedPayload, resolvedPayload.loopLengthWords > 0 {
            loopPointer = "Paulinche_Sample_\(resolvedPayload.sampleIndex)+\(resolvedPayload.loopStartBytes)"
            loopLengthWords = resolvedPayload.loopLengthWords
        } else {
            loopPointer = "Paulinche_Silence"
            loopLengthWords = 1
        }
        let macroPointer: String
        if patternTimbre, let label = soundingPayload?.macroLabel {
            macroPointer = "\(label)_Timbre_\(timbreAnchorTick)"
        } else {
            macroPointer = resolvedPayload?.macroLabel ?? "0"
        }
        return """
                dc.b    \(min(255, channel)),\(flags)
                dc.w    \(periodValue)
                dc.b    \(volume),\(effectCode),\(effectArgument),\(defaultVolume),\(outputGain),0
                dc.l    \(nativeEffectParameter)
                dc.w    \(patternTimbre ? 0xFFFE : reentryWord)
                dc.l    \(samplePointer)
                dc.l    \(sampleLengthWords)
                dc.l    \(loopPointer)
                dc.l    \(loopLengthWords)
                dc.l    \(macroPointer)
        """
    }

    /// `tuningSemitones` folds a wavetable's octave/fine-tune into the baked
    /// period so the Amiga player never has to compute it: the pattern cell
    /// already carries the final, tuned period constant.
    private static func amigaPeriod(
        rawPeriod: UInt16,
        tuningSemitones: Double = 0,
        periodScale: Double = 1
    ) -> UInt16 {
        let period = Double(rawPeriod)
            * pow(2.0, -tuningSemitones / 12.0)
            * max(0.000_001, periodScale)
        return UInt16(min(65535, max(1, Int(period.rounded()))))
    }

    // ProTracker effect codes are stored as a hex digit ("0"..."F"); the 68k
    // player dispatches on the raw command number. Legacy "NC" commands are
    // normalized to EC0 by EffectCommand while decoding old projects.
    private static func effectNumber(_ code: String) -> Int {
        if code.uppercased() == EffectCommand.preciseTonePortamentoCode {
            return 16
        }
        if code.uppercased() == EffectCommand.rhythmicGateCode {
            return 17
        }
        if code.uppercased() == EffectCommand.nativeNoteOffCode {
            return 18
        }
        if code.uppercased() == EffectCommand.legatoCode {
            return 19
        }
        return Int(code, radix: 16).map { min(255, max(0, $0)) } ?? 0
    }

    private static func nativeEffectParameter(
        _ effect: EffectCommand,
        periodScale: Double = 1
    ) -> UInt32 {
        if effect.isNativeNoteOff {
            let ticks = max(1, Int(effect.argument))
            return UInt32((256 + ticks - 1) / ticks)
        }
        return preciseTonePortamentoRateFixed(effect, periodScale: periodScale)
    }

    private static func preciseTonePortamentoRateFixed(
        _ effect: EffectCommand,
        periodScale: Double = 1
    ) -> UInt32 {
        guard effect.code.uppercased() == EffectCommand.preciseTonePortamentoCode,
              let rate = effect.tonePortamentoRate
        else { return 0 }
        // Round upward so quantization can never leave the voice one period
        // short on the final scheduled tick; target clamping absorbs the tiny
        // positive error once the destination is reached.
        let scaled = (
            rate * max(0.000_001, periodScale) * 65_536
        ).rounded(.up)
        return UInt32(min(Double(UInt32.max), max(1, scaled)))
    }

    private static func makefile(
        traceFileName: String = "paulinche.trace",
        parityFrames: Int,
        displayMode: OCSDisplayMode
    ) -> String {
        let defaultDisplayFlags = displayMode == .showcase
            ? "-DPAULINCHE_DISPLAY_SHOWCASE"
            : ""
        return """
        VASM ?= vasmm68k_mot
        FS_UAE ?=
        PYTHON ?= python3
        TRACE_FRAMES ?= 600
        PARITY_FRAMES ?= \(max(1, parityFrames))
        TRACE_TIMEOUT ?= 45s
        override TRACE_HARD_MAX_RASTER := \(Int(TargetProfile.hardMaximumPlayerRasterLines))
        TRACE_MAX_RASTER ?= $(TRACE_HARD_MAX_RASTER)
        KICKSTART_ROM ?=

        BUILD_DIR := build
        PLAYER := $(BUILD_DIR)/paulinche_test
        DEBUG_PLAYER := $(BUILD_DIR)/paulinche_debug
        SHOWCASE_PLAYER := $(BUILD_DIR)/paulinche_showcase
        TRACE_PLAYER := $(BUILD_DIR)/paulinche_trace
        SHOWCASE_TRACE_PLAYER := $(BUILD_DIR)/paulinche_showcase_trace
        ECHO := $(BUILD_DIR)/Echo
        DH0_PLAYER := dh0/C/paulinche_test
        DH0_ROOT_PLAYER := dh0/paulinche_test
        DH0_TRACE := dh0/C/paulinche_trace
        DH0_ECHO := dh0/C/Echo
        TRACE_FILE := dh0/\(traceFileName)
        ASM := asm/player.asm
        ECHO_ASM := asm/echo.asm
        DEFAULT_DISPLAY_FLAGS := \(defaultDisplayFlags)

        .DEFAULT_GOAL := help

        .PHONY: help all check-tools check-raster-budget assemble assemble-debug assemble-showcase assemble-trace assemble-showcase-trace prepare-dh0 prepare-debug-dh0 prepare-showcase-dh0 prepare-trace-dh0 prepare-showcase-trace-dh0 run run-debug run-showcase trace trace-showcase parity parity-showcase check-trace clean

        help: ## Show generated OCS test targets.
        \t@awk 'BEGIN { printf "Paulinche OCS test project\\n\\nUsage:\\n  make <target>\\n\\nTargets:\\n" } /^[a-zA-Z0-9_.-]+:.*##/ { split($$0, a, ":.*## "); printf "  %-18s %s\\n", a[1], a[2] }' $(MAKEFILE_LIST)

        all: prepare-dh0 ## Build the interactive player and DH0 volume.

        check-tools:
        \t@command -v $(VASM) >/dev/null 2>&1 || { echo "Missing $(VASM). Install vasm with the Motorola 68000 frontend."; exit 127; }

        check-raster-budget:
        \t@case "$(TRACE_MAX_RASTER)" in ''|*[!0-9]*) echo "TRACE_MAX_RASTER must be an integer from 0 through $(TRACE_HARD_MAX_RASTER)."; exit 2;; esac
        \t@test "$(TRACE_MAX_RASTER)" -le "$(TRACE_HARD_MAX_RASTER)" || { echo "TRACE_MAX_RASTER=$(TRACE_MAX_RASTER) exceeds the hard OCS limit of $(TRACE_HARD_MAX_RASTER)."; exit 2; }

        assemble: check-tools ## Assemble the interactive player.
        \t@mkdir -p $(BUILD_DIR)
        \t$(VASM) -m68000 -Fhunkexe -kick1hunks -nosym $(DEFAULT_DISPLAY_FLAGS) -o $(PLAYER) $(ASM)
        \t$(VASM) -m68000 -Fhunkexe -kick1hunks -nosym -o $(ECHO) $(ECHO_ASM)

        assemble-debug: check-tools ## Assemble the naked diagnostic display.
        \t@mkdir -p $(BUILD_DIR)
        \t$(VASM) -m68000 -Fhunkexe -kick1hunks -nosym -o $(DEBUG_PLAYER) $(ASM)
        \t$(VASM) -m68000 -Fhunkexe -kick1hunks -nosym -o $(ECHO) $(ECHO_ASM)

        assemble-showcase: check-tools ## Assemble the three-bitplane showcase display.
        \t@mkdir -p $(BUILD_DIR)
        \t$(VASM) -m68000 -Fhunkexe -kick1hunks -nosym -DPAULINCHE_DISPLAY_SHOWCASE -o $(SHOWCASE_PLAYER) $(ASM)
        \t$(VASM) -m68000 -Fhunkexe -kick1hunks -nosym -o $(ECHO) $(ECHO_ASM)

        assemble-trace: check-tools ## Assemble the bounded trace player.
        \t@mkdir -p $(BUILD_DIR)
        \t$(VASM) -m68000 -Fhunkexe -kick1hunks -nosym -DPAULINCHE_TRACE -DPAULINCHE_TRACE_FRAMES=$(TRACE_FRAMES) -o $(TRACE_PLAYER) $(ASM)
        \t$(VASM) -m68000 -Fhunkexe -kick1hunks -nosym -o $(ECHO) $(ECHO_ASM)

        assemble-showcase-trace: check-tools ## Assemble the showcase with the identical bounded trace contract.
        \t@mkdir -p $(BUILD_DIR)
        \t$(VASM) -m68000 -Fhunkexe -kick1hunks -nosym -DPAULINCHE_DISPLAY_SHOWCASE -DPAULINCHE_TRACE -DPAULINCHE_TRACE_FRAMES=$(TRACE_FRAMES) -o $(SHOWCASE_TRACE_PLAYER) $(ASM)
        \t$(VASM) -m68000 -Fhunkexe -kick1hunks -nosym -o $(ECHO) $(ECHO_ASM)

        prepare-dh0: assemble ## Copy the interactive player into DH0.
        \t@mkdir -p dh0/C dh0/S dh0/DEVS dh0/L dh0/LIBS dh0/T
        \tcp $(PLAYER) $(DH0_PLAYER)
        \tcp $(PLAYER) $(DH0_ROOT_PLAYER)
        \tcp $(ECHO) $(DH0_ECHO)

        prepare-debug-dh0: assemble-debug ## Install the diagnostic display in DH0.
        \t@mkdir -p dh0/C dh0/S dh0/DEVS dh0/L dh0/LIBS dh0/T
        \tcp $(DEBUG_PLAYER) $(DH0_PLAYER)
        \tcp $(DEBUG_PLAYER) $(DH0_ROOT_PLAYER)
        \tcp $(ECHO) $(DH0_ECHO)

        prepare-showcase-dh0: assemble-showcase ## Install the showcase display in DH0.
        \t@mkdir -p dh0/C dh0/S dh0/DEVS dh0/L dh0/LIBS dh0/T
        \tcp $(SHOWCASE_PLAYER) $(DH0_PLAYER)
        \tcp $(SHOWCASE_PLAYER) $(DH0_ROOT_PLAYER)
        \tcp $(ECHO) $(DH0_ECHO)

        prepare-trace-dh0: assemble-trace ## Copy the trace player into DH0.
        \t@mkdir -p dh0/C dh0/S dh0/DEVS dh0/L dh0/LIBS dh0/T
        \tcp $(TRACE_PLAYER) $(DH0_TRACE)
        \tcp $(TRACE_PLAYER) $(DH0_PLAYER)
        \tcp $(TRACE_PLAYER) $(DH0_ROOT_PLAYER)
        \tcp $(ECHO) $(DH0_ECHO)
        \trm -f $(TRACE_FILE)

        prepare-showcase-trace-dh0: assemble-showcase-trace ## Install the showcase trace player in DH0.
        \t@mkdir -p dh0/C dh0/S dh0/DEVS dh0/L dh0/LIBS dh0/T
        \tcp $(SHOWCASE_TRACE_PLAYER) $(DH0_TRACE)
        \tcp $(SHOWCASE_TRACE_PLAYER) $(DH0_PLAYER)
        \tcp $(SHOWCASE_TRACE_PLAYER) $(DH0_ROOT_PLAYER)
        \tcp $(ECHO) $(DH0_ECHO)
        \trm -f $(TRACE_FILE)

        run: prepare-dh0 ## Launch the interactive FS-UAE test.
        \tKICKSTART_ROM="$(KICKSTART_ROM)" ./run-emulator.sh

        run-debug: prepare-debug-dh0 ## Launch the naked diagnostic display.
        \tKICKSTART_ROM="$(KICKSTART_ROM)" ./run-emulator.sh

        run-showcase: prepare-showcase-dh0 ## Launch the three-bitplane showcase display.
        \tKICKSTART_ROM="$(KICKSTART_ROM)" ./run-emulator.sh

        trace: check-raster-budget prepare-trace-dh0 ## Run FS-UAE briefly and validate DH0 trace output.
        \t@set -e; \\
        \tif command -v gtimeout >/dev/null 2>&1; then limiter="gtimeout $(TRACE_TIMEOUT)"; \\
        \telif command -v timeout >/dev/null 2>&1; then limiter="timeout $(TRACE_TIMEOUT)"; \\
        \telse limiter=""; fi; \\
        \tstatus=0; KICKSTART_ROM="$(KICKSTART_ROM)" $$limiter ./run-emulator.sh || status=$$?; \\
        \tif [ "$$status" -ne 0 ] && [ "$$status" -ne 124 ]; then exit "$$status"; fi
        \t$(PYTHON) tools/check_trace.py $(TRACE_FILE) --frames $(TRACE_FRAMES) --max-raster $(TRACE_MAX_RASTER)

        trace-showcase: check-raster-budget prepare-showcase-trace-dh0 ## Validate the showcase at strict PAL cadence.
        \t@set -e; \\
        \tif command -v gtimeout >/dev/null 2>&1; then limiter="gtimeout $(TRACE_TIMEOUT)"; \\
        \telif command -v timeout >/dev/null 2>&1; then limiter="timeout $(TRACE_TIMEOUT)"; \\
        \telse limiter=""; fi; \\
        \tstatus=0; KICKSTART_ROM="$(KICKSTART_ROM)" $$limiter ./run-emulator.sh || status=$$?; \\
        \tif [ "$$status" -ne 0 ] && [ "$$status" -ne 124 ]; then exit "$$status"; fi
        \t$(PYTHON) tools/check_trace.py $(TRACE_FILE) --frames $(TRACE_FRAMES) --max-raster $(TRACE_MAX_RASTER)

        parity: TRACE_FRAMES := $(PARITY_FRAMES)
        parity: prepare-trace-dh0 ## Compare one song pass against Swift state; enforce the 30-line ceiling.
        \t@set -e; \\
        \tif command -v gtimeout >/dev/null 2>&1; then limiter="gtimeout $(TRACE_TIMEOUT)"; \\
        \telif command -v timeout >/dev/null 2>&1; then limiter="timeout $(TRACE_TIMEOUT)"; \\
        \telse limiter=""; fi; \\
        \tstatus=0; KICKSTART_ROM="$(KICKSTART_ROM)" $$limiter ./run-emulator.sh || status=$$?; \\
        \tif [ "$$status" -ne 0 ] && [ "$$status" -ne 124 ]; then exit "$$status"; fi
        \t$(PYTHON) tools/check_trace.py $(TRACE_FILE) --frames $(PARITY_FRAMES) --ignore-raster
        \t$(PYTHON) tools/compare_parity.py reference-trace.json $(TRACE_FILE)

        parity-showcase: TRACE_FRAMES := $(PARITY_FRAMES)
        parity-showcase: prepare-showcase-trace-dh0 ## Compare the showcase skin against the same Swift tick-state contract.
        \t@set -e; \\
        \tif command -v gtimeout >/dev/null 2>&1; then limiter="gtimeout $(TRACE_TIMEOUT)"; \\
        \telif command -v timeout >/dev/null 2>&1; then limiter="timeout $(TRACE_TIMEOUT)"; \\
        \telse limiter=""; fi; \\
        \tstatus=0; KICKSTART_ROM="$(KICKSTART_ROM)" $$limiter ./run-emulator.sh || status=$$?; \\
        \tif [ "$$status" -ne 0 ] && [ "$$status" -ne 124 ]; then exit "$$status"; fi
        \t$(PYTHON) tools/check_trace.py $(TRACE_FILE) --frames $(PARITY_FRAMES) --ignore-raster
        \t$(PYTHON) tools/compare_parity.py reference-trace.json $(TRACE_FILE)

        check-trace: check-raster-budget ## Validate an existing DH0 trace file.
        \t$(PYTHON) tools/check_trace.py $(TRACE_FILE) --frames $(TRACE_FRAMES) --max-raster $(TRACE_MAX_RASTER)

        clean: ## Remove generated build artifacts and traces.
        \trm -rf $(BUILD_DIR) dh0/C/paulinche_test dh0/C/paulinche_trace dh0/paulinche_test dh0/C/Echo $(TRACE_FILE)
        """
    }

    private static func traceCheckerScript() -> String {
        """
        #!/usr/bin/env python3
        import argparse
        import struct
        import sys
        from pathlib import Path

        PLAYER_HEADER = b"PCHTRC2\\n"
        SHOWCASE_HEADER = b"PCHTRC3\\n"
        TARGET_RASTER = \(Int(TargetProfile.preferredPlayerRasterLines))
        HARD_MAX_RASTER = \(Int(TargetProfile.hardMaximumPlayerRasterLines))
        RECORD = struct.Struct(">40H")
        FIELDS = [
            "frame", "played_row", "next_row", "order", "pattern", "local_row", "tick", "speed",
            "base_period0", "base_period1", "base_period2", "base_period3",
            "effective_period0", "effective_period1", "effective_period2", "effective_period3",
            "base_vol01", "base_vol23", "effective_vol01", "effective_vol23",
            "frame_offset0", "frame_offset1", "frame_offset2", "frame_offset3",
            "macro_pos0", "macro_pos1", "macro_pos2", "macro_pos3",
            "gate_step01", "gate_step23", "gate_open_mask", "active_gate_mask",
            "triggers", "drops",
            "pending_dma", "dma_enables", "loop_refreshes",
            "last_raster", "max_raster", "marker",
        ]

        def parse_args():
            parser = argparse.ArgumentParser(description="Validate a Paulinche OCS emulator trace.")
            parser.add_argument("trace", type=Path)
            parser.add_argument("--frames", type=int, default=None, help="Expected number of trace frames.")
            parser.add_argument("--max-raster", type=int, default=HARD_MAX_RASTER, help="Allowed measured raster lines (target: 20; hard maximum: 30).")
            parser.add_argument("--ignore-raster", action="store_true", help="Ignore the requested budget; the absolute 30-line ceiling still applies.")
            parser.add_argument("--allow-drops", action="store_true", help="Do not fail on non-zero player drop counter.")
            parser.add_argument("--dump-sprites", action="store_true", help="Print the eight exact showcase sprite X/Y pairs for every frame.")
            return parser.parse_args()

        def fail(message):
            print(f"trace check failed: {message}", file=sys.stderr)
            return 1

        def main():
            args = parse_args()
            if args.max_raster < 0 or args.max_raster > HARD_MAX_RASTER:
                return fail(f"requested raster budget {args.max_raster} is outside the hard range 0..{HARD_MAX_RASTER}")
            if not args.trace.exists():
                return fail(f"missing trace file: {args.trace}")
            data = args.trace.read_bytes()
            is_showcase = data.startswith(SHOWCASE_HEADER)
            if not is_showcase and not data.startswith(PLAYER_HEADER):
                return fail("bad or missing PCHTRC2/PCHTRC3 header")
            payload = data[len(PLAYER_HEADER):]
            if len(payload) == 0:
                return fail("trace has no records")
            if len(payload) % RECORD.size != 0:
                return fail(f"payload size {len(payload)} is not a multiple of {RECORD.size}")

            fields = (FIELDS[:31] + [f"sprite{index}" for index in range(8)] + ["marker"]
                      if is_showcase else FIELDS)
            records = [dict(zip(fields, RECORD.unpack_from(payload, offset)))
                       for offset in range(0, len(payload), RECORD.size)]
            if args.frames is not None and len(records) != args.frames:
                return fail(f"expected {args.frames} records, found {len(records)}")

            previous_frame = None
            for index, record in enumerate(records):
                if record["marker"] != 0xCAFE:
                    return fail(f"record {index} has bad marker {record['marker']:04x}")
                if record["speed"] == 0 or record["speed"] >= 0x20:
                    return fail(f"record {index} has unsupported speed {record['speed']}")
                if record["tick"] >= record["speed"]:
                    return fail(f"record {index} tick {record['tick']} >= speed {record['speed']}")
                if not is_showcase:
                    if record["max_raster"] > HARD_MAX_RASTER:
                        return fail(f"record {index} exceeds hard raster ceiling: {record['max_raster']} > {HARD_MAX_RASTER}")
                    if not args.ignore_raster and record["max_raster"] > args.max_raster:
                        return fail(f"record {index} exceeds raster budget: {record['max_raster']} > {args.max_raster}")
                if previous_frame is not None and record["frame"] != ((previous_frame + 1) & 0xFFFF):
                    return fail(f"record {index} frame jump {previous_frame} -> {record['frame']}")
                previous_frame = record["frame"]

            last = records[-1]
            if is_showcase:
                previous = None
                max_y_step = 0
                for index, record in enumerate(records):
                    coords = [((record[f"sprite{sprite}"] >> 8) & 0xff,
                               record[f"sprite{sprite}"] & 0xff)
                              for sprite in range(8)]
                    if args.dump_sprites:
                        formatted = " ".join(
                            f"S{sprite}=({x:03d},{y:03d})"
                            for sprite, (x, y) in enumerate(coords)
                        )
                        print(f"frame={record['frame']:04d} {formatted}")
                    if previous is not None:
                        max_y_step = max(
                            max_y_step,
                            max(abs(coords[sprite][1] - previous[sprite][1])
                                for sprite in range(8)),
                        )
                    previous = coords
                first_coords = [((records[0][f"sprite{sprite}"] >> 8) & 0xff,
                                 records[0][f"sprite{sprite}"] & 0xff)
                                for sprite in range(8)]
                last_coords = [((last[f"sprite{sprite}"] >> 8) & 0xff,
                                last[f"sprite{sprite}"] & 0xff)
                               for sprite in range(8)]
                print(
                    "sprite trace ok: "
                    f"frames={len(records)} max_y_step={max_y_step} "
                    f"first={first_coords} last={last_coords}"
                )
                return 0

            if not args.allow_drops and last["drops"] != 0:
                return fail(f"drop counter is {last['drops']}")
            if last["triggers"] == 0:
                return fail("no sample triggers were observed")
            if last["dma_enables"] == 0:
                return fail("no DMA enable batches were observed")
            if last["pending_dma"] != 0:
                return fail(f"pending DMA mask still set at end: {last['pending_dma']:04x}")

            if last["max_raster"] > TARGET_RASTER:
                print(
                    f"trace warning: max_raster={last['max_raster']} exceeds the "
                    f"{TARGET_RASTER}-line target; hard ceiling is {HARD_MAX_RASTER}.",
                    file=sys.stderr,
                )

            print(
                "trace ok: "
                f"frames={len(records)} "
                f"row={last['played_row']} tick={last['tick']}/{last['speed']} "
                f"triggers={last['triggers']} dma_enables={last['dma_enables']} "
                f"loop_refreshes={last['loop_refreshes']} max_raster={last['max_raster']}"
            )
            return 0

        if __name__ == "__main__":
            raise SystemExit(main())
        """
    }

    private static func parityComparatorScript() -> String {
        """
        #!/usr/bin/env python3
        import argparse
        import json
        import struct
        import sys
        from pathlib import Path

        HEADERS = (b"PCHTRC2\\n", b"PCHTRC3\\n")
        RECORD = struct.Struct(">40H")

        def parse_args():
            parser = argparse.ArgumentParser(
                description="Stop at the first OCS tick-state divergence from the Swift reference."
            )
            parser.add_argument("reference", type=Path)
            parser.add_argument("trace", type=Path)
            return parser.parse_args()

        def unpack_bytes(word):
            return [(word >> 8) & 0xff, word & 0xff]

        def optional_word(value):
            return None if value == 0xffff else value

        def optional_byte(value):
            return None if value == 0xff else value

        def actual_tick(words, is_showcase=False):
            base_volumes = unpack_bytes(words[16]) + unpack_bytes(words[17])
            effective_volumes = unpack_bytes(words[18]) + unpack_bytes(words[19])
            gate_steps = unpack_bytes(words[28]) + unpack_bytes(words[29])
            channels = []
            for channel in range(4):
                frame_offset = optional_word(words[20 + channel])
                channels.append({
                    "basePeriod": words[8 + channel],
                    "effectivePeriod": words[12 + channel],
                    "baseVolume": base_volumes[channel],
                    "effectiveVolume": effective_volumes[channel],
                    "frameByteOffset": frame_offset,
                    "macroPosition": optional_word(words[24 + channel])
                        if frame_offset is not None else None,
                    "gateSubstep": optional_byte(gate_steps[channel]),
                    "gateOpen": bool(words[30] & (1 << channel)),
                })
            return {
                "frame": words[0],
                "flatRow": words[1],
                "order": words[3],
                "pattern": words[4],
                "localRow": words[5],
                "tick": words[6],
                "rowTicks": words[7],
                "channels": channels,
                "maxRaster": 0 if is_showcase else words[38],
            }

        def load_trace(path):
            data = path.read_bytes()
            if not data.startswith(HEADERS):
                raise ValueError("bad or missing PCHTRC2/PCHTRC3 header")
            is_showcase = data.startswith(HEADERS[1])
            payload = data[len(HEADERS[0]):]
            if len(payload) % RECORD.size:
                raise ValueError(
                    f"payload size {len(payload)} is not a multiple of {RECORD.size}"
                )
            return [
                actual_tick(RECORD.unpack_from(payload, offset), is_showcase)
                for offset in range(0, len(payload), RECORD.size)
            ]

        def fail_location(expected, channel=None):
            location = (
                f"frame {expected['frame']} order {expected['order']} "
                f"pattern {expected['pattern']} row {expected['localRow']} "
                f"tick {expected['tick']}/{expected['rowTicks']}"
            )
            return location if channel is None else f"{location} channel {channel}"

        def main():
            args = parse_args()
            reference = json.loads(args.reference.read_text())
            if reference.get("formatVersion") != 1:
                print("parity failed: unsupported reference format", file=sys.stderr)
                return 2
            expected_ticks = reference.get("ticks", [])
            actual_ticks = load_trace(args.trace)
            if len(actual_ticks) != len(expected_ticks):
                print(
                    f"parity failed: reference has {len(expected_ticks)} ticks, "
                    f"OCS trace has {len(actual_ticks)}",
                    file=sys.stderr,
                )
                return 1

            location_fields = [
                "frame", "flatRow", "order", "pattern", "localRow", "tick", "rowTicks"
            ]
            channel_fields = [
                "basePeriod", "effectivePeriod", "baseVolume", "effectiveVolume",
                "frameByteOffset", "macroPosition", "gateSubstep",
            ]
            max_raster = 0
            for index, (expected, actual) in enumerate(zip(expected_ticks, actual_ticks)):
                max_raster = max(max_raster, actual["maxRaster"])
                for field in location_fields:
                    if actual[field] != expected[field]:
                        print(
                            f"parity failed at record {index}: {fail_location(expected)} "
                            f"{field} host={expected[field]} OCS={actual[field]}",
                            file=sys.stderr,
                        )
                        return 1
                if len(expected["channels"]) > len(actual["channels"]):
                    print(
                        f"parity failed at record {index}: reference channel count "
                        f"{len(expected['channels'])} exceeds OCS channel count 4",
                        file=sys.stderr,
                    )
                    return 1
                for channel, expected_channel in enumerate(expected["channels"]):
                    actual_channel = actual["channels"][channel]
                    for field in channel_fields:
                        expected_value = expected_channel.get(field)
                        if actual_channel[field] != expected_value:
                            print(
                                f"parity failed at record {index}: "
                                f"{fail_location(expected, channel)} "
                                f"{field} host={expected_value} "
                                f"OCS={actual_channel[field]}",
                                file=sys.stderr,
                            )
                            return 1
                    if expected_channel.get("gateSubstep") is not None:
                        if actual_channel["gateOpen"] != expected_channel["gateOpen"]:
                            print(
                                f"parity failed at record {index}: "
                                f"{fail_location(expected, channel)} "
                                f"gateOpen host={expected_channel['gateOpen']} "
                                f"OCS={actual_channel['gateOpen']}",
                                file=sys.stderr,
                            )
                            return 1

            print(
                f"parity ok: ticks={len(expected_ticks)} "
                f"channels={len(expected_ticks[0]['channels']) if expected_ticks else 0} "
                f"max_raster={max_raster} (informational)"
            )
            return 0

        if __name__ == "__main__":
            try:
                raise SystemExit(main())
            except (OSError, ValueError, json.JSONDecodeError) as error:
                print(f"parity failed: {error}", file=sys.stderr)
                raise SystemExit(2)
        """
    }

    private static func fsUAEConfig(package: CompiledOCSPackage) -> String {
        let chipMemoryKB = max(512, package.profile.chipRAMBytes / 1_024)
        return """
        [fs-uae]
        amiga_model = A500
        ntsc_mode = 0
        chip_memory = \(chipMemoryKB)
        slow_memory = 0
        floppy_drive_0_sounds = 0
        floppy_drive_1_sounds = 0
        floppy_drive_2_sounds = 0
        floppy_drive_3_sounds = 0
        hard_drive_0 = dh0
        hard_drive_0_label = PAULINCHE
        window_title = Paulinche OCS Test
        fullscreen = 0
        accuracy = 1
        """
    }

    private static func startupSequence() -> String {
        """
        C:Echo
        SYS:paulinche_test
        """
    }

    private static func runEmulatorScript() -> String {
        """
        #!/usr/bin/env sh
        set -eu

        SCRIPT_DIR=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
        CONFIG="$SCRIPT_DIR/fs-uae.conf"
        KICKSTART=${KICKSTART_ROM:-}

        if [ -n "${FS_UAE_BIN:-}" ]; then
            FS_UAE="$FS_UAE_BIN"
        elif command -v fs-uae >/dev/null 2>&1; then
            FS_UAE=$(command -v fs-uae)
        elif [ -x "/Applications/FS-UAE.app/Contents/MacOS/fs-uae" ]; then
            FS_UAE="/Applications/FS-UAE.app/Contents/MacOS/fs-uae"
        else
            echo "Missing fs-uae. Install FS-UAE or set FS_UAE_BIN=/path/to/fs-uae." >&2
            exit 127
        fi

        if [ -z "$KICKSTART" ]; then
            for candidate in \\
                "$SCRIPT_DIR/kickstart.rom" \\
                "$HOME/Downloads/amiga-kickstarts-1/Kickstart-v1.3-rev34.5-1987-Commodore-A500-A1000-A2000-CDTV.rom" \\
                "$HOME/Downloads/amiga-kickstarts-1/Kickstart-v1.2-rev33.180-1986-Commodore-A500-A1000-A2000.rom" \\
                "$HOME/Downloads/amiga-kickstarts-1/Kickstart-v1.1-rev31.34-1985-Commodore-A1000.NTSC.rom"
            do
                if [ -f "$candidate" ]; then
                    KICKSTART="$candidate"
                    break
                fi
            done
        fi

        if [ -z "$KICKSTART" ]; then
            echo "Missing Kickstart ROM. Set KICKSTART_ROM=/path/to/kick.rom or copy one to $SCRIPT_DIR/kickstart.rom." >&2
            exit 127
        fi

        exec "$FS_UAE" "$CONFIG" --kickstart_file="$KICKSTART"
        """
    }

    private static func readme(
        package: CompiledOCSPackage,
        packageManifest: OCSPackageManifest,
        displayMode: OCSDisplayMode
    ) -> String {
        """
        # Paulinche OCS Test Project

        Target: \(package.profile.title)
        Song: \(package.songTitle)
        Default display: \(displayMode.title)

        This directory is the emulator-facing test harness generated by Paulinche.
        It contains the compiled package data in `package/`, a 68000 player scaffold
        in `asm/`, and a local FS-UAE launcher.

        Current status:

        - `package/manifest.json` and `package/events.json` contain the compiled song data.
        - `package/samples/` contains signed 8-bit sample payloads.
        - `asm/player.asm` exposes `Paulinche_Init`, `Paulinche_Tick`, and `Paulinche_Stop`.
        - `make run-debug` and `make run-showcase` compile two display skins from that exact same player source. There is only one `Paulinche_Tick`.
        - `assets/showcase-hero.planes` is a host-planarized 320x256, three-bitplane image; only the compact HUD region is updated at 50 Hz.
        - The first player instructions bypass the switchable Amiga low-pass filter through CIA-A `/LED` before Paula is initialized.
        - `dh0/S/startup-sequence` launches the assembled executable from a directory hard drive.
        - The harness waits for PAL frames, advances rows at tracker speed, decodes note/instrument/period/volume events, and triggers Paula DMA.
        - `Paulinche_Tick` marks its runtime via `COLOR00`; this is the raster-budget probe for emulator or real-hardware capture.

        Build:

        ```sh
        make
        ```

        Run:

        ```sh
        make run
        ```

        Explicit display variants:

        ```sh
        make run-debug
        make run-showcase
        make parity
        make parity-showcase
        ```

        Requirements:

        - `vasmm68k_mot` for assembly.
        - `fs-uae` plus a configured Kickstart ROM for emulator launch. Set `KICKSTART_ROM=/path/to/kick.rom` when auto-detection does not find one.

        Package summary:

        - Instruments: \(package.instruments.count)
        - Sample assets: \(packageManifest.sampleFiles.count)
        - Rows: \(package.eventStats.rowCount)
        - Note events: \(package.eventStats.noteTriggerCount)
        - Effect events: \(package.eventStats.effectCommandCount)
        """
    }
}

public struct OCSTestProjectManifest: Codable, Equatable, Sendable {
    public var formatVersion: Int
    public var packagePath: String
    public var assemblerPath: String
    public var playerConfigPath: String
    public var songDataPath: String
    public var emulatorConfigPath: String
    public var runScriptPath: String
    public var displayMode: OCSDisplayMode
    public var showcaseAssetPath: String
    public var package: OCSPackageManifest

    public init(
        formatVersion: Int,
        packagePath: String,
        assemblerPath: String,
        playerConfigPath: String,
        songDataPath: String,
        emulatorConfigPath: String,
        runScriptPath: String,
        displayMode: OCSDisplayMode,
        showcaseAssetPath: String,
        package: OCSPackageManifest
    ) {
        self.formatVersion = formatVersion
        self.packagePath = packagePath
        self.assemblerPath = assemblerPath
        self.playerConfigPath = playerConfigPath
        self.songDataPath = songDataPath
        self.emulatorConfigPath = emulatorConfigPath
        self.runScriptPath = runScriptPath
        self.displayMode = displayMode
        self.showcaseAssetPath = showcaseAssetPath
        self.package = package
    }
}
