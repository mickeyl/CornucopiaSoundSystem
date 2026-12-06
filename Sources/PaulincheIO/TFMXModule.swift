import Foundation

/// Errors from reading or converting a TFMX song.
public enum TFMXImportError: Error, Equatable, CustomStringConvertible {
    case notTFMX
    case missingSamples(String)
    case noSubSong(Int)
    case emptySong

    public var description: String {
        switch self {
            case .notTFMX: "not a TFMX song, or damaged"
            case let .missingSamples(name): "the samples (\(name)) were not found next to the song"
            case let .noSubSong(number): "the song has no sub-song \(number + 1)"
            case .emptySong: "the sub-song plays no notes"
        }
    }
}

/// A TFMX song as Chris Hülsbeck's replayer reads it: the `mdat` part
/// (header, trackstep, patterns and macros) and the `smpl` part (raw signed
/// 8-bit sample data, addressed by byte offset).
///
/// The layout follows TFMXreplay by James Chapman (MIT licence) and its
/// format description, `docs/TFMX-format.md`, sections 2 to 5.
struct TFMXModule: Sendable {
    enum Magic: Sendable {
        case tfmxSong
        /// `tfmxsong`: Masterblazer.
        case lowerCase
        /// `TFMX ` and binary: the 1989 generation (Rock'n'Roll).
        case odd
    }

    struct SubSong: Equatable, Sendable {
        /// The slot in the file, 0 to 31.
        var number: Int
        /// First and last trackstep line.
        var start: Int
        var end: Int
        /// Under 16: speed; 16 and up: BPM.
        var tempo: Int
    }

    static let headerSize = 0x200

    var mdat: [UInt8]
    var smpl: [UInt8]
    /// FNV-1a of the mdat, to recognise songs whose build can't be told
    /// from their contents.
    var checksum: UInt64
    var magic: Magic
    /// The table offsets at 0x1D0 are used.
    var packed: Bool
    /// File offset of trackstep line 0.
    var trackstep: Int
    var tracksteplines: Int
    /// 128 file offsets each; 0 = missing.
    var patterns: [Int]
    var macros: [Int]
    /// The playable sub-songs, in slot order.
    var subSongs: [SubSong]
    var text: String
    /// Pattern notes $80-$BF (note and wait).
    var hasNoteWait = false
    /// A trackstep EFFE0003 that turns on 7-voice mode.
    var hasSevenVoices = false
    /// 00 commands carrying a volume, up to each macro's 07.
    var dmaOffVolumes = 0

    /// True if the data starts like a TFMX mdat.
    static func isMdat(_ data: Data) -> Bool {
        magic(of: [UInt8](data.prefix(16)), size: data.count) != nil
    }

    /// A TFHD single file: header, mdat, smpl.
    static func splitTFHD(_ data: Data) -> (mdat: Data, smpl: Data)? {
        let bytes = [UInt8](data)
        guard bytes.count >= 0x12, bytes[0] == 0x54, bytes[1] == 0x46, bytes[2] == 0x48, bytes[3] == 0x44 else { return nil }
        let header = Int(be32(bytes, 4)), mdatSize = Int(be32(bytes, 0x0A)), smplSize = Int(be32(bytes, 0x0E))
        guard header >= 0x12, header <= bytes.count, mdatSize <= bytes.count - header,
              smplSize <= bytes.count - header - mdatSize else { return nil }
        let mdat = Data(bytes[header..<header + mdatSize])
        let smpl = Data(bytes[header + mdatSize..<header + mdatSize + smplSize])
        return (mdat, smpl)
    }

