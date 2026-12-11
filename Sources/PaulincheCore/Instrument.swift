import Foundation

public enum Instrument: Codable, Equatable, Identifiable, Sendable {
    case sample(SampleInstrument)
    case wavetable(WavetableInstrument)
    /// A chip-voice instrument of a SID song. It never occurs in an OCS song.
    case sid(SIDInstrument)

    public var id: UUID {
        switch self {
            case let .sample(instrument): instrument.id
            case let .wavetable(instrument): instrument.id
            case let .sid(instrument): instrument.id
        }
    }

    public var name: String {
        switch self {
            case let .sample(instrument): instrument.name
            case let .wavetable(instrument): instrument.name
            case let .sid(instrument): instrument.name
        }
    }

    public var color: InstrumentColor? {
        get {
            switch self {
                case let .sample(instrument): instrument.color
                case let .wavetable(instrument): instrument.color
                case let .sid(instrument): instrument.color
            }
        }
        set {
            switch self {
                case var .sample(instrument):
                    instrument.color = newValue
                    self = .sample(instrument)
                case var .wavetable(instrument):
                    instrument.color = newValue
                    self = .wavetable(instrument)
                case var .sid(instrument):
                    instrument.color = newValue
                    self = .sid(instrument)
            }
        }
    }

    public func resolvedColor(at index: Int) -> InstrumentColor {
        color ?? .fallback(forInstrumentIndex: index)
    }

    /// Canonical note for instrument-selection and drum-kit audition. Samples
    /// use their configured playback reference; wavetables have no stored root
    /// note and therefore use middle C.
    public var auditionRootNote: Note {
        switch self {
            case let .sample(instrument): instrument.rootNote
            case .wavetable, .sid: Note(.c, octave: 4)
        }
    }

    public var isVisibleInInstrumentList: Bool {
        switch self {
            case let .sample(sample):
                !sample.frames.isEmpty || sample.source?.kind == .created
            case .wavetable, .sid:
                true
        }
    }

    /// A copy with a fresh identity and a `copy`-suffixed name, for the Duplicate action.
    public func duplicated() -> Instrument {
        switch self {
            case var .sample(instrument):
                instrument.id = UUID()
                instrument.name = Self.duplicatedName(instrument.name)
                return .sample(instrument)
            case var .wavetable(instrument):
                instrument.id = UUID()
                instrument.name = Self.duplicatedName(instrument.name)
                return .wavetable(instrument)
            case var .sid(instrument):
                instrument.id = UUID()
                instrument.name = Self.duplicatedName(instrument.name)
                return .sid(instrument)
        }
    }

    private static func duplicatedName(_ name: String) -> String {
        name.isEmpty ? "copy" : "\(name) copy"
    }
}

public struct SampleInstrument: Codable, Equatable, Identifiable, Sendable {
    public var id: UUID
    public var name: String
    public var color: InstrumentColor?
    public var metadata: SampleMetadata
    public private(set) var frames: [Float]
    /// Precomputed waveform envelope, kept in lock-step with `frames`. See
    /// `WaveformSummary`; mutate frames through `replaceFrames(_:)` to keep it fresh.
    public private(set) var waveformSummary: WaveformSummary
    public var source: SampleSource?
    public var defaultVolume: UInt8
    public var finetune: Int
    public var rootNote: Note
    public var fineTuneCents: Int
    public var outputLevel: Double
    public var startOffsetFrame: Int
    /// Region end (exclusive); nil means the natural sample end. Together with
    /// `startOffsetFrame` this bounds both playback and a destructive trim, so
    /// what auditions is exactly what a trim would keep.
    public var endFrame: Int?
    public var loop: SampleLoop?
    public var volumeEnvelope: SampleVolumeEnvelope?
    /// PCM encodes D418 levels as -1...1. Only the SID packer interprets this hint.
    public var preservesSIDVolume: Bool
    public var variance: InstrumentVariance

    public init(
        id: UUID = UUID(),
        name: String,
        color: InstrumentColor? = nil,
        metadata: SampleMetadata,
        frames: [Float] = [],
        source: SampleSource? = nil,
        defaultVolume: UInt8 = 64,
        finetune: Int = 0,
        rootNote: Note = Note(.c, octave: 4),
        fineTuneCents: Int = 0,
        outputLevel: Double = 1.0,
        startOffsetFrame: Int = 0,
        endFrame: Int? = nil,
        loop: SampleLoop? = nil,
        volumeEnvelope: SampleVolumeEnvelope? = nil,
        variance: InstrumentVariance = InstrumentVariance(),
        waveformSummary: WaveformSummary? = nil,
        preservesSIDVolume: Bool = false
    ) {
        self.id = id
        self.name = name
        self.color = color
        self.metadata = metadata
        // A whole rendered tune is tens of megabytes a side and already in
        // range; copying it only to clamp it would double that memory.
        var clampedFrames = frames
        for index in clampedFrames.indices {
            let value = clampedFrames[index]
            let clamped = min(1, max(-1, value))
            guard clamped != value else { continue }
            clampedFrames[index] = clamped
        }
        self.frames = clampedFrames
        // Reuse a persisted summary only when it still matches the frames, so
        // stale or absent summaries (older projects, edited files) self-heal.
        if let waveformSummary, waveformSummary.frameCount == clampedFrames.count {
            self.waveformSummary = waveformSummary
        } else {
            self.waveformSummary = WaveformSummary(frames: clampedFrames)
        }
        self.preservesSIDVolume = preservesSIDVolume
        self.source = source
        self.defaultVolume = min(defaultVolume, 64)
        self.finetune = max(-128, min(127, finetune))
        self.rootNote = rootNote
        self.fineTuneCents = max(-100, min(100, fineTuneCents))
        self.outputLevel = min(1, max(0, outputLevel))
        self.startOffsetFrame = min(max(0, startOffsetFrame), max(0, self.frames.count - 1))
        self.endFrame = Self.sanitizedEndFrame(endFrame, startOffsetFrame: self.startOffsetFrame, frameCount: self.frames.count)
        self.loop = loop
        self.volumeEnvelope = volumeEnvelope
        self.variance = variance
    }

