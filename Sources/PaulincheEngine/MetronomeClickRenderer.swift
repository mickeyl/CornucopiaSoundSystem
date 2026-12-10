import Foundation
import PaulincheCore

/// One metronome click: a short decaying sine, higher on the bar accent.
struct MetronomeClickVoice {
    private let sampleRate: Double
    private let lengthFrames: Int
    private var frame: Int
    private var frequency: Double = 1_250

    init(sampleRate: Double) {
        self.sampleRate = sampleRate
        lengthFrames = max(1, Int(sampleRate * 0.018))
        frame = lengthFrames
    }

    mutating func trigger(accent: Bool) {
        frame = 0
        frequency = accent ? 1_650 : 1_150
    }

    mutating func nextSample() -> Float {
        guard frame < lengthFrames else { return 0 }
        let phase = Double(frame) / sampleRate * frequency * 2 * .pi
        let envelope = exp(-Double(frame) / max(1, Double(lengthFrames) * 0.28))
        frame += 1
        return Float(sin(phase) * envelope * 0.16)
    }
}

/// The musical beat of a song: four rows, at the row length the song really
/// plays (tempo and speed, the PAL frame clock while a groove is active, or
/// the C64 frame clock of a SID song).
public enum MetronomeBeat {
    public static let rowsPerBeat = 4
    public static let beatsPerBar = 4

    public static func seconds(of song: PaulincheSong) -> Double {
        PlaybackTiming.ticksPerBeat(baseSpeed: song.speed, groove: song.groove, rowsPerBeat: rowsPerBeat)
            * PlaybackTiming.tickSeconds(of: song)
    }
}

/// Audio-thread-owned finite metronome span ahead of the song. `nextSample()`
/// becomes nil on the exact sample where the song renderer takes over.
final class RealtimeCountInRenderer: @unchecked Sendable {
    private var voice: MetronomeClickVoice
    private let framesPerBeat: Int64
    private let beatsPerBar: Int
    private var frameCounter: Int64 = 0
    private var remainingFrames: Int64

    init(sampleRate: Double, beatSeconds: Double, beats: Int, beatsPerBar: Int = MetronomeBeat.beatsPerBar) {
        voice = MetronomeClickVoice(sampleRate: sampleRate)
        framesPerBeat = max(1, Int64((max(0.01, beatSeconds) * sampleRate).rounded()))
        self.beatsPerBar = max(1, beatsPerBar)
        remainingFrames = framesPerBeat * Int64(max(0, beats))
    }

    var isActive: Bool { remainingFrames > 0 }

    func nextSample() -> Float? {
        guard remainingFrames > 0 else { return nil }
        remainingFrames -= 1
        if frameCounter % framesPerBeat == 0 {
            voice.trigger(accent: (frameCounter / framesPerBeat) % Int64(beatsPerBar) == 0)
        }
        frameCounter += 1
        return voice.nextSample()
    }
}
