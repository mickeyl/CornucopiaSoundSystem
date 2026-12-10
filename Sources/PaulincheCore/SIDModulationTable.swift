/// What a modulation table moves: the value's range and what a segment may
/// set besides it.
public protocol SIDModulationTarget: Sendable {
    associatedtype Setting: Codable & Equatable & Sendable

    static var valueRange: ClosedRange<Int> { get }
    static func value(of setting: Setting) -> Int
    static func normalized(_ setting: Setting) -> Setting
}

public enum SIDPulseWidthTarget: SIDModulationTarget {
    public static var valueRange: ClosedRange<Int> { SIDInstrument.pulseWidthRange }
    public static func value(of setting: Int) -> Int { setting }
    public static func normalized(_ setting: Int) -> Int { setting.clamped(to: valueRange) }
}

/// A filter segment sets resonance and mode together with the cutoff, so a
/// change of the filter's character lands in one player call.
public enum SIDFilterCutoffTarget: SIDModulationTarget {
    public static var valueRange: ClosedRange<Int> { SIDFilterSetting.cutoffRange }
    public static func value(of setting: SIDFilterSetting) -> Int { setting.cutoff }
    public static func normalized(_ setting: SIDFilterSetting) -> SIDFilterSetting { setting.normalized() }
}

public typealias SIDPulseTable = SIDModulationTable<SIDPulseWidthTarget>
public typealias SIDFilterTable = SIDModulationTable<SIDFilterCutoffTarget>

/// How a pulse width or a filter cutoff moves after a trigger: segments the
/// player works through, one per player call or one over several calls. The
/// table does not advance in the call that starts it.
///
/// A value that leaves its range wraps around, as the chip register does.
public struct SIDModulationTable<Target: SIDModulationTarget>: Codable, Equatable, Sendable {
    public static var segmentCountRange: ClosedRange<Int> { 1...64 }
    public static var callsRange: ClosedRange<Int> { 1...255 }
    public static var deltaRange: ClosedRange<Int> { -Target.valueRange.upperBound...Target.valueRange.upperBound }

    public enum Segment: Codable, Equatable, Sendable {
        /// Takes one call and puts the value where it says.
        case set(Target.Setting)
        /// Adds `delta` on each of `calls` calls. A delta of 0 waits.
        case move(delta: Int, calls: Int)

        private enum CodingKeys: String, CodingKey {
            case set
            case delta
            case calls
        }

        public init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            if let setting = try container.decodeIfPresent(Target.Setting.self, forKey: .set) {
                self = .set(setting)
            } else {
                self = .move(
                    delta: try container.decode(Int.self, forKey: .delta),
                    calls: try container.decode(Int.self, forKey: .calls)
                )
            }
        }

        public func encode(to encoder: Encoder) throws {
            var container = encoder.container(keyedBy: CodingKeys.self)
            switch self {
                case let .set(setting):
                    try container.encode(setting, forKey: .set)
                case let .move(delta, calls):
                    try container.encode(delta, forKey: .delta)
                    try container.encode(calls, forKey: .calls)
            }
        }

        func normalized() -> Segment {
            switch self {
                case let .set(setting):
                    .set(Target.normalized(setting))
                case let .move(delta, calls):
                    .move(
                        delta: delta.clamped(to: SIDModulationTable.deltaRange),
                        calls: calls.clamped(to: SIDModulationTable.callsRange)
                    )
            }
        }

