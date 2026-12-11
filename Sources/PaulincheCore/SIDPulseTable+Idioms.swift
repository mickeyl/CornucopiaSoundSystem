extension SIDModulationTable where Target == SIDPulseWidthTarget {
    /// The share of a series' changes that have to be the idiom's.
    private static var idiomShare: Double { 0.9 }

    /// A table for a pulse width that moves in one of the two ways C64
    /// players usually move it, when `series` is a stretch of such a
    /// movement; nil otherwise. The table has the movement's shape and
    /// speed, not the stretch's every call: players skip calls in step
    /// with the song, which belongs to the tune and not to the sound.
    static func idiom(in series: [Int]) -> Self? {
        let changes = zip(series, series.dropFirst()).map { $1 - $0 }.filter { $0 != 0 }
        guard changes.count >= 8, let step = changes.map(abs).mostFrequent, step < 128 else { return nil }
        return lowByteCounter(in: series, changes: changes, step: step)
            ?? triangle(in: series, changes: changes, step: step)
    }

    /// A counter in the low byte alone: it wraps there and never reaches
    /// the high bits, which makes a sawtooth 256 wide.
    private static func lowByteCounter(in series: [Int], changes: [Int], step: Int) -> Self? {
        guard Set(series.map { $0 >> 8 }).count == 1,
              let direction = changes.first(where: { abs($0) == step })?.signum() else { return nil }
        let wrap = direction * (step - 256)
        guard changes.contains(wrap), changes.allSatisfy({ $0 == direction * step || $0 == wrap }) else { return nil }
        var value = series[0]
        var values = [value]
        for _ in 0..<512 {
            value = (value & ~0xff) | ((value + direction * step) & 0xff)
            values.append(value)
        }
        // Not the short way around the register here: the counter jumps
        // back inside its byte.
        let table = fitted(to: zip(values, values.dropFirst()).map { .add($1 - $0) })
        return table?.loopStart == nil ? nil : table
    }

    /// Up and down between two bounds at one speed.
    private static func triangle(in series: [Int], changes: [Int], step: Int) -> Self? {
        let steady = changes.filter { abs($0) == step }
        guard Double(steady.count) >= idiomShare * Double(changes.count),
              steady.contains(step), steady.contains(-step),
              let minimum = series.min(), let maximum = series.max(), maximum - minimum >= 2 * step else { return nil }
        return triangle(from: series[0], minimum: minimum, maximum: maximum, speed: step)
    }
}
