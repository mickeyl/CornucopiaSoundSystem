import AVFoundation
import Foundation
import PaulincheCore

public struct RealtimePlaybackSnapshot: Equatable, Sendable {
    public var position: PlaybackPosition
    public var rowProgress: Double
    public var levels: [Double]
    public var activeTones: [RealtimePlaybackTone]
    public var isFinished: Bool
    public var isCountingIn: Bool
    public var referenceOrigin: PlaybackPosition
    public var referenceElapsedSeconds: Double

    public init(
        position: PlaybackPosition = PlaybackPosition(),
        rowProgress: Double = 0,
        levels: [Double] = [],
        activeTones: [RealtimePlaybackTone] = [],
        isFinished: Bool = true,
        isCountingIn: Bool = false,
        referenceOrigin: PlaybackPosition = PlaybackPosition(),
        referenceElapsedSeconds: Double = 0
    ) {
        self.position = position
        self.rowProgress = rowProgress
        self.levels = levels
        self.activeTones = activeTones
        self.isFinished = isFinished
        self.isCountingIn = isCountingIn
        self.referenceOrigin = referenceOrigin
        self.referenceElapsedSeconds = referenceElapsedSeconds
    }
}

public final class RealtimePlaybackEngine: @unchecked Sendable {
    /// Master makeup gain applied on the playback bus after the renderer's
    /// clip-safe per-channel sum. +6 dB by default restores the nominal level
    /// reserved by the four-channel Paula stereo sum; the soft-clip remains the
    /// final sample-value safety boundary for coherent peaks. 1.0 preserves the
    /// raw target reference level.
    public static let defaultMasterGain: Double = 2.0

    public static func clampedMasterGain(_ value: Double) -> Double {
        min(8, max(1, value))
    }

    /// Soft-knee limiter: transparent (identity) below the knee so normal levels
    /// pass through untouched, then C¹-smoothly saturates to ±1 above it — the
    /// rare boosted peak rounds off instead of clipping hard.
    private static let softClipKnee: Float = 0.8

    static func softClip(_ value: Float) -> Float {
        let knee = softClipKnee
        let magnitude = abs(value)
        guard magnitude > knee else { return value }
        let sign: Float = value < 0 ? -1 : 1
        let over = (magnitude - knee) / (1 - knee)
        return sign * (knee + (1 - knee) * tanhf(over))
    }

    private let host: AudioEngineHost
    private let sampleRate: Double
    private let controlLock = NSLock()
    private let snapshotLock = NSLock()
    private let engineSetupLock = NSLock()
    private var sourceNode: AVAudioSourceNode?
    /// The renderer of the playing song. It is chosen once, when the song
    /// starts, by the song's sound target.
    private enum Backend {
        case paula(RealtimeSongRenderer)
        case sid(SIDSongRenderer<ResidfpChip>)

        /// For work done once per render cycle or on the control side; the
        /// per-sample loop runs on the concrete type.
        var renderer: any RealtimeSongRendering {
            switch self {
                case let .paula(renderer): renderer
                case let .sid(renderer): renderer
            }
        }
    }

    private var activeBackend: Backend?
    /// Installed together with `activeBackend`, then owned by the audio thread.
    /// Once its finite sample span ends, rendering continues with the song in
    /// the same source-node callback and, if necessary, the same output buffer.
    private var activeCountIn: RealtimeCountInRenderer?
    /// Protected by `controlLock`. Pausing keeps the renderer and all active
    /// voices intact while the always-hot source node emits silence.
    private var paused = false
    private var pendingSong: PaulincheSong?
    /// A SID song edit, already compiled: the audio thread only swaps it in.
    private var pendingSIDProgram: SIDCompiledProgram?
    /// Travels with `pendingSIDProgram` when an edit changed the chip model.
    private var pendingSIDChip: ResidfpChip?
    /// The model of the chip the playing SID song runs on; control side.
    private var activeSIDChipModel: SIDChipModel?
    /// The programs handed to the audio thread last. Holding them here means
    /// the audio thread never drops the last reference to one, which would
    /// free its tables inside a render cycle.
    private var retainedSIDPrograms: [SIDCompiledProgram] = []
    private static let retainedSIDProgramCount = 4
    private var pendingStereoSeparation: Double?
    private var pendingWavetableHeadroom: Double?
    private var pendingMasterGain: Double?
    /// Audio-thread-only: the gain the render callback currently multiplies by.
    private var activeMasterGain: Double = RealtimePlaybackEngine.defaultMasterGain
    private var pendingChannelMix: (muted: Set<Int>, soloed: Set<Int>)?
    private var pendingLoopMode: LoopMode?
    /// Protected by `controlLock`; every new renderer starts with it.
    private var metronomeEnabled = false
    private var pendingMetronomeEnabled: Bool?
    private var pendingPlaybackRange: (startOrder: Int, endOrderExclusive: Int?)?
    private var snapshot = RealtimePlaybackSnapshot(levels: Array(repeating: 0, count: PaulincheConstants.channelCount))
    /// Callback peaks accumulated until the telemetry consumer takes them.
    /// This preserves sub-frame transients without baking release into the
    /// renderer, where the user-facing fall setting could not override it.
    private var accumulatedMeterLevels = Array(repeating: 0.0, count: PaulincheConstants.channelCount)