    private enum CodingKeys: String, CodingKey {
        case id
        case name
        case color
        case metadata
        case frames
        case source
        case defaultVolume
        case finetune
        case rootNote
        case fineTuneCents
        case outputLevel
        case startOffsetFrame
        case endFrame
        case loop
        case volumeEnvelope
        case variance
        case waveformSummary
        case preservesSIDVolume
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            id: try container.decode(UUID.self, forKey: .id),
            name: try container.decode(String.self, forKey: .name),
            color: try container.decodeIfPresent(InstrumentColor.self, forKey: .color),
            metadata: try container.decode(SampleMetadata.self, forKey: .metadata),
            frames: try container.decode([Float].self, forKey: .frames),
            source: try container.decodeIfPresent(SampleSource.self, forKey: .source),
            defaultVolume: try container.decodeIfPresent(UInt8.self, forKey: .defaultVolume) ?? 64,
            finetune: try container.decodeIfPresent(Int.self, forKey: .finetune) ?? 0,
            rootNote: try container.decodeIfPresent(Note.self, forKey: .rootNote) ?? Note(.c, octave: 4),
            fineTuneCents: try container.decodeIfPresent(Int.self, forKey: .fineTuneCents) ?? 0,
            outputLevel: try container.decodeIfPresent(Double.self, forKey: .outputLevel) ?? 1.0,
            startOffsetFrame: try container.decodeIfPresent(Int.self, forKey: .startOffsetFrame) ?? 0,
            endFrame: try container.decodeIfPresent(Int.self, forKey: .endFrame),
            loop: try container.decodeIfPresent(SampleLoop.self, forKey: .loop),
            volumeEnvelope: try container.decodeIfPresent(SampleVolumeEnvelope.self, forKey: .volumeEnvelope),
            variance: try container.decodeIfPresent(InstrumentVariance.self, forKey: .variance) ?? InstrumentVariance(),
            waveformSummary: try container.decodeIfPresent(WaveformSummary.self, forKey: .waveformSummary),
            preservesSIDVolume: try container.decodeIfPresent(Bool.self, forKey: .preservesSIDVolume) ?? false
        )
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encode(name, forKey: .name)
        try container.encodeIfPresent(color, forKey: .color)
        try container.encode(metadata, forKey: .metadata)
        try container.encode(frames, forKey: .frames)
        try container.encodeIfPresent(source, forKey: .source)
        try container.encode(defaultVolume, forKey: .defaultVolume)
        try container.encode(finetune, forKey: .finetune)
        try container.encode(rootNote, forKey: .rootNote)
        try container.encode(fineTuneCents, forKey: .fineTuneCents)
        try container.encode(outputLevel, forKey: .outputLevel)
        try container.encode(startOffsetFrame, forKey: .startOffsetFrame)
        try container.encodeIfPresent(endFrame, forKey: .endFrame)
        try container.encodeIfPresent(loop, forKey: .loop)
        try container.encodeIfPresent(volumeEnvelope, forKey: .volumeEnvelope)
        try container.encode(variance, forKey: .variance)
        try container.encode(waveformSummary, forKey: .waveformSummary)
        if preservesSIDVolume { try container.encode(true, forKey: .preservesSIDVolume) }
    }

    public var clampedStartOffsetFrame: Int {
        min(max(0, startOffsetFrame), max(0, frames.count - 1))
    }

    /// Region end (exclusive) with the nil-means-natural-end default resolved.
    public var effectiveEndFrame: Int {
        Self.sanitizedEndFrame(endFrame, startOffsetFrame: clampedStartOffsetFrame, frameCount: frames.count) ?? frames.count
    }

    /// The frames that actually play — and that a trim would keep.
    public var activeFrameRange: Range<Int> {
        let start = min(clampedStartOffsetFrame, effectiveEndFrame)
        return start..<effectiveEndFrame
    }

    /// Resolves the interpolation neighbour for sample playback. An active
    /// loop wraps at its own exclusive end, not at the physical end of the
    /// frame buffer, so trailing material cannot leak into the loop seam.
    public func playbackInterpolationUpperFrame(after lowerFrame: Int) -> Int {
        guard frames.indices.contains(lowerFrame) else { return lowerFrame }
        if let loop {
            let loopStart = min(max(0, loop.startFrame), max(0, frames.count - 1))
            let loopEnd = min(max(loopStart + 1, loop.endFrame), effectiveEndFrame)
            if loopEnd > loopStart, lowerFrame == loopEnd - 1 {
                return loopStart
            }
        }
        return frames.indices.contains(lowerFrame + 1) ? lowerFrame + 1 : lowerFrame
    }

    /// Set the region end from UI or hardware: values at or past the natural
    /// end (or nil) clear it, everything else clamps into (start, frameCount).
    public mutating func setRegionEnd(_ frame: Int?) {
        endFrame = Self.sanitizedEndFrame(frame, startOffsetFrame: clampedStartOffsetFrame, frameCount: frames.count)
    }

    /// The only supported way to change the sample data: keeps `frames`,
    /// `waveformSummary`, and the clamped region consistent.
    public mutating func replaceFrames(_ newFrames: [Float]) {
        let clampedFrames = newFrames.map { min(1, max(-1, $0)) }
        frames = clampedFrames
        waveformSummary = WaveformSummary(frames: clampedFrames)
        startOffsetFrame = min(max(0, startOffsetFrame), max(0, clampedFrames.count - 1))
        endFrame = Self.sanitizedEndFrame(endFrame, startOffsetFrame: startOffsetFrame, frameCount: clampedFrames.count)
    }

    /// Replaces the audio with a resampled rendition at `sampleRate` and
    /// scales region, loop, and start-offset-variance markers by the same
    /// ratio, so a musician's edits survive the rate change instead of being
    /// reset. The caller provides the already-converted frames.
    public mutating func applyResampledFrames(_ newFrames: [Float], sampleRate: Double) {
        let previousRate = metadata.sampleRate
        let ratio = previousRate > 0 ? sampleRate / previousRate : 1
        func scaled(_ frame: Int) -> Int {
            min(max(0, Int((Double(frame) * ratio).rounded())), max(0, newFrames.count - 1))
        }
        let scaledStart = scaled(startOffsetFrame)
        let scaledEnd = endFrame.map { min(newFrames.count, max(scaledStart + 1, Int((Double($0) * ratio).rounded()))) }
        let scaledLoop = loop.map { existing in
            SampleLoop(
                startFrame: scaled(existing.startFrame),
                endFrame: min(newFrames.count, Int((Double(existing.endFrame) * ratio).rounded()))
            )
        }
        startOffsetFrame = scaledStart
        endFrame = scaledEnd
        loop = scaledLoop
        variance.startOffsetFrames = Int((Double(variance.startOffsetFrames) * ratio).rounded())
        replaceFrames(newFrames)
        metadata = SampleMetadata(frameCount: newFrames.count, sampleRate: sampleRate, channelCount: 1)
    }

    /// Scales the complete sample so its absolute peak is exactly full scale.
    /// Any DC offset is removed first — an offset steals headroom, so centering
    /// lets the peak scaling gain more. Region and loop metadata are
    /// intentionally untouched.
    @discardableResult
    public mutating func normalizeFramePeak() -> Bool {
        guard !frames.isEmpty else { return false }
        let offset = Float(frames.reduce(Double.zero) { $0 + Double($1) } / Double(frames.count))
        let centered = abs(offset) > .ulpOfOne ? frames.map { $0 - offset } : frames
        let peak = centered.reduce(Float.zero) { max($0, abs($1)) }
        guard peak > .ulpOfOne else { return false }
        guard abs(offset) > .ulpOfOne || abs(peak - 1) > .ulpOfOne else { return false }
        replaceFrames(centered.map { $0 / peak })
        return true
    }

    /// Reverses the complete sample, then mirrors region and loop markers so
    /// the same audible material remains selected in its reversed form.
    @discardableResult
    public mutating func reverseFrameOrder() -> Bool {
        let frameCount = frames.count
        guard frameCount > 1 else { return false }

        let previousStart = clampedStartOffsetFrame
        let previousEnd = effectiveEndFrame
        let previousLoop = loop
        replaceFrames(Array(frames.reversed()))

        startOffsetFrame = frameCount - previousEnd
        setRegionEnd(frameCount - previousStart)
        if let previousLoop {
            let loopStart = min(max(0, previousLoop.startFrame), frameCount - 1)
            let loopEnd = min(max(loopStart + 1, previousLoop.endFrame), frameCount)
            loop = SampleLoop(startFrame: frameCount - loopEnd, endFrame: frameCount - loopStart)
        }
        variance.startOffsetFrames = min(variance.startOffsetFrames, max(0, frameCount - startOffsetFrame - 1))
        return true
    }

    /// Fades non-playing material around the active region. A start offset
    /// creates a fade-in before the region; an explicit end creates a fade-out
    /// after it. The active region itself is never attenuated.
    @discardableResult
    public mutating func fadeOutsideActiveRegion() -> Bool {
        let start = clampedStartOffsetFrame
        let end = effectiveEndFrame
        guard start > 0 || end < frames.count else { return false }

        var faded = frames
        if start > 0 {
            let denominator = Float(max(1, start - 1))
            for index in 0..<start {
                faded[index] *= Float(index) / denominator
            }
        }
        if end < faded.count {
            let fadeLength = faded.count - end
            let denominator = Float(max(1, fadeLength - 1))
            for offset in 0..<fadeLength {
                faded[end + offset] *= Float(fadeLength - offset - 1) / denominator
            }
        }
        guard faded != frames else { return false }
        replaceFrames(faded)
        return true
    }

    /// The largest per-side window that can be smoothed without overlapping
    /// the two sides of the loop.
    private static let loopCrossFadeSmoothingAmount: Float = 0.18

    public var maximumLoopCrossFadeFrameCount: Int? {
        guard let loop, frames.count > 1 else { return nil }
        let start = min(max(0, loop.startFrame), frames.count - 1)
        let end = min(max(start + 1, loop.endFrame), frames.count)
        let loopLength = end - start
        guard loopLength >= 2 else { return nil }
        return loopLength / 2
    }

    /// The maximum duration, rounded up so short loops still expose a usable
    /// whole-millisecond editor range.
    public var maximumLoopCrossFadeDurationMilliseconds: Int? {
        guard let frameCount = maximumLoopCrossFadeFrameCount,
              metadata.sampleRate > 0
        else { return nil }
        return max(1, Int((Double(frameCount) * 1_000 / metadata.sampleRate).rounded(.up)))
    }

    /// Destructively smooths both sides of the loop seam without changing its
    /// markers. The duration is per side; strength determines how far paired
    /// samples converge, reaching an identical seam at 100 percent.
    @discardableResult
    public mutating func crossFadeLoopSeam(durationMilliseconds: Int, strengthPercent: Int) -> Bool {
        guard let loop,
              let maximumFrameCount = maximumLoopCrossFadeFrameCount,
              metadata.sampleRate > 0
        else { return false }
        let start = min(max(0, loop.startFrame), frames.count - 1)
        let end = min(max(start + 1, loop.endFrame), frames.count)
        let requestedFrameCount = max(1, Int((Double(max(1, durationMilliseconds)) * metadata.sampleRate / 1_000).rounded()))
        let crossFadeFrameCount = min(maximumFrameCount, requestedFrameCount)
        let strength = Float(min(100, max(0, strengthPercent))) / 100
        guard strength > 0 else { return false }

        var crossFaded = frames
        for offset in 0..<crossFadeFrameCount {
            let distance = Float(offset) / Float(crossFadeFrameCount)
            let cosine = cos(Double(distance) * .pi / 2)
            let seamWeight = Float(cosine * cosine) * strength * 0.5
            let tailIndex = end - 1 - offset
            let headIndex = start + offset
            let tail = frames[tailIndex]
            let head = frames[headIndex]
            crossFaded[tailIndex] = tail + ((head - tail) * seamWeight)
            crossFaded[headIndex] = head + ((tail - head) * seamWeight)
        }

        // Smooth the transition in its actual playback order: tail into head.
        // One light 1-2-1 pass reduces the two residual slope changes without
        // spreading the edit beyond the selected cross-fade range.
        let transitionIndices = Array((end - crossFadeFrameCount)..<end)
            + Array(start..<(start + crossFadeFrameCount))
        var smoothed = crossFaded
        if transitionIndices.count > 2 {
            for position in 1..<(transitionIndices.count - 1) {
                let previous = crossFaded[transitionIndices[position - 1]]
                let current = crossFaded[transitionIndices[position]]
                let next = crossFaded[transitionIndices[position + 1]]
                let filtered = (previous + (current * 2) + next) * 0.25
                smoothed[transitionIndices[position]] = current
                    + ((filtered - current) * Self.loopCrossFadeSmoothingAmount)
            }
        }
        if strength == 1 {
            let seam = (smoothed[end - 1] + smoothed[start]) * 0.5
            smoothed[end - 1] = seam
            smoothed[start] = seam
        }

        replaceFrames(smoothed)
        self.loop = loop
        return true
    }

    /// Bakes a forward-and-reverse loop for players without bidirectional loop
    /// support. The reversed copy is inserted immediately after the loop end;
    /// the expanded forward loop then returns to its original start smoothly.
    @discardableResult
    public mutating func bakeReverseLoop() -> Bool {
        guard let loop, frames.count > 1 else { return false }
        let start = min(max(0, loop.startFrame), frames.count - 1)
        let end = min(max(start + 1, loop.endFrame), frames.count)
        let loopFrames = Array(frames[start..<end])
        guard loopFrames.count > 1 else { return false }

        let originalStartOffset = clampedStartOffsetFrame
        let originalEndFrame = endFrame
        let reversedLoopFrames = Array(loopFrames.reversed())
        var baked = frames
        baked.insert(contentsOf: reversedLoopFrames, at: end)
        replaceFrames(baked)
        metadata = SampleMetadata(
            frameCount: frames.count,
            sampleRate: metadata.sampleRate,
            channelCount: metadata.channelCount
        )

        let insertedFrameCount = reversedLoopFrames.count
        startOffsetFrame = originalStartOffset >= end
            ? originalStartOffset + insertedFrameCount
            : originalStartOffset
        if let originalEndFrame {
            setRegionEnd(originalEndFrame >= end ? originalEndFrame + insertedFrameCount : originalEndFrame)
        } else {
            endFrame = nil
        }
        self.loop = SampleLoop(startFrame: start, endFrame: end + insertedFrameCount)
        variance.startOffsetFrames = min(variance.startOffsetFrames, max(0, frames.count - startOffsetFrame - 1))
        return true
    }

    /// A set end stays inside (startOffset, frameCount]; a value at or past the
    /// natural end collapses back to nil so "not set" remains the canonical
    /// representation of "play everything".
    private static func sanitizedEndFrame(_ endFrame: Int?, startOffsetFrame: Int, frameCount: Int) -> Int? {
        guard let endFrame, frameCount > 0, endFrame < frameCount else { return nil }
        let clamped = max(startOffsetFrame + 1, endFrame)
        return clamped < frameCount ? clamped : nil
    }
}

