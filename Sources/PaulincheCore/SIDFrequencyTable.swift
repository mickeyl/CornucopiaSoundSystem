import Foundation

/// The integer pitch contract shared by the host kernel and the 6510 player.
///
/// Pitch is a count of 1/256 semitones above MIDI note 0. Conversion to the
/// 16-bit frequency register uses one table of the reference octave at 1/16
/// semitone resolution; every other octave is that entry shifted. Shifts are
/// exact on both sides, so no multiplication and no floating point reaches
/// the target, and both sides read the same generated numbers.
public struct SIDFrequencyTable: Equatable, Sendable {
    public static let unitsPerSemitone = 256
    public static let entriesPerOctave = 12 * 16
    /// Octave whose entries are stored unshifted: MIDI notes 84...95.
    public static let referenceOctave = 7
    private static let unitsPerEntry = 16

    public let entries: [UInt16]
    /// Highest pitch whose frequency still fits the 16-bit register.
    public let maximumPitch: Int

    public init(clockHz: Int) {
        let referenceNote = Double(Self.referenceOctave * 12)
        let entries = (0..<Self.entriesPerOctave).map { index -> UInt16 in
            let note = referenceNote + Double(index) / 16
            let hertz = 440 * pow(2, (note - 69) / 12)
            return UInt16((hertz * 16_777_216 / Double(clockHz)).rounded())
        }
        self.entries = entries
        // One octave above the reference doubles the entry, which overflows
        // the register a little past MIDI note 106.
        let lastDoubling = entries.lastIndex { Int($0) * 2 <= Int(UInt16.max) } ?? 0
        let lastIndex = (Self.referenceOctave + 1) * Self.entriesPerOctave + lastDoubling
        self.maximumPitch = lastIndex * Self.unitsPerEntry + (Self.unitsPerEntry - 1)
    }

    public var maximumMIDINote: Int { maximumPitch / Self.unitsPerSemitone }

    public static func pitch(midiNote: Int) -> Int {
        midiNote * unitsPerSemitone
    }

    /// The frequency-register value of a pitch. Out-of-range pitches clamp;
    /// octaves below the reference round to nearest when shifted.
    public func frequency(forPitch pitch: Int) -> UInt16 {
        let index = min(max(pitch, 0), maximumPitch) / Self.unitsPerEntry
        let octave = index / Self.entriesPerOctave
        let entry = entries[index % Self.entriesPerOctave]
        guard octave <= Self.referenceOctave else { return entry << 1 }
        let shift = Self.referenceOctave - octave
        guard shift > 0 else { return entry }
        return (entry >> shift) + ((entry >> (shift - 1)) & 1)
    }

    /// How often the lookup shifts the table entry for a pitch: once per
    /// octave below the table's own. The 6510 player loops as often.
    public func octaveShifts(forPitch pitch: Int) -> Int {
        let octave = min(max(pitch, 0), maximumPitch) / Self.unitsPerEntry / Self.entriesPerOctave
        return max(0, Self.referenceOctave - octave)
    }
}
