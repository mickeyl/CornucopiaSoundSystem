/// Measurements of pitch movement before instrument fitting. These describe
/// evidence in a capture; they do not merge notes or assert a player's intent.
public struct SIDPitchGestureStudy: Codable, Equatable, Sendable {
    public enum Kind: String, Codable, Sendable {
        case constant, frequencyLinear, pitchLinear, vibrato, arpeggio, alternating, unresolved
    }

    public struct Segment: Codable, Equatable, Sendable {
        public var firstCall: Int
        public var lastCall: Int
        public var kind: Kind
        /// Least-squares slope in frequency-register units or pitch units.
        public var slope: Double
    }

    public struct Observation: Codable, Equatable, Sendable {
        public var startFrame: Int
        public var voice: Int
        public var kind: Kind
        public var segments: [Segment]
        public var legatoCandidate: Bool
    }

    public var observations: [Observation]

    public init(capture: SIDRegisterCapture, profile: SIDTargetProfile = .c64PAL) {
        let performances = SIDTraceSegmenter.performances(in: capture)
        observations = performances.map { Self.observe($0, profile: profile) }
        for index in observations.indices.dropFirst() {
            let previous = performances[index - 1]
            let current = performances[index]
            guard previous.voice == current.voice,
                  current.frames[0].voice.attackDecay >> 4 == 0 else { continue }
            let gap = current.startFrame - previous.startFrame - previous.heldFrames
            guard (0...3).contains(gap),
                  let segment = observations[index - 1].segments.last,
                  segment.lastCall >= previous.heldFrames - 4,
                  let target = SIDPitchMeasure.pitch(frequency: current.frames[0].voice.frequency, profile: profile),
                  let end = previous.frames.prefix(previous.heldFrames).last.flatMap({
                      SIDPitchMeasure.pitch(frequency: $0.voice.frequency, profile: profile)
                  }), abs(target - end) <= SIDFitScore.pitchTolerance else { continue }
            observations[index].legatoCandidate = true
        }
    }