        var isInRange: Bool { self == normalized() }
    }

    public var segments: [Segment]
    /// Segment the table continues with after its last. nil holds the value
    /// the last segment left.
    public var loopStart: Int?
    /// A note of the same instrument that follows keeps the value and the
    /// place in the table instead of starting both over.
    public var continuesAcrossNotes: Bool

    public init(segments: [Segment], loopStart: Int? = nil, continuesAcrossNotes: Bool = false) {
        let bounded = segments.isEmpty
            ? [Segment.move(delta: 0, calls: 1)]
            : Array(segments.prefix(Self.segmentCountRange.upperBound))
        self.segments = bounded.map { $0.normalized() }
        self.loopStart = loopStart.flatMap { bounded.indices.contains($0) ? $0 : nil }
        self.continuesAcrossNotes = continuesAcrossNotes
    }

    private enum CodingKeys: String, CodingKey {
        case segments
        case loopStart
        case continuesAcrossNotes
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            segments: try container.decode([Segment].self, forKey: .segments),
            loopStart: try container.decodeIfPresent(Int.self, forKey: .loopStart),
            continuesAcrossNotes: try container.decodeIfPresent(Bool.self, forKey: .continuesAcrossNotes) ?? false
        )
    }

    public func normalized() -> Self {
        Self(segments: segments, loopStart: loopStart, continuesAcrossNotes: continuesAcrossNotes)
    }

    public func continuingAcrossNotes() -> Self {
        Self(segments: segments, loopStart: loopStart, continuesAcrossNotes: true)
    }

    public var isInRange: Bool {
        Self.segmentCountRange.contains(segments.count)
            && segments.allSatisfy(\.isInRange)
            && (loopStart.map(segments.indices.contains) ?? true)
    }

    /// The value on each of `calls` player calls after the one that started
    /// the table at `start`, as the player computes it.
    public func values(from start: Int, calls: Int) -> [Int] {
        let modulus = Target.valueRange.upperBound + 1
        var values: [Int] = []
        values.reserveCapacity(calls)
        var value = start
        var segment: Int? = 0
        var callsLeft = 0
        while values.count < calls {
            guard let index = segment else {
                values.append(value)
                continue
            }
            switch segments[index] {
                case let .set(setting):
                    value = Target.value(of: setting)
                    callsLeft = 0
                case let .move(delta, segmentCalls):
                    if callsLeft == 0 { callsLeft = segmentCalls }
                    value = ((value + delta) % modulus + modulus) % modulus
                    callsLeft -= 1
            }
            if callsLeft == 0 { segment = index + 1 < segments.count ? index + 1 : loopStart }
            values.append(value)
        }
        return values
    }

    /// `calls` calls of `delta` each, split where a segment cannot count
    /// further.
    static func moves(delta: Int, calls: Int) -> [Segment] {
        var segments: [Segment] = []
        var left = calls
        while left > 0 {
            let part = min(left, callsRange.upperBound)
            segments.append(.move(delta: delta, calls: part))
            left -= part
        }
        return segments
    }

    /// The way from `start` to `end` in steps of `speed`, the last one as
    /// short as the distance left: full steps, then a segment that lands on
    /// `arrival` when the steps do not.
    static func approach(from start: Int, to end: Int, speed: Int, arrival: Target.Setting) -> [Segment] {
        let distance = abs(end - start)
        let delta = end > start ? speed : -speed
        guard distance % speed != 0 else { return moves(delta: delta, calls: distance / speed) }
        return moves(delta: delta, calls: distance / speed) + [.set(arrival)]
    }
}

extension SIDModulationTable where Target == SIDPulseWidthTarget {
    /// A triangle between two bounds: from `start` up to `maximum`, then
    /// back and forth between the bounds, `speed` units per call and never
    /// past a bound.
    public static func triangle(from start: Int, minimum: Int, maximum: Int, speed: Int) -> Self {
        let speed = max(1, speed)
        guard maximum > minimum else { return Self(segments: [.set(maximum)]) }
        // Standing on the upper bound, the first call only turns around.
        let rise = start == maximum
            ? [Segment.move(delta: 0, calls: 1)]
            : approach(from: start, to: maximum, speed: speed, arrival: maximum)
        let fall = approach(from: maximum, to: minimum, speed: speed, arrival: minimum)
        let climb = approach(from: minimum, to: maximum, speed: speed, arrival: maximum)
        return Self(segments: rise + fall + climb, loopStart: rise.count)
    }
}

extension SIDModulationTable where Target == SIDFilterCutoffTarget {
    /// One move of the cutoff to `target`, `speed` units per call, that stops
    /// there. nil when the cutoff is there already.
    public static func sweep(from start: SIDFilterSetting, to target: Int, speed: Int) -> Self? {
        guard target != start.cutoff else { return nil }
        var arrival = start
        arrival.cutoff = target
        return Self(segments: approach(from: start.cutoff, to: target, speed: max(1, speed), arrival: arrival))
    }
}
