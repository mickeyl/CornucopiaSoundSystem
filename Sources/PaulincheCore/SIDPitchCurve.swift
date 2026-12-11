/// A transient pitch-curve experiment, not an instrument or export format.
/// Each lane advances on its own turn, interleaved round-robin. Offsets and
/// rates are in 1/256 semitone. Up to eight phases expose small ornaments
/// interleaved within an alternating sweep without adding per-call data.
public struct SIDPitchCurve: Encodable, Equatable, Sendable {
    public struct Segment: Encodable, Equatable, Sendable {
        public let value: Int
        public let rate: Int
        public let calls: Int

        public init(value: Int, rate: Int, calls: Int) {
            self.value = value
            self.rate = rate
            self.calls = calls
        }
    }

    public struct Lane: Encodable, Equatable, Sendable {
        public let segments: [Segment]
        public let loopStart: Int?

        public init(segments: [Segment], loopStart: Int? = nil) {
            self.segments = segments
            self.loopStart = loopStart
        }

        func value(at call: Int) -> Int {
            guard !segments.isEmpty else { return 0 }
            let duration = segments.reduce(0) { $0 + $1.calls }
            var position = max(0, call)
            if position >= duration, let loopStart, segments.indices.contains(loopStart) {
                let prefix = segments.prefix(loopStart).reduce(0) { $0 + $1.calls }
                position = prefix + (position - prefix) % (duration - prefix)
            }
            for segment in segments {
                if position < segment.calls { return segment.value + position * segment.rate }
                position -= segment.calls
            }
            let last = segments[segments.count - 1]
            return last.value + (last.calls - 1) * last.rate
        }
    }

    public let lanes: [Lane]

    public init?(lanes: [Lane]) {
        guard [1, 2, 4, 8].contains(lanes.count), lanes.reduce(0, { $0 + $1.segments.count }) <= 64,
              lanes.allSatisfy({ lane in
                  !lane.segments.isEmpty && (lane.loopStart.map { lane.segments.indices.contains($0) } ?? true)
                      && lane.segments.allSatisfy {
                          (1...255).contains($0.calls) && Int16(exactly: $0.value) != nil
                              && Int16(exactly: $0.rate) != nil
                              && Int16(exactly: $0.value + ($0.calls - 1) * $0.rate) != nil
                      }
              }) else { return nil }
        self.lanes = lanes
    }

    public func offset(at call: Int) -> Int {
        let call = max(0, call)
        return lanes[call % lanes.count].value(at: call / lanes.count)
    }

    /// Proposed packed payload only: lane count, two header bytes per lane,
    /// then signed 16-bit value/rate and an 8-bit duration per segment.
    /// This is a size study, not bytes emitted by the current exporter.
    public var proposedByteCount: Int { 1 + lanes.reduce(0) { $0 + 2 + 5 * $1.segments.count } }

    /// Compare single and interleaved curves, at most 1/16 semitone
    /// fitting error before the player's existing frequency quantization.
    public static func fit(offsets: [Int]) -> SIDPitchCurve? {
        guard offsets.count >= 16, offsets.allSatisfy({ Int16(exactly: $0) != nil }) else { return nil }
        let candidates = [1, 2, 4, 8].compactMap { count -> SIDPitchCurve? in
            let lanes = (0..<count).map { lane in
                fitLane(stride(from: lane, to: offsets.count, by: count).map { offsets[$0] })
            }
            return SIDPitchCurve(lanes: lanes)
        }.filter { curve in
            offsets.indices.allSatisfy { abs(curve.offset(at: $0) - offsets[$0]) <= 16 }
        }
        return candidates.min { $0.proposedByteCount < $1.proposedByteCount }
    }

    private static func fitLane(_ values: [Int]) -> Lane {
        let values = values.map { Int((Double($0) / 8).rounded()) * 8 }
        let tail = SIDSeriesShape.periodicTail(of: values, longestPeriod: 32)
        if let tail, tail.period > 1 {
            let prefix = segments(Array(values.prefix(tail.start)))
            let loop = segments(Array(values[tail.start..<(tail.start + tail.period)]))
            return Lane(segments: prefix + loop, loopStart: prefix.count)
        }
        return Lane(segments: segments(values))
    }

    private static func segments(_ values: [Int]) -> [Segment] {
        var result: [Segment] = []
        var start = 0
        while start < values.count {
            var low = -32768
            var high = 32767
            var length = 1
            while length < 255, start + length < values.count {
                let delta = Double(values[start + length] - values[start])
                let nextLow = max(low, Int(((delta - 12) / Double(length)).rounded(.up)))
                let nextHigh = min(high, Int(((delta + 12) / Double(length)).rounded(.down)))
                guard nextLow <= nextHigh else { break }
                low = nextLow
                high = nextHigh
                length += 1
            }
            let desired = length == 1 ? 0 : Int((Double(values[start + length - 1] - values[start]) / Double(length - 1)).rounded())
            result.append(Segment(value: values[start], rate: desired.clamped(to: low...high), calls: length))
            start += length
        }
        return result
    }
}
