import Foundation

/// The numbers of the sample voice, shared by the host and the 6510 player.
///
/// A sample is stored at one rate and played at its root note with one value
/// every `rootPeriodCycles` chip cycles. Other notes change the period of the
/// timer that clocks the values out; nothing is interpolated.
public enum SIDSampleVoice {
    /// Chip cycles between two values at the root note: 8,010 Hz on a PAL
    /// machine. Every value costs the 6510 `handlerCycles`, so the rate is
    /// what the frame player can spare, not what the chip could play.
    public static let rootPeriodCycles = 123
    public static let semitonesBelowRoot = 36
    /// Two semitones up is a period of 110 cycles. A badline holds the 6510
    /// for 43 cycles; a handler it catches must still be through before the
    /// timer underflows again, or that value comes a period late.
    public static let semitonesAboveRoot = 2
    public static var periodCount: Int { semitonesBelowRoot + semitonesAboveRoot + 1 }

    /// What one value costs the 6510: the interrupt entry and the mean of the
    /// player's two handlers, one per nibble of a data byte.
    public static let handlerCycles = 53

    /// Periods from `semitonesBelowRoot` under the root to
    /// `semitonesAboveRoot` over it; `sample_latch` in the player holds the
    /// same numbers less one, which is what the timer counts down from.
    public static let periods: [Int] = (0..<periodCount).map { index in
        let semitones = Double(index - semitonesBelowRoot)
        return Int((Double(rootPeriodCycles) * pow(2, -semitones / 12)).rounded())
    }

    /// A note outside the range plays at the range's end, on the host and in
    /// the player alike.
    public static func periodIndex(midiNote: Int, rootMIDINote: Int) -> Int {
        min(max(0, midiNote - rootMIDINote + semitonesBelowRoot), periodCount - 1)
    }

    public static func period(midiNote: Int, rootMIDINote: Int) -> Int {
        periods[periodIndex(midiNote: midiNote, rootMIDINote: rootMIDINote)]
    }

    public static func noteRange(rootMIDINote: Int) -> ClosedRange<Int> {
        (rootMIDINote - semitonesBelowRoot)...(rootMIDINote + semitonesAboveRoot)
    }

    /// Values per second a sample is stored at.
    public static func storageRate(clockHz: Int) -> Double {
        Double(clockHz) / Double(rootPeriodCycles)
    }

    /// How much longer the frame player takes while values are clocked out
    /// with `period` cycles between them.
    public static func callStretch(period: Int) -> Double {
        Double(period) / Double(max(1, period - handlerCycles))
    }
}
