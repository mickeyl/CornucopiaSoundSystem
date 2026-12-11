import AVFoundation
import Darwin
import Foundation
import PaulincheCore
import Synchronization

public enum InstrumentAuditionEngineError: Error {
    case commandQueueFull
}

/// Stable identity for an audition voice, independent of its rendered pitch.
/// MIDI notes occupy 0...127; hardware audition sources use separate fixed
/// identities so equal pitches can sound and release independently.
public struct AuditionVoiceID: RawRepresentable, Equatable, Hashable, Sendable {
    public static let capacity = 256
    public let rawValue: Int

    public init?(rawValue: Int) {
        guard (0..<Self.capacity).contains(rawValue) else { return nil }
        self.rawValue = rawValue
    }

    public static func performancePad(_ index: Int) -> Self? {
        guard (0..<16).contains(index) else { return nil }
        return Self(rawValue: 128 + index)
    }

    /// One stable voice for acoustic feedback from the instrument shortcuts.
    /// Reusing it makes rapid A-H selection monophonic without colliding with
    /// MIDI-note or performance-pad voices.
    public static let instrumentShortcut = AuditionVoiceID(rawValue: 144)!

    /// The pattern grid's one-row preview buffer — one stable voice, so a
    /// fresh click replaces the previous row audition.
    public static let patternRowPreview = AuditionVoiceID(rawValue: 145)!

    /// The preview note a list row plays for a SID instrument: one voice, so
    /// starting another preview ends the one before.
    public static let instrumentPreview = AuditionVoiceID(rawValue: 146)!
}

public final class InstrumentAuditionEngine: @unchecked Sendable {
    public enum PlaybackMode: Sendable {
        case oneShot
        case sustained
    }

    public static let trackerMatchedOutputGain = 1.0 / Double(PaulincheConstants.channelCount)

    private let host: AudioEngineHost
    private let sampleRate: Double
    private let outputGain: Float
    private let playheadLock = NSLock()
    private let engineSetupLock = NSLock()
    private let commandQueue = RealtimeCommandQueue<AuditionCommand>(capacity: 4_096)
    private let commandOverflow = Atomic<Bool>(false)
    private let acceptsRenderCallbacks = Atomic<Bool>(false)
    private let renderCallbacksInFlight = Atomic<Int>(0)
    private let requestedVoiceModeValue: Atomic<Int>
    private let requestedMasterGain: Atomic<Double>
    private let manualRenderingForTesting: Bool
    private let waveformCapture = WaveformCaptureBuffer()
    private let telemetrySlots: [AuditionVoiceTelemetrySlot]
    private var sourceNode: AVAudioSourceNode?
    private var telemetryBindings: [AuditionTelemetryBinding?]
    private var nextTelemetryGeneration: UInt64 = 0

    // Audio-thread-owned state. It is touched by another thread only after
    // AVAudioEngine.stop() has completed and the render callback is quiescent.
    private var renderVoices: [AuditionVoice?]
    private var renderActiveNoteIDs: [Int]
    private var renderFinishedNoteIDs: [Int]
    private var renderHeldNotes: [HeldAuditionNote?]
    private var renderVoiceAllocation: AuditionVoiceAllocation
    private var renderMasterGainRamp: MasterGainRamp
    private var renderRandomizer = InstrumentVarianceRandomizer(seed: 0x4175_6469_7469_6f6e)
    private var renderArpeggio: AuditionArpeggioState

    /// Without an explicit host the engine creates a private one, preserving
    /// the standalone behavior tests rely on; the app passes the shared host
    /// so all persistent audio clients run on a single AVAudioEngine.
    public convenience init(
        sampleRate: Double = 44_100,
        outputGain: Double = InstrumentAuditionEngine.trackerMatchedOutputGain,
        masterGain: Double = RealtimePlaybackEngine.defaultMasterGain,
        host: AudioEngineHost? = nil
    ) {
        self.init(
            sampleRate: sampleRate,
            outputGain: outputGain,
            masterGain: masterGain,
            manualRenderingForTesting: false,
            host: host
        )
    }

    init(
        sampleRate: Double = 44_100,
        outputGain: Double = InstrumentAuditionEngine.trackerMatchedOutputGain,
        masterGain: Double = RealtimePlaybackEngine.defaultMasterGain,
        manualRenderingForTesting: Bool,
        host: AudioEngineHost? = nil
    ) {
        self.host = host ?? AudioEngineHost()
        self.sampleRate = sampleRate
        self.outputGain = Float(min(1, max(0, outputGain.isFinite ? outputGain : 1.0)))
        self.manualRenderingForTesting = manualRenderingForTesting
        requestedVoiceModeValue = Atomic(AuditionVoiceMode.polyphonic.realtimeStorageValue)
        requestedMasterGain = Atomic(masterGain)
        telemetrySlots = (0..<AuditionVoiceID.capacity).map { _ in AuditionVoiceTelemetrySlot() }
        telemetryBindings = [AuditionTelemetryBinding?](repeating: nil, count: AuditionVoiceID.capacity)
        renderVoices = [AuditionVoice?](repeating: nil, count: AuditionVoiceID.capacity)
        renderHeldNotes = [HeldAuditionNote?](repeating: nil, count: AuditionVoiceID.capacity)
        var activeNoteIDs: [Int] = []
        activeNoteIDs.reserveCapacity(AuditionVoiceID.capacity)
        renderActiveNoteIDs = activeNoteIDs
        var finishedNoteIDs: [Int] = []
        finishedNoteIDs.reserveCapacity(AuditionVoiceID.capacity)
        renderFinishedNoteIDs = finishedNoteIDs
        renderVoiceAllocation = AuditionVoiceAllocation()
        renderMasterGainRamp = MasterGainRamp(masterGain)
        renderArpeggio = AuditionArpeggioState(
            framesPerTick: sampleRate * AuditionArpeggioState.defaultTickSeconds
        )
    }

    /// Aligns the audition arpeggio's step clock with the song's effect tick
    /// (2.5 / tempo seconds, or the 50 Hz VBlank tick when a groove is set).
    public func setArpeggioTickSeconds(_ seconds: Double) {
        guard seconds.isFinite, seconds > 0 else { return }
        engineSetupLock.lock()
        pushBestEffort(.setArpeggioTickFrames(max(1, seconds * sampleRate)))
        engineSetupLock.unlock()
    }

