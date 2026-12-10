import AVFoundation
import Foundation
import PaulincheCore
import Synchronization

/// Plays SID instruments from the keyboard through the kernel and chip
/// emulation a SID song plays through, so an auditioned note sounds as it
/// will in the song. It runs a chip of its own: its three voices never take
/// one from a playing song.
public final class SIDAuditionEngine: @unchecked Sendable {
    private enum Event {
        case cell(SIDCompiledProgram.Cell, voice: Int)
        case releaseAll
    }

    private typealias Renderer = SIDAuditionRenderer<ResidfpChip>

    private static var eventCapacity: Int { 64 }
    /// Programs kept alive on the control side so the audio thread never
    /// frees one when it swaps to a newer program.
    private static var retainedProgramCount: Int { 4 }

    private let host: AudioEngineHost
    private let sampleRate: Double
    private let setupLock = NSLock()
    /// Guards the control state and the hand-over slots. The audio thread
    /// only ever tries it and catches up one cycle later if it is taken.
    private let controlLock = NSLock()
    private let acceptsRenderCallbacks = Atomic<Bool>(false)
    private let renderCallbacksInFlight = Atomic<Int>(0)
    private let waveformCapture = WaveformCaptureBuffer()
    private var sourceNode: AVAudioSourceNode?

    // Control side, under `controlLock`.
    private var compiledInstruments: [Instrument] = []
    private var compiledSettings: SIDSongSettings?
    private var program: SIDCompiledProgram?
    private var chipModel: SIDChipModel?
    private var allocator = SIDAuditionVoiceAllocator()
    private var retainedPrograms: [SIDCompiledProgram] = []
    private var pendingRenderer: Renderer?
    /// The renderer the audio thread replaced, parked here so its chip is
    /// freed on a control thread.
    private var retiredRenderer: Renderer?
    private var pendingProgram: SIDCompiledProgram?
    private var pendingEvents: [Event] = []
    private var pendingMasterGain: Float?

    // Audio-thread-owned state.
    private var renderer: Renderer?
    private var masterGain: Float

    private let manualRenderingForTesting: Bool

    public convenience init(
        host: AudioEngineHost,
        sampleRate: Double = 44_100,
        masterGain: Double = RealtimePlaybackEngine.defaultMasterGain
    ) {
        self.init(host: host, sampleRate: sampleRate, masterGain: masterGain, manualRenderingForTesting: false)
    }

    init(host: AudioEngineHost, sampleRate: Double, masterGain: Double, manualRenderingForTesting: Bool) {
        self.host = host
        self.sampleRate = sampleRate
        self.masterGain = Float(masterGain)
        self.manualRenderingForTesting = manualRenderingForTesting
        pendingEvents.reserveCapacity(Self.eventCapacity)
    }

    deinit {
        stop()
    }

    // MARK: Control

    /// Makes the audition play `song`'s instruments and chip settings.
    /// Compiles and, for a new chip model, builds a chip: cheap, but not for
    /// an audio thread. Held notes carry over an instrument edit and follow
    /// it; a chip model change starts from silence.
    public func updateSong(_ song: PaulincheSong) {
        guard song.soundTarget == .commodoreSID else { return }
        controlLock.lock()
        let isCurrent = compiledSettings == song.sidSettings && compiledInstruments == song.instruments
        let playingModel = chipModel
        let retired = retiredRenderer.take()
        controlLock.unlock()
        _ = consume retired
        guard !isCurrent else { return }

        guard let program = SIDProgramCompiler.compileAudition(song: song).program else { return }
        var renderer: Renderer?
        if playingModel != program.chipModel {
            guard let chip = ResidfpChip(model: program.chipModel, profile: program.profile, sampleRate: sampleRate) else {
                return
            }
            renderer = Renderer(program: program, chip: chip, sampleRate: sampleRate)
        }

        controlLock.lock()
        compiledInstruments = song.instruments
        compiledSettings = song.sidSettings
        self.program = program
        retainedPrograms.append(program)
        if retainedPrograms.count > Self.retainedProgramCount {
            retainedPrograms.removeFirst()
        }
        if let renderer {
            chipModel = program.chipModel
            let superseded = pendingRenderer.take()
            pendingRenderer = renderer
            pendingProgram = nil
            allocator.reset()
            controlLock.unlock()
            _ = consume superseded
        } else {
            pendingProgram = program
            controlLock.unlock()
        }
    }

    /// Starts a note. `instrumentIndex` counts the song's instruments;
    /// `noteID` names the note for `noteOff`. Returns false when the
    /// instrument is not a SID instrument of the song last passed to
    /// `updateSong`.
    @discardableResult
    public func noteOn(midiNote: Int, instrumentIndex: Int, noteID: Int) -> Bool {
        prepareIfNeeded()
        controlLock.lock()
        defer { controlLock.unlock() }
        guard let program,
              let tableIndex = program.instruments.firstIndex(where: { $0.sourceInstrumentIndex == instrumentIndex }),
              (0...program.frequencyTable.maximumMIDINote).contains(midiNote),
              pendingEvents.count < Self.eventCapacity
        else { return false }
        let voice = allocator.voice(startingNote: noteID)
        pendingEvents.append(.cell(.hostNote(midiNote: midiNote, tableIndex: tableIndex), voice: voice))
        return true
    }

    public func noteOff(noteID: Int) {
        controlLock.lock()
        defer { controlLock.unlock() }
        guard let voice = allocator.voice(endingNote: noteID), pendingEvents.count < Self.eventCapacity else { return }
        pendingEvents.append(.cell(.hostRelease, voice: voice))
    }