    private let waveformCapture = WaveformCaptureBuffer()

    /// Without an explicit host the engine creates a private one, preserving
    /// the standalone behavior tests rely on; the app passes the shared host
    /// so all persistent audio clients run on a single AVAudioEngine.
    public init(sampleRate: Double = 44_100, host: AudioEngineHost? = nil) {
        self.sampleRate = sampleRate
        self.host = host ?? AudioEngineHost()
    }

    public var isPlaying: Bool {
        let snapshot = currentSnapshot()
        return host.isRunning && !isPaused && !snapshot.isFinished && !snapshot.isCountingIn
    }

    public var isCountingIn: Bool {
        host.isRunning && !isPaused && currentSnapshot().isCountingIn
    }

    public var isPaused: Bool {
        controlLock.lock()
        let value = paused && activeBackend != nil
        controlLock.unlock()
        return value
    }

    public var isTransportActive: Bool {
        isPlaying || isCountingIn || isPaused
    }

    /// The engine stays hot across transport stops (the source node renders silence
    /// when no song is active) so pressing Play never pays the audio-hardware
    /// spin-up cost. Call this once at app start to move that cost to launch.
    public func prewarm(startHost: Bool = true) {
        try? ensureEngineRunning(startHost: startHost)
    }

    /// Sets up what a song's sound target needs before its first note. The
    /// first chip emulation of a model computes its filter tables, which
    /// takes about a tenth of a second; every later one reuses them. Call it
    /// off the main thread when a SID song is opened.
    public func prewarm(for song: PaulincheSong) {
        guard song.soundTarget == .commodoreSID else { return }
        _ = ResidfpChip(model: song.sidSettings.chipModel, profile: .c64PAL, sampleRate: sampleRate)
    }

    public func play(
        song: PaulincheSong,
        startOrder: Int = 0,
        startRow: Int = 0,
        endOrderExclusive: Int? = nil,
        loopMode: LoopMode = .off,
        stereoSeparation: Double = 1.0,
        wavetableHeadroom: Double = WavetableInstrument.defaultOscillatorHeadroom,
        masterGain: Double = RealtimePlaybackEngine.defaultMasterGain,
        mutedChannels: Set<Int> = [],
        soloedChannels: Set<Int> = [],
        countInBeats: Int = 0
    ) throws {
        stop()

        // Building a SID renderer compiles the song and sets up the chip
        // emulation; both belong here, ahead of the audio thread.
        let backend: Backend = switch song.soundTarget {
            case .amigaOCS:
                .paula(RealtimeSongRenderer(
                    song: song,
                    sampleRate: sampleRate,
                    startOrder: startOrder,
                    startRow: startRow,
                    endOrderExclusive: endOrderExclusive,
                    loopMode: loopMode,
                    stereoSeparation: stereoSeparation,
                    wavetableHeadroom: wavetableHeadroom,
                    mutedChannels: mutedChannels,
                    soloedChannels: soloedChannels
                ))
            case .commodoreSID:
                .sid(try SIDSongRenderer(
                    song: song,
                    sampleRate: sampleRate,
                    startOrder: startOrder,
                    startRow: startRow,
                    endOrderExclusive: endOrderExclusive,
                    loopMode: loopMode,
                    mutedChannels: mutedChannels,
                    soloedChannels: soloedChannels
                ))
        }
        let renderer = backend.renderer

        setMasterGain(masterGain)

        let countIn = countInBeats > 0
            ? RealtimeCountInRenderer(sampleRate: sampleRate, beatSeconds: MetronomeBeat.seconds(of: song), beats: countInBeats)
            : nil
        publishSnapshot(from: renderer, blocking: true, isCountingIn: countIn?.isActive == true)

        try ensureEngineRunning()

        controlLock.lock()
        renderer.isMetronomeEnabled = metronomeEnabled
        pendingMetronomeEnabled = nil
        activeBackend = backend
        activeCountIn = countIn
        activeSIDChipModel = song.soundTarget == .commodoreSID ? song.sidSettings.chipModel : nil
        controlLock.unlock()
    }