    public func setMasterGain(_ value: Double) {
        engineSetupLock.lock()
        requestedMasterGain.store(value, ordering: .relaxed)
        pushBestEffort(.setMasterGain(value))
        engineSetupLock.unlock()
    }

    public var voiceMode: AuditionVoiceMode {
        AuditionVoiceMode(realtimeStorageValue: requestedVoiceModeValue.load(ordering: .relaxed))
    }

    public func setVoiceMode(_ mode: AuditionVoiceMode) {
        let value = mode.realtimeStorageValue
        engineSetupLock.lock()
        guard requestedVoiceModeValue.load(ordering: .relaxed) != value else {
            engineSetupLock.unlock()
            return
        }
        requestedVoiceModeValue.store(value, ordering: .relaxed)
        pushBestEffort(.setVoiceMode(mode))
        engineSetupLock.unlock()
    }

    public func noteOn(
        _ note: Note,
        velocity: UInt8,
        instrument: Instrument?,
        mode: PlaybackMode = .sustained,
        effectOffsetFrames: Double? = nil,
        voiceID: AuditionVoiceID? = nil
    ) throws {
        try enqueueNoteOn(
            note,
            level: .velocity(velocity),
            instrument: instrument,
            mode: mode,
            effectOffsetFrames: effectOffsetFrames,
            voiceID: voiceID
        )
    }

    /// Auditions a tracker event at its absolute 0...64 channel volume.
    /// Unlike MIDI velocity, this replaces a sample instrument's default
    /// volume exactly as the realtime and offline song renderers do.
    public func noteOn(
        _ note: Note,
        trackerVolume: UInt8,
        instrument: Instrument?,
        mode: PlaybackMode = .sustained,
        effectOffsetFrames: Double? = nil,
        voiceID: AuditionVoiceID? = nil
    ) throws {
        try enqueueNoteOn(
            note,
            level: .trackerVolume(min(trackerVolume, 64)),
            instrument: instrument,
            mode: mode,
            effectOffsetFrames: effectOffsetFrames,
            voiceID: voiceID
        )
    }

    private func enqueueNoteOn(
        _ note: Note,
        level: AuditionLevel,
        instrument: Instrument?,
        mode: PlaybackMode,
        effectOffsetFrames: Double?,
        voiceID: AuditionVoiceID?
    ) throws {
        guard let instrument else { return }
        // This engine renders Paula-style voices. SID instruments are
        // auditioned through the SID kernel and chip runtime instead.
        if case .sid = instrument { return }
        let noteID = voiceID?.rawValue ?? note.midiNote
        guard (0..<AuditionVoiceID.capacity).contains(noteID) else { return }

        engineSetupLock.lock()
        do {
            if !manualRenderingForTesting {
                try prepareIfNeededLocked()
            }
            playheadLock.lock()
            nextTelemetryGeneration &+= 1
            let generation = nextTelemetryGeneration
            telemetryBindings[noteID] = AuditionTelemetryBinding(
                instrumentID: instrument.id,
                generation: generation
            )
            playheadLock.unlock()

            let heldNote = HeldAuditionNote(
                note: note,
                instrument: instrument,
                level: level,
                mode: mode,
                effectOffsetFrames: effectOffsetFrames,
                telemetryGeneration: generation
            )
            guard commandQueue.push(.noteOn(noteID: noteID, heldNote: heldNote)) else {
                commandOverflow.store(true, ordering: .releasing)
                playheadLock.lock()
                if telemetryBindings[noteID]?.generation == generation {
                    telemetryBindings[noteID] = nil
                }
                playheadLock.unlock()
                throw InstrumentAuditionEngineError.commandQueueFull
            }
            engineSetupLock.unlock()
        } catch {
            engineSetupLock.unlock()
            throw error
        }
    }

    public func noteOff(_ note: Note, voiceID: AuditionVoiceID? = nil) {
        // Deliberately does not tear the engine down when the last voice
        // releases: stop()/prepareIfNeeded() detach and reattach the
        // AVAudioEngine node, which has real latency. Doing that on every
        // momentary all-notes-released gap — routine during fluid/legato
        // playing — caused audible dropouts and, if a restart raced a fresh
        // noteOn, a silently swallowed engine.start() failure that dropped
        // the next note entirely. The render callback already outputs
        // silence for an empty voice set, so idling is cheap; callers use
        // reset() at audition boundaries (closing the editor, switching
        // instruments, starting playback) and stop() only for a real
        // teardown, e.g. in tests.
        let noteID = voiceID?.rawValue ?? note.midiNote
        guard (0..<AuditionVoiceID.capacity).contains(noteID) else { return }
        enqueueBestEffort(.noteOff(noteID: noteID))
    }

    public func updateInstrument(_ instrument: Instrument, matching instrumentID: UUID) {
        enqueueBestEffort(.updateInstrument(instrument, matching: instrumentID))
    }

    public func playhead(forInstrumentID instrumentID: UUID) -> AuditionPlayheadPoll {
        playheadLock.lock()
        let bindings = telemetryBindings
        playheadLock.unlock()

        var hasPendingVoice = false
        for (noteID, binding) in bindings.enumerated() where binding?.instrumentID == instrumentID {
            guard let binding else { continue }
            let slot = telemetrySlots[noteID]
            guard slot.generation.load(ordering: .acquiring) == binding.generation else {
                hasPendingVoice = true
                continue
            }
            guard slot.active.load(ordering: .acquiring) else { continue }
            return .active(slot.playhead)
        }
        return hasPendingVoice ? .pending : .finished
    }

    /// Silences all voices but keeps the AVAudioEngine and its source node
    /// running — the render callback then outputs silence, mirroring
    /// `RealtimePlaybackEngine.stop()`. This is the right call at preview/
    /// audition boundaries: a hard `stop()` there tears down the audio
    /// hardware and makes the next noteOn pay the engine spin-up cost again
    /// (and blocks its caller while the render callback quiesces).
    public func reset() {
        engineSetupLock.lock()
        pushBestEffort(.resetAll)
        engineSetupLock.unlock()
        clearPlayheadProgress()
        waveformCapture.reset()
    }

