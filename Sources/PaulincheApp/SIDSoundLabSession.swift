import Foundation
import Observation
import PaulincheCore
import PaulincheEngine
import PaulincheIO

/// One recorded tune in the sound lab: what the import found, which of its
/// sounds the user wants, and both sides of each sound for the ear.
@MainActor
@Observable
final class SIDSoundLabSession: Identifiable {
    /// A sound, or the whole tune, as recorded and as the instruments play
    /// it. Each side is a sample so that the app's preview plays it and
    /// draws its playhead.
    struct Audition: Sendable {
        var recorded: SampleInstrument
        /// nil when the instruments do not compile.
        var fitted: SampleInstrument?
    }

    enum TuneAudition {
        case notRendered
        case rendering
        case ready(Audition)
        case failed
    }

    enum Order: String, CaseIterable, Identifiable {
        case mostUsed
        case bestMatch
        case worstMatch

        var id: Self { self }
    }

    /// Seconds of a tune the lab offers to record.
    static let recordingLengths: [Double] = [30, 60, 90, 180]
    static let defaultSeconds = 90.0

    let id = UUID()
    let fileURL: URL
    let imported: SIDTuneSoundImport
    /// Seconds of the tune that were recorded.
    let seconds: Double
    /// Indices of the sounds that go into a song.
    var chosenSounds: Set<Int>
    var order = Order.mostUsed
    private(set) var soundAuditions: [Int: Audition] = [:]
    private(set) var tuneAudition = TuneAudition.notRendered
    @ObservationIgnored private let renderer = Renderer()

    init(fileURL: URL, imported: SIDTuneSoundImport, seconds: Double) {
        self.fileURL = fileURL
        self.imported = imported
        self.seconds = seconds
        chosenSounds = Set(imported.result.sounds.indices)
    }

    var sounds: [SIDSoundImport.Sound] { imported.result.sounds }

    var orderedSounds: [Int] {
        switch order {
            case .mostUsed:
                Array(sounds.indices)
            case .bestMatch:
                sounds.indices.sorted { (sounds[$0].score.voice.share, $1) > (sounds[$1].score.voice.share, $0) }
            case .worstMatch:
                sounds.indices.sorted { (sounds[$0].score.voice.share, $0) < (sounds[$1].score.voice.share, $1) }
        }
    }

    /// The chosen sounds, most used first.
    var chosenInstruments: [SIDInstrument] {
        chosenSounds.sorted().map { sounds[$0].instrument }
    }

    /// The song of the chosen sounds: one pattern per sound, as the import
    /// makes it for all of them.
    var song: PaulincheSong {
        var chosen = imported.result
        chosen.sounds = chosenSounds.sorted().map { sounds[$0] }
        return chosen.song(title: "\(imported.title) (sounds)")
    }

    /// Renders both sides of a sound unless they are there. A render runs
    /// the chip for the length of the sound, so it happens off the main
    /// actor, one at a time.
    func prepareAudition(ofSound index: Int) async {
        guard sounds.indices.contains(index), soundAuditions[index] == nil else { return }
        let sound = sounds[index]
        let names = (SIDSoundLabText.recordingName(of: sound), SIDSoundLabText.instrumentName(of: sound))
        // A render that finished is kept even when its row has scrolled
        // away meanwhile.
        guard let audition = await renderer.audition(of: sound, settings: imported.result.settings, names: names) else {
            return
        }
        soundAuditions[index] = audition
    }

    func prepareTuneAudition() async {
        guard case .notRendered = tuneAudition else { return }
        tuneAudition = .rendering
        let names = (SIDSoundLabText.tuneRecordingName(of: imported), SIDSoundLabText.tuneImportName(of: imported))
        let audition = await renderer.audition(
            ofTune: imported.recording.capture, import: imported.result, names: names
        )
        tuneAudition = audition.map(TuneAudition.ready) ?? .failed
    }

    private actor Renderer {
        func audition(
            of sound: SIDSoundImport.Sound,
            settings: SIDSongSettings,
            names: (recorded: String, fitted: String)
        ) -> Audition? {
            guard !Task.isCancelled,
                  let rendering = try? SIDSoundAuditionRenderer.render(sound: sound, settings: settings)
            else { return nil }
            return Self.audition(of: rendering, names: names)
        }

        func audition(
            ofTune recording: SIDRegisterCapture,
            import result: SIDSoundImport,
            names: (recorded: String, fitted: String)
        ) -> Audition? {
            guard let rendering = try? SIDSoundAuditionRenderer.render(tune: recording, import: result) else {
                return nil
            }
            return Self.audition(of: rendering, names: names)
        }

        private static func audition(
            of rendering: SIDSoundAuditionRenderer.Rendering,
            names: (recorded: String, fitted: String)
        ) -> Audition {
            Audition(
                recorded: sample(named: names.recorded, frames: rendering.recorded),
                fitted: rendering.fitted.map { sample(named: names.fitted, frames: $0) }
            )
        }

        private static func sample(named name: String, frames: [Float]) -> SampleInstrument {
            SampleInstrument(
                name: name,
                metadata: SampleMetadata(
                    frameCount: frames.count, sampleRate: SIDSoundAuditionRenderer.sampleRate, channelCount: 1
                ),
                frames: frames
            )
        }
    }
}
