import Foundation
import PaulincheCore

/// A `.sid` tune recorded in the emulator and its sounds fitted to
/// instruments: the whole way from the file to a song.
public struct SIDTuneSoundImport: Sendable {
    public var recording: SIDTuneRecorder.Recording
    public var result: SIDSoundImport
    /// The tune's title, or the file's name when its header has none.
    public var title: String

    public init(fileURL: URL, song: Int? = nil, seconds: Double = 90) throws {
        let recording = try SIDTuneRecorder.record(fileURL: fileURL, song: song, seconds: seconds)
        let named = recording.header.info.title
        title = named.isEmpty || named == SIDFileHeader.unknown
            ? fileURL.deletingPathExtension().lastPathComponent
            : named
        result = SIDSoundImport(
            capture: recording.capture,
            chipModel: recording.header.chipModel ?? .mos6581,
            namePrefix: title
        )
        self.recording = recording
    }

    /// The song with the imported instruments. Its title says that it is
    /// not the tune.
    public var song: PaulincheSong {
        result.song(title: "\(title) (sounds)")
    }
}