    /// Returns the most recent `frameCount` stereo frames of this engine's
    /// output as interleaved `[left, right, ...]`. Safe to call from any
    /// thread; the oscilloscope sums this with the other always-hot clients.
    public func consumeWaveformSnapshot(frameCount: Int) -> [Float] {
        waveformCapture.snapshot(frameCount: frameCount)
    }

    public func stop() {
        engineSetupLock.lock()
        acceptsRenderCallbacks.store(false, ordering: .releasing)
        // Detaching from the (possibly shared) host ends render callbacks for
        // this node only; other clients keep playing. The spin-wait below then
        // guarantees quiescence before render state is touched off-thread.
        if let nodeToDetach = sourceNode {
            host.detach(nodeToDetach)
        }
        while renderCallbacksInFlight.load(ordering: .acquiring) != 0 {
            sched_yield()
        }
        sourceNode = nil
        commandQueue.reset()
        commandOverflow.store(false, ordering: .relaxed)
        resetRenderState()
        clearPlayheadProgress()
        engineSetupLock.unlock()
        waveformCapture.reset()
    }

    /// Spins up the audio hardware and installs the persistent source node off
    /// the hot path so the first noteOn does not pay the cold-start cost. The
    /// source node then renders silence for an empty voice set, mirroring
    /// `RealtimePlaybackEngine`'s prewarm strategy. Idempotent.
    public func prewarm(startHost: Bool = true) {
        guard !manualRenderingForTesting else { return }
        engineSetupLock.lock()
        try? prepareIfNeededLocked(startHost: startHost)
        engineSetupLock.unlock()
    }

    private func prepareIfNeededLocked(startHost: Bool = true) throws {
        guard sourceNode == nil else {
            if startHost, !host.isRunning {
                try startEngineLocked()
            }
            return
        }

        let format = AVAudioFormat(standardFormatWithSampleRate: sampleRate, channels: 2)!
        let node = AVAudioSourceNode(format: format) { _, _, frameCount, audioBufferList -> OSStatus in
            self.renderCycle(frameCount: frameCount, audioBufferList: audioBufferList)
            return noErr
        }

        sourceNode = node
        host.attach(node, format: format)
        if startHost {
            try startEngineLocked()
        } else {
            acceptsRenderCallbacks.store(true, ordering: .releasing)
        }
    }

    private func startEngineLocked() throws {
        acceptsRenderCallbacks.store(true, ordering: .releasing)
        do {
            try host.ensureRunning()
        } catch {
            acceptsRenderCallbacks.store(false, ordering: .releasing)
            throw error
        }
    }

    /// Audio-thread entry point. Voice state belongs exclusively to this thread;
    /// control messages arrive through a fixed-capacity queue whose consumer
    /// path neither locks nor allocates.
    private func renderCycle(frameCount: AVAudioFrameCount, audioBufferList: UnsafeMutablePointer<AudioBufferList>) {
        renderCallbacksInFlight.add(1, ordering: .acquiringAndReleasing)
        defer {
            renderCallbacksInFlight.subtract(1, ordering: .acquiringAndReleasing)
        }
        guard acceptsRenderCallbacks.load(ordering: .acquiring) else {
            renderSilence(frameCount: frameCount, audioBufferList: audioBufferList)
            return
        }

        consumePendingCommands()
        guard !renderActiveNoteIDs.isEmpty else {
            waveformCapture.resetIfActiveFromAudioThread()
            renderSilence(frameCount: frameCount, audioBufferList: audioBufferList)
            return
        }

        let buffers = UnsafeMutableAudioBufferListPointer(audioBufferList)
        let capturesWaveform = waveformCapture.beginCapture()
        defer {
            if capturesWaveform {
                waveformCapture.endCapture()
            }
        }
        for frame in 0..<Int(frameCount) {
            if frame > 0 {
                consumePendingCommands()
            }
            let output = renderOne()
            if capturesWaveform {
                waveformCapture.write(left: output, right: output)
            }
            // The mono audition signal fans out to every channel. Handle both
            // non-interleaved (one buffer per channel) and interleaved (one buffer
            // holding all channels) layouts — macOS 26 delivers the latter.
            for buffer in buffers {
                guard let data = buffer.mData else { continue }
                let channels = max(1, Int(buffer.mNumberChannels))
                let out = data.assumingMemoryBound(to: Float.self)
                for channel in 0..<channels {
                    out[frame * channels + channel] = output
                }
            }
        }
        publishRenderTelemetry()
    }

    private func renderSilence(
        frameCount: AVAudioFrameCount,
        audioBufferList: UnsafeMutablePointer<AudioBufferList>
    ) {
        for buffer in UnsafeMutableAudioBufferListPointer(audioBufferList) {
            guard let data = buffer.mData else { continue }
            memset(data, 0, Int(buffer.mDataByteSize))
        }
    }

    static func outputSample(fromMixedSample sample: Float, outputGain: Float, masterGain: Float = 1) -> Float {
        RealtimePlaybackEngine.softClip(sample * outputGain * masterGain)
    }

    func renderFramesForTesting(
        _ frameCount: Int,
        beforeFrame: ((Int) -> Void)? = nil
    ) -> [Float] {
        precondition(manualRenderingForTesting)
        let result = (0..<frameCount).map { frame -> Float in
            beforeFrame?(frame)
            consumePendingCommands()
            return renderOne()
        }
        publishRenderTelemetry()
        return result
    }

    private func enqueue(_ command: consuming AuditionCommand) throws {
        engineSetupLock.lock()
        defer { engineSetupLock.unlock() }

        guard commandQueue.push(consume command) else {
            commandOverflow.store(true, ordering: .releasing)
            throw InstrumentAuditionEngineError.commandQueueFull
        }
    }

    private func enqueueBestEffort(_ command: consuming AuditionCommand) {
        do {
            try enqueue(consume command)
        } catch {
            // A bounded queue must never grow on a control thread. Overflow
            // requests an audio-thread panic reset so a dropped noteOff cannot
            // leave a stuck voice.
        }
    }