public struct InstrumentVariance: Codable, Equatable, Sendable {
    public var pitchCents: Int
    public var startOffsetFrames: Int
    public var volumePercent: Int
    /// Maximum per-trigger deviation from the programmed wavetable-bank
    /// start position. Ignored by sample instruments.
    public var bankStartFrames: Int
    /// Maximum positive per-trigger phase offset for the frame-scan LFO.
    /// Stored as percent of one complete LFO cycle; ignored by samples.
    public var scanPhasePercent: Int

    public init(
        pitchCents: Int = 0,
        startOffsetFrames: Int = 0,
        volumePercent: Int = 0,
        bankStartFrames: Int = 0,
        scanPhasePercent: Int = 0
    ) {
        self.pitchCents = min(1_200, max(0, pitchCents))
        self.startOffsetFrames = max(0, startOffsetFrames)
        self.volumePercent = min(100, max(0, volumePercent))
        self.bankStartFrames = max(0, bankStartFrames)
        self.scanPhasePercent = min(100, max(0, scanPhasePercent))
    }

    private enum CodingKeys: String, CodingKey {
        case pitchCents
        case startOffsetFrames
        case volumePercent
        case bankStartFrames
        case scanPhasePercent
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            pitchCents: try container.decodeIfPresent(Int.self, forKey: .pitchCents) ?? 0,
            startOffsetFrames: try container.decodeIfPresent(Int.self, forKey: .startOffsetFrames) ?? 0,
            volumePercent: try container.decodeIfPresent(Int.self, forKey: .volumePercent) ?? 0,
            bankStartFrames: try container.decodeIfPresent(Int.self, forKey: .bankStartFrames) ?? 0,
            scanPhasePercent: try container.decodeIfPresent(Int.self, forKey: .scanPhasePercent) ?? 0
        )
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(pitchCents, forKey: .pitchCents)
        try container.encode(startOffsetFrames, forKey: .startOffsetFrames)
        try container.encode(volumePercent, forKey: .volumePercent)
        try container.encode(bankStartFrames, forKey: .bankStartFrames)
        try container.encode(scanPhasePercent, forKey: .scanPhasePercent)
    }
}

public struct SampleSource: Codable, Equatable, Sendable {
    public enum Kind: String, Codable, Sendable {
        case created
        case importedMOD
        case importedXM
        case importedModule
        case library
        case file
    }

    public var kind: Kind
    public var bankID: String?
    public var sourceID: String?
    public var detail: String?

    public init(kind: Kind, bankID: String? = nil, sourceID: String? = nil, detail: String? = nil) {
        self.kind = kind
        self.bankID = bankID
        self.sourceID = sourceID
        self.detail = detail
    }
}

public struct SampleMetadata: Codable, Equatable, Sendable {
    public var frameCount: Int
    public var sampleRate: Double
    public var channelCount: Int

    public init(frameCount: Int, sampleRate: Double, channelCount: Int) {
        self.frameCount = max(0, frameCount)
        self.sampleRate = sampleRate
        self.channelCount = max(1, channelCount)
    }
}

public struct SampleLoop: Codable, Equatable, Sendable {
    public var startFrame: Int
    public var endFrame: Int

    public init(startFrame: Int, endFrame: Int) {
        self.startFrame = max(0, startFrame)
        self.endFrame = max(self.startFrame, endFrame)
    }
}

public struct SampleVolumeEnvelope: Codable, Equatable, Sendable {
    public var points: [SampleVolumeEnvelopePoint]
    public var sustainPoint: Int?
    public var loop: SampleVolumeEnvelopeLoop?

    public init(points: [SampleVolumeEnvelopePoint], sustainPoint: Int? = nil, loop: SampleVolumeEnvelopeLoop? = nil) {
        self.points = points.sorted { $0.tick < $1.tick }
        self.sustainPoint = sustainPoint
        self.loop = loop
    }
}

public struct SampleVolumeEnvelopePoint: Codable, Equatable, Sendable {
    public var tick: Int
    public var value: UInt8

    public init(tick: Int, value: UInt8) {
        self.tick = max(0, tick)
        self.value = min(value, 64)
    }
}

public struct SampleVolumeEnvelopeLoop: Codable, Equatable, Sendable {
    public var startPoint: Int
    public var endPoint: Int

    public init(startPoint: Int, endPoint: Int) {
        self.startPoint = max(0, startPoint)
        self.endPoint = max(self.startPoint, endPoint)
    }
}

/// A self-contained PCM transient that precedes a wavetable voice. The sample
/// is copied into the wavetable instrument rather than linked to another song
/// slot, so deleting or editing the source instrument cannot change an
/// existing hybrid patch.
public struct WavetableAttack: Codable, Equatable, Identifiable, Sendable {
    public static let maximumCrossfadeCycles = 8

    public var id: UUID
    public var name: String
    public var metadata: SampleMetadata
    public private(set) var frames: [Float]
    public private(set) var waveformSummary: WaveformSummary
    public var source: SampleSource?
    /// Optional provenance for hardware next/previous browsing. Playback never
    /// dereferences it; the copied PCM remains authoritative if that slot is
    /// later edited or removed.
    public var sourceInstrumentID: UUID?
    public var rootNote: Note
    public var fineTuneCents: Int
    /// Gain relative to the owning wavetable's output level and global
    /// wavetable headroom.
    public var level: Double
    public var startOffsetFrame: Int
    /// Region end (exclusive); nil resolves to the natural sample end.
    public var endFrame: Int?
    /// Number of body cycles blended into the end of the PCM transient.
    /// Zero selects a hard handoff; the default gives a short de-click blend.
    public var crossfadeCycles: Int