    init(mdat mdatData: Data, smpl smplData: Data) throws {
        let mdat = [UInt8](mdatData)
        guard let magic = Self.magic(of: Array(mdat.prefix(16)), size: mdat.count) else { throw TFMXImportError.notTFMX }
        self.mdat = mdat
        self.magic = magic
        var smpl = [UInt8](smplData)
        // Macros read a little past a sample's end at times (and SID writes
        // its buffers at the start), so keep a few KB of zeros available.
        if smpl.count < 0x1000 { smpl += [UInt8](repeating: 0, count: 0x1000 - smpl.count) }
        self.smpl = smpl
        var hash: UInt64 = 14_695_981_039_346_656_037
        for byte in mdat { hash = (hash ^ UInt64(byte)) &* 1_099_511_628_211 }
        checksum = hash

        var ts = Int(Self.be32(mdat, 0x1D0)), pt = Int(Self.be32(mdat, 0x1D4)), mt = Int(Self.be32(mdat, 0x1D8))
        packed = ts != 0 || pt != 0 || mt != 0
        if !packed {
            // Unpacked layout: fixed table offsets.
            (ts, pt, mt) = (0x800, 0x400, 0x600)
        }
        guard ts < mdat.count, pt + 4 <= mdat.count, mt + 4 <= mdat.count else { throw TFMXImportError.notTFMX }
        trackstep = ts

        // Pointer tables of 128 entries. Unused slots can hold junk.
        func table(_ at: Int) -> [Int] {
            var out = [Int](repeating: 0, count: 128)
            for index in 0..<128 {
                let entry = at + 4 * index
                guard entry + 4 <= mdat.count else { break }
                let offset = Int(Self.be32(mdat, entry))
                if offset >= Self.headerSize, offset + 4 <= mdat.count, offset & 1 == 0 { out[index] = offset }
            }
            return out
        }
        patterns = table(pt)
        macros = table(mt)

        // Trackstep lines run toward the data after them; only the tables
        // bound them (junk pointers make the patterns unreliable).
        var end = mdat.count
        if pt > ts { end = min(end, pt) }
        if mt > ts { end = min(end, mt) }
        tracksteplines = (end - ts) / 16
        guard tracksteplines > 0 else { throw TFMXImportError.notTFMX }

        var subSongs: [SubSong] = []
        for slot in 0..<32 {
            let start = Self.be16(mdat, 0x100 + 2 * slot), last = Self.be16(mdat, 0x140 + 2 * slot)
            let tempo = Self.be16(mdat, 0x180 + 2 * slot)
            if (start == 0 && last == 0 && slot != 0) || (start == 0x1FF && last == 0x1FF) { continue }
            guard start < tracksteplines, last < tracksteplines, last >= start else { continue }
            // Editors fill unused slots with a line that only stops the song.
            let first = ts + 16 * start
            if Self.be16(mdat, first) == 0xEFFE, Self.be16(mdat, first + 2) == 0 { continue }
            guard Self.plausibleLine(mdat, first) else { continue }
            subSongs.append(SubSong(number: slot, start: start, end: last, tempo: tempo))
        }
        guard !subSongs.isEmpty else { throw TFMXImportError.notTFMX }
        self.subSongs = subSongs

        var text = ""
        if magic != .odd {
            var lines: [String] = []
            for line in 0..<6 {
                var characters = ""
                for column in 0..<40 {
                    let byte = mdat[0x10 + 40 * line + column]
                    characters.append(byte >= 0x20 && byte < 0x7F ? Character(UnicodeScalar(byte)) : " ")
                }
                lines.append(String(characters.reversed().drop(while: { $0 == " " }).reversed()))
            }
            while lines.first?.isEmpty == true { lines.removeFirst() }
            while lines.last?.isEmpty == true { lines.removeLast() }
            text = lines.joined(separator: "\n")
        }
        self.text = text

        for pattern in patterns where pattern != 0 {
            var offset = pattern
            while offset + 4 <= mdat.count, offset < pattern + 4096 {
                let command = mdat[offset]
                if command >= 0x80, command < 0xC0 { hasNoteWait = true }
                if command == 0xF0 || command == 0xF4 || command == 0xFE { break }
                offset += 4
            }
        }
        var seen = Set<Int>()
        for macro in macros where macro != 0 && !seen.contains(macro) {
            seen.insert(macro)
            var offset = macro
            while offset + 4 <= mdat.count, offset < macro + 1024, mdat[offset] != 0x07 {
                if mdat[offset] == 0x00, mdat[offset + 2] != 0 || mdat[offset + 3] != 0 { dmaOffVolumes += 1 }
                offset += 4
            }
        }
        for line in 0..<tracksteplines {
            let at = ts + 16 * line
            if Self.be16(mdat, at) == 0xEFFE, Self.be16(mdat, at + 2) == 3, Self.be16(mdat, at + 6) & 0x8000 == 0 {
                hasSevenVoices = true
            }
        }
    }

    func word(_ offset: Int) -> Int { offset + 2 <= mdat.count ? Self.be16(mdat, offset) : 0 }

    /// The 16 bytes of trackstep line `line`.
    func line(_ line: Int) -> ArraySlice<UInt8> {
        let at = trackstep + 16 * line
        return mdat[at..<min(mdat.count, at + 16)]
    }

    // MARK: - Helpers

    static func be16(_ bytes: [UInt8], _ offset: Int) -> Int {
        guard offset >= 0, offset + 2 <= bytes.count else { return 0 }
        return Int(bytes[offset]) << 8 | Int(bytes[offset + 1])
    }

    static func be32(_ bytes: [UInt8], _ offset: Int) -> UInt32 {
        guard offset >= 0, offset + 4 <= bytes.count else { return 0 }
        return UInt32(bytes[offset]) << 24 | UInt32(bytes[offset + 1]) << 16 | UInt32(bytes[offset + 2]) << 8 | UInt32(bytes[offset + 3])
    }

    private static func magic(of head: [UInt8], size: Int) -> Magic? {
        guard size >= headerSize else { return nil }
        func starts(_ text: String) -> Bool {
            let bytes = Array(text.utf8)
            return head.count >= bytes.count && Array(head.prefix(bytes.count)) == bytes
        }
        if starts("TFMX-SONG") || starts("TFMX_SONG") || starts("TFMXSONG") { return .tfmxSong }
        if starts("tfmxsong") { return .lowerCase }
        if starts("TFMX ") { return .odd }
        return nil
    }

    /// A command (EFFE and a known command) or eight track words.
    private static func plausibleLine(_ bytes: [UInt8], _ at: Int) -> Bool {
        if be16(bytes, at) == 0xEFFE {
            let command = be16(bytes, at + 2)
            return command <= 4 || command == 0xFF00
        }
        for track in 0..<8 {
            let high = Int(bytes[min(bytes.count - 1, at + 2 * track)])
            if high > 0x80, high < 0x90 { return false }
        }
        return true
    }
}