    /// Called only while `engineSetupLock` already serializes producers.
    private func pushBestEffort(_ command: consuming AuditionCommand) {
        guard commandQueue.push(consume command) else {
            commandOverflow.store(true, ordering: .releasing)
            return
        }
    }

    private func consumePendingCommands() {
        while let command = commandQueue.pop() {
            apply(command)
        }

        guard commandOverflow.exchange(false, ordering: .acquiringAndReleasing) else { return }
        clearAllRenderVoices()
        clearAllRenderHeldNotes()
        renderVoiceAllocation.removeAll()
        renderVoiceAllocation.setMode(requestedVoiceMode)
        renderMasterGainRamp = MasterGainRamp(requestedMasterGain.load(ordering: .relaxed))
        refreshArpeggio()
    }

    private func apply(_ command: consuming AuditionCommand) {
        switch consume command {
            case let .setMasterGain(value):
                renderMasterGainRamp.setTarget(
                    value,
                    sampleRate: sampleRate,
                    immediately: renderActiveNoteIDs.isEmpty
                )

            case let .setVoiceMode(mode):
                applyVoiceMode(mode)

            case let .noteOn(noteID, heldNote):
                renderHeldNotes[noteID] = heldNote
                renderVoiceAllocation.noteOn(noteID)
                switch renderVoiceAllocation.mode {
                    case .polyphonic:
                        setRenderVoice(makeVoice(from: heldNote), noteID: noteID)

                    case .monophonic:
                        refreshArpeggio()
                        // Classic last-note-priority mono: every note-on starts
                        // the one voice from its attack again, even during
                        // overlapping or legato keyboard playing.
                        clearAllRenderVoices()
                        setRenderVoice(makeVoice(from: heldNote), noteID: noteID)

                    case .arpeggio:
                        let wasChord = renderArpeggio.chordToneCount >= 2
                        refreshArpeggio()
                        // A grabbed chord is one continuous voice. Re-shaping
                        // the grip changes its root/intervals without punching
                        // holes into live playing or recording.
                        let soundingID = renderActiveNoteIDs.first
                        let staysLegato = wasChord || renderArpeggio.chordToneCount >= 2
                        if staysLegato, let soundingID, renderVoices[soundingID] != nil {
                            clearAllRenderVoices(except: soundingID)
                        } else {
                            clearAllRenderVoices(except: noteID)
                            setRenderVoice(makeVoice(from: heldNote), noteID: noteID)
                        }
                }

            case let .noteOff(noteID):
                let wasActive = renderVoiceAllocation.isActive(noteID)
                let wasChord = renderArpeggio.chordToneCount >= 2
                renderVoiceAllocation.noteOff(noteID)
                renderHeldNotes[noteID] = nil

                switch renderVoiceAllocation.mode {
                    case .polyphonic:
                        if wasActive {
                            releaseRenderVoice(noteID)
                        }

                    case .monophonic:
                        refreshArpeggio()
                        if renderVoiceAllocation.heldNoteIDs.isEmpty {
                            if let soundingID = renderActiveNoteIDs.first {
                                releaseRenderVoice(soundingID)
                            }
                        } else if wasActive,
                                  let fallbackNoteID = renderVoiceAllocation.heldNoteIDs.last,
                                  let fallback = renderHeldNotes[fallbackNoteID] {
                            clearAllRenderVoices()
                            setRenderVoice(makeVoice(from: fallback), noteID: fallbackNoteID)
                        }

                    case .arpeggio:
                        refreshArpeggio()
                        let soundingID = renderActiveNoteIDs.first
                        if renderVoiceAllocation.heldNoteIDs.isEmpty {
                            if let soundingID {
                                releaseRenderVoice(soundingID)
                            }
                        } else if wasChord {
                            if soundingID == nil,
                               let fallbackNoteID = renderVoiceAllocation.heldNoteIDs.last,
                               let fallback = renderHeldNotes[fallbackNoteID] {
                                setRenderVoice(makeVoice(from: fallback), noteID: fallbackNoteID)
                            }
                        } else if soundingID == nil || soundingID == noteID {
                            if let fallbackNoteID = renderVoiceAllocation.heldNoteIDs.last,
                               let fallback = renderHeldNotes[fallbackNoteID] {
                                clearAllRenderVoices()
                                setRenderVoice(makeVoice(from: fallback), noteID: fallbackNoteID)
                            }
                        }
                }

            case let .setArpeggioTickFrames(frames):
                renderArpeggio.framesPerTick = max(1, frames)

            case .resetAll:
                clearAllRenderVoices()
                clearAllRenderHeldNotes()
                renderVoiceAllocation.removeAll()
                refreshArpeggio()

            case let .updateInstrument(instrument, instrumentID):
                for noteID in renderHeldNotes.indices {
                    if var heldNote = renderHeldNotes[noteID], heldNote.instrument.id == instrumentID {
                        heldNote.instrument = instrument
                        renderHeldNotes[noteID] = heldNote
                    }
                    if var voice = renderVoices[noteID], voice.instrument.id == instrumentID {
                        voice.instrument = instrument
                        voice.maximumElapsedFrames = voice.mode == .oneShot
                            ? instrument.oneShotMaximumElapsedFrames(sampleRate: sampleRate)
                            : nil
                        renderVoices[noteID] = voice
                    }
                }
        }
    }

    private func applyVoiceMode(_ mode: AuditionVoiceMode) {
        guard renderVoiceAllocation.mode != mode else { return }
        renderVoiceAllocation.setMode(mode)

        switch mode {
            case .monophonic:
                defer { refreshArpeggio() }
                guard let noteID = renderVoiceAllocation.heldNoteIDs.last else {
                    clearAllRenderVoices()
                    return
                }
                clearAllRenderVoices()
                if let heldNote = renderHeldNotes[noteID] {
                    setRenderVoice(makeVoice(from: heldNote), noteID: noteID)
                }

            case .arpeggio:
                defer { refreshArpeggio() }
                guard let noteID = renderVoiceAllocation.heldNoteIDs.last else {
                    clearAllRenderVoices()
                    return
                }
                clearAllRenderVoices(except: noteID)
                if renderVoices[noteID] == nil, let heldNote = renderHeldNotes[noteID] {
                    setRenderVoice(makeVoice(from: heldNote), noteID: noteID)
                }

            case .polyphonic:
                refreshArpeggio()
                for noteID in renderVoiceAllocation.heldNoteIDs where renderVoices[noteID] == nil {
                    if let heldNote = renderHeldNotes[noteID] {
                        setRenderVoice(makeVoice(from: heldNote), noteID: noteID)
                    }
                }
        }
    }

