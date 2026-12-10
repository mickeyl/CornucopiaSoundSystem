import Foundation

public enum PaulincheConstants {
    public static let channelCount = 4
    public static let defaultPatternRows = 64
    public static let defaultTempo = 125
    public static let defaultSpeed = 6
    /// Longest supported groove cycle (per-row tick pattern).
    public static let maxGrooveLength = 16

    /// Pattern lengths are whole bars: multiples of 16 rows, so the beat grid
    /// and the globally-indexed groove stay phase-locked across patterns (see
    /// the flat OCS play stream). Capped at 256 — the row column is two hex
    /// digits (0x00…0xFF).
    public static let patternRowStep = 16
    public static let minPatternRows = 16
    public static let maxPatternRows = 256

    /// Snap a row count to a legal pattern length: clamped to 16…256 and rounded
    /// to the nearest whole bar (16 rows).
    public static func clampedPatternRowCount(_ rows: Int) -> Int {
        let clamped = min(maxPatternRows, max(minPatternRows, rows))
        let snapped = ((clamped + patternRowStep / 2) / patternRowStep) * patternRowStep
        return min(maxPatternRows, max(minPatternRows, snapped))
    }
}

public struct PaulincheSong: Codable, Equatable, Sendable {
    public var title: String
    public var channelCount: Int
    public var tempo: Int
    public var speed: Int
    public var playbackMode: SongPlaybackMode
    /// The machine this song is written for. It is fixed at creation: a song
    /// never changes its target in place.
    public private(set) var soundTarget: SoundTarget
    /// Chip-wide settings of a SID song; unused and not persisted for OCS.
    public var sidSettings: SIDSongSettings
    /// Optional per-row tick pattern that replaces the fixed `speed` while
    /// active. Row N of the play stream runs for `groove[N % groove.count]`
    /// VBlank ticks, so alternating values (e.g. `[6, 7]`) yield an average
    /// tempo between two whole-frame speeds and give swing — without a CIA
    /// timer. Empty = the classic single-`speed` behaviour.
    public var groove: [Int]
    public var orders: [OrderEntry]
    public var patterns: [Pattern]
    public var instruments: [Instrument]
    public var bankModulations: [SongBankModulation]

    public init(
        title: String = "Untitled",
        channelCount: Int = PaulincheConstants.channelCount,
        tempo: Int = PaulincheConstants.defaultTempo,
        speed: Int = PaulincheConstants.defaultSpeed,
        playbackMode: SongPlaybackMode = .paulincheNative,
        groove: [Int] = [],
        orders: [OrderEntry] = [OrderEntry(patternID: Pattern.defaultID)],
        patterns: [Pattern] = [Pattern(id: Pattern.defaultID)],
        instruments: [Instrument] = [],
        bankModulations: [SongBankModulation] = [],
        soundTarget: SoundTarget = .amigaOCS,
        sidSettings: SIDSongSettings = SIDSongSettings()
    ) {
        self.title = title
        self.channelCount = soundTarget.fixedChannelCount ?? max(1, channelCount)
        self.soundTarget = soundTarget
        self.sidSettings = sidSettings
        self.tempo = tempo
        self.speed = speed
        self.playbackMode = playbackMode
        self.groove = Self.sanitizedGroove(groove)
        self.orders = orders
        self.patterns = patterns
        self.instruments = instruments
        self.bankModulations = bankModulations.map { $0.normalized() }
    }

    /// Clamp each step into the ProTracker speed range and cap the cycle
    /// length; a single-entry groove is meaningless (equals a plain speed),
    /// so collapse it to none.
    public static func sanitizedGroove(_ groove: [Int]) -> [Int] {
        let clamped = groove.prefix(PaulincheConstants.maxGrooveLength).map { min(31, max(1, $0)) }
        return clamped.count >= 2 ? Array(clamped) : []
    }