    public init(
        id: UUID = UUID(),
        name: String,
        metadata: SampleMetadata,
        frames: [Float] = [],
        source: SampleSource? = nil,
        sourceInstrumentID: UUID? = nil,
        rootNote: Note = Note(.c, octave: 4),
        fineTuneCents: Int = 0,
        level: Double = 1,
        startOffsetFrame: Int = 0,
        endFrame: Int? = nil,
        crossfadeCycles: Int = 1,
        waveformSummary: WaveformSummary? = nil
    ) {
        self.id = id
        self.name = name
        let clampedFrames = frames.map { min(1, max(-1, $0)) }
        self.metadata = metadata
        self.metadata.frameCount = clampedFrames.count
        self.frames = clampedFrames
        if let waveformSummary, waveformSummary.frameCount == clampedFrames.count {
            self.waveformSummary = waveformSummary
        } else {
            self.waveformSummary = WaveformSummary(frames: clampedFrames)
        }
        self.source = source
        self.sourceInstrumentID = sourceInstrumentID
        self.rootNote = rootNote
        self.fineTuneCents = min(100, max(-100, fineTuneCents))
        self.level = min(1, max(0, level))
        self.startOffsetFrame = min(max(0, startOffsetFrame), max(0, clampedFrames.count - 1))
        self.endFrame = Self.sanitizedEndFrame(
            endFrame,
            startOffsetFrame: self.startOffsetFrame,
            frameCount: clampedFrames.count
        )
        self.crossfadeCycles = min(Self.maximumCrossfadeCycles, max(0, crossfadeCycles))
    }

    public init(sample: SampleInstrument, id: UUID = UUID(), crossfadeCycles: Int = 1) {
        self.init(
            id: id,
            name: sample.name,
            metadata: sample.metadata,
            frames: sample.frames,
            source: sample.source,
            rootNote: sample.rootNote,
            fineTuneCents: sample.fineTuneCents,
            level: sample.outputLevel,
            startOffsetFrame: sample.startOffsetFrame,
            endFrame: sample.endFrame,
            crossfadeCycles: crossfadeCycles,
            waveformSummary: sample.waveformSummary
        )
        self.sourceInstrumentID = sample.id
    }

    private enum CodingKeys: String, CodingKey {
        case id
        case name
        case metadata
        case frames
        case waveformSummary
        case source
        case sourceInstrumentID
        case rootNote
        case fineTuneCents
        case level
        case startOffsetFrame
        case endFrame
        case crossfadeCycles
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            id: try container.decodeIfPresent(UUID.self, forKey: .id) ?? UUID(),
            name: try container.decodeIfPresent(String.self, forKey: .name) ?? "Attack",
            metadata: try container.decode(SampleMetadata.self, forKey: .metadata),
            frames: try container.decodeIfPresent([Float].self, forKey: .frames) ?? [],
            source: try container.decodeIfPresent(SampleSource.self, forKey: .source),
            sourceInstrumentID: try container.decodeIfPresent(UUID.self, forKey: .sourceInstrumentID),
            rootNote: try container.decodeIfPresent(Note.self, forKey: .rootNote) ?? Note(.c, octave: 4),
            fineTuneCents: try container.decodeIfPresent(Int.self, forKey: .fineTuneCents) ?? 0,
            level: try container.decodeIfPresent(Double.self, forKey: .level) ?? 1,
            startOffsetFrame: try container.decodeIfPresent(Int.self, forKey: .startOffsetFrame) ?? 0,
            endFrame: try container.decodeIfPresent(Int.self, forKey: .endFrame),
            crossfadeCycles: try container.decodeIfPresent(Int.self, forKey: .crossfadeCycles) ?? 1,
            waveformSummary: try container.decodeIfPresent(WaveformSummary.self, forKey: .waveformSummary)
        )
    }

    public var clampedStartOffsetFrame: Int {
        min(max(0, startOffsetFrame), max(0, frames.count - 1))
    }

    public var effectiveEndFrame: Int {
        Self.sanitizedEndFrame(
            endFrame,
            startOffsetFrame: clampedStartOffsetFrame,
            frameCount: frames.count
        ) ?? frames.count
    }

    public var activeFrameRange: Range<Int> {
        let start = min(clampedStartOffsetFrame, effectiveEndFrame)
        return start..<effectiveEndFrame
    }

    /// Real-time length of the active region when re-pitched to `midiNote`
    /// (root note + fine tune, the same rule the synth runtime applies).
    /// Editors use this to lay out the hybrid timeline at the audition pitch.
    public func durationSeconds(atMIDINote midiNote: Double) -> Double {
        guard metadata.sampleRate > 0, !activeFrameRange.isEmpty else { return 0 }
        let semitones = midiNote - Double(rootNote.midiNote) + (Double(fineTuneCents) / 100)
        let playbackRate = metadata.sampleRate * pow(2, semitones / 12)
        guard playbackRate > 0 else { return 0 }
        return Double(activeFrameRange.count) / playbackRate
    }

    /// Share of the active PCM region occupied by the wavetable crossfade at
    /// the requested body pitch. Presentation surfaces use the same duration
    /// ratio as the synth runtime instead of inventing display-only handoff
    /// geometry.
    public func crossfadeFraction(atBodyMIDINote midiNote: Double) -> Double {
        let attackSeconds = durationSeconds(atMIDINote: midiNote)
        guard attackSeconds > 0 else { return 0 }
        let bodyFrequency = 440 * pow(2, (midiNote - 69) / 12)
        guard bodyFrequency > 0 else { return 0 }
        let crossfadeSeconds = Double(crossfadeCycles) / bodyFrequency
        return min(1, max(0, crossfadeSeconds / attackSeconds))
    }

    public mutating func setRegionEnd(_ frame: Int?) {
        endFrame = Self.sanitizedEndFrame(
            frame,
            startOffsetFrame: clampedStartOffsetFrame,
            frameCount: frames.count
        )
    }

    public mutating func replaceFrames(_ newFrames: [Float]) {
        let clampedFrames = newFrames.map { min(1, max(-1, $0)) }
        frames = clampedFrames
        waveformSummary = WaveformSummary(frames: clampedFrames)
        metadata.frameCount = clampedFrames.count
        startOffsetFrame = min(max(0, startOffsetFrame), max(0, clampedFrames.count - 1))
        endFrame = Self.sanitizedEndFrame(
            endFrame,
            startOffsetFrame: startOffsetFrame,
            frameCount: clampedFrames.count
        )
    }

    private static func sanitizedEndFrame(_ endFrame: Int?, startOffsetFrame: Int, frameCount: Int) -> Int? {
        guard frameCount > 0, let endFrame else { return nil }
        let clamped = min(frameCount, max(startOffsetFrame + 1, endFrame))
        return clamped >= frameCount ? nil : clamped
    }
}

/// A bank whose frames are windows into one PCM source, listed in scan order
/// (offsets may repeat or run backwards). This is the Hippel-style sample
/// slide: a looped window walking through a sampled tone, with as many
/// positions as the scan needs rather than a handful of copied cycles.
public struct WavetableWindowBank: Codable, Equatable, Sendable {
    public static let maxFrameCount = 256

    public var sourceName: String
    public private(set) var source: [Float]
    /// Sample offset of each frame's window. Paula reads words, so offsets
    /// are even.
    public private(set) var frameOffsets: [Int]

    public init(sourceName: String, source: [Float], frameOffsets: [Int], windowLength: Int) {
        let window = max(2, windowLength) & ~1
        self.sourceName = sourceName
        self.source = source.map { min(1, max(-1, $0)) }
        let lastStart = max(0, source.count - window) & ~1
        self.frameOffsets = source.count < window
            ? []
            : frameOffsets.prefix(Self.maxFrameCount).map { min(lastStart, max(0, $0)) & ~1 }
    }

    /// Evenly spaced windows from `start`, `stride` samples apart, cut off at
    /// the source end.
    public static func linearScan(
        sourceName: String,
        source: [Float],
        windowLength: Int,
        start: Int = 0,
        stride: Int,
        count: Int = maxFrameCount
    ) -> WavetableWindowBank {
        let window = max(2, windowLength) & ~1
        let step = max(2, stride) & ~1
        let available = source.count >= window + start ? (source.count - window - start) / step + 1 : 0
        let offsets = (0..<max(0, min(count, available, maxFrameCount))).map { start + $0 * step }
        return WavetableWindowBank(sourceName: sourceName, source: source, frameOffsets: offsets, windowLength: window)
    }

    public var isEmpty: Bool { frameOffsets.isEmpty }

    public func materializedFrames(windowLength: Int) -> [Float] {
        frameOffsets.flatMap { source[$0..<min(source.count, $0 + windowLength)] }
    }
}

public struct WavetableInstrument: Codable, Equatable, Identifiable, Sendable {
    /// Bank size the frame editor and generators offer.
    public static let maxFrameCount = 32
    /// Explicit frame data (window banks, and banks detached from one) may
    /// hold more frames than the editor generates.
    public static let maxStoredFrameCount = WavetableWindowBank.maxFrameCount

    /// Default bus trim applied to every wavetable's audio output on top of its
    /// per-instrument `outputLevel`. Unity is the neutral reference: an all-
    /// wavetable song must not lose 6 dB merely to balance against PCM instruments
    /// that are not present. Individual presets use `outputLevel` for their actual
    /// loudness calibration. The user can still lower the shared wavetable bus in
    /// Settings, and that value is threaded through host playback and OCS export.
    public static let defaultOscillatorHeadroom: Double = 1.0

    public static func clampedOscillatorHeadroom(_ value: Double) -> Double {
        min(1, max(0, value))
    }