    /// Recomputes the arpeggio chord (lowest three distinct pitches) from held
    /// notes. Runs on the audio thread after every held-note change; scans
    /// fixed arrays and never allocates.
    private func refreshArpeggio() {
        let wasChord = renderArpeggio.chordToneCount >= 2
        var lowest = Int.max
        var second = Int.max
        var third = Int.max
        var count = 0
        if renderVoiceAllocation.mode == .arpeggio {
            for noteID in renderVoiceAllocation.heldNoteIDs {
                // Only real MIDI notes form chords — pads, shortcuts, and
                // preview buffers (noteID >= 128) never arpeggiate with keys.
                guard noteID < 128, let held = renderHeldNotes[noteID] else { continue }
                let midi = held.note.midiNote
                if midi == lowest || midi == second || midi == third { continue }
                count += 1
                if midi < lowest {
                    third = second
                    second = lowest
                    lowest = midi
                } else if midi < second {
                    third = second
                    second = midi
                } else if midi < third {
                    third = midi
                }
            }
        }
        renderArpeggio.chordToneCount = min(count, 3)
        renderArpeggio.baseMidiNote = count >= 1 ? lowest : 0
        renderArpeggio.offsetX = count >= 2 ? Double(second - lowest) : 0
        renderArpeggio.offsetY = count >= 3 ? Double(third - lowest) : 0
        // A freshly grabbed chord starts its cycle on the root, like the song
        // renderer at row start; chord changes keep the running phase.
        if !wasChord, renderArpeggio.chordToneCount >= 2 {
            renderArpeggio.step = 0
            renderArpeggio.frameCounter = 0
        }
    }

    private func renderOne() -> Float {
        let voiceCount = renderActiveNoteIDs.count
        let mixedGain: Float = voiceCount == 0
            ? 0
            : Float(min(1.0, 1.0 / sqrt(Double(voiceCount))))
        var sample: Float = 0
        renderFinishedNoteIDs.removeAll(keepingCapacity: true)

        let arpeggioSemitones = advanceArpeggioIfNeeded()

        // In arpeggio mode the sounding voice follows the held chord's root,
        // not from the note it was built on. That is what lets a grip change
        // re-pitch a ringing voice instead of restarting it.
        let followsChordRoot = renderVoiceAllocation.mode == .arpeggio
            && renderArpeggio.chordToneCount >= 1
        for noteID in renderActiveNoteIDs {
            guard var voice = renderVoices[noteID] else { continue }
            let rootOffset = followsChordRoot
                ? Double(renderArpeggio.baseMidiNote - voice.note.midiNote)
                : 0
            let voiceArpeggioSemitones = rootOffset + (arpeggioSemitones ?? 0)
            sample += voice.render(sampleRate: sampleRate, arpeggioSemitones: voiceArpeggioSemitones) * mixedGain
            if voice.isFinished {
                renderFinishedNoteIDs.append(noteID)
            } else {
                renderVoices[noteID] = voice
            }
        }
        for noteID in renderFinishedNoteIDs {
            removeRenderVoice(noteID)
        }

        return Self.outputSample(
            fromMixedSample: sample,
            outputGain: outputGain,
            masterGain: renderMasterGainRamp.next()
        )
    }

    /// Advances the arpeggio tick clock and returns the current step's
    /// semitone offset, or nil while no arpeggio chord is held. The 0 → x → y
    /// cycle per tick mirrors the song renderer's `0xy` effect.
    private func advanceArpeggioIfNeeded() -> Double? {
        guard renderVoiceAllocation.mode == .arpeggio,
              renderArpeggio.chordToneCount >= 2,
              !renderActiveNoteIDs.isEmpty
        else { return nil }
        renderArpeggio.frameCounter += 1
        if renderArpeggio.frameCounter >= renderArpeggio.framesPerTick {
            renderArpeggio.frameCounter -= renderArpeggio.framesPerTick
            renderArpeggio.step = (renderArpeggio.step + 1) % 3
        }
        return switch renderArpeggio.step {
            case 1: renderArpeggio.offsetX
            case 2: renderArpeggio.offsetY
            default: 0
        }
    }

    private func makeVoice(from heldNote: HeldAuditionNote) -> AuditionVoice {
        let instrument = heldNote.instrument
        let phase = InstrumentPlaybackVariance.startPhase(
            for: instrument,
            effectOffsetFrames: heldNote.effectOffsetFrames,
            randomizer: &renderRandomizer
        )
        let pitchVarianceCents = InstrumentPlaybackVariance.pitchCents(for: instrument, randomizer: &renderRandomizer)
        let volumeMultiplier = InstrumentPlaybackVariance.volumeMultiplier(for: instrument, randomizer: &renderRandomizer)
        let wavetableMotionVariance = InstrumentPlaybackVariance.wavetableMotion(
            for: instrument,
            randomizer: &renderRandomizer
        )
        let volume: Double
        let appliesSampleDefaultVolume: Bool
        switch heldNote.level {
            case let .velocity(velocity):
                volume = Double(min(127, velocity)) / 127.0
                appliesSampleDefaultVolume = true
            case let .trackerVolume(trackerVolume):
                volume = Double(min(64, trackerVolume)) / 64.0
                appliesSampleDefaultVolume = false
        }
        return AuditionVoice(
            note: heldNote.note,
            instrument: instrument,
            volume: min(1, max(0, volume * volumeMultiplier)),
            appliesSampleDefaultVolume: appliesSampleDefaultVolume,
            mode: heldNote.mode,
            maximumElapsedFrames: heldNote.mode == .oneShot ? instrument.oneShotMaximumElapsedFrames(sampleRate: sampleRate) : nil,
            phase: phase,
            pitchVarianceCents: pitchVarianceCents,
            wavetableBankStartOffsetFrames: wavetableMotionVariance.bankStartOffsetFrames,
            wavetableFrameScanPhaseOffsetCycles: wavetableMotionVariance.frameScanPhaseOffsetCycles,
            telemetryGeneration: heldNote.telemetryGeneration
        )
    }

