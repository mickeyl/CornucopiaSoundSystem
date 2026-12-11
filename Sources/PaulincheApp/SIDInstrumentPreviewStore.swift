import Foundation
import Observation
import PaulincheCore
import PaulincheEngine

/// The pictures of the song's SID instruments: the preview note of each,
/// rendered through the chip emulation and reduced to a waveform summary.
/// A render runs the chip for a second of sound, so it happens off the main
/// actor and once per sound; a row keeps the picture it has until the one
/// of an edited instrument arrives.
@MainActor
@Observable
final class SIDInstrumentPreviewStore {
    /// What a picture depends on. Name and colour of the instrument are
    /// left out, so renaming one renders nothing.
    struct Request: Equatable, Sendable {
        var instrumentID: UUID
        fileprivate var sound: SIDInstrument
        fileprivate var settings: SIDSongSettings

        init(instrument: SIDInstrument, settings: SIDSongSettings) {
            instrumentID = instrument.id
            var sound = instrument
            sound.name = ""
            sound.color = nil
            self.sound = sound
            self.settings = settings
        }
    }

    private struct Entry {
        var request: Request
        var summary: WaveformSummary
    }

    /// Columns of a picture: twice the points a list row is wide.
    private static var columnCount: Int { 1_024 }

    private var entries: [UUID: Entry] = [:]
    @ObservationIgnored private let renderer = Renderer()

    func summary(forInstrument id: UUID) -> WaveformSummary? {
        entries[id]?.summary
    }

    /// Renders the picture `request` asks for unless it is the one there
    /// is. Cancelling the task drops a render that has not begun, which is
    /// what keeps a dragged slider from queueing one per step.
    func update(_ request: Request) async {
        guard entries[request.instrumentID]?.request != request else { return }
        guard let summary = await renderer.summary(of: request, columnCount: Self.columnCount),
              !Task.isCancelled
        else { return }
        entries[request.instrumentID] = Entry(request: request, summary: summary)
    }

    /// Forgets the pictures of instruments that are gone.
    func keep(only instrumentIDs: Set<UUID>) {
        guard entries.keys.contains(where: { !instrumentIDs.contains($0) }) else { return }
        entries = entries.filter { instrumentIDs.contains($0.key) }
    }

    /// One render at a time: a song's worth of instruments must not take
    /// every core from a playing song.
    private actor Renderer {
        func summary(of request: Request, columnCount: Int) -> WaveformSummary? {
            guard !Task.isCancelled else { return nil }
            return SIDInstrumentPreview.waveformSummary(
                instrument: request.sound, settings: request.settings, columnCount: columnCount
            )
        }
    }
}