    public var id: UUID
    public var name: String
    public var color: InstrumentColor?
    public var waveform: ChipWaveform
    public var frameCount: Int {
        didSet { if frameCount != oldValue { windowBank = nil } }
    }
    public var frameSize: Int {
        didSet { if frameSize != oldValue { windowBank = nil } }
    }
    /// The playable bank. For a window bank it is the materialized windows;
    /// editing it detaches the window bank, and the edited frames win.
    public var frames: [Float] {
        didSet { if windowBank != nil, frames != oldValue { windowBank = nil } }
    }
    /// The source and offsets behind `frames`, when the bank scans a sample.
    public private(set) var windowBank: WavetableWindowBank?
    /// Legacy project field kept for source and document compatibility.
    /// `synthProgram.amplitudeEnvelope` is the single active wavetable ADSR.
    /// New code must not evaluate this second envelope independently.
    public var envelope: ChipEnvelope
    public var vibrato: ChipVibrato
    public var outputLevel: Double
    public var duty: Double
    public var timbre: WavetableTimbre
    public var synthProgram: WavetableSynthProgram
    public var variance: InstrumentVariance
    /// Optional PCM transient. Its absence is the canonical pure-wavetable
    /// representation, so older documents decode without migration and pure
    /// patches do not pay any storage or playback cost.
    public var attack: WavetableAttack?
    /// Coarse tuning in whole octaves, so a wavetable built for one register
    /// can be re-pitched onto another without redrawing its frames.
    public var octaveOffset: Int
    /// Fine tuning in cents, for matching a wavetable's pitch to a reference
    /// sample. Baked into the note period at OCS export time (and folded into
    /// the macro-compiled chip path's base frequency for macOS preview), so
    /// it costs nothing at Amiga runtime — same mechanism as `SampleInstrument.fineTuneCents`.
    public var fineTuneCents: Int

    public init(
        id: UUID = UUID(),
        name: String,
        color: InstrumentColor? = nil,
        waveform: ChipWaveform = .pulse,
        frameCount: Int = 1,
        frameSize: Int = 64,
        frames: [Float] = [],
        envelope: ChipEnvelope = ChipEnvelope(),
        vibrato: ChipVibrato = ChipVibrato(),
        outputLevel: Double = 1.0,
        duty: Double = 0.5,
        timbre: WavetableTimbre = WavetableTimbre(),
        synthProgram: WavetableSynthProgram = WavetableSynthProgram(),
        variance: InstrumentVariance = InstrumentVariance(),
        attack: WavetableAttack? = nil,
        octaveOffset: Int = 0,
        fineTuneCents: Int = 0,
        windowBank: WavetableWindowBank? = nil
    ) {
        self.id = id
        self.name = name
        self.color = color
        self.waveform = waveform
        // Paula's AUDxLEN counts words, so a frame must span whole words.
        self.frameSize = max(16, frameSize) & ~1
        let requestedCount = max(1, frameCount)
        let suppliesFrames = frames.count == requestedCount * self.frameSize
        self.frameCount = min(suppliesFrames ? Self.maxStoredFrameCount : Self.maxFrameCount, requestedCount)
        self.timbre = timbre
        let expectedFrameSamples = self.frameCount * self.frameSize
        if let windowBank, !windowBank.isEmpty {
            self.windowBank = windowBank
            self.frameCount = windowBank.frameOffsets.count
            self.frames = windowBank.materializedFrames(windowLength: self.frameSize)
        } else if frames.count == expectedFrameSamples {
            self.frames = frames.map { min(1, max(-1, $0)) }
        } else {
            self.frames = WavetableEditor.generatedFrames(
                waveform: waveform,
                frameCount: self.frameCount,
                frameSize: self.frameSize,
                duty: duty,
                timbre: timbre
            )
        }
        self.envelope = envelope
        self.vibrato = vibrato
        self.outputLevel = min(1.0, max(0.0, outputLevel))
        self.duty = min(0.95, max(0.05, duty))
        self.synthProgram = synthProgram
        self.variance = variance
        self.attack = attack.flatMap { $0.frames.isEmpty ? nil : $0 }
        self.octaveOffset = min(2, max(-2, octaveOffset))
        self.fineTuneCents = min(100, max(-100, fineTuneCents))
    }

    /// The total pitch offset the tuning controls apply, folded into a
    /// single semitone value. Fed into the chip runtime path and baked into
    /// the OCS export's per-note period, never recomputed at Amiga runtime.
    public var tuningSemitones: Double {
        Double(octaveOffset * 12) + (Double(fineTuneCents) / 100.0)
    }

    private enum CodingKeys: String, CodingKey {
        case id
        case name
        case color
        case waveform
        case frameCount
        case frameSize
        case frames
        case envelope
        case vibrato
        case outputLevel
        case duty
        case timbre
        case synthProgram
        case variance
        case attack
        case octaveOffset
        case fineTuneCents
        case windowBank
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        // Stored interpolation and playbackStyle keys from older projects are
        // intentionally absent from CodingKeys. Keyed decoding tolerates and
        // ignores them because chip playback is now the only sound path.
        self.init(
            id: try container.decode(UUID.self, forKey: .id),
            name: try container.decode(String.self, forKey: .name),
            color: try container.decodeIfPresent(InstrumentColor.self, forKey: .color),
            waveform: try container.decodeIfPresent(ChipWaveform.self, forKey: .waveform) ?? .pulse,
            frameCount: try container.decodeIfPresent(Int.self, forKey: .frameCount) ?? 1,
            frameSize: try container.decodeIfPresent(Int.self, forKey: .frameSize) ?? 64,
            frames: try container.decodeIfPresent([Float].self, forKey: .frames) ?? [],
            envelope: try container.decodeIfPresent(ChipEnvelope.self, forKey: .envelope) ?? ChipEnvelope(),
            vibrato: try container.decodeIfPresent(ChipVibrato.self, forKey: .vibrato) ?? ChipVibrato(),
            outputLevel: try container.decodeIfPresent(Double.self, forKey: .outputLevel) ?? 1.0,
            duty: try container.decodeIfPresent(Double.self, forKey: .duty) ?? 0.5,
            timbre: try container.decodeIfPresent(WavetableTimbre.self, forKey: .timbre) ?? WavetableTimbre(),
            synthProgram: try container.decodeIfPresent(WavetableSynthProgram.self, forKey: .synthProgram) ?? WavetableSynthProgram(),
            variance: try container.decodeIfPresent(InstrumentVariance.self, forKey: .variance) ?? InstrumentVariance(),
            attack: try container.decodeIfPresent(WavetableAttack.self, forKey: .attack),
            octaveOffset: try container.decodeIfPresent(Int.self, forKey: .octaveOffset) ?? 0,
            fineTuneCents: try container.decodeIfPresent(Int.self, forKey: .fineTuneCents) ?? 0,
            windowBank: try container.decodeIfPresent(WavetableWindowBank.self, forKey: .windowBank)
        )
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encode(name, forKey: .name)
        try container.encodeIfPresent(color, forKey: .color)
        try container.encode(waveform, forKey: .waveform)
        try container.encode(frameCount, forKey: .frameCount)
        try container.encode(frameSize, forKey: .frameSize)
        // A window bank stores its source once; the frames are derived.
        if let windowBank {
            try container.encode(windowBank, forKey: .windowBank)
        } else {
            try container.encode(frames, forKey: .frames)
        }
        try container.encode(envelope, forKey: .envelope)
        try container.encode(vibrato, forKey: .vibrato)
        try container.encode(outputLevel, forKey: .outputLevel)
        try container.encode(duty, forKey: .duty)
        try container.encode(timbre, forKey: .timbre)
        try container.encode(synthProgram, forKey: .synthProgram)
        try container.encode(variance, forKey: .variance)
        try container.encodeIfPresent(attack, forKey: .attack)
        try container.encode(octaveOffset, forKey: .octaveOffset)
        try container.encode(fineTuneCents, forKey: .fineTuneCents)
    }
}

public enum ChipWaveform: String, Codable, CaseIterable, Sendable {
    case pulse
    case saw
    case triangle
    case custom

    /// Waveforms whose base cycle has a single-parameter "shape" position that
    /// PWM/duty modulation can sweep: pulse's literal duty, or — a comparable,
    /// not-strictly-PWM effect — saw/triangle's rise/fall asymmetry (duty 0.5 is
    /// a symmetric triangle; duty near 0 or 1 approaches a sawtooth ramp).
    public static let pwmCapable: Set<ChipWaveform> = [.pulse, .saw, .triangle]

    public var isPWMCapable: Bool {
        switch self {
            case .pulse, .saw, .triangle:
                true
            case .custom:
                false
        }
    }

    /// Documents written before 2026-07-21 may store the removed `noise`
    /// oscillator (one baked random cycle — a pitched buzz masquerading as a
    /// noise source). Its bank is stored with the instrument, so decoding it
    /// as `.custom` keeps those patches sounding bit-identical while dropping
    /// the misleading oscillator mode. Scanned noise banks are the OCS-real
    /// replacement (see `WavetableEditor.noiseBankFrames`).
    public init(from decoder: Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        self = ChipWaveform(rawValue: raw) ?? .custom
    }
}

public struct ChipEnvelope: Codable, Equatable, Sendable {
    public var attack: Double
    public var decay: Double
    public var sustain: Double
    public var release: Double

