/// The per-voice program a SID instrument runs after a trigger: one control
/// register state and one pitch source per step. This is what makes a SID
/// instrument more than a waveform plus an envelope.
public struct SIDStepSequence: Codable, Equatable, Sendable {
    public static let stepCountRange = 1...32
    public static let callsPerStepRange = 1...16

    public struct Step: Codable, Equatable, Sendable {
        public static let relativeSemitoneRange = -48...48

        public enum Pitch: Codable, Equatable, Sendable {
            /// Offset from the tracker note.
            case relative(semitones: Int)
            /// A fixed MIDI note that ignores the tracker note, as drum and
            /// click steps need.
            case absolute(midiNote: Int)
        }

        /// nil plays the instrument's base waveform.
        public var waveform: SIDWaveformMask?
        /// The gate bit while the tracker note is held; a released note always
        /// plays with the gate off.
        public var gate: Bool
        public var ring: Bool
        public var sync: Bool
        /// Holds the oscillator at zero, and wakes a noise register that a
        /// combined waveform has emptied. A step with it sets the phase the
        /// next step starts from.
        public var test: Bool
        public var pitch: Pitch

        public init(
            waveform: SIDWaveformMask? = nil,
            gate: Bool = true,
            ring: Bool = false,
            sync: Bool = false,
            test: Bool = false,
            pitch: Pitch = .relative(semitones: 0)
        ) {
            self.waveform = waveform
            self.gate = gate
            self.ring = ring
            self.sync = sync
            self.test = test
            self.pitch = pitch
        }

        private enum CodingKeys: String, CodingKey {
            case waveform
            case gate
            case ring
            case sync
            case test
            case pitch
        }

        public init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            waveform = try container.decodeIfPresent(SIDWaveformMask.self, forKey: .waveform)
            gate = try container.decode(Bool.self, forKey: .gate)
            ring = try container.decode(Bool.self, forKey: .ring)
            sync = try container.decode(Bool.self, forKey: .sync)
            test = try container.decodeIfPresent(Bool.self, forKey: .test) ?? false
            pitch = try container.decode(Pitch.self, forKey: .pitch)
        }
    }

    public var steps: [Step]
    /// Step the sequence continues with after its last step. nil holds the
    /// last step.
    public var loopStart: Int?
    /// Player calls each step lasts.
    public var callsPerStep: Int

    /// false for a sequence that never opens the gate: the envelope stays
    /// at zero and the voice makes no sound, while its oscillator still runs
    /// for the ring modulation and sync of the next voice.
    public var opensGate: Bool {
        steps.contains(where: \.gate)
    }

    public init(steps: [Step] = [Step()], loopStart: Int? = nil, callsPerStep: Int = 1) {
        let bounded = steps.isEmpty ? [Step()] : Array(steps.prefix(Self.stepCountRange.upperBound))
        self.steps = bounded
        self.loopStart = loopStart.flatMap { bounded.indices.contains($0) ? $0 : nil }
        self.callsPerStep = callsPerStep.clamped(to: Self.callsPerStepRange)
    }
}