    public func setStereoSeparation(_ value: Double) {
        controlLock.lock()
        pendingStereoSeparation = value
        controlLock.unlock()
    }

    public func setWavetableHeadroom(_ value: Double) {
        controlLock.lock()
        pendingWavetableHeadroom = value
        controlLock.unlock()
    }

    public func setMasterGain(_ value: Double) {
        controlLock.lock()
        pendingMasterGain = value
        controlLock.unlock()
    }

    public func setChannelMix(mutedChannels: Set<Int>, soloedChannels: Set<Int>) {
        controlLock.lock()
        pendingChannelMix = (mutedChannels, soloedChannels)
        controlLock.unlock()
    }

    public func updateSong(_ song: PaulincheSong) {
        controlLock.lock()
        let backend = activeBackend
        if case .sid = backend {} else { pendingSong = song }
        controlLock.unlock()

        guard case let .sid(renderer) = backend else { return }
        // An edit that does not compile keeps the last good program playing.
        guard let program = SIDProgramCompiler.compile(song: song).program else { return }
        controlLock.lock()
        let needsChip = activeSIDChipModel != program.chipModel
        controlLock.unlock()
        // Built here, never on the audio thread. Dropping the old chip there
        // is accepted: it happens once per deliberate model switch.
        let chip = needsChip
            ? ResidfpChip(model: program.chipModel, profile: program.profile, sampleRate: sampleRate)
            : nil
        guard !needsChip || chip != nil else { return }
        controlLock.lock()
        if case let .sid(current) = activeBackend, current === renderer {
            if let chip {
                pendingSIDChip = chip
                activeSIDChipModel = program.chipModel
            }
            pendingSIDProgram = program
            retainedSIDPrograms.append(program)
            if retainedSIDPrograms.count > Self.retainedSIDProgramCount {
                retainedSIDPrograms.removeFirst()
            }
        }
        controlLock.unlock()
    }

    /// Clicks on the song's own beat rows, sample-locked to playback.
    public func setMetronomeEnabled(_ enabled: Bool) {
        controlLock.lock()
        metronomeEnabled = enabled
        pendingMetronomeEnabled = enabled
        controlLock.unlock()
    }

    public func setLoopMode(_ mode: LoopMode) {
        controlLock.lock()
        pendingLoopMode = mode
        controlLock.unlock()
    }

    public func setPlaybackRange(startOrder: Int, endOrderExclusive: Int?) {
        controlLock.lock()
        pendingPlaybackRange = (startOrder, endOrderExclusive)
        controlLock.unlock()
    }

    public func stop() {
        controlLock.lock()
        activeBackend = nil
        activeCountIn = nil
        paused = false
        pendingSong = nil
        pendingSIDProgram = nil
        pendingSIDChip = nil
        activeSIDChipModel = nil
        retainedSIDPrograms = []
        pendingStereoSeparation = nil
        pendingWavetableHeadroom = nil
        pendingMasterGain = nil
        pendingChannelMix = nil
        pendingLoopMode = nil
        pendingPlaybackRange = nil
        controlLock.unlock()

        waveformCapture.reset()

        snapshotLock.lock()
        snapshot.isFinished = true
        snapshot.isCountingIn = false
        snapshot.levels = Array(repeating: 0, count: snapshot.levels.count)
        snapshot.activeTones = []
        accumulatedMeterLevels = Array(repeating: 0, count: accumulatedMeterLevels.count)
        snapshotLock.unlock()
    }

    /// Freezes playback at the renderer's exact sample position. The audio
    /// graph stays running so resume is immediate and does not retrigger notes.
    @discardableResult
    public func pause() -> Bool {
        guard !currentSnapshot().isFinished else { return false }

        controlLock.lock()
        guard activeBackend != nil else {
            controlLock.unlock()
            return false
        }
        paused = true
        controlLock.unlock()

        snapshotLock.lock()
        snapshot.levels = Array(repeating: 0, count: snapshot.levels.count)
        snapshot.activeTones = []
        accumulatedMeterLevels = Array(repeating: 0, count: accumulatedMeterLevels.count)
        snapshotLock.unlock()
        return true
    }

