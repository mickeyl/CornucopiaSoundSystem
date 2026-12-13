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

    enum Arrangement {
        case preparing
        case ready(SIDSongSketch, targetBlocked: Bool)
        case failed(String)
    }

    private(set) var arrangement = Arrangement.preparing

    func prepareArrangement() async {
        guard case .preparing = arrangement else { return }
        let imported = imported
        let result = await Task.detached(priority: .userInitiated) {
            Result {
                let sketch = try SIDSongSketch(imported: imported.result, title: imported.title)
                return (sketch, SIDTargetAnalyzer.analyze(song: sketch.song).status == .blocked)
            }
        }.value
        guard !Task.isCancelled else { return }
        switch result {
            case let .success((sketch, blocked)):
                arrangement = .ready(sketch, targetBlocked: blocked)
            case let .failure(SIDSongSketch.Failure.compilation(issue)):
                arrangement = .failed(SIDCompileIssueDescription.text(for: issue))
            case .failure(SIDSongSketch.Failure.tooLong):
                arrangement = .failed(SIDStrings.text("Too many rows. Record a shorter interval."))
            case .failure:
                arrangement = .failed(SIDStrings.text("No playable arrangement could be reconstructed."))
        }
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
    /// Sounds whose render failed.
    private(set) var failedSounds: Set<Int> = []
    private(set) var tuneAudition = TuneAudition.notRendered
    @ObservationIgnored private var soundsInRender: Set<Int> = []
    @ObservationIgnored private var tuneRender: Task<Void, Never>?
    @ObservationIgnored private let soundRenderer = Renderer()
    /// The tune takes seconds; on a renderer of its own it does not hold
    /// up the rows that come into view meanwhile.
    @ObservationIgnored private let tuneRenderer = Renderer()

    init(fileURL: URL, imported: SIDTuneSoundImport, seconds: Double) {
        self.fileURL = fileURL
        self.imported = imported
        self.seconds = seconds
        chosenSounds = Set(0..<(imported.result.sounds.count + (imported.result.digi?.sounds.count ?? 0)))
    }

    var sounds: [SIDSoundImport.Sound] { imported.result.sounds }

    var soundCount: Int { sounds.count + (imported.result.digi?.sounds.count ?? 0) }
    var allSoundIndices: Range<Int> { 0..<soundCount }
    var digiIndices: Range<Int> { sounds.count..<soundCount }

    var chosenSoundInstruments: [Instrument] {
        chosenSounds.sorted().compactMap { index in
            if sounds.indices.contains(index) { return .sid(sounds[index].instrument) }
            guard let digi = imported.result.digi, digi.sounds.indices.contains(index - sounds.count) else { return nil }
            return .sample(digi.sounds[index - sounds.count].instrument)
        }
    }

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
        chosenSounds.sorted().filter { sounds.indices.contains($0) }.map { sounds[$0].instrument }
    }

    /// The song of the chosen sounds: one pattern per sound, as the import
    /// makes it for all of them.
    var song: PaulincheSong {
        var chosen = imported.result
        chosen.sounds = chosenSounds.sorted().filter { sounds.indices.contains($0) }.map { sounds[$0] }
        if let digi = chosen.digi {
            // This selection is a showcase, not a re-performance with
            // the old sample indices.
            chosen.digi?.triggers = []
            chosen.digi?.sounds = digi.sounds.enumerated().filter { chosenSounds.contains(sounds.count + $0.offset) }.map(\.element)
        }
        return chosen.song(title: imported.songTitle)
    }

    /// Renders both sides of a sound unless they are there. A render runs
    /// the chip for the length of the sound, so it happens off the main
    /// actor, one at a time.
    func prepareAudition(ofSound index: Int) async {
        // A row that scrolled away and back while its render ran must not
        // start a second one: that would swap the samples under a playhead.
        guard allSoundIndices.contains(index),
              soundAuditions[index] == nil,
              !failedSounds.contains(index),
              soundsInRender.insert(index).inserted
        else { return }
        defer { soundsInRender.remove(index) }
        if digiIndices.contains(index), let digi = imported.result.digi {
            let sound = index - sounds.count
            let name = digi.sounds[sound].instrument.name
            do {
                soundAuditions[index] = try await soundRenderer.audition(digi: digi, sound: sound, settings: imported.result.settings,
                    names: (name + " A", name + " B"))
            } catch is CancellationError { return } catch { failedSounds.insert(index) }
            return
        }
        let sound = sounds[index]
        let names = (SIDSoundLabText.recordingName(of: sound), SIDSoundLabText.instrumentName(of: sound))
        do {
            // A render that finished is kept even when its row has scrolled
            // away meanwhile; one that was cancelled before it began comes
            // back empty and is asked for again when the row returns.
            soundAuditions[index] = try await soundRenderer.audition(
                of: sound, settings: imported.result.settings, names: names
            )
        } catch is CancellationError {
            return
        } catch {
            failedSounds.insert(index)
        }
    }

    /// Renders the whole tune in a task the session can cancel. The state
    /// changes before the task starts, so a second click cannot queue a
    /// second render first.
    func startTuneAudition() {
        guard case .notRendered = tuneAudition else { return }
        tuneAudition = .rendering
        tuneRender = Task { await finishTuneAudition() }
    }

    /// Renders and waits, for tests and QA images.
    func prepareTuneAudition() async {
        startTuneAudition()
        if let tuneRender { await tuneRender.value }
    }

    private func finishTuneAudition() async {
        let names = (SIDSoundLabText.tuneRecordingName(of: imported), SIDSoundLabText.tuneImportName(of: imported))
        do {
            let audition = try await tuneRenderer.audition(
                ofTune: imported.recording.originalCapture ?? imported.recording.capture,
                originalProfile: imported.recording.originalProfile, import: imported.result, names: names
            )
            try Task.checkCancellation()
            tuneAudition = .ready(audition)
        } catch is CancellationError {
            // Cancellation means nobody waits for this render any more; a
            // surviving session may ask for it again.
            tuneAudition = .notRendered
        } catch {
            tuneAudition = .failed
        }
    }

    /// For a session that is being replaced: nobody will hear its tune.
    func cancelRenders() {
        tuneRender?.cancel()
        tuneRender = nil
    }

    private actor Renderer {
        func audition(
            of sound: SIDSoundImport.Sound,
            settings: SIDSongSettings,
            names: (recorded: String, fitted: String)
        ) throws -> Audition {
            try Task.checkCancellation()
            return Self.audition(of: try SIDSoundAuditionRenderer.render(sound: sound, settings: settings), names: names)
        }

        func audition(digi: SIDVolumeDigiImport, sound: Int, settings: SIDSongSettings,
                      names: (recorded: String, fitted: String)) throws -> Audition {
            try Task.checkCancellation()
            return Self.audition(of: try SIDSoundAuditionRenderer.render(digi: digi, sound: sound, settings: settings), names: names)
        }

        func audition(
            ofTune recording: SIDRegisterCapture,
            originalProfile: SIDTargetProfile,
            import result: SIDSoundImport,
            names: (recorded: String, fitted: String)
        ) throws -> Audition {
            try Task.checkCancellation()
            return Self.audition(of: try SIDSoundAuditionRenderer.render(tune: recording, import: result, originalProfile: originalProfile), names: names)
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
