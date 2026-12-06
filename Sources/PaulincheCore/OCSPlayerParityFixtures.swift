import Foundation

public enum OCSPlayerParityFixtures {
    public static func all() -> [OCSPlayerSmokeFixture] {
        [
            constantVolume(),
            preciseGlide(),
            rhythmicGate(),
            timbreSweepModes(),
            frameScanShapes(),
            combinedWavetableMotion(),
            trackerArpeggioWavetable(),
            nativeRelease(),
            defaultVolumeMacroTrigger(),
            fullScaleWavetableSum(),
            patternWavetableVibrato(),
            tiedWindowBank(),
        ]
    }

    private static func constantVolume() -> OCSPlayerSmokeFixture {
        let sample = Instrument.sample(SampleInstrument(
            name: "Parity Half-Level Sample",
            metadata: SampleMetadata(frameCount: 128, sampleRate: 8_000, channelCount: 1),
            frames: Array(repeating: Float(0.75), count: 128),
            defaultVolume: 48,
            outputLevel: 0.5,
            loop: SampleLoop(startFrame: 0, endFrame: 128)
        ))
        var pattern = Pattern(id: 0, name: "Constant Volume", rowCount: 4, channelCount: 4)
        pattern.rows[0].cells[0] = PatternCell(
            note: Note(.c, octave: 4),
            instrument: 0,
            volume: 48
        )
        return fixture(
            id: "parity-01-constant-volume",
            title: "OCS Parity 01 Constant Volume",
            purpose: "Separates logical tracker volume 48 from the sample instrument's 0.5 output gain.",
            instruments: [sample],
            pattern: pattern
        )
    }

    private static func preciseGlide() -> OCSPlayerSmokeFixture {
        let wavetable = Instrument.wavetable(WavetableInstrument(
            name: "Parity Tuned Wavetable",
            waveform: .saw,
            frameCount: 1,
            frameSize: 64,
            outputLevel: 0.75,
            octaveOffset: 1,
            fineTuneCents: 25
        ))
        var pattern = Pattern(id: 0, name: "Precise Glide", rowCount: 8, channelCount: 4)
        pattern.rows[0].cells[0] = PatternCell(
            note: Note(.c, octave: 3),
            instrument: 0,
            volume: 52
        )
        let destination = Note(.g, octave: 3)
        let sourcePeriod = Double(Note(.c, octave: 3).amigaPeriod)
        let destinationPeriod = Double(destination.amigaPeriod)
        let rate = abs(sourcePeriod - destinationPeriod) / 30
        pattern.rows[1].cells[0] = PatternCell(
            note: destination,
            effect: .preciseTonePortamento(rate: rate)
        )
        for row in 2..<7 {
            pattern.rows[row].cells[0].effect = .preciseTonePortamento(
                rate: rate,
                continuePreviousRate: true
            )
        }
        return fixture(
            id: "parity-02-precise-glide",
            title: "OCS Parity 02 Precise Glide",
            purpose: "Checks Gxx fixed-point motion and inherited wavetable tuning on note-only glide rows.",
            instruments: [wavetable],
            pattern: pattern
        )
    }

    private static func rhythmicGate() -> OCSPlayerSmokeFixture {
        let sample = Instrument.sample(SampleInstrument(
            name: "Parity Gate Sample",
            metadata: SampleMetadata(frameCount: 128, sampleRate: 8_000, channelCount: 1),
            frames: Array(repeating: Float(0.6), count: 128),
            defaultVolume: 40,
            outputLevel: 0.5,
            loop: SampleLoop(startFrame: 0, endFrame: 128)
        ))
        var wavetableInstrument = WavetableInstrument(
            name: "Parity Gate Wavetable",
            waveform: .pulse,
            frameCount: 8,
            frameSize: 64,
            outputLevel: 0.75
        )
        wavetableInstrument.synthProgram.frameScan = WavetableFrameScanModulation(
            isEnabled: true,
            shape: .triangle,
            rate: 2,
            depthFrames: 7
        )
        let wavetable = Instrument.wavetable(wavetableInstrument)
        var pattern = Pattern(id: 0, name: "Rhythmic Gate", rowCount: 6, channelCount: 4)
        pattern.rows[0].cells[0] = PatternCell(note: Note(.c, octave: 4), instrument: 0, volume: 40)
        pattern.rows[0].cells[1] = PatternCell(note: Note(.c, octave: 4), instrument: 1, volume: 40)
        for row in 1..<6 {
            pattern.rows[row].cells[0].effect = .rhythmicGate(multiplier: 3, mask: 0b101)
            pattern.rows[row].cells[1].effect = .rhythmicGate(multiplier: 4, mask: 0b0101)
        }
        return fixture(
            id: "parity-03-rhythmic-gate",
            title: "OCS Parity 03 Rhythmic Gate",
            purpose: "Checks Hxx substeps and open-level restoration for sample and macro-backed wavetable voices.",
            instruments: [sample, wavetable],
            pattern: pattern
        )
    }

