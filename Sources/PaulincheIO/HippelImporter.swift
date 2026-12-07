import Foundation
import PaulincheCore

/// Imports Jochen Hippel's Amiga music: TFMX modules (`.hip`, the replay
/// code with its data) and COSO modules (`.hipc`, packed data with the
/// samples appended).
///
/// Hippel's instruments are programs, not samples: a volume sequence and a
/// frequency sequence that start samples, step through transposes, loop and
/// add vibrato. The importer replays every program the song uses and turns it
/// into a sample instrument with a volume envelope; the pitch movement goes
/// into the patterns as arpeggio, vibrato, portamento and legato effects.
/// Programs that play more than one sample are rendered into one. The
/// conversion report lists what had to be approximated.
public enum HippelImporter {
    public struct Conversion: Sendable {
        public var song: PaulincheSong
        /// Plain-language notes on the module and on everything the
        /// conversion had to approximate.
        public var report: [String]
        public var subSong: Int
        public var subSongCount: Int
    }

    public static let fileExtensions = ["hip", "hipc", "hip7"]

    /// True for files named the Amiga way (`hip.name`, `hipc.name`,
    /// `hip7.name`) or the PC way (`name.hip`, `name.hipc`, `name.hip7`).
    public static func hasHippelFileName(_ url: URL) -> Bool {
        let name = url.lastPathComponent.lowercased()
        return fileExtensions.contains(url.pathExtension.lowercased())
            || fileExtensions.contains { name.hasPrefix($0 + ".") }
    }

    public static func isHippelModule(_ data: Data) -> Bool {
        (try? HippelModule(data: data)) != nil
    }

    public static func subSongCount(of data: Data) throws -> Int {
        try HippelModule(data: data).subSongs.count
    }

    public static func importSong(from url: URL, subSong: Int = 0) throws -> PaulincheSong {
        try convert(Data(contentsOf: url), fallbackTitle: title(for: url), subSong: subSong).song
    }

    public static func convert(_ data: Data, fallbackTitle: String = "", subSong: Int = 0) throws -> Conversion {
        try convert(HippelModule(data: data), fallbackTitle: fallbackTitle, subSong: subSong)
    }

    static func convert(_ module: HippelModule, fallbackTitle: String, subSong: Int) throws -> Conversion {
        let timeline = try HippelTrackReader.read(module, subSong: subSong)
        guard !timeline.events.isEmpty else { throw HippelImportError.emptySong }
        var title = resolvedTitle(embedded: "", fallback: fallbackTitle, generic: "Imported Hippel")
        if subSong > 0 { title += " (sub-song \(subSong + 1))" }
        let result = try HippelSongBuilder.build(module: module, subSong: subSong, timeline: timeline, title: title)
        return Conversion(song: result.song, report: result.report, subSong: subSong, subSongCount: module.subSongs.count)
    }

    /// The file name without its Hippel prefix or extension.
    public static func title(for url: URL) -> String {
        let name = url.lastPathComponent
        for prefix in fileExtensions where name.lowercased().hasPrefix(prefix + ".") {
            return String(name.dropFirst(prefix.count + 1))
        }
        return url.deletingPathExtension().lastPathComponent
    }
}
