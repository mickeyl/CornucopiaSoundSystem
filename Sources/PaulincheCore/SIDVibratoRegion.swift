/// A stationary, smooth pitch oscillation. This is fitting evidence, not
/// player state: the original pitches remain available for scoring.
struct SIDVibratoRegion: Sendable {
    var calls: Range<Int>
    var centre: Int
    var halfPeriod: Int

    static func find(pitches: [Int?], held: Int) -> Self? {
        let values = Array(pitches.prefix(held))
        guard values.count >= 24 else { return nil }
        var turns: [(call: Int, pitch: Int)] = []
        var direction = 0
        var lastMove = 0
        for i in values.indices.dropFirst() {
            guard let a = values[i - 1], let b = values[i] else { direction = 0; continue }
            let delta = b - a
            // Discrete chord steps are not vibrato. A large jump also
            // separates unrelated oscillations in a legato phrase.
            if abs(delta) > 160 { direction = 0; continue }
            if abs(delta) <= 3 { continue }
            let next = delta.signum()
            if direction != 0, next != direction { turns.append(((lastMove + i - 1) / 2, a)) }
            direction = next
            lastMove = i
        }
        var best: Self?
        guard turns.count >= 6 else { return nil }
        for start in 0...(turns.count - 6) {
            let first = turns[start]
            let second = turns[start + 1]
            // Quantized extrema may occupy several calls. A whole cycle
            // is more reliable than either unequal rounded half alone.
            let half = Int((Double(turns[start + 2].call - first.call) / 4).rounded()) * 2
            guard (2...126).contains(half) else { continue }
            let low = min(first.pitch, second.pitch), high = max(first.pitch, second.pitch)
            // Narrow modulation already has one integer note code; leave
            // its established tuning and vibrato fit alone.
            guard high - low >= 256, high - low <= 1536 else { continue }
            var end = start + 2
            while end < turns.count {
                let expected = (end - start) % 2 == 0 ? first.pitch : second.pitch
                guard abs(turns[end].pitch - expected) <= 24,
                      abs(turns[end].call - turns[end - 1].call - half) <= 1 else { break }
                end += 1
            }
            guard end - start >= 6 else { continue }
            let centre = (low + high) / 2
            var begin = max(0, first.call - half / 2)
            while begin > 0, let pitch = values[begin - 1], abs(pitch - centre) <= 24 { begin -= 1 }
            var last = min(values.count, turns[end - 1].call + half + 1)
            while last > turns[end - 1].call + 1, values[last - 1] == nil { last -= 1 }
            // Every intervening point must stay in the same smooth lane.
            guard (begin..<last).allSatisfy({ i in
                guard let p = values[i], p >= low - 24, p <= high + 24 else { return false }
                guard i > begin, let before = values[i - 1] else { return true }
                return abs(p - before) <= 160
            }) else { continue }
            let region = Self(calls: begin..<last, centre: centre, halfPeriod: half)
            if best == nil || region.calls.count > best!.calls.count { best = region }
        }
        return best
    }
}
