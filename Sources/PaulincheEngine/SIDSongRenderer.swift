import PaulincheCore

/// Plays a compiled SID program for the realtime engine: the chip runtime's
/// samples, plus the transport, metering and metronome the engine expects of
/// a song renderer. Musical behaviour stays in the player kernel; everything
/// added here is host monitoring.
public final class SIDSongRenderer<Chip: SIDChipEmulation>: @unchecked Sendable {
    /// The playback bus expects the level the Paula mix arrives at, which
    /// keeps 6 dB below full scale and is brought up by the master gain. The
    /// chip is brought down by the same 6 dB, so the default gain returns
    /// its own level: three voices at full sustain peak near 0.6, which
    /// leaves room for filter resonance below the bus's soft clip.
    public static var outputScale: Float { 0.5 }
    /// What a chip voice at full sustain reads on the activity meter.
    private static var sampleVoiceMeterLevel: Double { 0.7 }

    private var runtime: SIDChipRuntime<Chip>
    private let sampleRate: Double
    private var meter: SIDVoiceActivityMeter
    private var metronomeClick: MetronomeClickVoice
    /// Clicks on every beat row while set; owned by the audio thread.
    public var isMetronomeEnabled = false
    private var mutedChannels: Set<Int>
    private var soloedChannels: Set<Int>
    private var channelLevels = [Double](repeating: 0, count: SIDVoiceLayout.channelCount)
    private var observedCalls = 0
    private var observedHostLoops = 0
    private var referenceFrames = 0
    public private(set) var referenceOrigin: PlaybackPosition
    /// Rendered audio time since the current transport loop began.
    public var referenceElapsedSeconds: Double { Double(referenceFrames) / sampleRate }

    public init(
        program: SIDCompiledProgram,
        chip: Chip,
        sampleRate: Double,
        startOrder: Int = 0,
        startRow: Int = 0,
        endOrderExclusive: Int? = nil,
        loopMode: LoopMode = .off,
        mutedChannels: Set<Int> = [],
        soloedChannels: Set<Int> = []
    ) {
        self.sampleRate = sampleRate
        runtime = SIDChipRuntime(
            program: program,
            chip: chip,
            sampleRate: sampleRate,
            hostTransport: SIDHostTransport(startOrder: startOrder, endOrderExclusive: endOrderExclusive, loopMode: loopMode),
            startRow: startRow
        )
        meter = SIDVoiceActivityMeter(profile: program.profile)
        metronomeClick = MetronomeClickVoice(sampleRate: sampleRate)
        self.mutedChannels = mutedChannels
        self.soloedChannels = soloedChannels
        let start = runtime.position
        referenceOrigin = PlaybackPosition(order: start.order, row: start.row)
        applyChannelMix()
    }

    public var position: PlaybackPosition {
        let position = runtime.position
        return PlaybackPosition(order: position.order, row: position.row)
    }

    /// Fraction (0..<1) of the current row that has already been rendered.
    public var rowProgress: Double {
        let transport = runtime.transport
        guard runtime.callsBegun > 0, transport.rowTicks > 0 else { return 0 }
        return min(1, (Double(transport.tick) + runtime.callProgress) / Double(transport.rowTicks))
    }

    /// Activity of the three chip voices since the metering interval began;
    /// see `SIDVoiceActivityMeter`. The sample voice has no envelope to
    /// follow: it reads one level while a sample plays.
    public var levels: [Double] {
        channelLevels
    }

    public var activeTones: [RealtimePlaybackTone] {
        (0..<SIDVoiceLayout.chipVoiceCount).compactMap { voice in
            guard isAudible(channel: voice), let note = runtime.note(ofVoice: voice), note.gateHeld else { return nil }
            return RealtimePlaybackTone(channel: voice, midiNote: note.midiNote, instrumentIndex: note.instrumentIndex)
        }
    }

    public var isFinished: Bool {
        runtime.isFinished
    }

    /// The chip is mono; both sides carry the same sample.
    public func renderStereoOne() -> RealtimeStereoSample {
        let sample = runtime.nextSample() * Self.outputScale
        if runtime.callsBegun != observedCalls {
            observedCalls = runtime.callsBegun
            beginCall()
        }
        guard !runtime.isFinished else { return RealtimeStereoSample() }
        referenceFrames += 1
        return RealtimeStereoSample(left: sample, right: sample)
    }

    /// The metronome click for the frame `renderStereoOne()` just produced,
    /// on the song's own row clock.
    public func nextMetronomeSample() -> Float {
        metronomeClick.nextSample()
    }