    private enum CodingKeys: String, CodingKey {
        case title
        case channelCount
        case tempo
        case speed
        case playbackMode
        case groove
        case orders
        case patterns
        case instruments
        case bankModulations
        case soundTarget
        case sidSettings
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        title = try container.decode(String.self, forKey: .title)
        soundTarget = try container.decodeIfPresent(SoundTarget.self, forKey: .soundTarget) ?? .amigaOCS
        sidSettings = try container.decodeIfPresent(SIDSongSettings.self, forKey: .sidSettings) ?? SIDSongSettings()
        channelCount = max(1, try container.decodeIfPresent(Int.self, forKey: .channelCount) ?? PaulincheConstants.channelCount)
        tempo = try container.decode(Int.self, forKey: .tempo)
        speed = try container.decode(Int.self, forKey: .speed)
        playbackMode = try container.decodeIfPresent(SongPlaybackMode.self, forKey: .playbackMode) ?? .paulincheNative
        groove = Self.sanitizedGroove(try container.decodeIfPresent([Int].self, forKey: .groove) ?? [])
        orders = try container.decode([OrderEntry].self, forKey: .orders)
        patterns = try container.decode([Pattern].self, forKey: .patterns)
        instruments = try container.decode([Instrument].self, forKey: .instruments)
        bankModulations = try container.decodeIfPresent([SongBankModulation].self, forKey: .bankModulations)?.map { $0.normalized() } ?? []
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(title, forKey: .title)
        try container.encode(channelCount, forKey: .channelCount)
        try container.encode(tempo, forKey: .tempo)
        try container.encode(speed, forKey: .speed)
        if playbackMode != .paulincheNative {
            try container.encode(playbackMode, forKey: .playbackMode)
        }
        if !groove.isEmpty {
            try container.encode(groove, forKey: .groove)
        }
        try container.encode(orders, forKey: .orders)
        try container.encode(patterns, forKey: .patterns)
        try container.encode(instruments, forKey: .instruments)
        if !bankModulations.isEmpty { try container.encode(bankModulations, forKey: .bankModulations) }
        // OCS songs keep their established file shape, so projects written
        // before the SID target existed stay byte-compatible.
        if soundTarget != .amigaOCS {
            try container.encode(soundTarget, forKey: .soundTarget)
            try container.encode(sidSettings, forKey: .sidSettings)
        }
    }
}

public enum SongPlaybackMode: String, Codable, CaseIterable, Equatable, Sendable {
    case paulincheNative
    case modCompatible

    public var displayName: String {
        switch self {
            case .paulincheNative:
                "Paulinche Native"
            case .modCompatible:
                "MOD Compatible"
        }
    }
}

public struct OrderEntry: Codable, Equatable, Hashable, Sendable {
    public var patternID: Pattern.ID
    /// How many times this arrangement slot's pattern plays before the play head
    /// advances to the next order. Always ≥ 1. Older songs without the field
    /// decode as 1.
    public var repeatCount: Int

    public init(patternID: Pattern.ID, repeatCount: Int = 1) {
        self.patternID = patternID
        self.repeatCount = max(1, repeatCount)
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        patternID = try container.decode(Pattern.ID.self, forKey: .patternID)
        repeatCount = max(1, try container.decodeIfPresent(Int.self, forKey: .repeatCount) ?? 1)
    }
}

public extension PaulincheSong {
    /// The play-repeat count of an order slot, clamped ≥ 1; 1 for an out-of-range
    /// index so the players can call it unconditionally.
    func repeatCount(forOrder orderIndex: Int) -> Int {
        guard orders.indices.contains(orderIndex) else { return 1 }
        return max(1, orders[orderIndex].repeatCount)
    }
}

public struct Pattern: Codable, Equatable, Identifiable, Sendable {
    public typealias ID = Int
    public static let defaultID = 0

    public var id: ID
    public var name: String
    public var rows: [PatternRow]

    public init(id: ID, name: String? = nil, rowCount: Int = PaulincheConstants.defaultPatternRows, channelCount: Int = PaulincheConstants.channelCount) {
        self.id = id
        self.name = name ?? "Pattern \(id)"
        self.rows = Array(repeating: PatternRow(channelCount: channelCount), count: max(1, rowCount))
    }

    /// Grow (appending empty rows) or shrink (dropping trailing rows) to `target`
    /// rows, preserving existing content.
    public mutating func setRowCount(_ target: Int, channelCount: Int) {
        let count = max(1, target)
        if rows.count < count {
            rows.append(contentsOf: (rows.count..<count).map { _ in PatternRow(channelCount: channelCount) })
        } else if rows.count > count {
            rows.removeLast(rows.count - count)
        }
    }
}

public struct PatternRow: Codable, Equatable, Sendable {
    public var cells: [PatternCell]

    public init(cells: [PatternCell] = Array(repeating: PatternCell(), count: PaulincheConstants.channelCount)) {
        self.cells = cells.isEmpty ? Array(repeating: PatternCell(), count: PaulincheConstants.channelCount) : cells
    }

    public init(channelCount: Int) {
        self.cells = Array(repeating: PatternCell(), count: max(1, channelCount))
    }
}

public struct PatternCell: Codable, Equatable, Sendable {
    public var note: Note?
    public var instrument: Int?
    public var volume: UInt8?
    public var effect: EffectCommand?
    public var amigaPeriod: UInt16?

    public init(note: Note? = nil, instrument: Int? = nil, volume: UInt8? = nil, effect: EffectCommand? = nil, amigaPeriod: UInt16? = nil) {
        self.note = note
        self.instrument = instrument
        self.volume = volume.map { min($0, 64) }
        self.effect = effect
        self.amigaPeriod = amigaPeriod
    }