    public init(attack: Double = 0, decay: Double = 0.05, sustain: Double = 0.8, release: Double = 0.05) {
        self.attack = max(0, attack)
        self.decay = max(0, decay)
        self.sustain = min(1, max(0, sustain))
        self.release = max(0, release)
    }
}

public struct ChipVibrato: Codable, Equatable, Sendable {
    public var rate: Double
    public var depth: Double

    public init(rate: Double = 0, depth: Double = 0) {
        self.rate = max(0, rate)
        self.depth = max(0, depth)
    }
}

/// Frame-bank generators. Single-cycle waves are periodic, so a resonant
/// filter or an integer-ratio ring modulator applied to one cycle yields
/// another single cycle: the whole effect can be baked into a bank of frames
/// on the host, and the OCS player only swaps the Paula sample pointer per
/// tick. This is how "filter sweeps" work within a few raster lines.
public struct WavetableTimbre: Codable, Equatable, Sendable {
    public var filter: WavetableFilterBank
    public var ringMod: WavetableRingModulation

    public init(
        filter: WavetableFilterBank = WavetableFilterBank(),
        ringMod: WavetableRingModulation = WavetableRingModulation()
    ) {
        self.filter = filter
        self.ringMod = ringMod
    }

    public var isActive: Bool {
        filter.isEnabled || ringMod.isEnabled
    }

    private enum CodingKeys: String, CodingKey {
        case filter
        case ringMod
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            filter: try container.decodeIfPresent(WavetableFilterBank.self, forKey: .filter) ?? WavetableFilterBank(),
            ringMod: try container.decodeIfPresent(WavetableRingModulation.self, forKey: .ringMod) ?? WavetableRingModulation()
        )
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(filter, forKey: .filter)
        try container.encode(ringMod, forKey: .ringMod)
    }
}

public struct WavetableFilterBank: Codable, Equatable, Sendable {
    public enum FilterType: String, Codable, CaseIterable, Sendable {
        case lowpass
        case bandpass
        case highpass
        case notch
    }

    public static let maxNotchCount = 8

    public var isEnabled: Bool
    public var type: FilterType
    /// Normalized cutoff at the first/last bank frame; mapped exponentially
    /// onto the cycle's harmonics.
    public var cutoffStart: Double
    public var cutoffEnd: Double
    /// Cascaded spectral response order: 1/2/3/4 poles correspond to an
    /// asymptotic 6/12/18/24 dB per octave slope.
    public var poleCount: Int
    public var resonance: Double
    /// Notch type only: a comb of this many notches at integer multiples of
    /// the cutoff; sweeping the cutoff slides the whole comb.
    public var notchCount: Int

    public init(
        isEnabled: Bool = false,
        type: FilterType = .lowpass,
        cutoffStart: Double = 1.0,
        cutoffEnd: Double = 0.08,
        poleCount: Int = 2,
        resonance: Double = 0.6,
        notchCount: Int = 1
    ) {
        self.isEnabled = isEnabled
        self.type = type
        self.cutoffStart = min(1, max(0.01, cutoffStart))
        self.cutoffEnd = min(1, max(0.01, cutoffEnd))
        self.poleCount = min(4, max(1, poleCount))
        self.resonance = min(1, max(0, resonance))
        self.notchCount = min(Self.maxNotchCount, max(1, notchCount))
    }

    /// Resonance read as filter Q. A notch needs its own band: for LP/BP/HP a
    /// low Q is the neutral setting, but for a notch it is a brickwall that
    /// swallows most of the spectrum — a notch at Q 3 is already wide.
    public var effectiveQ: Double {
        type == .notch
            ? 3 + (resonance * 27)
            : 0.5 + (resonance * 9.5)
    }

    /// The harmonic a normalized cutoff maps onto for a cycle of `frameSize`
    /// samples. Cutoff is exponential over harmonics 1…frameSize/2.
    public static func baseHarmonic(cutoff: Double, frameSize: Int) -> Double {
        let maxHarmonic = max(1, frameSize / 2)
        return pow(Double(maxHarmonic), min(1, max(0.01, cutoff)))
    }

    /// How many of the configured notches still land below Nyquist at this
    /// cutoff. The comb sits at integer multiples of the base notch, so a high
    /// cutoff pushes the upper notches past the last representable harmonic
    /// where they do nothing at all.
    public func audibleNotchCount(cutoff: Double, frameSize: Int) -> Int {
        let maxHarmonic = Double(max(1, frameSize / 2))
        let base = Self.baseHarmonic(cutoff: cutoff, frameSize: frameSize)
        guard base > 0 else { return 0 }
        return min(notchCount, max(0, Int(maxHarmonic / base)))
    }

    private enum CodingKeys: String, CodingKey {
        case isEnabled
        case type
        case cutoffStart
        case cutoffEnd
        case poleCount
        case resonance
        case notchCount
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            isEnabled: try container.decodeIfPresent(Bool.self, forKey: .isEnabled) ?? false,
            type: try container.decodeIfPresent(FilterType.self, forKey: .type) ?? .lowpass,
            cutoffStart: try container.decodeIfPresent(Double.self, forKey: .cutoffStart) ?? 1.0,
            cutoffEnd: try container.decodeIfPresent(Double.self, forKey: .cutoffEnd) ?? 0.08,
            poleCount: try container.decodeIfPresent(Int.self, forKey: .poleCount) ?? 2,
            resonance: try container.decodeIfPresent(Double.self, forKey: .resonance) ?? 0.6,
            notchCount: try container.decodeIfPresent(Int.self, forKey: .notchCount) ?? 1
        )
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(isEnabled, forKey: .isEnabled)
        try container.encode(type, forKey: .type)
        try container.encode(cutoffStart, forKey: .cutoffStart)
        try container.encode(cutoffEnd, forKey: .cutoffEnd)
        try container.encode(poleCount, forKey: .poleCount)
        try container.encode(resonance, forKey: .resonance)
        try container.encode(notchCount, forKey: .notchCount)
    }
}

public struct WavetableRingModulation: Codable, Equatable, Sendable {
    public var isEnabled: Bool
    /// Integer modulator ratio keeps the product a single cycle.
    public var harmonic: Int
    public var depth: Double
    /// When set, depth ramps 0→depth across the bank so scanning the bank
    /// sweeps the ring modulation.
    public var sweepsAcrossBank: Bool

    public init(
        isEnabled: Bool = false,
        harmonic: Int = 3,
        depth: Double = 0.8,
        sweepsAcrossBank: Bool = true
    ) {
        self.isEnabled = isEnabled
        self.harmonic = min(16, max(1, harmonic))
        self.depth = min(1, max(0, depth))
        self.sweepsAcrossBank = sweepsAcrossBank
    }
}

/// Envelope ride through the frame bank — the "filter envelope" of the chip
/// world. The frame-scan LFO adds wobble on top of it. `loopMode` controls
/// what happens once the ride reaches `endPosition`.
public struct WavetableTimbreSweep: Codable, Equatable, Sendable {
    /// What the sweep does after reaching `endPosition`.
    public enum LoopMode: String, Codable, CaseIterable, Sendable {
        /// Hold at `endPosition` — the original one-way ride.
        case holdEnd
        /// Ride back to `startPosition` and forth again, indefinitely.
        case pingPong
        /// Jump back to `startPosition` and ride again, indefinitely.
        case repeating
    }

    /// The editor's range for a freely dialed ride. Beat-synced rides resolve
    /// to seconds and may legitimately exceed it, so the stored value allows
    /// more headroom than the slider offers.
    public static let maximumFreeDuration = 5.0

    public var isEnabled: Bool
    public var startPosition: Double
    public var endPosition: Double
    /// One-way ride time in seconds. Ping-pong takes twice this for a full
    /// there-and-back cycle.
    public var duration: Double
    /// When set, the ride length is a musical value in beats and `duration`
    /// is derived from the song's tick grid at trigger time.
    public var beatSyncDuration: Double?
    public var loopMode: LoopMode

    public init(
        isEnabled: Bool = false,
        startPosition: Double = 1.0,
        endPosition: Double = 0.0,
        duration: Double = 0.5,
        beatSyncDuration: Double? = nil,
        loopMode: LoopMode = .holdEnd
    ) {
        self.isEnabled = isEnabled
        self.startPosition = min(1, max(0, startPosition))
        self.endPosition = min(1, max(0, endPosition))
        self.duration = min(60, max(0.02, duration))
        self.beatSyncDuration = beatSyncDuration.map { min(16, max(0.125, $0)) }
        self.loopMode = loopMode
    }

    private enum CodingKeys: String, CodingKey {
        case isEnabled
        case startPosition
        case endPosition
        case duration
        case beatSyncDuration
        case loopMode
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            isEnabled: try container.decodeIfPresent(Bool.self, forKey: .isEnabled) ?? false,
            startPosition: try container.decodeIfPresent(Double.self, forKey: .startPosition) ?? 1.0,
            endPosition: try container.decodeIfPresent(Double.self, forKey: .endPosition) ?? 0.0,
            duration: try container.decodeIfPresent(Double.self, forKey: .duration) ?? 0.5,
            beatSyncDuration: try container.decodeIfPresent(Double.self, forKey: .beatSyncDuration),
            loopMode: try container.decodeIfPresent(LoopMode.self, forKey: .loopMode) ?? .holdEnd
        )
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(isEnabled, forKey: .isEnabled)
        try container.encode(startPosition, forKey: .startPosition)
        try container.encode(endPosition, forKey: .endPosition)
        try container.encode(duration, forKey: .duration)
        try container.encodeIfPresent(beatSyncDuration, forKey: .beatSyncDuration)
        try container.encode(loopMode, forKey: .loopMode)
    }
}

