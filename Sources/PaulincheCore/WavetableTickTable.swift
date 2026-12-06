import Foundation

/// A wavetable's modulation written out tick by tick, for chip music whose
/// instruments are per-tick programs (Jochen Hippel's frequency and volume
/// sequences, for example). For every 50 Hz tick after the trigger (after the
/// PCM attack, if there is one) it gives the bank frame Paula plays, the
/// period scale and the volume scale: exactly what `WavetableMacroCompiler`
/// produces from the other synth-program settings. When an instrument has a
/// table, the table is its macro and those settings do not apply.
public struct WavetableTickTable: Codable, Equatable, Sendable {
    /// The OCS player addresses at most this many macro entries.
    public static let maxEntries = WavetableMacroCompiler.maxOCSSequenceEntries

    public struct Entry: Equatable, Sendable {
        /// Bank frame, zero-based.
        public var frame: Int
        /// 8.8 fixed point multiplier of the note's period; 256 plays the note.
        public var periodScale: Int
        /// 0...64 multiplier of the channel volume.
        public var volume: Int

        public init(frame: Int, periodScale: Int = WavetableTickMacro.Entry.unityPeriodScale,
                    volume: Int = WavetableTickMacro.Entry.unityVolumeScale)
        {
            self.frame = max(0, frame)
            self.periodScale = min(4096, max(16, periodScale))
            self.volume = min(64, max(0, volume))
        }
    }

    public private(set) var entries: [Entry]
    /// Where playback continues after the last entry; nil holds the last entry.
    public private(set) var loopStart: Int?

    public init(entries: [Entry], loopStart: Int? = nil) {
        let kept = Array(entries.prefix(Self.maxEntries))
        self.entries = kept.isEmpty ? [Entry(frame: 0)] : kept
        self.loopStart = loopStart.flatMap { $0 >= 0 && $0 < self.entries.count ? $0 : nil }
    }

    /// The macro the OCS player and the host chip renderer replay.
    public var macro: WavetableTickMacro {
        var macro = WavetableTickMacro(
            entries: entries.map {
                WavetableTickMacro.Entry(frameIndex: $0.frame, periodScale: $0.periodScale, volumeScale: $0.volume)
            },
            loopStart: loopStart ?? entries.count - 1)
        // The table runs on the note's clock: its loop never locks to the
        // song grid.
        macro.isNoteLocked = true
        return macro
    }

    /// Frames the table refers to, so an instrument can check its bank.
    public var highestFrame: Int { entries.map(\.frame).max() ?? 0 }

    // Stored as parallel lanes: a table can hold thousands of entries.
    private enum CodingKeys: String, CodingKey {
        case frames
        case periodScales
        case volumes
        case loopStart
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let frames = try container.decode([Int].self, forKey: .frames)
        let scales = try container.decode([Int].self, forKey: .periodScales)
        let volumes = try container.decode([Int].self, forKey: .volumes)
        guard frames.count == scales.count, frames.count == volumes.count else {
            throw DecodingError.dataCorruptedError(
                forKey: .frames, in: container,
                debugDescription: "tick table lanes have different lengths")
        }
        self.init(
            entries: frames.indices.map { Entry(frame: frames[$0], periodScale: scales[$0], volume: volumes[$0]) },
            loopStart: try container.decodeIfPresent(Int.self, forKey: .loopStart))
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(entries.map(\.frame), forKey: .frames)
        try container.encode(entries.map(\.periodScale), forKey: .periodScales)
        try container.encode(entries.map(\.volume), forKey: .volumes)
        try container.encodeIfPresent(loopStart, forKey: .loopStart)
    }
}