    private func releaseRenderVoice(_ noteID: Int) {
        guard var voice = renderVoices[noteID] else { return }
        if voice.beginRelease(sampleRate: sampleRate) {
            renderVoices[noteID] = voice
        } else if voice.elapsedFrames < AuditionVoice.minimumAudibleSampleFrames {
            voice.finishSampleAfterMinimumAttack = true
            renderVoices[noteID] = voice
        } else {
            removeRenderVoice(noteID)
        }
    }

    private func setRenderVoice(_ voice: consuming AuditionVoice, noteID: Int) {
        if renderVoices[noteID] == nil {
            renderActiveNoteIDs.append(noteID)
        }
        let generation = voice.telemetryGeneration
        let startsInAttack: Bool = if case let .wavetable(wavetable) = voice.instrument {
            wavetable.attack != nil
        } else {
            false
        }
        renderVoices[noteID] = consume voice
        let slot = telemetrySlots[noteID]
        slot.active.store(false, ordering: .relaxed)
        slot.generation.store(generation, ordering: .relaxed)
        slot.progress.store(0, ordering: .relaxed)
        slot.inAttack.store(startsInAttack, ordering: .relaxed)
        slot.active.store(true, ordering: .releasing)
    }

    private func removeRenderVoice(_ noteID: Int) {
        guard renderVoices[noteID] != nil else { return }
        renderVoices[noteID] = nil
        renderActiveNoteIDs.removeAll { $0 == noteID }
        telemetrySlots[noteID].active.store(false, ordering: .releasing)
    }

    private func clearAllRenderVoices(except retainedNoteID: Int? = nil) {
        var index = renderActiveNoteIDs.count
        while index > 0 {
            index -= 1
            let noteID = renderActiveNoteIDs[index]
            if noteID != retainedNoteID {
                removeRenderVoice(noteID)
            }
        }
    }

    private func clearAllRenderHeldNotes() {
        for noteID in renderHeldNotes.indices {
            renderHeldNotes[noteID] = nil
        }
    }

    private func publishRenderTelemetry() {
        for noteID in renderActiveNoteIDs {
            guard let voice = renderVoices[noteID] else { continue }
            let playhead = voice.playhead(sampleRate: sampleRate)
            let slot = telemetrySlots[noteID]
            slot.progress.store(playhead.progress, ordering: .relaxed)
            slot.inAttack.store(playhead.segment == .attack, ordering: .relaxed)
        }
    }

    private func clearPlayheadProgress() {
        playheadLock.lock()
        for noteID in telemetryBindings.indices {
            telemetryBindings[noteID] = nil
            telemetrySlots[noteID].active.store(false, ordering: .relaxed)
        }
        playheadLock.unlock()
    }

    private var requestedVoiceMode: AuditionVoiceMode {
        AuditionVoiceMode(realtimeStorageValue: requestedVoiceModeValue.load(ordering: .relaxed))
    }

    private func resetRenderState() {
        clearAllRenderVoices()
        clearAllRenderHeldNotes()
        renderVoiceAllocation = AuditionVoiceAllocation(mode: requestedVoiceMode)
        renderMasterGainRamp = MasterGainRamp(requestedMasterGain.load(ordering: .relaxed))
        renderRandomizer = InstrumentVarianceRandomizer(seed: 0x4175_6469_7469_6f6e)
        refreshArpeggio()
    }
}

private enum AuditionCommand {
    case setMasterGain(Double)
    case setVoiceMode(AuditionVoiceMode)
    case noteOn(noteID: Int, heldNote: HeldAuditionNote)
    case noteOff(noteID: Int)
    case setArpeggioTickFrames(Double)
    case resetAll
    case updateInstrument(Instrument, matching: UUID)
}

/// Audio-thread state for arpeggio mode: while two or more notes are held,
/// the single ringing voice cycles
/// root → x → y per song tick, mirroring the `0xy` pattern effect.
private struct AuditionArpeggioState {
    /// The classic 20 ms tick (tempo 125) until the app pushes the song's.
    static let defaultTickSeconds = 0.02

    var framesPerTick: Double
    var frameCounter = 0.0
    var step = 0
    var chordToneCount = 0
    var baseMidiNote = 0
    var offsetX = 0.0
    var offsetY = 0.0
}

private extension AuditionVoiceMode {
    var realtimeStorageValue: Int {
        switch self {
            case .polyphonic: 0
            case .monophonic: 1
            case .arpeggio: 2
        }
    }

    init(realtimeStorageValue: Int) {
        self = switch realtimeStorageValue {
            case 1: .monophonic
            case 2: .arpeggio
            default: .polyphonic
        }
    }
}

private struct AuditionTelemetryBinding {
    var instrumentID: UUID
    var generation: UInt64
}

private final class AuditionVoiceTelemetrySlot: @unchecked Sendable {
    let generation = Atomic<UInt64>(0)
    let active = Atomic<Bool>(false)
    let progress = Atomic<Double>(0)
    /// Tears against `progress` by at most one render block — harmless for a
    /// 60 fps playhead, so no attempt at atomically pairing the two.
    let inAttack = Atomic<Bool>(false)

    var playhead: AuditionPlayhead {
        AuditionPlayhead(
            segment: inAttack.load(ordering: .relaxed) ? .attack : .body,
            progress: progress.load(ordering: .relaxed)
        )
    }
}

struct AuditionVoiceAllocation: Equatable, Sendable {
    private(set) var mode: AuditionVoiceMode
    private(set) var heldNoteIDs: [Int]

    init(mode: AuditionVoiceMode = .polyphonic, heldNoteIDs: [Int] = []) {
        self.mode = mode
        var reservedNoteIDs = heldNoteIDs
        reservedNoteIDs.reserveCapacity(AuditionVoiceID.capacity)
        self.heldNoteIDs = reservedNoteIDs
    }

    var activeNoteIDs: [Int] {
        switch mode {
            case .monophonic, .arpeggio: Array(heldNoteIDs.suffix(1))
            case .polyphonic: heldNoteIDs
        }
    }