    /// A volume written directly in the cell or through ProTracker's Cxx
    /// command. The dedicated volume column takes precedence when both exist.
    public var explicitTrackerVolume: UInt8? {
        if let volume {
            return volume
        }
        guard let effect, effect.code.uppercased() == "C" else { return nil }
        return min(effect.argument, 64)
    }

    public func resolvedTrackerVolume(defaultVolume: UInt8) -> UInt8 {
        explicitTrackerVolume ?? min(defaultVolume, 64)
    }

    public var isEmpty: Bool {
        note == nil && instrument == nil && volume == nil && effect == nil && amigaPeriod == nil
    }
}

public struct EffectCommand: Codable, Equatable, Sendable {
    public var code: String
    public var argument: UInt8
    public var exactSampleOffsetFrame: Int?
    public var exactTonePortamentoRate: Double?

    public init(
        code: String,
        argument: UInt8 = 0,
        exactSampleOffsetFrame: Int? = nil,
        exactTonePortamentoRate: Double? = nil
    ) {
        let normalizedCode = String(code.prefix(2)).uppercased()
        if normalizedCode == Self.legacyNoteCutCode {
            self.code = "E"
            self.argument = 0xC0 | min(0x0F, argument)
        } else {
            self.code = normalizedCode
            self.argument = argument
        }
        self.exactSampleOffsetFrame = exactSampleOffsetFrame.map { max(0, $0) }
        if let exactTonePortamentoRate,
           exactTonePortamentoRate.isFinite,
           exactTonePortamentoRate > 0
        {
            self.exactTonePortamentoRate = exactTonePortamentoRate
        } else {
            self.exactTonePortamentoRate = nil
        }
    }

