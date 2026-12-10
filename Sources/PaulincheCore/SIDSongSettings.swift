public enum SIDChipModel: String, Codable, CaseIterable, Equatable, Sendable {
    case mos6581
    case csg8580
}

/// Driver behaviour around a note trigger. `short300` resets the envelope with
/// the test bit, waits 300 chip cycles inside the same player call and only
/// then writes the new note; see "Hard restart" in SID_TARGET_PLAN.md.
public enum SIDHardRestartMode: String, Codable, CaseIterable, Equatable, Sendable {
    case off
    case short300

    public static let short300GapCycles = 300
}

public struct SIDFilterMode: OptionSet, Codable, Hashable, Sendable {
    private static let validBits: UInt8 = 0x70

    public let rawValue: UInt8

    public init(rawValue: UInt8) {
        self.rawValue = rawValue & Self.validBits
    }

    public static let lowPass = SIDFilterMode(rawValue: 0x10)
    public static let bandPass = SIDFilterMode(rawValue: 0x20)
    public static let highPass = SIDFilterMode(rawValue: 0x40)
    public static let all = SIDFilterMode(rawValue: validBits)
}

/// One complete state of the chip's single filter: the 11-bit cutoff, the
/// 4-bit resonance and the mode bits of `$D418`.
public struct SIDFilterSetting: Codable, Equatable, Sendable {
    public static let cutoffRange = 0...2047
    public static let resonanceRange = 0...15

    public var cutoff: Int
    public var resonance: Int
    public var mode: SIDFilterMode

    public init(cutoff: Int = 1024, resonance: Int = 0, mode: SIDFilterMode = .lowPass) {
        self.cutoff = cutoff.clamped(to: Self.cutoffRange)
        self.resonance = resonance.clamped(to: Self.resonanceRange)
        self.mode = mode
    }

    public var isInRange: Bool {
        Self.cutoffRange.contains(cutoff) && Self.resonanceRange.contains(resonance)
    }
}

/// Properties of the one chip all voices of a SID song share. They live on the
/// song because one physical chip has one model, one master volume and one
/// filter; none of them is expressible per instrument on the target.
public struct SIDSongSettings: Codable, Equatable, Sendable {
    public static let masterVolumeRange = 0...15

    public var chipModel: SIDChipModel
    public var masterVolume: Int
    public var hardRestart: SIDHardRestartMode
    /// Filter state while no instrument's filter program owns the filter.
    public var idleFilter: SIDFilterSetting

    public init(
        chipModel: SIDChipModel = .mos6581,
        masterVolume: Int = 15,
        hardRestart: SIDHardRestartMode = .short300,
        idleFilter: SIDFilterSetting = SIDFilterSetting()
    ) {
        self.chipModel = chipModel
        self.masterVolume = masterVolume.clamped(to: Self.masterVolumeRange)
        self.hardRestart = hardRestart
        self.idleFilter = idleFilter
    }
}