    func isActive(_ noteID: Int) -> Bool {
        switch mode {
            case .monophonic, .arpeggio: heldNoteIDs.last == noteID
            case .polyphonic: heldNoteIDs.contains(noteID)
        }
    }

    mutating func setMode(_ mode: AuditionVoiceMode) {
        self.mode = mode
    }

    mutating func noteOn(_ noteID: Int) {
        heldNoteIDs.removeAll { $0 == noteID }
        heldNoteIDs.append(noteID)
    }

    mutating func noteOff(_ noteID: Int) {
        heldNoteIDs.removeAll { $0 == noteID }
    }

    mutating func removeAll() {
        heldNoteIDs.removeAll(keepingCapacity: true)
    }
}

private enum AuditionLevel {
    case velocity(UInt8)
    case trackerVolume(UInt8)
}

private struct HeldAuditionNote {
    var note: Note
    var instrument: Instrument
    var level: AuditionLevel
    var mode: InstrumentAuditionEngine.PlaybackMode
    var effectOffsetFrames: Double?
    var telemetryGeneration: UInt64
}

private extension Instrument {
    func oneShotMaximumElapsedFrames(sampleRate: Double) -> Double? {
        switch self {
            case .sample, .sid:
                return nil
            case let .wavetable(wavetable):
                let envelope = wavetable.synthProgram.amplitudeEnvelope
                let heldDuration = envelope.isEnabled
                    ? max(0.85, envelope.attack + envelope.decay)
                    : 0.85
                let attackDuration: Double
                if let attack = wavetable.attack, attack.metadata.sampleRate > 0 {
                    let targetNote = Double(Note(.c, octave: 4).midiNote) + wavetable.tuningSemitones
                    let semitones = targetNote
                        - Double(attack.rootNote.midiNote)
                        + (Double(attack.fineTuneCents) / 100)
                    let sourceIncrement = attack.metadata.sampleRate / max(1, sampleRate)
                        * pow(2, semitones / 12)
                    attackDuration = Double(attack.activeFrameRange.count) / max(0.000_001, sourceIncrement)
                } else {
                    attackDuration = 0
                }
                return attackDuration + (sampleRate * heldDuration)
        }
    }

}

private struct AuditionVoice {
    static let minimumAudibleSampleFrames = 64.0

    var note: Note
    var instrument: Instrument {
        didSet {
            switch instrument {
                case let .sample(sample):
                    preparedSample = PreparedSampleVoice(sample)
                    preparedWavetable = nil
                case let .wavetable(wavetable):
                    preparedSample = nil
                    preparedWavetable = PreparedWavetableVoice(wavetable)
                case .sid:
                    preparedSample = nil
                    preparedWavetable = nil
            }
            wavetableState.cachedBodyTick = Int.min
            wavetableState.cachedTargetNote = .nan
            cachedSampleArpeggioSemitones = .nan
        }
    }
    private var preparedSample: PreparedSampleVoice?
    private var preparedWavetable: PreparedWavetableVoice?
    var volume: Double
    var appliesSampleDefaultVolume: Bool
    var mode: InstrumentAuditionEngine.PlaybackMode
    var maximumElapsedFrames: Double?
    var phase: Double {
        didSet { wavetableState.phase = phase }
    }
    var elapsedFrames: Double {
        didSet { wavetableState.elapsedFrames = elapsedFrames }
    }
    var pitchVarianceCents: Double
    var wavetableBankStartOffsetFrames: Double {
        didSet { wavetableState.bankStartOffsetFrames = wavetableBankStartOffsetFrames }
    }
    var wavetableFrameScanPhaseOffsetCycles: Double {
        didSet { wavetableState.frameScanPhaseOffsetCycles = wavetableFrameScanPhaseOffsetCycles }
    }
    var releaseElapsedFrames: Double? {
        get { wavetableState.releaseElapsedFrames }
        set { wavetableState.releaseElapsedFrames = newValue }
    }
    var releaseStartEnvelopeLevel: Double {
        get { wavetableState.releaseStartEnvelopeLevel }
        set { wavetableState.releaseStartEnvelopeLevel = newValue }
    }
    var isFinished: Bool {
        get { wavetableState.isFinished }
        set { wavetableState.isFinished = newValue }
    }
    var finishSampleAfterMinimumAttack = false
    var activeChipFrameIndex: Int? {
        get { wavetableState.activeChipFrameIndex }
        set { wavetableState.activeChipFrameIndex = newValue }
    }
    var telemetryGeneration: UInt64
    private var wavetableState: WavetableSynthRenderState
    private var cachedSampleArpeggioSemitones: Double = .nan
    private var cachedSampleRate: Double = .nan
    private var cachedSamplePhaseIncrement: Double = 0

    init(
        note: Note,
        instrument: Instrument,
        volume: Double,
        appliesSampleDefaultVolume: Bool,
        mode: InstrumentAuditionEngine.PlaybackMode,
        maximumElapsedFrames: Double?,
        phase: Double = 0,
        elapsedFrames: Double = 0,
        pitchVarianceCents: Double = 0,
        wavetableBankStartOffsetFrames: Double = 0,
        wavetableFrameScanPhaseOffsetCycles: Double = 0,
        telemetryGeneration: UInt64
    ) {
        self.note = note
        self.instrument = instrument
        switch instrument {
            case let .sample(sample):
                self.preparedSample = PreparedSampleVoice(sample)
                self.preparedWavetable = nil
            case let .wavetable(wavetable):
                self.preparedSample = nil
                self.preparedWavetable = PreparedWavetableVoice(wavetable)
            case .sid:
                self.preparedSample = nil
                self.preparedWavetable = nil
        }
        self.volume = volume
        self.appliesSampleDefaultVolume = appliesSampleDefaultVolume
        self.mode = mode
        self.maximumElapsedFrames = maximumElapsedFrames
        self.phase = phase
        self.elapsedFrames = elapsedFrames
        self.pitchVarianceCents = pitchVarianceCents
        self.wavetableBankStartOffsetFrames = wavetableBankStartOffsetFrames
        self.wavetableFrameScanPhaseOffsetCycles = wavetableFrameScanPhaseOffsetCycles
        self.telemetryGeneration = telemetryGeneration
        self.wavetableState = WavetableSynthRenderState(
            phase: phase,
            elapsedFrames: elapsedFrames,
            bankStartOffsetFrames: wavetableBankStartOffsetFrames,
            frameScanPhaseOffsetCycles: wavetableFrameScanPhaseOffsetCycles
        )
    }

