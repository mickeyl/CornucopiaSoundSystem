import Foundation
import PaulincheCore

/// A question to a recording before the model grows: how many of the calls
/// whose pitch the imported instruments miss would one constant per
/// instrument put right, and is that constant one of pitch or of frequency?
/// It counts, it changes nothing.
struct SIDPitchStudy: Encodable {
    var compared = 0
    var matching = 0
    /// With the best offset in pitch units for each instrument.
    var perInstrumentPitch = 0
    /// With the best offset added to the frequency register instead.
    var perInstrumentFrequency = 0
    /// The same two with an offset for each instrument on each voice.
    var perVoicePitch = 0
    var perVoiceFrequency = 0

    private struct Sample {
        var playedPitch: Int
        var wantedPitch: Int
        var capturedFrequency: Int
        var playedFrequency: Int
    }

    private static let tolerance = SIDFitScore.pitchTolerance
    private static let furthestOffset = SIDFrequencyTable.unitsPerSemitone / 2

    init(result: SIDSoundImport, capture: SIDRegisterCapture, profile: SIDTargetProfile = .c64PAL) {
        guard let played = result.playback() else { return }
        var byInstrument: [Int: [Sample]] = [:]
        var byVoice: [[Int]: [Sample]] = [:]
        let tuning = pow(2, Double(result.tuningOffset) / Double(12 * SIDFrequencyTable.unitsPerSemitone))
        for voice in 0..<SIDVoiceLayout.chipVoiceCount {
            let notes = result.notes.filter { $0.voice == voice }
            for (index, note) in notes.enumerated() {
                let next = index + 1 < notes.count ? notes[index + 1].frame : capture.frames.count
                let end = min(note.releaseFrame ?? next, next, capture.frames.count, played.frames.count)
                for frame in note.frame..<max(note.frame, end) {
                    let captured = capture.frames[frame].voice(voice)
                    let other = played.frames[frame].voice(voice)
                    guard captured.isPitched, !captured.waveform.contains(.noise),
                          let wanted = SIDPitchMeasure.pitch(frequency: captured.frequency, profile: profile),
                          let playedPitch = SIDPitchMeasure.pitch(frequency: other.frequency, profile: profile)
                    else { continue }
                    let sample = Sample(
                        playedPitch: playedPitch,
                        wantedPitch: wanted - result.tuningOffset,
                        capturedFrequency: Int(captured.frequency),
                        playedFrequency: Int((Double(other.frequency) * tuning).rounded())
                    )
                    byInstrument[note.instrument, default: []].append(sample)
                    byVoice[[note.instrument, voice], default: []].append(sample)
                }
            }
        }
        for samples in byInstrument.values {
            compared += samples.count
            matching += Self.matches(samples, pitchOffset: 0)
            perInstrumentPitch += Self.bestWithPitchOffset(samples)
            perInstrumentFrequency += Self.bestWithFrequencyOffset(samples, profile: profile, tuningOffset: result.tuningOffset)
        }
        for samples in byVoice.values {
            perVoicePitch += Self.bestWithPitchOffset(samples)
            perVoiceFrequency += Self.bestWithFrequencyOffset(samples, profile: profile, tuningOffset: result.tuningOffset)
        }
    }

    private static func matches(_ samples: [Sample], pitchOffset: Int) -> Int {
        samples.count { abs($0.wantedPitch - $0.playedPitch - pitchOffset) <= tolerance }
    }

    private static func bestWithPitchOffset(_ samples: [Sample]) -> Int {
        stride(from: -furthestOffset, through: furthestOffset, by: 16)
            .map { matches(samples, pitchOffset: $0) }
            .max() ?? 0
    }

    private static func bestWithFrequencyOffset(_ samples: [Sample], profile: SIDTargetProfile, tuningOffset: Int) -> Int {
        var counts: [Int: Int] = [:]
        for sample in samples {
            counts[sample.capturedFrequency - sample.playedFrequency, default: 0] += 1
        }
        let candidates = counts.sorted { ($0.value, -abs($0.key)) > ($1.value, -abs($1.key)) }.prefix(12).map(\.key) + [0]
        return candidates.map { offset in
            samples.count { sample in
                let moved = sample.playedFrequency + offset
                guard moved > 0, moved <= Int(UInt16.max),
                      let pitch = SIDPitchMeasure.pitch(frequency: UInt16(moved), profile: profile) else { return false }
                return abs(sample.wantedPitch + tuningOffset - pitch) <= tolerance
            }
        }.max() ?? 0
    }
}
