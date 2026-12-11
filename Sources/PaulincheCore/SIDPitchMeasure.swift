import Foundation

/// Reads frequency registers back as pitch, in the units of
/// `SIDFrequencyTable`: 1/256 semitone above MIDI note 0.
public enum SIDPitchMeasure {
    public static func pitch(frequency: UInt16, profile: SIDTargetProfile = .c64PAL) -> Int? {
        guard frequency != 0 else { return nil }
        let hertz = Double(frequency) * Double(profile.clockHz) / 16_777_216
        let semitones = 69 + 12 * log2(hertz / 440)
        return Int((semitones * Double(SIDFrequencyTable.unitsPerSemitone)).rounded())
    }

    public static func midiNote(ofPitch pitch: Int) -> Int {
        Int((Double(pitch) / Double(SIDFrequencyTable.unitsPerSemitone)).rounded())
    }

    /// How far a tune's notes lie from equal temperament at 440 Hz, in pitch
    /// units between minus and plus half a semitone. Tunes bring their own
    /// frequency tables: tuned to another pitch, or made for the other
    /// clock.
    public static func tuningOffset(of capture: SIDRegisterCapture, profile: SIDTargetProfile = .c64PAL) -> Int {
        let units = SIDFrequencyTable.unitsPerSemitone
        var histogram = [Int](repeating: 0, count: units)
        for voice in 0..<SIDVoiceLayout.chipVoiceCount {
            var previous: UInt16 = 0
            for frame in capture.frames {
                let registers = frame.voice(voice)
                defer { previous = registers.frequency }
                // A frequency that stays is a note; one that moves is a
                // vibrato or a slide and says nothing about the tuning.
                guard registers.isGated, registers.isPitched, !registers.waveform.contains(.noise),
                      registers.frequency == previous,
                      let pitch = pitch(frequency: registers.frequency, profile: profile) else { continue }
                histogram[((pitch % units) + units) % units] += 1
            }
        }
        guard histogram.contains(where: { $0 > 0 }) else { return 0 }
        // Rounding spreads one tuning over neighbouring units, more so in
        // the low octaves.
        let spread = 6
        let densest = (0..<units).max { density(of: histogram, around: $0, spread: spread) < density(of: histogram, around: $1, spread: spread) } ?? 0
        return densest >= units / 2 ? densest - units : densest
    }

    private static func density(of histogram: [Int], around centre: Int, spread: Int) -> Int {
        (-spread...spread).reduce(0) { $0 + histogram[((centre + $1) % histogram.count + histogram.count) % histogram.count] }
    }
}