public enum WavetableTimbreClock: String, Codable, CaseIterable, Sendable {
    case note
    case pattern

    /// Pattern-local PAL tick seed, including the groove. Pattern loops
    /// deliberately return to the same phase; seeking is deterministic.
    public static func patternTick(row: Int, baseSpeed: Int, groove: [Int]) -> Int {
        (0..<max(0, row)).reduce(0) { total, index in
            total + PlaybackTiming.effectiveTicksPerRow(baseSpeed: baseSpeed, groove: groove, rowStreamIndex: index)
        }
    }
}

public struct WavetableSynthProgram: Codable, Equatable, Sendable {
    public var stepSequence: InstrumentStepSequence
    public var timbreClock: WavetableTimbreClock
    public var pwm: WavetablePWMModulation
    public var vibrato: WavetablePitchModulation
    public var frameScan: WavetableFrameScanModulation
    public var timbreSweep: WavetableTimbreSweep
    public var tremolo: WavetableTremoloModulation
    public var amplitudeEnvelope: WavetableAmplitudeEnvelope
    public var pitchEnvelope: WavetablePitchEnvelope
    /// An exact per-tick program (imported chip music). When present it is
    /// the instrument's macro and the settings above do not apply.
    public var tickTable: WavetableTickTable?

    public init(
        pwm: WavetablePWMModulation = WavetablePWMModulation(),
        vibrato: WavetablePitchModulation = WavetablePitchModulation(),
        frameScan: WavetableFrameScanModulation = WavetableFrameScanModulation(),
        timbreSweep: WavetableTimbreSweep = WavetableTimbreSweep(),
        tremolo: WavetableTremoloModulation = WavetableTremoloModulation(),
        amplitudeEnvelope: WavetableAmplitudeEnvelope = WavetableAmplitudeEnvelope(),
        pitchEnvelope: WavetablePitchEnvelope = WavetablePitchEnvelope(),
        timbreClock: WavetableTimbreClock = .note,
        stepSequence: InstrumentStepSequence = InstrumentStepSequence(),
        tickTable: WavetableTickTable? = nil
    ) {
        self.stepSequence = stepSequence.normalized()
        self.tickTable = tickTable
        self.pwm = pwm
        self.timbreClock = timbreClock
        self.vibrato = vibrato
        self.frameScan = frameScan
        self.timbreSweep = timbreSweep
        self.tremolo = tremolo
        self.amplitudeEnvelope = amplitudeEnvelope
        self.pitchEnvelope = pitchEnvelope
    }

    private enum CodingKeys: String, CodingKey {
        case stepSequence
        case timbreClock
        case pwm
        case vibrato
        case frameScan
        case timbreSweep
        case tremolo
        case amplitudeEnvelope
        case pitchEnvelope
        case tickTable
        // A stored noiseBurst key (host-only feature, removed 2026-07-20) is
        // tolerated and ignored on decode.
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            pwm: try container.decodeIfPresent(WavetablePWMModulation.self, forKey: .pwm) ?? WavetablePWMModulation(),
            vibrato: try container.decodeIfPresent(WavetablePitchModulation.self, forKey: .vibrato) ?? WavetablePitchModulation(),
            frameScan: try container.decodeIfPresent(WavetableFrameScanModulation.self, forKey: .frameScan) ?? WavetableFrameScanModulation(),
            timbreSweep: try container.decodeIfPresent(WavetableTimbreSweep.self, forKey: .timbreSweep) ?? WavetableTimbreSweep(),
            tremolo: try container.decodeIfPresent(WavetableTremoloModulation.self, forKey: .tremolo) ?? WavetableTremoloModulation(),
            amplitudeEnvelope: try container.decodeIfPresent(WavetableAmplitudeEnvelope.self, forKey: .amplitudeEnvelope) ?? WavetableAmplitudeEnvelope(),
            pitchEnvelope: try container.decodeIfPresent(WavetablePitchEnvelope.self, forKey: .pitchEnvelope) ?? WavetablePitchEnvelope(),
            timbreClock: try container.decodeIfPresent(WavetableTimbreClock.self, forKey: .timbreClock) ?? .note,
            stepSequence: try container.decodeIfPresent(InstrumentStepSequence.self, forKey: .stepSequence) ?? InstrumentStepSequence(),
            tickTable: try container.decodeIfPresent(WavetableTickTable.self, forKey: .tickTable)
        )
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        if stepSequence != InstrumentStepSequence() {
            try container.encode(stepSequence, forKey: .stepSequence)
        }
        if timbreClock != .note {
            try container.encode(timbreClock, forKey: .timbreClock)
        }
        try container.encode(pwm, forKey: .pwm)
        try container.encode(vibrato, forKey: .vibrato)
        try container.encode(frameScan, forKey: .frameScan)
        try container.encode(timbreSweep, forKey: .timbreSweep)
        try container.encode(tremolo, forKey: .tremolo)
        try container.encode(amplitudeEnvelope, forKey: .amplitudeEnvelope)
        try container.encode(pitchEnvelope, forKey: .pitchEnvelope)
        try container.encodeIfPresent(tickTable, forKey: .tickTable)
    }
}

public enum WavetableLFOShape: String, Codable, CaseIterable, Sendable {
    case sine
    case triangle
    case saw
    case square
}

public struct WavetablePWMModulation: Codable, Equatable, Sendable, WavetableRateModulated {
    public var isEnabled: Bool
    public var shape: WavetableLFOShape
    public var rate: Double
    public var depth: Double
    public var beatSyncPeriod: Double?
    public var delayDuration: Double
    public var fadeInDuration: Double

    // 0.625 Hz is one full 80-tick cycle at the chip path's 50 Hz tick macro
    // (WavetableMacroCompiler), so the bank sweep resolves smoothly and loops
    // without a frame-index seam; 2.0 Hz (25 ticks/cycle) audibly steps.
    public init(
        isEnabled: Bool = false,
        shape: WavetableLFOShape = .triangle,
        rate: Double = 0.625,
        depth: Double = 0.20,
        beatSyncPeriod: Double? = nil,
        delayDuration: Double = 0,
        fadeInDuration: Double = 0
    ) {
        self.isEnabled = isEnabled
        self.shape = shape
        self.rate = max(0, rate)
        self.depth = min(0.45, max(0, depth))
        self.beatSyncPeriod = beatSyncPeriod.map { min(16, max(0.125, $0)) }
        self.delayDuration = WavetableModulationOnset.clampedDelayDuration(delayDuration)
        self.fadeInDuration = WavetableModulationOnset.clampedFadeInDuration(fadeInDuration)
    }

    private enum CodingKeys: String, CodingKey {
        case isEnabled
        case shape
        case rate
        case depth
        case beatSyncPeriod
        case delayDuration
        case fadeInDuration
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            isEnabled: try container.decodeIfPresent(Bool.self, forKey: .isEnabled) ?? false,
            shape: try container.decodeIfPresent(WavetableLFOShape.self, forKey: .shape) ?? .triangle,
            rate: try container.decodeIfPresent(Double.self, forKey: .rate) ?? 0.625,
            depth: try container.decodeIfPresent(Double.self, forKey: .depth) ?? 0.2,
            beatSyncPeriod: try container.decodeIfPresent(Double.self, forKey: .beatSyncPeriod),
            delayDuration: try container.decodeIfPresent(Double.self, forKey: .delayDuration) ?? 0,
            fadeInDuration: try container.decodeIfPresent(Double.self, forKey: .fadeInDuration) ?? 0
        )
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(isEnabled, forKey: .isEnabled)
        try container.encode(shape, forKey: .shape)
        try container.encode(rate, forKey: .rate)
        try container.encode(depth, forKey: .depth)
        try container.encodeIfPresent(beatSyncPeriod, forKey: .beatSyncPeriod)
        try container.encode(delayDuration, forKey: .delayDuration)
        try container.encode(fadeInDuration, forKey: .fadeInDuration)
    }
}

public struct WavetablePitchModulation: Codable, Equatable, Sendable, WavetableRateModulated {
    public var isEnabled: Bool
    public var shape: WavetableLFOShape
    public var rate: Double
    public var depthSemitones: Double
    public var beatSyncPeriod: Double?
    public var delayDuration: Double
    public var fadeInDuration: Double

    public init(
        isEnabled: Bool = false,
        shape: WavetableLFOShape = .sine,
        rate: Double = 5.0,
        depthSemitones: Double = 0.20,
        beatSyncPeriod: Double? = nil,
        delayDuration: Double = 0,
        fadeInDuration: Double = 0
    ) {
        self.isEnabled = isEnabled
        self.shape = shape
        self.rate = max(0, rate)
        self.depthSemitones = min(24, max(0, depthSemitones))
        self.beatSyncPeriod = beatSyncPeriod.map { min(16, max(0.125, $0)) }
        self.delayDuration = WavetableModulationOnset.clampedDelayDuration(delayDuration)
        self.fadeInDuration = WavetableModulationOnset.clampedFadeInDuration(fadeInDuration)
    }