    /// Continues the retained renderer without changing its position or voices.
    @discardableResult
    public func resume() throws -> Bool {
        controlLock.lock()
        let canResume = paused && activeBackend != nil
        controlLock.unlock()
        guard canResume else { return false }

        try ensureEngineRunning()
        controlLock.lock()
        paused = false
        controlLock.unlock()
        return true
    }

    public func currentPosition() -> PlaybackPosition {
        currentSnapshot().position
    }

    public func currentLevels() -> [Double] {
        currentSnapshot().levels
    }

    /// The chip model the playing SID song renders with; nil when no SID
    /// song plays.
    var playingSIDChipModel: SIDChipModel? {
        controlLock.lock()
        defer { controlLock.unlock() }
        return activeSIDChipModel
    }

    public func currentSnapshot() -> RealtimePlaybackSnapshot {
        snapshotLock.lock()
        let snapshot = snapshot
        snapshotLock.unlock()
        return snapshot
    }

    /// Returns the latest transport snapshot with every audio-callback peak
    /// observed since the previous consumption, then starts a fresh window.
    public func consumeMeterSnapshot() -> RealtimePlaybackSnapshot {
        snapshotLock.lock()
        var consumed = snapshot
        consumed.levels = accumulatedMeterLevels
        accumulatedMeterLevels = Array(repeating: 0, count: accumulatedMeterLevels.count)
        snapshotLock.unlock()
        return consumed
    }

    /// Returns the most recent `frameCount` stereo frames as interleaved
    /// `[left, right, left, right, ...]`. Safe to call from any thread.
    public func consumeWaveformSnapshot(frameCount: Int) -> [Float] {
        waveformCapture.snapshot(frameCount: frameCount)
    }

    private func ensureEngineRunning(startHost: Bool = true) throws {
        engineSetupLock.lock()
        defer { engineSetupLock.unlock() }

        if sourceNode == nil {
            let format = AVAudioFormat(standardFormatWithSampleRate: sampleRate, channels: 2)!
            let node = AVAudioSourceNode(format: format) { [weak self] _, _, frameCount, audioBufferList -> OSStatus in
                guard let self, let renderState = self.renderStateForRenderCycle() else {
                    return Self.renderSilence(into: audioBufferList)
                }
                switch renderState.backend {
                    case let .paula(renderer):
                        self.render(renderer, countIn: renderState.countIn, frameCount: Int(frameCount), into: audioBufferList)
                    case let .sid(renderer):
                        self.render(renderer, countIn: renderState.countIn, frameCount: Int(frameCount), into: audioBufferList)
                }
                return noErr
            }
            sourceNode = node
            host.attach(node, format: format)
        }

        if startHost {
            try host.ensureRunning()
        }
    }

    /// One render cycle on the audio thread. Generic so that each backend gets
    /// its own copy with the renderer's calls bound statically.
    private func render<Renderer: RealtimeSongRendering>(
        _ renderer: Renderer,
        countIn: RealtimeCountInRenderer?,
        frameCount: Int,
        into audioBufferList: UnsafeMutablePointer<AudioBufferList>
    ) {
        let buffers = UnsafeMutableAudioBufferListPointer(audioBufferList)
        let gain = Float(self.activeMasterGain)
        let capturesWaveform = self.waveformCapture.beginCapture()
        defer {
            if capturesWaveform {
                self.waveformCapture.endCapture()
            }
        }
        let leftBuffer = buffers.count >= 2 ? buffers[0].mData?.assumingMemoryBound(to: Float.self) : nil
        let rightBuffer = buffers.count >= 2 ? buffers[1].mData?.assumingMemoryBound(to: Float.self) : nil
        let interleavedBuffer = buffers.count < 2 ? buffers.first?.mData?.assumingMemoryBound(to: Float.self) : nil
        let interleavedChannels = buffers.first.map { max(1, Int($0.mNumberChannels)) } ?? 1
        renderer.beginMeteringInterval()
        for frame in 0..<frameCount {
            var left: Float
            var right: Float
            var rendersSong = false
            if let click = countIn?.nextSample() {
                left = click
                right = click
            } else {
                rendersSong = true
                let sample = renderer.renderStereoOne()
                left = Self.softClip(sample.left * gain)
                right = Self.softClip(sample.right * gain)
            }
            if capturesWaveform {
                self.waveformCapture.write(left: left, right: right)
            }
            if rendersSong {
                let click = renderer.nextMetronomeSample()
                left = max(-1, min(1, left + click))
                right = max(-1, min(1, right + click))
            }
            if buffers.count >= 2 {
                leftBuffer?[frame] = left
                rightBuffer?[frame] = right
            } else if let output = interleavedBuffer {
                let baseIndex = frame * interleavedChannels
                output[baseIndex] = left
                if interleavedChannels > 1 {
                    output[baseIndex + 1] = right
                }
            }
        }
        self.publishSnapshot(
            from: renderer,
            blocking: false,
            isCountingIn: countIn?.isActive == true
        )
    }