    private static func timbreSweepModes() -> OCSPlayerSmokeFixture {
        let modes: [WavetableTimbreSweep.LoopMode] = [.holdEnd, .pingPong, .repeating]
        let instruments = modes.enumerated().map { index, mode in
            Instrument.wavetable(WavetableInstrument(
                name: "Parity Sweep \(mode.rawValue)",
                waveform: .saw,
                frameCount: 16,
                frameSize: 64,
                outputLevel: 0.75,
                timbre: WavetableTimbre(
                    filter: WavetableFilterBank(
                        isEnabled: true,
                        type: .lowpass,
                        cutoffStart: 1,
                        cutoffEnd: 0.08,
                        resonance: 0.45 + Double(index) * 0.1
                    )
                ),
                synthProgram: WavetableSynthProgram(
                    timbreSweep: WavetableTimbreSweep(
                        isEnabled: true,
                        startPosition: 0,
                        endPosition: 1,
                        duration: 0.1,
                        loopMode: mode
                    )
                )
            ))
        }
        var pattern = Pattern(id: 0, name: "Timbre Sweep Modes", rowCount: 10, channelCount: 4)
        for channel in modes.indices {
            pattern.rows[0].cells[channel] = PatternCell(
                note: Note(.c, octave: 3 + channel),
                instrument: channel,
                volume: 48
            )
        }
        return fixture(
            id: "parity-04-timbre-sweep-modes",
            title: "OCS Parity 04 Timbre Sweep Modes",
            purpose: "Checks Hold, Ping-Pong, and Repeat frame sequences without Frame Scan.",
            instruments: instruments,
            pattern: pattern
        )
    }

    private static func frameScanShapes() -> OCSPlayerSmokeFixture {
        let shapes = WavetableLFOShape.allCases
        let instruments = shapes.map { shape in
            Instrument.wavetable(WavetableInstrument(
                name: "Parity Frame Scan \(shape.rawValue)",
                waveform: .pulse,
                frameCount: 16,
                frameSize: 64,
                outputLevel: 0.7,
                synthProgram: WavetableSynthProgram(
                    frameScan: WavetableFrameScanModulation(
                        isEnabled: true,
                        shape: shape,
                        rate: 5,
                        depthFrames: 15
                    )
                )
            ))
        }
        var pattern = Pattern(id: 0, name: "Frame Scan Shapes", rowCount: 10, channelCount: 4)
        for channel in shapes.indices {
            pattern.rows[0].cells[channel] = PatternCell(
                note: Note(.c, octave: 3 + channel / 2),
                instrument: channel,
                volume: 48
            )
        }
        return fixture(
            id: "parity-05-frame-scan-shapes",
            title: "OCS Parity 05 Frame Scan Shapes",
            purpose: "Checks sine, triangle, saw, and square Frame Scan without Timbre Sweep.",
            instruments: instruments,
            pattern: pattern
        )
    }

