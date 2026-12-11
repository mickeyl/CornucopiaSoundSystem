extension SIDReperformance {
    /// A finite performance slide. The first call moves the pitch; its rate
    /// is the signed argument of 1xx/2xx, in sixteenths of a semitone. Unlike
    /// a pattern effect its lifetime is independent of tracker rows.
    public struct PitchSlide: Codable, Equatable, Sendable {
        public var firstCall: Int
        public var calls: Int
        public var rate: Int
        /// Move every N calls. Stride 2 matches a speed-2 slide's row-zero rests.
        public var stride: Int?

        public init(firstCall: Int, calls: Int, rate: Int, stride: Int = 1) {
            self.firstCall = firstCall
            self.calls = calls
            self.rate = rate
            self.stride = stride == 1 ? nil : stride.clamped(to: 1...16)
        }
    }

    /// An internal note change that keeps the gate, envelope and sequence.
    public struct LegatoNote: Codable, Equatable, Sendable {
        public var firstCall: Int
        public var midiNote: Int

        /// Explicit chord articulation may keep moving during the released envelope.
        public var continuesAfterRelease: Bool?

        public init(firstCall: Int, midiNote: Int, continuesAfterRelease: Bool = false) {
            self.firstCall = firstCall
            self.midiNote = midiNote
            self.continuesAfterRelease = continuesAfterRelease ? true : nil
        }
    }
}
