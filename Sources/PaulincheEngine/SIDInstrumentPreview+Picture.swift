import Foundation
import PaulincheCore

extension SIDInstrumentPreview {
    /// What one voice reaches of the scale that three voices and the filter
    /// share. The picture is drawn on the voice's own scale.
    private static var voiceFullScale: Float { 0.25 }
    /// Share of the picture's columns that may overshoot the level the
    /// picture is drawn at.
    private static var overshootingColumnShare: Double { 0.01 }

    /// The preview note as a list draws it, or nil when `render` gives none.
    public static func waveformSummary(
        instrument: SIDInstrument,
        settings: SIDSongSettings,
        columnCount: Int,
        profile: SIDTargetProfile = .c64PAL
    ) -> WaveformSummary? {
        render(instrument: instrument, settings: settings, profile: profile).map {
            waveformSummary(of: $0, columnCount: columnCount)
        }
    }

    static func waveformSummary(of samples: [Float], columnCount: Int) -> WaveformSummary {
        let scaled = samples.map { max(-1, min(1, $0 / voiceFullScale)) }
        var summary = WaveformSummary(frames: scaled, columnCount: columnCount)
        let levels = zip(summary.minima, summary.maxima).map { max(abs($0), abs($1)) }.sorted()
        guard let loudest = levels.last else { return summary }
        // The click of a gate or of a filter that changes hands lasts a few
        // milliseconds and is often the loudest thing in the note. Drawn to
        // scale it leaves the note itself a thin line, so the display gain
        // follows the level below the loudest columns and the click clips.
        let kept = Int(Double(levels.count - 1) * (1 - overshootingColumnShare))
        summary.peak = min(loudest, levels[kept])

        // A column is shorter than one period of the note, so each holds a
        // piece of the wave and a row of them beats against the pixels of
        // the list. Reaching half a period to either side gives every
        // column the whole swing, which is the outline a list shows.
        let secondsPerColumn = Double(samples.count) / sampleRate / Double(summary.maxima.count)
        let period = 1 / (440 * pow(2, Double(note.midiNote - 69) / 12))
        let reach = Int((period / secondsPerColumn / 2).rounded(.up))
        summary.minima = widened(summary.minima, by: reach, taking: min)
        summary.maxima = widened(summary.maxima, by: reach, taking: max)
        return summary
    }

    private static func widened(_ values: [Float], by reach: Int, taking pick: (Float, Float) -> Float) -> [Float] {
        guard reach > 0 else { return values }
        return values.indices.map { index in
            let neighbours = values[max(0, index - reach)...min(values.count - 1, index + reach)]
            return neighbours.dropFirst().reduce(neighbours[neighbours.startIndex], pick)
        }
    }
}