    /// Starts a new metering window at the level the voices stand at: a
    /// window shorter than a player call would otherwise read as silence.
    public func beginMeteringInterval() {
        for voice in 0..<SIDVoiceLayout.chipVoiceCount {
            channelLevels[voice] = audibleLevel(ofVoice: voice)
        }
        channelLevels[SIDVoiceLayout.sampleVoiceChannel] = sampleVoiceLevel
    }

    /// The chip has one output; there is nothing to separate.
    public func setStereoSeparation(_ value: Double) {}

    /// A Paula wavetable setting without a counterpart on the chip.
    public func setWavetableHeadroom(_ value: Double) {}

    public func setChannelMix(mutedChannels: Set<Int>, soloedChannels: Set<Int>) {
        self.mutedChannels = mutedChannels
        self.soloedChannels = soloedChannels
        applyChannelMix()
    }

    public func setLoopMode(_ mode: LoopMode) {
        runtime.hostTransport.loopMode = mode
    }

    public func setPlaybackRange(startOrder: Int, endOrderExclusive: Int?) {
        runtime.hostTransport.startOrder = startOrder
        runtime.hostTransport.endOrderExclusive = endOrderExclusive
    }

    /// Continues the song on an edited program. Called on the audio thread,
    /// so the program arrives compiled, and a changed chip model arrives
    /// with a chip that is already built.
    public func updateProgram(_ program: SIDCompiledProgram, chip: Chip? = nil) {
        runtime.replaceProgram(program)
        if let chip { runtime.replaceChip(chip) }
    }

    private func beginCall() {
        let transport = runtime.transport
        if transport.hostLoops != observedHostLoops {
            observedHostLoops = transport.hostLoops
            referenceFrames = 0
            referenceOrigin = PlaybackPosition(order: transport.order, row: transport.row)
        }
        let writes = runtime.call.writes
        for index in writes.indices {
            meter.apply(writes[index])
        }
        meter.advanceCall()
        for voice in 0..<SIDVoiceLayout.chipVoiceCount {
            channelLevels[voice] = max(channelLevels[voice], audibleLevel(ofVoice: voice))
        }
        let sampleChannel = SIDVoiceLayout.sampleVoiceChannel
        channelLevels[sampleChannel] = max(channelLevels[sampleChannel], sampleVoiceLevel)
        if isMetronomeEnabled, transport.tick == 0, transport.row % MetronomeBeat.rowsPerBeat == 0 {
            metronomeClick.trigger(accent: transport.row % (MetronomeBeat.rowsPerBeat * MetronomeBeat.beatsPerBar) == 0)
        }
    }

    private func isAudible(channel: Int) -> Bool {
        !mutedChannels.contains(channel) && (soloedChannels.isEmpty || soloedChannels.contains(channel))
    }

    private func audibleLevel(ofVoice voice: Int) -> Double {
        isAudible(channel: voice) ? meter.level(ofVoice: voice) : 0
    }

    private var sampleVoiceLevel: Double {
        runtime.isSamplePlaying && isAudible(channel: SIDVoiceLayout.sampleVoiceChannel) ? Self.sampleVoiceMeterLevel : 0
    }

    private func applyChannelMix() {
        var muted: UInt8 = 0
        for voice in 0..<SIDVoiceLayout.chipVoiceCount where !isAudible(channel: voice) {
            muted |= 1 << UInt8(voice)
        }
        runtime.mutedVoices = muted
        runtime.isSampleVoiceMuted = !isAudible(channel: SIDVoiceLayout.sampleVoiceChannel)
    }
}

extension SIDSongRenderer where Chip == ResidfpChip {
    /// Compiles `song` and builds its chip. Both are too slow for an audio
    /// thread: call this where a song is started, never where it is rendered.
    public convenience init(
        song: PaulincheSong,
        sampleRate: Double,
        startOrder: Int = 0,
        startRow: Int = 0,
        endOrderExclusive: Int? = nil,
        loopMode: LoopMode = .off,
        mutedChannels: Set<Int> = [],
        soloedChannels: Set<Int> = []
    ) throws {
        let compilation = SIDProgramCompiler.compile(song: song)
        guard let program = compilation.program else {
            throw SIDPlaybackError.compilationFailed(compilation.errors)
        }
        guard let chip = ResidfpChip(model: program.chipModel, profile: program.profile, sampleRate: sampleRate) else {
            throw SIDPlaybackError.chipUnavailable(sampleRate: sampleRate)
        }
        self.init(
            program: program,
            chip: chip,
            sampleRate: sampleRate,
            startOrder: startOrder,
            startRow: startRow,
            endOrderExclusive: endOrderExclusive,
            loopMode: loopMode,
            mutedChannels: mutedChannels,
            soloedChannels: soloedChannels
        )
    }
}