    private static func combinedWavetableMotion() -> OCSPlayerSmokeFixture {
        let wavetable = Instrument.wavetable(WavetableInstrument(
            name: "Parity Combined Motion",
            waveform: .saw,
            frameCount: 16,
            frameSize: 64,
            outputLevel: 0.65,
            timbre: WavetableTimbre(
                filter: WavetableFilterBank(
                    isEnabled: true,
                    type: .lowpass,
                    cutoffStart: 1,
                    cutoffEnd: 0.06,
                    resonance: 0.7
                )
            ),
            synthProgram: WavetableSynthProgram(
                frameScan: WavetableFrameScanModulation(
                    isEnabled: true,
                    shape: .triangle,
                    rate: 2.5,
                    depthFrames: 6
                ),
                timbreSweep: WavetableTimbreSweep(
                    isEnabled: true,
                    startPosition: 0,
                    endPosition: 1,
                    duration: 0.2,
                    loopMode: .pingPong
                ),
                tremolo: WavetableTremoloModulation(
                    isEnabled: true,
                    shape: .sine,
                    rate: 5,
                    depth: 0.5
                )
            )
        ))
        var pattern = Pattern(id: 0, name: "Combined Wavetable Motion", rowCount: 10, channelCount: 4)
        pattern.rows[0].cells[0] = PatternCell(
            note: Note(.c, octave: 4),
            instrument: 0,
            volume: 52
        )
        return fixture(
            id: "parity-06-combined-wavetable-motion",
            title: "OCS Parity 06 Combined Wavetable Motion",
            purpose: "Checks combined Timbre Sweep, Frame Scan, and macro volume scaling.",
            instruments: [wavetable],
            pattern: pattern
        )
    }

    private static func trackerArpeggioWavetable() -> OCSPlayerSmokeFixture {
        let wavetable = Instrument.wavetable(WavetableInstrument(
            name: "Parity Tracker Arpeggio",
            waveform: .pulse,
            frameCount: 8,
            frameSize: 64,
            outputLevel: 0.7,
            synthProgram: WavetableSynthProgram(
                frameScan: WavetableFrameScanModulation(
                    isEnabled: true,
                    shape: .triangle,
                    rate: 2.5,
                    depthFrames: 7
                )
            )
        ))
        var pattern = Pattern(id: 0, name: "Tracker Arpeggio Wavetable", rowCount: 6, channelCount: 4)
        pattern.rows[0].cells[0] = PatternCell(
            note: Note(.c, octave: 4),
            instrument: 0,
            volume: 48
        )
        for row in 1..<6 {
            pattern.rows[row].cells[0].effect = EffectCommand(code: "0", argument: 0x37)
        }
        return fixture(
            id: "parity-07-tracker-arpeggio-wavetable",
            title: "OCS Parity 07 Tracker Arpeggio Wavetable",
            purpose: "Checks that tracker arpeggio period and wavetable macro pitch scale compose instead of overwriting each other.",
            instruments: [wavetable],
            pattern: pattern
        )
    }

    private static func nativeRelease() -> OCSPlayerSmokeFixture {
        let sample = Instrument.sample(SampleInstrument(
            name: "Parity Release Sample",
            metadata: SampleMetadata(frameCount: 128, sampleRate: 8_000, channelCount: 1),
            frames: Array(repeating: Float(0.6), count: 128),
            defaultVolume: 48,
            outputLevel: 0.5,
            loop: SampleLoop(startFrame: 0, endFrame: 128)
        ))
        let wavetable = Instrument.wavetable(WavetableInstrument(
            name: "Parity Release Wavetable",
            waveform: .saw,
            frameCount: 8,
            frameSize: 64,
            outputLevel: 0.75,
            synthProgram: WavetableSynthProgram(
                tremolo: WavetableTremoloModulation(
                    isEnabled: true,
                    shape: .sine,
                    rate: 5,
                    depth: 0.4
                )
            )
        ))
        var pattern = Pattern(id: 0, name: "Native Release", rowCount: 6, channelCount: 4)
        pattern.rows[0].cells[0] = PatternCell(note: Note(.c, octave: 4), instrument: 0, volume: 48)
        pattern.rows[0].cells[1] = PatternCell(note: Note(.c, octave: 4), instrument: 1, volume: 48)
        pattern.rows[2].cells[0].effect = .nativeNoteOff(releaseSeconds: 0.08)
        pattern.rows[2].cells[1].effect = .nativeNoteOff(releaseSeconds: 0.08)
        return fixture(
            id: "parity-08-native-release",
            title: "OCS Parity 08 Native Release",
            purpose: "Checks Ixx volume decay after instrument gain and wavetable macro volume.",
            instruments: [sample, wavetable],
            pattern: pattern
        )
    }

