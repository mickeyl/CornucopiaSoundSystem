/// Register offsets from `$D400`.
public enum SIDRegister {
    public static let voiceStride: UInt8 = 7
    public static let frequencyLow: UInt8 = 0
    public static let frequencyHigh: UInt8 = 1
    public static let pulseWidthLow: UInt8 = 2
    public static let pulseWidthHigh: UInt8 = 3
    public static let control: UInt8 = 4
    public static let attackDecay: UInt8 = 5
    public static let sustainRelease: UInt8 = 6
    public static let filterCutoffLow: UInt8 = 0x15
    public static let filterCutoffHigh: UInt8 = 0x16
    public static let filterResonanceRouting: UInt8 = 0x17
    public static let filterModeVolume: UInt8 = 0x18

    public static let gateBit: UInt8 = 0x01
    public static let testBit: UInt8 = 0x08
}

/// One register write of a player call. A call's writes are an ordered list;
/// their position in it is the parity contract.
public struct SIDRegisterWrite: Codable, Equatable, Sendable {
    public var register: UInt8
    public var value: UInt8
    /// Chip cycles the player waits between the previous write and this one.
    /// Zero for ordinary writes, whose few cycles of instruction spacing are
    /// not part of the contract.
    public var delayCyclesBefore: UInt16

    public init(register: UInt8, value: UInt8, delayCyclesBefore: UInt16 = 0) {
        self.register = register
        self.value = value
        self.delayCyclesBefore = delayCyclesBefore
    }
}

/// What the sample voice starts or stops in a player call. The sample stream
/// itself is not part of the write list; it follows from this command.
public enum SIDSampleCommand: Codable, Equatable, Sendable {
    case none
    case start(sample: UInt8, midiNote: UInt8)
    case stop
}

/// Where the song stands in a player call, for telemetry and diagnostics.
public struct SIDCallTransport: Codable, Equatable, Sendable {
    public var order: Int = 0
    public var pattern: Int = 0
    public var row: Int = 0
    public var tick: Int = 0
    public var rowTicks: Int = 0
    /// Completed runs through the arrangement before this call.
    public var pass: Int = 0
    /// Loops of the host transport closed before this call; see
    /// `SIDHostTransport`.
    public var hostLoops: Int = 0
    /// Bit per chip voice that got a note in this call.
    public var triggeredVoices: UInt8 = 0
    /// Notes in this call that found no instrument to play.
    public var droppedTriggers: UInt8 = 0
    /// Chip voices that have played a note and so run an instrument program.
    public var soundingVoices: UInt8 = 0
    /// Sounding voices whose pitch had to be worked out anew in this call,
    /// because the note, the sequence step, a vibrato or an effect moved it.
    /// The 6510 player keeps a flag for exactly this; it is what makes a call
    /// long, and `SIDCallCostEstimator` counts on it.
    public var recomputedVoices: UInt8 = 0
    /// Recomputed voices whose pitch lies between two notes, through a slide,
    /// a portamento or a vibrato. Only these go through the frequency table's
    /// general lookup; a whole note has its frequency ready.
    public var bentVoices: UInt8 = 0
    /// Octaves the bent voices lie below the frequency table's own: the
    /// lookup shifts the table entry once for each.
    public var bentOctaveShifts: UInt8 = 0
    /// Chip voices whose pulse table worked in this call.
    public var pulseTableVoices: UInt8 = 0
    /// 1 when the filter table worked in this call.
    public var filterTableRuns: UInt8 = 0
    public var sampleCommand: SIDSampleCommand = .none

    public init() {}
}

/// The output of one player call. It is created once with room for the
/// longest possible call and refilled in place.
public struct SIDPlayerCallBuffer: Sendable {
    /// Three reset writes per voice, seven canonical writes per voice and
    /// four shared writes.
    public static let capacity = SIDVoiceLayout.chipVoiceCount * (3 + 7) + 4

    public private(set) var writes: [SIDRegisterWrite]
    public var transport = SIDCallTransport()

    public init() {
        writes = []
        writes.reserveCapacity(Self.capacity)
    }

    mutating func reset() {
        writes.removeAll(keepingCapacity: true)
        transport = SIDCallTransport()
    }

    mutating func append(_ register: UInt8, _ value: UInt8, delayCyclesBefore: UInt16 = 0) {
        writes.append(SIDRegisterWrite(register: register, value: value, delayCyclesBefore: delayCyclesBefore))
    }
}