    private enum CodingKeys: String, CodingKey {
        case code
        case argument
        case exactSampleOffsetFrame
        case exactTonePortamentoRate
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            code: try container.decode(String.self, forKey: .code),
            argument: try container.decode(UInt8.self, forKey: .argument),
            exactSampleOffsetFrame: try container.decodeIfPresent(Int.self, forKey: .exactSampleOffsetFrame),
            exactTonePortamentoRate: try container.decodeIfPresent(Double.self, forKey: .exactTonePortamentoRate)
        )
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(code, forKey: .code)
        try container.encode(argument, forKey: .argument)
        try container.encodeIfPresent(exactSampleOffsetFrame, forKey: .exactSampleOffsetFrame)
        try container.encodeIfPresent(exactTonePortamentoRate, forKey: .exactTonePortamentoRate)
    }

    public static let sampleOffsetCode = "9"
    public static let sampleOffsetQuantumFrames = 256
    public static let preciseTonePortamentoCode = "G"
    public static let rhythmicGateCode = "H"
    public static let nativeNoteOffCode = "I"
    public static let legatoCode = "L"
    private static let legacyNoteCutCode = "NC"

    /// Single-character commands that can be entered and stepped through in
    /// the pattern editor. MOD commands occupy 0...F; Paulinche's native
    /// commands continue with mnemonic letters.
    public static let editableCodes = Array("0123456789ABCDEF").map(String.init) + [
        preciseTonePortamentoCode,
        rhythmicGateCode,
        nativeNoteOffCode,
        legatoCode,
    ]

    public static func editableCodeIndex(for character: Character) -> Int? {
        editableCodes.firstIndex(of: String(character).uppercased())
    }

    public static func noteCut(tick: UInt8 = 0) -> EffectCommand {
        EffectCommand(code: "E", argument: 0xC0 | min(0x0F, tick))
    }

    public static func sampleOffset(frame: Int) -> EffectCommand {
        let clampedFrame = max(0, frame)
        let compatibleArgument = compatibleSampleOffsetArgument(forFrame: clampedFrame)
        return EffectCommand(
            code: sampleOffsetCode,
            argument: compatibleArgument,
            exactSampleOffsetFrame: clampedFrame
        )
    }

    public static func compatibleSampleOffsetArgument(forFrame frame: Int) -> UInt8 {
        let clampedFrame = max(0, frame)
        guard clampedFrame > 0 else { return 0 }
        let rounded = Int((Double(clampedFrame) / Double(sampleOffsetQuantumFrames)).rounded())
        return UInt8(min(255, max(1, rounded)))
    }

    public static func preciseTonePortamento(
        rate: Double,
        continuePreviousRate: Bool = false
    ) -> EffectCommand {
        let clampedRate = rate.isFinite ? max(0, rate) : 0
        let compatibleArgument = continuePreviousRate
            ? UInt8(0)
            : encodedTonePortamentoRateArgument(clampedRate)
        return EffectCommand(
            code: preciseTonePortamentoCode,
            argument: compatibleArgument,
            exactTonePortamentoRate: clampedRate
        )
    }

    public static func rhythmicGate(multiplier: Int, mask: UInt8) -> EffectCommand {
        let clampedMultiplier = min(4, max(2, multiplier))
        let validMask = UInt8((1 << clampedMultiplier) - 1)
        return EffectCommand(
            code: rhythmicGateCode,
            argument: UInt8(clampedMultiplier << 4) | (mask & validMask)
        )
    }

    /// Starts the native gate release. The visible argument stores its OCS
    /// duration in 50 Hz ticks; the host still follows the instrument envelope
    /// sample-accurately.
    public static func nativeNoteOff(releaseSeconds: Double) -> EffectCommand {
        let seconds = releaseSeconds.isFinite ? max(0, releaseSeconds) : 0
        let ticks = Int((seconds * WavetableMacroCompiler.tickRate).rounded(.up))
        return EffectCommand(
            code: nativeNoteOffCode,
            argument: UInt8(min(255, max(1, ticks)))
        )
    }

    /// A tie: the note changes the running voice's pitch on tick 0 without
    /// retriggering, so phase, macro, sequence and envelopes continue.
    public static func legato() -> EffectCommand {
        EffectCommand(code: legatoCode)
    }

    public var isLegato: Bool {
        code.uppercased() == Self.legatoCode
    }

    public var isNativeNoteOff: Bool {
        code.uppercased() == Self.nativeNoteOffCode
    }

    public var rhythmicGateMultiplier: Int? {
        guard code.uppercased() == Self.rhythmicGateCode else { return nil }
        let multiplier = Int(argument >> 4)
        guard (2...4).contains(multiplier) else { return nil }
        return multiplier
    }

    public var rhythmicGateMask: UInt8? {
        guard let multiplier = rhythmicGateMultiplier else { return nil }
        return argument & UInt8((1 << multiplier) - 1)
    }

    public func rhythmicGateIsOpen(tick: Int, rowTickCount: Int) -> Bool? {
        guard let multiplier = rhythmicGateMultiplier,
              let mask = rhythmicGateMask
        else { return nil }
        let ticks = max(1, rowTickCount)
        let clampedTick = min(ticks - 1, max(0, tick))
        let substep = min(multiplier - 1, (clampedTick * multiplier) / ticks)
        return mask & UInt8(1 << substep) != 0
    }

    public var tonePortamentoRate: Double? {
        guard code.uppercased() == Self.preciseTonePortamentoCode else { return nil }
        if let exactTonePortamentoRate {
            return exactTonePortamentoRate
        }
        guard argument > 0 else { return nil }
        return Self.decodedTonePortamentoRateArgument(argument)
    }

    /// Encodes a native `Gxx` rate as a compact positive floating-point value.
    /// The high nibble is a biased base-2 exponent and the low nibble is the
    /// fractional mantissa. This keeps shallow rates precise while
    /// still covering steep glides; `00` remains effect memory/continuation.
    public static func encodedTonePortamentoRateArgument(_ rate: Double) -> UInt8 {
        guard rate.isFinite, rate > 0 else { return 1 }
        var bestArgument = UInt8(1)
        var bestError = Double.greatestFiniteMagnitude
        for candidate in UInt16(1)...UInt16(UInt8.max) {
            let argument = UInt8(candidate)
            let decoded = decodedTonePortamentoRateArgument(argument)
            let error = abs(log2(decoded / rate))
            if error < bestError {
                bestArgument = argument
                bestError = error
            }
        }
        return bestArgument
    }

    public static func decodedTonePortamentoRateArgument(_ argument: UInt8) -> Double {
        guard argument > 0 else { return 0 }
        let exponent = Int(argument >> 4) - 8
        let mantissa = 1.0 + (Double(argument & 0x0F) / 16.0)
        return mantissa * pow(2.0, Double(exponent))
    }

    public var sampleOffsetFrame: Int? {
        guard code.uppercased() == Self.sampleOffsetCode else { return nil }
        if let exactSampleOffsetFrame {
            return exactSampleOffsetFrame
        }
        guard argument > 0 else { return nil }
        return Int(argument) * Self.sampleOffsetQuantumFrames
    }

    public var compatibleSampleOffsetFrame: Int? {
        guard code.uppercased() == Self.sampleOffsetCode, argument > 0 else { return nil }
        return Int(argument) * Self.sampleOffsetQuantumFrames
    }

    public func sampleOffsetFrame(playbackMode: SongPlaybackMode) -> Int? {
        guard code.uppercased() == Self.sampleOffsetCode else { return nil }
        switch playbackMode {
            case .paulincheNative:
                return exactSampleOffsetFrame ?? Int(argument) * Self.sampleOffsetQuantumFrames
            case .modCompatible:
                return sampleOffsetFrame
        }
    }
}