    private static func defaultVolumeMacroTrigger() -> OCSPlayerSmokeFixture {
        let wavetable = Instrument.wavetable(WavetableInstrument(
            name: "Parity Default-Volume Macro",
            waveform: .triangle,
            frameCount: 1,
            frameSize: 64,
            outputLevel: 0.5,
            synthProgram: WavetableSynthProgram(
                amplitudeEnvelope: WavetableAmplitudeEnvelope(
                    isEnabled: true,
                    attack: 0,
                    decay: 0.22,
                    sustain: 0,
                    release: 0.08
                ),
                pitchEnvelope: WavetablePitchEnvelope(
                    isEnabled: true,
                    startSemitones: 22,
                    endSemitones: -6,
                    duration: 0.16
                )
            ),
            octaveOffset: -2
        ))
        var pattern = Pattern(id: 0, name: "Default-Volume Macro Trigger", rowCount: 6, channelCount: 4)
        pattern.rows[0].cells[3] = PatternCell(
            note: Note(.e, octave: 3),
            instrument: 0
        )
        return fixture(
            id: "parity-09-default-volume-macro",
            title: "OCS Parity 09 Default-Volume Macro",
            purpose: "Checks a channel-4 wavetable trigger that takes instrument default volume instead of an explicit volume cell.",
            instruments: [wavetable],
            pattern: pattern
        )
    }

    private static func fullScaleWavetableSum() -> OCSPlayerSmokeFixture {
        let frames = (0..<64).map { index in
            Float(index < 32 ? 1 : -1)
        }
        let wavetable = Instrument.wavetable(WavetableInstrument(
            name: "Parity Full-Scale Square",
            waveform: .custom,
            frameCount: 1,
            frameSize: 64,
            frames: frames,
            outputLevel: 1
        ))
        var pattern = Pattern(id: 0, name: "Full-Scale Square Sum", rowCount: 4, channelCount: 4)
        pattern.rows[0].cells = (0..<4).map { _ in
            PatternCell(
                note: Note(.c, octave: 4),
                instrument: 0,
                volume: 64
            )
        }
        return fixture(
            id: "parity-10-full-scale-square-sum",
            title: "OCS Parity 10 Full-Scale Square Sum",
            purpose: "Drives four phase-aligned unity square waves to verify the host and Paula mix ceilings.",
            instruments: [wavetable],
            pattern: pattern
        )
    }

    private static func patternWavetableVibrato() -> OCSPlayerSmokeFixture {
        let wavetable = Instrument.wavetable(WavetableInstrument(
            name: "Parity Dual Vibrato",
            waveform: .saw,
            frameCount: 1,
            frameSize: 64,
            outputLevel: 0.7,
            synthProgram: WavetableSynthProgram(
                vibrato: WavetablePitchModulation(
                    isEnabled: true,
                    shape: .sine,
                    rate: 3,
                    depthSemitones: 0.35
                )
            )
        ))
        var pattern = Pattern(id: 0, name: "Pattern plus Wavetable Vibrato", rowCount: 12, channelCount: 4)
        pattern.rows[0].cells[0] = PatternCell(
            note: Note(.c, octave: 4),
            instrument: 0,
            volume: 48,
            effect: EffectCommand(code: "4", argument: 0x47)
        )
        for row in 1..<4 {
            pattern.rows[row].cells[0].effect = EffectCommand(code: "4", argument: 0)
        }
        pattern.rows[4].cells[0].effect = EffectCommand(code: "6", argument: 0x01)
        pattern.rows[5].cells[0].effect = EffectCommand(code: "6", argument: 0)
        pattern.rows[6].cells[0] = PatternCell(
            note: Note(.e, octave: 4),
            instrument: 0,
            volume: 48,
            effect: EffectCommand(code: "4", argument: 0x47)
        )
        for row in 7..<12 {
            pattern.rows[row].cells[0].effect = EffectCommand(code: "4", argument: 0)
        }
        return fixture(
            id: "parity-11-pattern-wavetable-vibrato",
            title: "OCS Parity 11 Pattern plus Wavetable Vibrato",
            purpose: "Checks additive 4xy plus wavetable pitch modulation, 400 memory, retrigger reset, and 6xy volume slide.",
            instruments: [wavetable],
            pattern: pattern
        )
    }

