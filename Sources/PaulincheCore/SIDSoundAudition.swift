/// One imported sound for the ear: the example the tune played and the
/// fitted instrument playing the same note, each alone on the chip and from
/// the same rest, so that what differs between the two is the fit.
public struct SIDSoundAudition: Sendable {
    /// Calls in front of the sound in both captures, for the renderer to
    /// drop. Writing the volume moves the chip's resting level, and the
    /// output needs this long to come back from it: measured with reSIDfp,
    /// the 8580 at full volume is the slowest and at rest again on call 31.
    public static let leadCalls = 32

    /// The tune's example alone on the chip: its voice's registers, the
    /// filter and the voice's routing as captured, the song's master volume.
    public var recorded: SIDRegisterCapture
    /// The fitted instrument playing the example's note for as long as the
    /// tune held it; nil when the instrument does not compile.
    public var fitted: SIDRegisterCapture?

    public init(sound: SIDSoundImport.Sound, settings: SIDSongSettings, includesPerformanceSlides: Bool = false, pitchPrototype: SIDPitchCurvePrototype? = nil) {
        let example = sound.example
        recorded = Self.recorded(example, settings: settings)

        // Without hard restart, as the import compares: a hard restart
        // writes what the tune did not.
        var comparison = settings
        comparison.hardRestart = .off
        let isReleased = sound.heldCalls != nil && example.heldFrames < example.frames.count
        let note = SIDReperformance.Note(
            frame: Self.leadCalls,
            voice: example.voice,
            instrument: 0,
            midiNote: sound.exampleNote,
            releaseFrame: isReleased ? Self.leadCalls + example.heldFrames : nil,
            pitchSlides: includesPerformanceSlides ? sound.examplePitchSlides : nil,
            legatoNotes: includesPerformanceSlides ? sound.exampleLegatoNotes : nil
        )
        fitted = SIDReperformance.capture(
            notes: [note],
            instruments: [pitchPrototype?.instrument ?? sound.instrument],
            settings: comparison,
            frames: Self.leadCalls + example.frames.count,
            experimentalPitchCurves: pitchPrototype.map { [0: $0.curve] } ?? [:],
            experimentalEnvelopes: pitchPrototype.map { [0: $0.envelopeChanges] } ?? [:]
        )
    }

    private static func recorded(
        _ example: CapturedSIDPerformance,
        settings: SIDSongSettings
    ) -> SIDRegisterCapture {
        let volume = UInt8(settings.masterVolume.clamped(to: SIDSongSettings.masterVolumeRange))
        let base = UInt8(example.voice) * SIDRegister.voiceStride
        let routing: UInt8 = 1 << UInt8(example.voice)

        // The lead leaves the chip as the kernel leaves it before the
        // fitted note, so both sounds start from the same rest.
        var calls = [[SIDRegisterWrite]](repeating: [], count: leadCalls)
        calls[0] = filterWrites(settings.idleFilter, routing: 0, volume: volume)

        // A frame is the state a call ended with. What the tune did inside
        // a call is not in it: a gate that closed and reopened there is
        // lost, and the voice starts from rest here, not from the note the
        // tune played before.
        for frame in example.frames {
            let voice = frame.voice
            calls.append([
                write(base + SIDRegister.frequencyLow, UInt8(truncatingIfNeeded: voice.frequency)),
                write(base + SIDRegister.frequencyHigh, UInt8(truncatingIfNeeded: voice.frequency >> 8)),
                write(base + SIDRegister.pulseWidthLow, UInt8(truncatingIfNeeded: voice.pulseWidth)),
                write(base + SIDRegister.pulseWidthHigh, UInt8(truncatingIfNeeded: voice.pulseWidth >> 8)),
                write(base + SIDRegister.attackDecay, voice.attackDecay),
                write(base + SIDRegister.sustainRelease, voice.sustainRelease),
                write(base + SIDRegister.control, voice.control),
            ] + filterWrites(frame.filter, routing: frame.isRouted ? routing : 0, volume: volume))
        }
        return SIDRegisterCapture(calls: calls)
    }

    private static func filterWrites(_ filter: SIDFilterSetting, routing: UInt8, volume: UInt8) -> [SIDRegisterWrite] {
        [
            write(SIDRegister.filterCutoffLow, UInt8(truncatingIfNeeded: filter.cutoff & 0x07)),
            write(SIDRegister.filterCutoffHigh, UInt8(truncatingIfNeeded: filter.cutoff >> 3)),
            write(SIDRegister.filterResonanceRouting, UInt8(truncatingIfNeeded: filter.resonance) << 4 | routing),
            write(SIDRegister.filterModeVolume, filter.mode.rawValue | volume),
        ]
    }

    private static func write(_ register: UInt8, _ value: UInt8) -> SIDRegisterWrite {
        SIDRegisterWrite(register: register, value: value)
    }
}