    /// Runs on the audio render thread. Falls back to a silent cycle instead of
    /// blocking when the control lock is contended.
    private struct RenderState {
        var backend: Backend
        var countIn: RealtimeCountInRenderer?
    }

    private func renderStateForRenderCycle() -> RenderState? {
        guard controlLock.try() else { return nil }
        let backend = activeBackend
        let countIn = activeCountIn
        let isPaused = paused
        let song = pendingSong
        let sidProgram = pendingSIDProgram
        let sidChip = pendingSIDChip
        let stereoSeparation = pendingStereoSeparation
        let wavetableHeadroom = pendingWavetableHeadroom
        let masterGain = pendingMasterGain
        let channelMix = pendingChannelMix
        let loopMode = pendingLoopMode
        let metronome = pendingMetronomeEnabled
        let playbackRange = pendingPlaybackRange
        pendingSong = nil
        pendingSIDProgram = nil
        pendingSIDChip = nil
        pendingStereoSeparation = nil
        pendingWavetableHeadroom = nil
        pendingMasterGain = nil
        pendingChannelMix = nil
        pendingLoopMode = nil
        pendingMetronomeEnabled = nil
        pendingPlaybackRange = nil
        controlLock.unlock()

        guard let backend else { return nil }
        let renderer = backend.renderer
        switch backend {
            case let .paula(paula):
                // A song of another target has no meaning to these voices.
                if let song, song.soundTarget == .amigaOCS { paula.updateSong(song) }
            case let .sid(sid):
                if let sidProgram { sid.updateProgram(sidProgram, chip: sidChip) }
        }
        if let stereoSeparation {
            renderer.setStereoSeparation(stereoSeparation)
        }
        if let wavetableHeadroom {
            renderer.setWavetableHeadroom(wavetableHeadroom)
        }
        if let masterGain {
            // Master makeup gain lives here, not in the renderer: it is a
            // playback-bus concern, so offline/export/DSP-test renders stay at
            // the raw, clip-safe level while realtime output is brought up to a
            // competitive loudness. Only the audio thread touches activeMasterGain.
            activeMasterGain = Self.clampedMasterGain(masterGain)
        }
        if let channelMix {
            renderer.setChannelMix(mutedChannels: channelMix.muted, soloedChannels: channelMix.soloed)
        }
        if let metronome {
            renderer.isMetronomeEnabled = metronome
        }
        if let loopMode {
            renderer.setLoopMode(loopMode)
        }
        if let playbackRange {
            renderer.setPlaybackRange(startOrder: playbackRange.startOrder, endOrderExclusive: playbackRange.endOrderExclusive)
        }
        return isPaused ? nil : RenderState(backend: backend, countIn: countIn)
    }

    private static func renderSilence(into audioBufferList: UnsafeMutablePointer<AudioBufferList>) -> OSStatus {
        let buffers = UnsafeMutableAudioBufferListPointer(audioBufferList)
        for buffer in buffers {
            guard let data = buffer.mData else { continue }
            memset(data, 0, Int(buffer.mDataByteSize))
        }
        return noErr
    }

    private func publishSnapshot(
        from renderer: some RealtimeSongRendering,
        blocking: Bool,
        isCountingIn: Bool = false
    ) {
        if blocking {
            snapshotLock.lock()
        } else {
            guard snapshotLock.try() else { return }
        }
        let levels = renderer.levels
        if accumulatedMeterLevels.count != levels.count {
            accumulatedMeterLevels = Array(repeating: 0, count: levels.count)
        }
        for index in levels.indices {
            accumulatedMeterLevels[index] = max(accumulatedMeterLevels[index], levels[index])
        }
        snapshot = RealtimePlaybackSnapshot(
            position: renderer.position,
            rowProgress: renderer.rowProgress,
            levels: levels,
            activeTones: renderer.activeTones,
            isFinished: renderer.isFinished,
            isCountingIn: isCountingIn,
            referenceOrigin: renderer.referenceOrigin,
            referenceElapsedSeconds: renderer.referenceElapsedSeconds
        )
        snapshotLock.unlock()
    }
}