    private static func tiedWindowBank() -> OCSPlayerSmokeFixture {
        // A sampled-looking tone: a slow sine drifting in phase, so every
        // overlapping window is a different, audible snippet.
        let source: [Float] = (0..<1_536).map { (index: Int) -> Float in
            let position = Double(index)
            let tone = sin(position * 2 * .pi / 61)
            let drift = 0.6 + 0.3 * sin(position / 240)
            return Float(tone * drift)
        }
        let bank = WavetableWindowBank.linearScan(sourceName: "Parity Drift", source: source, windowLength: 64, stride: 16)
        let scan = Instrument.wavetable(WavetableInstrument(
            name: "Parity Window Scan",
            waveform: .custom,
            frameCount: bank.frameOffsets.count,
            frameSize: 64,
            outputLevel: 0.8,
            synthProgram: WavetableSynthProgram(
                timbreSweep: WavetableTimbreSweep(
                    isEnabled: true,
                    startPosition: 0,
                    endPosition: 1,
                    duration: Double(bank.frameOffsets.count - 1) / WavetableMacroCompiler.tickRate
                ),
                stepSequence: InstrumentStepSequence(isEnabled: true, ticksPerStep: 2, loopStart: 0,
                                                     steps: [.init(id: 0, volume: 64), .init(id: 1, volume: 40)])
            ),
            windowBank: bank
        ))
        let loop = Instrument.sample(SampleInstrument(
            name: "Parity Tie Loop",
            metadata: SampleMetadata(frameCount: 64, sampleRate: 16_574, channelCount: 1),
            frames: (0..<64).map { Float(sin(Double($0) * 2 * .pi / 64)) * 0.7 },
            loop: SampleLoop(startFrame: 0, endFrame: 64)
        ))
        var pattern = Pattern(id: 0, name: "Tied Window Bank", rowCount: 16, channelCount: 4)
        pattern.rows[0].cells[0] = PatternCell(note: Note(.c, octave: 3), instrument: 0, volume: 56)
        for (row, note) in [(2, Note(.e, octave: 3)), (4, Note(.g, octave: 3)), (6, Note(.c, octave: 4)), (8, Note(.g, octave: 3))] {
            pattern.rows[row].cells[0] = PatternCell(note: note, effect: .legato())
        }
        pattern.rows[10].cells[0] = PatternCell(note: Note(.e, octave: 3), effect: .preciseTonePortamento(rate: 3))
        pattern.rows[12].cells[0] = PatternCell(note: Note(.c, octave: 3), instrument: 0, volume: 56)
        pattern.rows[0].cells[1] = PatternCell(note: Note(.c, octave: 2), instrument: 1, volume: 48)
        pattern.rows[3].cells[1] = PatternCell(note: Note(.d, octave: 2), volume: 40, effect: .legato())
        pattern.rows[5].cells[1] = PatternCell(note: Note(.f, octave: 2), instrument: 1, effect: .legato())
        pattern.rows[9].cells[1] = PatternCell(effect: EffectCommand(code: "C", argument: 0x10))
        pattern.rows[11].cells[1] = PatternCell(note: Note(.a, octave: 2), volume: 56, effect: .legato())
        return fixture(
            id: "parity-12-tied-window-bank",
            title: "OCS Parity 12 Tied Window Bank",
            purpose: "Checks L00 ties on a shared-span window bank and a sample, a glide after ties, ties with instrument or volume, and a tie after Cxx.",
            instruments: [scan, loop],
            pattern: pattern
        )
    }

    private static func fixture(
        id: String,
        title: String,
        purpose: String,
        instruments: [Instrument],
        pattern: Pattern
    ) -> OCSPlayerSmokeFixture {
        OCSPlayerSmokeFixture(
            id: id,
            title: title,
            purpose: purpose,
            song: PaulincheSong(
                title: title,
                channelCount: 4,
                tempo: 125,
                speed: 6,
                orders: [OrderEntry(patternID: pattern.id)],
                patterns: [pattern],
                instruments: instruments
            )
        )
    }
}
