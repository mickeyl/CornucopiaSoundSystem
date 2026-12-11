extension SIDReperformance {
    /// A finite performance slide. The first call moves the pitch; its rate
    /// is the signed argument of 1xx/2xx, in sixteenths of a semitone. Unlike
    /// a pattern effect its lifetime is independent of tracker rows.
    public struct PitchSlide: Codable, Equatable, Sendable {
        public var firstCall: Int
        public var calls: Int
        public var rate: Int

        public init(firstCall: Int, calls: Int, rate: Int) {
            self.firstCall = firstCall
            self.calls = calls
            self.rate = rate
        }
    }
}
