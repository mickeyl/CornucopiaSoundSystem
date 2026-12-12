extension SIDModulationTable {
    /// What one player call did to the value.
    enum Change: Equatable {
        case add(Int)
        case set(Target.Setting)
    }

    /// The changes between successive values, each the short way around the
    /// register.
    static func changes(between values: [Int]) -> [Change] {
        let modulus = Target.valueRange.upperBound + 1
        return zip(values, values.dropFirst()).map { before, after in
            var delta = after - before
            if delta > modulus / 2 { delta -= modulus }
            if delta < -modulus / 2 { delta += modulus }
            return .add(delta)
        }
    }

    /// The table that makes `changes`, one per player call after the one
    /// that starts it; nil when nothing changes. A series that repeats
    /// becomes a loop; one too long for a table plays its beginning.
    static func fitted(to changes: [Change], continuesAcrossNotes: Bool = false) -> Self? {
        guard changes.contains(where: { $0 != .add(0) }) else { return nil }
        var runIn = changes[...]
        var loop: ArraySlice<Change> = []
        // One observed transition cannot establish a recurring ramp.
        let shortTail = changes.count > 1 ? SIDSeriesShape.periodicTail(of: changes, longestPeriod: 512) : nil
        let tails = [shortTail, longPeriod(in: changes)].compactMap { $0 }
        if let tail = tails.min(by: { $0.start + $0.period < $1.start + $1.period }) {
            runIn = changes[..<tail.start]
            loop = changes[tail.start..<(tail.start + tail.period)]
            if loop.allSatisfy({ $0 == .add(0) }) { loop = [] }
        }
        let head = segments(for: runIn)
        let body = segments(for: loop)
        guard !head.isEmpty || !body.isEmpty else { return nil }
        guard head.count + body.count <= segmentCountRange.upperBound else {
            // Prefer a complete, bounded-error contour over a silent prefix
            // cutoff. Mode/resonance sets remain exact and are never smoothed.
            if let compact = approximated(changes, tolerance: 8), compact.count <= segmentCountRange.upperBound {
                return Self(segments: compact, continuesAcrossNotes: continuesAcrossNotes)
            }
            return Self(segments: Array((head + body).prefix(segmentCountRange.upperBound)),
                        continuesAcrossNotes: continuesAcrossNotes)
        }
        return Self(
            segments: head + body,
            loopStart: body.isEmpty ? nil : head.count,
            continuesAcrossNotes: continuesAcrossNotes
        )
    }

    /// Long periods are cheap to find in equal-change runs. Verify the
    /// candidate against every original call, including a partial final run.
    private static func longPeriod(in changes: [Change]) -> SIDSeriesShape.Tail? {
        var starts: [Int] = []
        var runs: [ChangeRun] = []
        for (index, change) in changes.enumerated() {
            if runs.last?.change == change { runs[runs.count - 1].calls += 1 }
            else { starts.append(index); runs.append(ChangeRun(change: change, calls: 1)) }
        }
        for trim in [0, 1] where runs.count > trim + 2 {
            let input = Array(runs.prefix(runs.count - trim))
            guard let tail = SIDSeriesShape.periodicTail(of: input, longestPeriod: 64) else { continue }
            let start = starts[tail.start]
            let period = input[tail.start..<(tail.start + tail.period)].reduce(0) { $0 + $1.calls }
            guard period > 512, changes.count - start >= period + (period + 1) / 2,
                  (start..<changes.count).allSatisfy({ changes[$0] == changes[start + ($0 - start) % period] }) else { continue }
            return .init(start: start, period: period)
        }
        return nil
    }

    private struct ChangeRun: Equatable {
        var change: Change
        var calls: Int
    }

    /// Integer ramps with a strict error bound on every original value.
    /// A new segment starts from the actual previous endpoint, preventing
    /// error from accumulating over a long gesture.
    private static func approximated(_ changes: [Change], tolerance: Int) -> [Segment]? {
        var result: [Segment] = []
        var index = 0
        var actual = 0
        var wanted = 0
        while index < changes.count {
            if case let .set(setting) = changes[index] {
                result.append(.set(setting))
                actual = Target.value(of: setting)
                wanted = actual
                index += 1
                continue
            }
            var low = deltaRange.lowerBound, high = deltaRange.upperBound
            var end = index
            var target = wanted
            var last: Int?
            while end < changes.count, end - index < callsRange.upperBound {
                guard case let .add(delta) = changes[end] else { break }
                target += delta
                let count = end - index + 1
                let nextLow = max(low, Int((Double(target - actual - tolerance) / Double(count)).rounded(.up)))
                let nextHigh = min(high, Int((Double(target - actual + tolerance) / Double(count)).rounded(.down)))
                guard nextLow <= nextHigh else { break }
                low = nextLow; high = nextHigh
                last = target
                end += 1
            }
            guard end > index, let last else { return nil }
            let count = end - index
            let delta = Int((Double(last - actual) / Double(count)).rounded()).clamped(to: low...high)
            result.append(.move(delta: delta, calls: count))
            actual += delta * count
            wanted = last
            index = end
            if result.count > segmentCountRange.upperBound { return nil }
        }
        return result
    }

    private static func segments(for changes: ArraySlice<Change>) -> [Segment] {
        var segments: [Segment] = []
        var index = changes.startIndex
        while index < changes.endIndex {
            switch changes[index] {
                case let .set(setting):
                    segments.append(.set(setting))
                    index += 1
                case let .add(delta):
                    var end = index
                    while end < changes.endIndex, changes[end] == .add(delta) { end += 1 }
                    segments += moves(delta: delta, calls: end - index)
                    index = end
            }
        }
        return segments
    }
}
