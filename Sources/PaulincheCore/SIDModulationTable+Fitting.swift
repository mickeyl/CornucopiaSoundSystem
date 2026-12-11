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
        if let tail = SIDSeriesShape.periodicTail(of: changes, longestPeriod: 512) {
            runIn = changes[..<tail.start]
            loop = changes[tail.start..<(tail.start + tail.period)]
            if loop.allSatisfy({ $0 == .add(0) }) { loop = [] }
        }
        let head = segments(for: runIn)
        let body = segments(for: loop)
        guard !head.isEmpty || !body.isEmpty else { return nil }
        guard head.count + body.count <= segmentCountRange.upperBound else {
            return Self(
                segments: Array((head + body).prefix(segmentCountRange.upperBound)),
                continuesAcrossNotes: continuesAcrossNotes
            )
        }
        return Self(
            segments: head + body,
            loopStart: body.isEmpty ? nil : head.count,
            continuesAcrossNotes: continuesAcrossNotes
        )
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
