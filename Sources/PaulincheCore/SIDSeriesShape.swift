/// Finds the shortest program that plays a series: a run-in, then a part
/// that repeats to the end. The step sequence and the modulation tables of
/// an imported instrument are both fitted with it.
enum SIDSeriesShape {
    struct Tail: Equatable {
        /// Index the repeating part starts at.
        var start: Int
        /// Its length; 1 means the series ends on a value that stays.
        var period: Int
    }

    /// The repeating end of `series` with the smallest `start + period`,
    /// nil when the series ends on something not seen before. A period has
    /// to be seen one and a half times to count.
    static func periodicTail<Element: Equatable>(of series: [Element], longestPeriod: Int) -> Tail? {
        var best: Tail?
        guard series.count >= 2 else { return series.isEmpty ? nil : Tail(start: 0, period: 1) }
        for period in 1...max(1, min(longestPeriod, series.count - 1)) {
            var start = 0
            var index = series.count - period - 1
            while index >= 0 {
                if series[index] != series[index + period] {
                    start = index + 1
                    break
                }
                index -= 1
            }
            guard series.count - start >= period + (period + 1) / 2 else { continue }
            if best == nil || start + period < best!.start + best!.period {
                best = Tail(start: start, period: period)
            }
        }
        return best
    }

    struct StepProgram<State: Equatable> {
        var steps: [State]
        var loopStart: Int?
        var callsPerStep: Int
        /// false when the series did not fit and the program plays only its
        /// beginning.
        var isExact: Bool
    }

    /// The shortest step program for one state per player call.
    static func stepProgram<State: Equatable>(
        for states: [State],
        longestProgram: Int = SIDStepSequence.stepCountRange.upperBound
    ) -> StepProgram<State> {
        var best: StepProgram<State>?
        for callsPerStep in SIDStepSequence.callsPerStepRange {
            guard let blocks = blocks(of: states, length: callsPerStep) else { continue }
            let candidate: StepProgram<State>
            if let tail = periodicTail(of: blocks, longestPeriod: longestProgram) {
                candidate = StepProgram(
                    steps: Array(blocks[..<(tail.start + tail.period)]),
                    loopStart: tail.period == 1 ? nil : tail.start,
                    callsPerStep: callsPerStep,
                    isExact: true
                )
            } else {
                candidate = StepProgram(steps: blocks, loopStart: nil, callsPerStep: callsPerStep, isExact: true)
            }
            guard candidate.steps.count <= longestProgram else { continue }
            if best == nil || candidate.steps.count < best!.steps.count { best = candidate }
        }
        return best ?? StepProgram(
            steps: Array(states.prefix(longestProgram)), loopStart: nil, callsPerStep: 1, isExact: false
        )
    }

    /// `states` in pieces of `length` calls, nil when a piece changes
    /// inside. The last piece may be cut short.
    private static func blocks<State: Equatable>(of states: [State], length: Int) -> [State]? {
        var blocks: [State] = []
        var index = 0
        while index < states.count {
            let piece = states[index..<min(index + length, states.count)]
            guard piece.allSatisfy({ $0 == piece.first }) else { return nil }
            blocks.append(states[index])
            index += length
        }
        return blocks
    }
}