    mutating func beginRelease(sampleRate: Double) -> Bool {
        guard let preparedWavetable else { return false }
        WavetableSynthRuntime.beginRelease(wavetable: preparedWavetable.wavetable, state: &wavetableState, sampleRate: sampleRate)
        phase = wavetableState.phase
        elapsedFrames = wavetableState.elapsedFrames
        return true
    }

    mutating func render(sampleRate: Double, arpeggioSemitones: Double = 0) -> Float {
        if let preparedWavetable {
            return render(preparedWavetable: preparedWavetable, sampleRate: sampleRate, arpeggioSemitones: arpeggioSemitones)
        }
        if let preparedSample {
            return render(sample: preparedSample.sample, sampleRate: sampleRate, arpeggioSemitones: arpeggioSemitones)
        }
        return 0
    }

    func playhead(sampleRate: Double) -> AuditionPlayhead {
        if let preparedSample {
            let sample = preparedSample.sample
            guard sample.frames.count > 1 else { return AuditionPlayhead(segment: .body, progress: 0) }
            return AuditionPlayhead(segment: .body, progress: phase / Double(sample.frames.count - 1))
        }
        if let preparedWavetable {
            return WavetableSynthRuntime.playheadTelemetry(
                wavetable: preparedWavetable.wavetable,
                midiNote: note.midiNote,
                phase: phase,
                elapsedFrames: elapsedFrames,
                activeChipFrameIndex: activeChipFrameIndex,
                sampleRate: sampleRate,
                semitoneOffset: pitchVarianceCents / 100.0
            )
        }
        return AuditionPlayhead(segment: .body, progress: 0)
    }

    private mutating func render(sample: borrowing SampleInstrument, sampleRate: Double, arpeggioSemitones: Double) -> Float {
        guard !sample.frames.isEmpty else {
            isFinished = true
            return 0
        }

        if mode == .sustained {
            wrapSamplePhaseIfNeeded(sample)
        }
        guard phase >= 0, phase < Double(sample.effectiveEndFrame) else {
            isFinished = true
            return 0
        }

        let defaultVolumeScale = appliesSampleDefaultVolume ? Double(sample.defaultVolume) / 64.0 : 1
        let output = interpolatedFrame(in: sample) * Float(volume * defaultVolumeScale * sample.outputLevel)
        if arpeggioSemitones != cachedSampleArpeggioSemitones || sampleRate != cachedSampleRate {
            let sourceRate = sample.source?.kind == .importedXM ? 8_363.0 : sample.metadata.sampleRate
            let tunedSemitones = Double(note.midiNote - sample.rootNote.midiNote)
                + (Double(sample.finetune) / 128.0)
                + (Double(sample.fineTuneCents) / 100.0)
                + (pitchVarianceCents / 100.0)
                + arpeggioSemitones
            let pitchRatio = pow(2.0, tunedSemitones / 12.0)
            cachedSampleArpeggioSemitones = arpeggioSemitones
            cachedSampleRate = sampleRate
            cachedSamplePhaseIncrement = pitchRatio * sourceRate / sampleRate
        }
        phase += cachedSamplePhaseIncrement
        elapsedFrames += 1
        if mode == .sustained {
            wrapSamplePhaseIfNeeded(sample)
        }

        let hasLoop = sample.loop != nil
        if finishSampleAfterMinimumAttack, elapsedFrames >= Self.minimumAudibleSampleFrames {
            isFinished = true
        } else if mode == .oneShot, let maximumElapsedFrames, elapsedFrames >= maximumElapsedFrames {
            isFinished = true
        } else if (mode == .oneShot || !hasLoop), phase >= Double(sample.frames.count) {
            isFinished = true
        }

        return output
    }

    private func interpolatedFrame(in sample: borrowing SampleInstrument) -> Float {
        let lowerIndex = Int(phase)
        guard sample.frames.indices.contains(lowerIndex) else { return 0 }
        let fraction = Float(phase - Double(lowerIndex))
        let upperIndex = sample.playbackInterpolationUpperFrame(after: lowerIndex)
        let lower = sample.frames[lowerIndex]
        let upper = sample.frames[upperIndex]
        return lower + ((upper - lower) * fraction)
    }

    private mutating func wrapSamplePhaseIfNeeded(_ sample: borrowing SampleInstrument) {
        guard let loop = sample.loop else { return }
        let start = Double(min(max(0, loop.startFrame), max(0, sample.frames.count - 1)))
        let end = Double(min(max(loop.endFrame, loop.startFrame), sample.effectiveEndFrame))
        guard end > start else { return }
        guard phase >= end else { return }

        let loopLength = end - start
        phase = start + (phase - start).truncatingRemainder(dividingBy: loopLength)
    }

    private mutating func render(preparedWavetable: PreparedWavetableVoice, sampleRate: Double, arpeggioSemitones: Double) -> Float {
        guard !preparedWavetable.wavetable.frames.isEmpty, preparedWavetable.wavetable.frameSize > 0 else {
            isFinished = true
            return 0
        }

        let value = WavetableSynthRuntime.render(
            wavetable: preparedWavetable.wavetable,
            macro: preparedWavetable.projection.chipMacro,
            midiNote: note.midiNote,
            state: &wavetableState,
            sampleRate: sampleRate,
            volume: volume,
            semitoneOffset: (pitchVarianceCents / 100.0) + arpeggioSemitones
        )
        if mode == .oneShot,
           let maximumElapsedFrames,
           wavetableState.elapsedFrames >= maximumElapsedFrames,
           wavetableState.releaseElapsedFrames == nil
        {
            WavetableSynthRuntime.beginRelease(wavetable: preparedWavetable.wavetable, state: &wavetableState, sampleRate: sampleRate)
        }
        phase = wavetableState.phase
        elapsedFrames = wavetableState.elapsedFrames
        return value
    }
}
