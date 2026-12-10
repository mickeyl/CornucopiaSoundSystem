/// A triangle vibrato built from additions alone so the 6510 player needs no
/// multiplication: after `delayCalls` the pitch moves by `step` per player
/// call and reverses every `halfPeriodCalls` calls, starting upward from the
/// centre. Peak deviation is `step * halfPeriodCalls / 2`.
public struct SIDVibrato: Codable, Equatable, Sendable {
    public static let delayRange = 0...255
    public static let halfPeriodRange = 2...126
    public static let stepRange = 1...255

    public var delayCalls: Int
    /// Player calls from one extreme to the other. Even, so the triangle is
    /// symmetric around the note.
    public var halfPeriodCalls: Int
    /// Pitch change per player call in 1/256 semitone.
    public var step: Int

    public init(delayCalls: Int = 0, halfPeriodCalls: Int, step: Int) {
        self.delayCalls = delayCalls.clamped(to: Self.delayRange)
        self.halfPeriodCalls = (halfPeriodCalls.clamped(to: Self.halfPeriodRange) / 2) * 2
        self.step = step.clamped(to: Self.stepRange)
    }
}

/// What an instrument does with the chip's one filter while it owns it: a
/// start state and an optional table that moves it from there.
public struct SIDFilterProgram: Codable, Equatable, Sendable {
    public var start: SIDFilterSetting
    public var table: SIDFilterTable?

    public init(start: SIDFilterSetting = SIDFilterSetting(), table: SIDFilterTable? = nil) {
        self.start = start
        self.table = table
    }

    /// A program whose cutoff moves to `target` at `speed` units per call
    /// and stays there.
    public static func sweep(from start: SIDFilterSetting, to target: Int, speed: Int) -> SIDFilterProgram {
        SIDFilterProgram(start: start, table: .sweep(from: start, to: target, speed: speed))
    }

    private enum CodingKeys: String, CodingKey {
        case start
        case table
    }

    /// Projects written before the table existed hold one linear sweep.
    private enum LegacyKeys: String, CodingKey {
        case sweep
    }

    private struct LegacySweep: Decodable {
        var target: Int
        var speed: Int
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        start = try container.decode(SIDFilterSetting.self, forKey: .start)
        if let table = try container.decodeIfPresent(SIDFilterTable.self, forKey: .table) {
            self.table = table
        } else {
            let sweep = try decoder.container(keyedBy: LegacyKeys.self).decodeIfPresent(LegacySweep.self, forKey: .sweep)
            table = sweep.flatMap { .sweep(from: start, to: $0.target, speed: $0.speed) }
        }
    }
}
