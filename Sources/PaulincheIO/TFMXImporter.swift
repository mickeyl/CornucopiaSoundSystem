import Foundation
import PaulincheCore

/// Reads Chris Hülsbeck's TFMX songs: an `mdat` file (the song and its
/// macros) and an `smpl` file (the samples) next to it, named
/// `mdat.name`/`smpl.name`, `name.mdat`/`name.smpl` or `name.tfx`/`name.sam`;
/// or one TFHD file holding both.
public enum TFMXImporter {
    public struct Conversion: Sendable {
        public var song: PaulincheSong
        /// Plain-language notes on the song and on what the conversion approximates.
        public var report: [String]
        public var subSong: Int
        public var subSongCount: Int
        /// TFMX notes sound this long after their row; the converted song
        /// starts them on it, so it runs this much ahead.
        public var leadSeconds: Double
    }

    public static let fileExtensions = ["mdat", "tfx", "tfm", "tfhd", "hd"]

    /// True if the name looks like a TFMX song: `mdat.*`, `*.mdat`,
    /// `*.tfx`, `*.tfm`, or a TFHD single file.
    public static func hasTFMXFileName(_ url: URL) -> Bool {
        let name = url.lastPathComponent.lowercased()
        return name.hasPrefix("mdat.") || fileExtensions.contains(url.pathExtension.lowercased())
    }

    /// The samples' file for a song's `mdat`, matching its case.
    public static func sampleURL(for url: URL) -> URL? {
        let folder = url.deletingLastPathComponent()
        let name = url.lastPathComponent
        var candidates: [String] = []
        if name.lowercased().hasPrefix("mdat.") {
            let rest = String(name.dropFirst(5))
            let prefix = name.prefix(4)
            candidates.append((prefix == "MDAT" ? "SMPL." : prefix == "Mdat" ? "Smpl." : "smpl.") + rest)
            candidates.append("smpl." + rest)
            candidates.append("SMPL." + rest)
        }
        let stem = url.deletingPathExtension().lastPathComponent
        switch url.pathExtension {
            case "mdat": candidates += [stem + ".smpl", stem + ".SMPL"]
            case "MDAT": candidates += [stem + ".SMPL", stem + ".smpl"]
            case "tfx", "tfm": candidates += [stem + ".sam", stem + ".smp", stem + ".smpl", stem + ".SAM"]
            case "TFX", "TFM": candidates += [stem + ".SAM", stem + ".SMP", stem + ".sam"]
            default: break
        }
        for candidate in candidates {
            let sample = folder.appendingPathComponent(candidate)
            if FileManager.default.fileExists(atPath: sample.path) { return sample }
        }
        // Any file whose name differs only in case.
        let wanted = Set(candidates.map { $0.lowercased() })
        let files = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
        return files.first { wanted.contains($0.lowercased()) }.map { folder.appendingPathComponent($0) }
    }

    /// The song's two parts, from an `mdat` and the `smpl` next to it, or a TFHD file.
    public static func load(from url: URL) throws -> (mdat: Data, smpl: Data) {
        let data = try Data(contentsOf: url)
        if let parts = TFMXModule.splitTFHD(data) { return parts }
        guard TFMXModule.isMdat(data) else { throw TFMXImportError.notTFMX }
        guard let sampleURL = sampleURL(for: url) else {
            let name = url.lastPathComponent
            throw TFMXImportError.missingSamples(name.lowercased().hasPrefix("mdat.") ? "smpl." + name.dropFirst(5) : "smpl")
        }
        return (data, try Data(contentsOf: sampleURL))
    }

    /// True if the data starts like a TFMX `mdat` or a TFHD file.
    public static func isTFMXModule(_ data: Data) -> Bool {
        TFMXModule.isMdat(data) || TFMXModule.splitTFHD(data) != nil
    }

    /// The song's playable sub-songs.
    public static func subSongCount(mdat: Data, smpl: Data) throws -> Int {
        try TFMXModule(mdat: mdat, smpl: smpl).subSongs.count
    }

    /// What the song holds: the replayer build, its text and each sub-song's
    /// lines, tempo and length.
    public static func describe(mdat: Data, smpl: Data) throws -> [String] {
        let module = try TFMXModule(mdat: mdat, smpl: smpl)
        let variant = TFMXVariant.detect(module)
        var lines = ["Replayer: \(variant.name)" + (module.packed ? ", packed" : "") + (module.hasSevenVoices ? ", 7 voices" : ""),
                     "mdat \(mdat.count) bytes, smpl \(smpl.count) bytes, \(module.tracksteplines) trackstep lines, "
                         + "\(module.patterns.filter { $0 != 0 }.count) patterns, \(module.macros.filter { $0 != 0 }.count) macros"]
        if !module.text.isEmpty { lines += module.text.split(separator: "\n").map { "  | " + $0 } }
        for (index, subSong) in module.subSongs.enumerated() {
            let paula = TFMXPaula(memory: module.smpl)
            let replayer = TFMXReplayer(module: module, behaviour: TFMXBehaviour(variant, module: module), paula: paula)
            replayer.start(subSong)
            while !replayer.ended, replayer.loops == 0, replayer.time < 1_200 {
                replayer.tick()
                paula.advance(replayer.tickSeconds())
            }
            let length = replayer.loops > 0 ? replayer.loopEnd : replayer.time
            let ending = replayer.loops > 0
                ? String(format: "loops to %.1f s", replayer.loopStart)
                : replayer.ended ? "ends" : "still playing"
            let tempo = subSong.tempo >= 16 ? "\(subSong.tempo) BPM" : "speed \(subSong.tempo)"
            lines.append(String(format: "Sub-song %d (slot %d): lines %d-%d, %@, %.1f s, %@",
                                index + 1, subSong.number, subSong.start, subSong.end, tempo, length, ending)
                + (replayer.sevenVoices ? ", 7 voices" : ""))
        }
        return lines
    }

    public static func importSong(from url: URL, subSong: Int = 0) throws -> PaulincheSong {
        let parts = try load(from: url)
        return try convert(mdat: parts.mdat, smpl: parts.smpl, title: title(for: url), subSong: subSong).song
    }

    /// Converts sub-song `subSong`, an index into the song's playable sub-songs.
    public static func convert(mdat: Data, smpl: Data, title: String = "", subSong: Int = 0) throws -> Conversion {
        let module = try TFMXModule(mdat: mdat, smpl: smpl)
        let trace = try TFMXSongTrace(module: module, subSong: subSong)
        guard trace.events.contains(where: { if case .note = $0.kind { true } else { false } }) else {
            throw TFMXImportError.emptySong
        }
        var name = title.isEmpty ? (module.text.split(separator: "\n").first.map(String.init) ?? "Imported TFMX") : title
        if subSong > 0 { name += " (sub-song \(subSong + 1))" }
        let result = try TFMXSongBuilder.build(trace: trace, title: name)
        return Conversion(song: result.song, report: result.report, subSong: subSong, subSongCount: module.subSongs.count,
                          leadSeconds: result.leadSeconds)
    }

    /// A title from the file name: `mdat.Turrican 2` and `Turrican 2.mdat` give `Turrican 2`.
    public static func title(for url: URL) -> String {
        let name = url.lastPathComponent
        if name.lowercased().hasPrefix("mdat.") { return String(name.dropFirst(5)) }
        return url.deletingPathExtension().lastPathComponent
    }
}