    private enum CodingKeys: String, CodingKey {
        case isEnabled
        case shape
        case rate
        case depthSemitones
        case beatSyncPeriod
        case delayDuration
        case fadeInDuration
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            isEnabled: try container.decodeIfPresent(Bool.self, forKey: .isEnabled) ?? false,
            shape: try container.decodeIfPresent(WavetableLFOShape.self, forKey: .shape) ?? .sine,
            rate: try container.decodeIfPresent(Double.self, forKey: .rate) ?? 5,
            depthSemitones: try container.decodeIfPresent(Double.self, forKey: .depthSemitones) ?? 0.2,
            beatSyncPeriod: try container.decodeIfPresent(Double.self, forKey: .beatSyncPeriod),
            delayDuration: try container.decodeIfPresent(Double.self, forKey: .delayDuration) ?? 0,
            fadeInDuration: try container.decodeIfPresent(Double.self, forKey: .fadeInDuration) ?? 0
        )
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(isEnabled, forKey: .isEnabled)
        try container.encode(shape, forKey: .shape)
        try container.encode(rate, forKey: .rate)
        try container.encode(depthSemitones, forKey: .depthSemitones)
        try container.encodeIfPresent(beatSyncPeriod, forKey: .beatSyncPeriod)
        try container.encode(delayDuration, forKey: .delayDuration)
        try container.encode(fadeInDuration, forKey: .fadeInDuration)
    }
}

public struct WavetableFrameScanModulation: Codable, Equatable, Sendable, WavetableRateModulated {
    public var isEnabled: Bool
    public var shape: WavetableLFOShape
    public var rate: Double
    public var depthFrames: Double
    public var beatSyncPeriod: Double?
    public var delayDuration: Double
    public var fadeInDuration: Double

    public init(
        isEnabled: Bool = false,
        shape: WavetableLFOShape = .triangle,
        rate: Double = 1.0,
        depthFrames: Double = 1.0,
        beatSyncPeriod: Double? = nil,
        delayDuration: Double = 0,
        fadeInDuration: Double = 0
    ) {
        self.isEnabled = isEnabled
        self.shape = shape
        self.rate = max(0, rate)
        self.depthFrames = min(32, max(0, depthFrames))
        self.beatSyncPeriod = beatSyncPeriod.map { min(16, max(0.125, $0)) }
        self.delayDuration = WavetableModulationOnset.clampedDelayDuration(delayDuration)
        self.fadeInDuration = WavetableModulationOnset.clampedFadeInDuration(fadeInDuration)
    }

    private enum CodingKeys: String, CodingKey {
        case isEnabled
        case shape
        case rate
        case depthFrames
        case beatSyncPeriod
        case delayDuration
        case fadeInDuration
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            isEnabled: try container.decodeIfPresent(Bool.self, forKey: .isEnabled) ?? false,
            shape: try container.decodeIfPresent(WavetableLFOShape.self, forKey: .shape) ?? .triangle,
            rate: try container.decodeIfPresent(Double.self, forKey: .rate) ?? 1,
            depthFrames: try container.decodeIfPresent(Double.self, forKey: .depthFrames) ?? 1,
            beatSyncPeriod: try container.decodeIfPresent(Double.self, forKey: .beatSyncPeriod),
            delayDuration: try container.decodeIfPresent(Double.self, forKey: .delayDuration) ?? 0,
            fadeInDuration: try container.decodeIfPresent(Double.self, forKey: .fadeInDuration) ?? 0
        )
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(isEnabled, forKey: .isEnabled)
        try container.encode(shape, forKey: .shape)
        try container.encode(rate, forKey: .rate)
        try container.encode(depthFrames, forKey: .depthFrames)
        try container.encodeIfPresent(beatSyncPeriod, forKey: .beatSyncPeriod)
        try container.encode(delayDuration, forKey: .delayDuration)
        try container.encode(fadeInDuration, forKey: .fadeInDuration)
    }
}

public struct WavetableTremoloModulation: Codable, Equatable, Sendable, WavetableRateModulated {
    public var isEnabled: Bool
    public var shape: WavetableLFOShape
    public var rate: Double
    public var depth: Double
    public var beatSyncPeriod: Double?
    public var delayDuration: Double
    public var fadeInDuration: Double

    public init(
        isEnabled: Bool = false,
        shape: WavetableLFOShape = .sine,
        rate: Double = 4.0,
        depth: Double = 0.35,
        beatSyncPeriod: Double? = nil,
        delayDuration: Double = 0,
        fadeInDuration: Double = 0
    ) {
        self.isEnabled = isEnabled
        self.shape = shape
        self.rate = max(0, rate)
        self.depth = min(1, max(0, depth))
        self.beatSyncPeriod = beatSyncPeriod.map { min(16, max(0.125, $0)) }
        self.delayDuration = WavetableModulationOnset.clampedDelayDuration(delayDuration)
        self.fadeInDuration = WavetableModulationOnset.clampedFadeInDuration(fadeInDuration)
    }

    private enum CodingKeys: String, CodingKey {
        case isEnabled
        case shape
        case rate
        case depth
        case beatSyncPeriod
        case delayDuration
        case fadeInDuration
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            isEnabled: try container.decodeIfPresent(Bool.self, forKey: .isEnabled) ?? false,
            shape: try container.decodeIfPresent(WavetableLFOShape.self, forKey: .shape) ?? .sine,
            rate: try container.decodeIfPresent(Double.self, forKey: .rate) ?? 4,
            depth: try container.decodeIfPresent(Double.self, forKey: .depth) ?? 0.35,
            beatSyncPeriod: try container.decodeIfPresent(Double.self, forKey: .beatSyncPeriod),
            delayDuration: try container.decodeIfPresent(Double.self, forKey: .delayDuration) ?? 0,
            fadeInDuration: try container.decodeIfPresent(Double.self, forKey: .fadeInDuration) ?? 0
        )
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(isEnabled, forKey: .isEnabled)
        try container.encode(shape, forKey: .shape)
        try container.encode(rate, forKey: .rate)
        try container.encode(depth, forKey: .depth)
        try container.encodeIfPresent(beatSyncPeriod, forKey: .beatSyncPeriod)
        try container.encode(delayDuration, forKey: .delayDuration)
        try container.encode(fadeInDuration, forKey: .fadeInDuration)
    }
}

public struct WavetableAmplitudeEnvelope: Codable, Equatable, Sendable {
    public var isEnabled: Bool
    public var attack: Double
    public var decay: Double
    public var sustain: Double
    public var release: Double

    public init(
        isEnabled: Bool = false,
        attack: Double = 0.0,
        decay: Double = 0.18,
        sustain: Double = 0.0,
        release: Double = 0.08
    ) {
        self.isEnabled = isEnabled
        self.attack = min(5, max(0, attack))
        self.decay = min(5, max(0, decay))
        self.sustain = min(1, max(0, sustain))
        self.release = min(5, max(0, release))
    }

    /// The held-note A-D-S portion. Release is evaluated by the voice state,
    /// because it starts at the exact level reached when the gate opens.
    public func heldLevel(at seconds: Double) -> Double {
        guard isEnabled else { return 1 }
        let seconds = max(0, seconds)
        if attack > 0, seconds < attack {
            return min(1, max(0, seconds / attack))
        }
        let decayEnd = attack + decay
        guard decay > 0, seconds < decayEnd else { return sustain }
        let progress = min(1, max(0, (seconds - attack) / decay))
        return 1 + ((sustain - 1) * progress)
    }

    private enum CodingKeys: String, CodingKey {
        case isEnabled
        case attack
        case decay
        case sustain
        case release
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            isEnabled: try container.decodeIfPresent(Bool.self, forKey: .isEnabled) ?? false,
            attack: try container.decodeIfPresent(Double.self, forKey: .attack) ?? 0,
            decay: try container.decodeIfPresent(Double.self, forKey: .decay) ?? 0.18,
            sustain: try container.decodeIfPresent(Double.self, forKey: .sustain) ?? 0,
            release: try container.decodeIfPresent(Double.self, forKey: .release) ?? 0.08
        )
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(isEnabled, forKey: .isEnabled)
        try container.encode(attack, forKey: .attack)
        try container.encode(decay, forKey: .decay)
        try container.encode(sustain, forKey: .sustain)
        try container.encode(release, forKey: .release)
    }
}

public struct WavetablePitchEnvelope: Codable, Equatable, Sendable {
    public var isEnabled: Bool
    public var startSemitones: Double
    public var endSemitones: Double
    public var duration: Double

    public init(isEnabled: Bool = false, startSemitones: Double = 12, endSemitones: Double = 0, duration: Double = 0.12) {
        self.isEnabled = isEnabled
        self.startSemitones = min(48, max(-48, startSemitones))
        self.endSemitones = min(48, max(-48, endSemitones))
        self.duration = min(5, max(0.001, duration))
    }
}