    /// Releases every note; the engine stays attached and idles.
    public func reset() {
        controlLock.lock()
        allocator.reset()
        pendingEvents.removeAll(keepingCapacity: true)
        pendingEvents.append(.releaseAll)
        controlLock.unlock()
    }

    public func setMasterGain(_ value: Double) {
        controlLock.lock()
        pendingMasterGain = Float(RealtimePlaybackEngine.clampedMasterGain(value))
        controlLock.unlock()
    }

    /// The most recent `frameCount` stereo frames of this engine's output as
    /// interleaved `[left, right, ...]`.
    public func consumeWaveformSnapshot(frameCount: Int) -> [Float] {
        waveformCapture.snapshot(frameCount: frameCount)
    }

    /// Installs the source node off the hot path, so the first note does not
    /// pay for it. Idempotent.
    public func prewarm() {
        prepareIfNeeded()
    }

    public func stop() {
        setupLock.lock()
        acceptsRenderCallbacks.store(false, ordering: .releasing)
        if let sourceNode {
            host.detach(sourceNode)
        }
        while renderCallbacksInFlight.load(ordering: .acquiring) != 0 {
            sched_yield()
        }
        sourceNode = nil
        setupLock.unlock()
        waveformCapture.reset()
    }

    private func prepareIfNeeded() {
        guard !manualRenderingForTesting else { return }
        setupLock.lock()
        defer { setupLock.unlock() }
        guard sourceNode == nil else {
            if !host.isRunning { try? host.ensureRunning() }
            return
        }
        let format = AVAudioFormat(standardFormatWithSampleRate: sampleRate, channels: 2)!
        // Unretained on purpose. A retain for the length of the call could be
        // the last one when the owner lets go meanwhile, and the engine would
        // then be torn down on the audio thread, where detaching the node
        // waits for that very thread. `stop()` in deinit keeps the object
        // alive until no render call is in flight.
        let node = AVAudioSourceNode(format: format) { [unowned(unsafe) self] _, _, frameCount, audioBufferList -> OSStatus in
            renderCycle(frameCount: frameCount, audioBufferList: audioBufferList)
            return noErr
        }
        sourceNode = node
        host.attach(node, format: format)
        acceptsRenderCallbacks.store(true, ordering: .releasing)
        try? host.ensureRunning()
    }

    // MARK: Audio thread

    private func renderCycle(frameCount: AVAudioFrameCount, audioBufferList: UnsafeMutablePointer<AudioBufferList>) {
        renderCallbacksInFlight.add(1, ordering: .acquiringAndReleasing)
        defer {
            renderCallbacksInFlight.subtract(1, ordering: .acquiringAndReleasing)
        }
        let buffers = UnsafeMutableAudioBufferListPointer(audioBufferList)
        guard acceptsRenderCallbacks.load(ordering: .acquiring) else {
            Self.silence(buffers)
            return
        }
        takePendingState()
        // Taken out and put back, so the per-sample loop works on a local
        // value and its buffers are never shared with the stored property.
        guard var active = renderer.take() else {
            Self.silence(buffers)
            return
        }
        defer { renderer = active }
        guard !active.isIdle else {
            waveformCapture.resetIfActiveFromAudioThread()
            Self.silence(buffers)
            return
        }

        let capturesWaveform = waveformCapture.beginCapture()
        defer {
            if capturesWaveform {
                waveformCapture.endCapture()
            }
        }
        let gain = SIDSongRenderer<ResidfpChip>.outputScale * masterGain
        for frame in 0..<Int(frameCount) {
            let output = RealtimePlaybackEngine.softClip(active.nextSample() * gain)
            if capturesWaveform {
                waveformCapture.write(left: output, right: output)
            }
            for buffer in buffers {
                guard let data = buffer.mData else { continue }
                let channels = max(1, Int(buffer.mNumberChannels))
                let out = data.assumingMemoryBound(to: Float.self)
                for channel in 0..<channels {
                    out[frame * channels + channel] = output
                }
            }
        }
    }

    private func takePendingState() {
        guard controlLock.try() else { return }
        defer { controlLock.unlock() }
        if let gain = pendingMasterGain {
            masterGain = gain
            pendingMasterGain = nil
        }
        // Waits a cycle if the control side has not collected the last
        // retired renderer yet; freeing one here would free a chip.
        if pendingRenderer != nil, retiredRenderer == nil {
            retiredRenderer = renderer.take()
            renderer = pendingRenderer.take()
        }
        if let program = pendingProgram.take() {
            renderer?.replaceProgram(program)
        }
        for index in pendingEvents.indices {
            switch pendingEvents[index] {
                case let .cell(cell, voice):
                    renderer?.play(cell, onVoice: voice)
                case .releaseAll:
                    renderer?.releaseAll()
            }
        }
        pendingEvents.removeAll(keepingCapacity: true)
    }

    private static func silence(_ buffers: UnsafeMutableAudioBufferListPointer) {
        for buffer in buffers {
            guard let data = buffer.mData else { continue }
            memset(data, 0, Int(buffer.mDataByteSize))
        }
    }

    // MARK: Tests

    /// Runs the audio-thread path without audio hardware.
    func renderForTesting(frameCount: Int) -> [Float] {
        takePendingState()
        guard var active = renderer.take() else { return [Float](repeating: 0, count: frameCount) }
        defer { renderer = active }
        let gain = SIDSongRenderer<ResidfpChip>.outputScale * masterGain
        return (0..<frameCount).map { _ in RealtimePlaybackEngine.softClip(active.nextSample() * gain) }
    }

    var isIdleForTesting: Bool {
        renderer?.isIdle ?? true
    }
}