    static func observe(_ performance: CapturedSIDPerformance, profile: SIDTargetProfile) -> Observation {
        let held = Array(performance.frames.prefix(min(performance.heldFrames, performance.frames.count)))
        let pitches = held.map { frame -> Int? in
            guard frame.voice.isPitched, !frame.voice.waveform.contains(.noise) else { return nil }
            return SIDPitchMeasure.pitch(frequency: frame.voice.frequency, profile: profile)
        }
        var observation = Observation(
            startFrame: performance.startFrame, voice: performance.voice,
            kind: .unresolved, segments: [], legatoCandidate: false
        )
        guard pitches.count >= 2 else { return observation }
        if pitches.contains(where: { $0 == nil }) {
            var first = 0
            var kinds: [Kind] = []
            while first < pitches.count {
                guard pitches[first] != nil else { first += 1; continue }
                var end = first + 1
                while end < pitches.count, pitches[end] != nil { end += 1 }
                let piece = CapturedSIDPerformance(
                    voice: performance.voice, startFrame: performance.startFrame + first,
                    frames: Array(held[first..<end]), heldFrames: end - first
                )
                let measured = observe(piece, profile: profile)
                kinds.append(measured.kind)
                observation.segments += measured.segments.map { segment in
                    var shifted = segment
                    shifted.firstCall += first
                    shifted.lastCall += first
                    return shifted
                }
                first = end
            }
            observation.kind = kinds.contains(.alternating) ? .alternating
                : observation.segments.max(by: { $0.lastCall - $0.firstCall < $1.lastCall - $1.firstCall })?.kind
                    ?? kinds.first(where: { $0 != .unresolved && $0 != .constant }) ?? .unresolved
            return observation
        }
        let pitch = pitches.compactMap { $0 }.map(Double.init)
        let frequency = held.map { Double($0.voice.frequency) }
        let span = pitch.max()! - pitch.min()!
        if span <= Double(SIDFitScore.pitchTolerance) {
            observation.kind = .constant
            return observation
        }
        // A two-call carrier must be recognised before looking for a slide:
        // each parity layer can be smooth while the combined voice is not.
        if pitch.count >= 16 {
            let differences = zip(pitch, pitch.dropFirst()).map { $1 - $0 }
            let flips = zip(differences, differences.dropFirst()).filter { $0 * $1 < 0 }.count
            let even = pitch.enumerated().filter { $0.offset % 2 == 0 }.map(\.element)
            let odd = pitch.enumerated().filter { $0.offset % 2 == 1 }.map(\.element)
            let smooth = [even, odd].contains { layer in
                let moves = zip(layer, layer.dropFirst()).map { $1 - $0 }
                return (layer.max()! - layer.min()! >= 256)
                    && max(moves.filter { $0 >= -16 }.count, moves.filter { $0 <= 16 }.count) >= moves.count * 9 / 10
            }
            if smooth, flips * 10 >= max(1, differences.count - 1) * 8 {
                observation.kind = .alternating
                return observation
            }
        }
        // Find exact frequency ramps first. Otherwise a loose pitch fit
        // straddling a hold/ramp boundary can hide a later exact ramp.
        for kind in [Kind.frequencyLinear, .pitchLinear] {
            let values = kind == .frequencyLinear ? frequency : pitch
            let tolerance = kind == .frequencyLinear ? 1.5 : 20.0
            var call = 0
            while call + 8 < pitch.count {
                if let occupied = observation.segments.first(where: { ($0.firstCall...$0.lastCall).contains(call) }) {
                    call = occupied.lastCall + 1
                    continue
                }
                let limit = observation.segments.filter { $0.firstCall > call }.map { $0.firstCall - 1 }.min()
                    ?? (values.count - 1)
                var end = call + 8
                guard end <= limit,
                      let line = linear(values, from: call, through: end, tolerance: tolerance) else { call += 1; continue }
                var slope = line
                while end < limit,
                      let next = linear(values, from: call, through: end + 1, tolerance: tolerance) {
                    end += 1
                    slope = next
                }
                guard abs(pitch[end] - pitch[call]) >= 128 else { call += 1; continue }
                observation.segments.append(Segment(firstCall: call, lastCall: end, kind: kind, slope: slope))
                call = end + 1
            }
        }
        observation.segments.sort { $0.firstCall < $1.firstCall }
        if let longest = observation.segments.max(by: { $0.lastCall - $0.firstCall < $1.lastCall - $1.firstCall }) {
            observation.kind = longest.kind
        } else {
            let notes = pitch.map { Int(($0 / 256).rounded()) }
            if let tail = SIDSeriesShape.periodicTail(of: notes, longestPeriod: 16), tail.period > 1,
               Set(notes.suffix(from: tail.start)).count > 1 {
                observation.kind = .arpeggio
            } else {
                let differences = zip(pitch, pitch.dropFirst()).map { $1 - $0 }.filter { abs($0) > 2 }
                let flips = zip(differences, differences.dropFirst()).filter { $0 * $1 < 0 }.count
                if flips >= 3, span < 512 { observation.kind = .vibrato }
            }
        }
        return observation
    }

    private static func linear(_ values: [Double], from first: Int, through last: Int, tolerance: Double) -> Double? {
        let count = Double(last - first + 1)
        let meanX = Double(last - first) / 2
        let meanY = values[first...last].reduce(0, +) / count
        var numerator = 0.0
        var denominator = 0.0
        for index in first...last {
            let x = Double(index - first) - meanX
            numerator += x * (values[index] - meanY)
            denominator += x * x
        }
        let slope = numerator / denominator
        guard abs(slope) > 0 else { return nil }
        for index in first...last {
            let predicted = meanY + slope * (Double(index - first) - meanX)
            if abs(values[index] - predicted) > tolerance { return nil }
        }
        return slope
    }
}
