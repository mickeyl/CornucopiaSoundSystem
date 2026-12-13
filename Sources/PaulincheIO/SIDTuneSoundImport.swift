import Foundation
import PaulincheCore

/// A `.sid` tune recorded in the emulator and its sounds fitted to
/// instruments: the whole way from the file to a song.
public struct SIDTuneSoundImport: Sendable {
    public var recording: SIDTuneRecorder.Recording
    public var result: SIDSoundImport
    /// The tune's title, or the file's name when its header has none.
    public var title: String

    public init(fileURL: URL, song: Int? = nil, seconds: Double = 90, recognizesPerformanceSlides: Bool = true) throws {
        self.init(
            recording: try SIDTuneRecorder.record(fileURL: fileURL, song: song, seconds: seconds),
            fileName: fileURL.deletingPathExtension().lastPathComponent,
            recognizesPerformanceSlides: recognizesPerformanceSlides
        )
    }

    /// Fits instruments to a recording that is there already. `fileName`
    /// names the tune when its header does not.
    public init(recording: SIDTuneRecorder.Recording, fileName: String, recognizesPerformanceSlides: Bool = true) {
        let named = recording.header.info.title
        title = named.isEmpty || named == SIDFileHeader.unknown ? fileName : named
        result = SIDSoundImport(
            capture: recording.capture,
            chipModel: recording.header.chipModel ?? .mos6581,
            namePrefix: title,
            recognizesPerformanceSlides: recognizesPerformanceSlides
        )
        result.convertedFromNTSC = recording.header.usesNTSC
        result.digi = recording.digi
        if let digi = result.digi {
            for index in digi.sounds.indices { result.digi?.sounds[index].instrument.name = "\(title) Digi \(index + 1)" }
        }
        self.recording = recording
    }

    /// The song with the imported instruments. Its title says that it is
    /// not the tune.
    public var song: PaulincheSong {
        result.song(title: songTitle)
    }

    public var songTitle: String { "\(title) (sounds)" }
}
