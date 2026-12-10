/// A triangle sweep of the pulse width between two bounds. It starts at the
/// instrument's pulse width moving up and advances once per player call after
/// the trigger call.
public struct SIDPulseWidthProgram: Codable, Equatable, Sendable {
    public static let speedRange = 1...255

    public var minimum: Int
    public var maximum: Int
    /// Pulse-width units per player call.
    public var speed: Int

    public init(minimum: Int, maximum: Int, speed: Int) {
        let low = minimum.clamped(to: SIDInstrument.pulseWidthRange)
        let high = maximum.clamped(to: SIDInstrument.pulseWidthRange)
        self.minimum = min(low, high)
        self.maximum = max(low, high)
        self.speed = speed.clamped(to: Self.speedRange)
    }
}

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
/// start state and an optional linear cutoff move that stops at its target.
public struct SIDFilterProgram: Codable, Equatable, Sendable {
    public struct Sweep: Codable, Equatable, Sendable {
        public static let speedRange = 1...255

        public var target: Int
        /// Cutoff units per player call toward `target`.
        public var speed: Int

        public init(target: Int, speed: Int) {
            self.target = target.clamped(to: SIDFilterSetting.cutoffRange)
            self.speed = speed.clamped(to: Self.speedRange)
        }
    }

    public var start: SIDFilterSetting
    public var sweep: Sweep?

    public init(start: SIDFilterSetting = SIDFilterSetting(), sweep: Sweep? = nil) {
        self.start = start
        self.sweep = sweep
    }
}
