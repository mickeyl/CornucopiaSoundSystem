import Foundation

// Jochen Hippel's Amiga music formats as NostalgicPlayer's Hippel player reads
// them: the layout, the replay-code scans that identify a player variant and
// the COSO checksum table (which NostalgicPlayer takes from Flod by Christian
// Corti) follow NostalgicPlayer, MIT licence, Copyright (c) Thomas Neumann.

/// Why a file cannot be imported as a Hippel module.
public enum HippelImportError: Error, Equatable, CustomStringConvertible {
    case notHippelModule
    case atariSTModule
    case sevenVoiceModule
    case unknownPlayerVariant
    case externalSampleData
    case noSong
    case truncated(String)
    case missingSubSong(requested: Int, available: Int)
    case channelsDrift(position: Int)
    case emptySong

    public var description: String {
        switch self {
            case .notHippelModule:
                "not a Jochen Hippel TFMX (.hip) or COSO (.hipc) module"
            case .atariSTModule:
                "an Atari ST (YM2149) Hippel module; only the Amiga formats can be imported"
            case .sevenVoiceModule:
                "a seven-voice Hippel module whose layout this importer cannot read"
            case .unknownPlayerVariant:
                "the module's replay code is not a Hippel player variant this importer recognises"
            case .externalSampleData:
                "the samples are not in this file (they live in a separate sample file or bank), which is not supported"
            case .noSong:
                "the file holds instruments and samples but no song: it is the sample bank of a multi-file music"
            case let .truncated(section):
                "the module is truncated (\(section))"
            case let .missingSubSong(requested, available):
                "sub-song \(requested + 1) does not exist; the module has \(available)"
            case let .channelsDrift(position):
                "the voices enter position \(position) on different rows"
            case .emptySong:
                "the sub-song plays no rows"
        }
    }
}

/// The behaviour of one Hippel replay-code variant. Hippel changed the player
/// from game to game; TFMX modules carry their 68000 replay code, which is
/// scanned for these switches, and COSO modules are recognised by a checksum.
struct HippelPlayerVariant: Equatable, Sendable {
    enum PeriodTable: String, Sendable {
        /// 48 ProTracker periods plus a clamp block.
        case standard
        /// The standard table plus a longer clamp block and an extra low octave.
        case extended
    }

    var muteOnTrigger = false
    var frequencyFromPreviousInfo = false
    var positionEffects = false
    var frequencyResetCheck = false
    var volumeFade = false
    var effectLoop = false
    var convertEffects = false
    var skipSubSampleID = false
    var e9Ands = false
    var e9FixSample = false
    var resetSustain = false
    var vibratoVersion = 1
    var portamentoVersion = 1
    /// Frequency-sequence commands, indexed by command - 0xE0; 0 disables one,
    /// 1 or 2 select the variant's flavour of E5 and E7.
    var effects = [Int](repeating: 0, count: 16)
    var periodTable: PeriodTable = .standard
    /// The COSO checksum the variant was chosen by (nil for TFMX).
    var cosoChecksum: Int?

    var periods: [Int] { periodTable == .standard ? HippelModule.standardPeriods : HippelModule.extendedPeriods }

    var summary: String {
        let commands = effects.indices.filter { effects[$0] != 0 && $0 >= 2 }
            .map { String(format: "E%X", $0) + (effects[$0] == 2 ? "'" : "") }
        return "vibrato v\(vibratoVersion), portamento v\(portamentoVersion), commands "
            + (commands.isEmpty ? "none" : commands.joined(separator: " "))
            + (muteOnTrigger ? ", mutes on trigger" : "")
            + (volumeFade ? ", volume fades" : "")
            + (positionEffects ? ", position commands" : "")
            + ", \(periodTable.rawValue) periods"
            + (cosoChecksum.map { ", COSO checksum \($0)" } ?? "")
    }
}

/// A parsed Hippel module: four voices, each reading tracks through a
/// position list, with programs made of a volume envelope and a frequency
/// sequence that starts samples and transposes the note per tick.
struct HippelModule: Sendable {
    enum Format: String, Sendable {
        case tfmx = "TFMX"
        case coso = "COSO"
    }

    struct Envelope: Sendable {
        var speed: UInt8
        var frequencyNumber: UInt8
        var vibratoSpeed: UInt8
        var vibratoDepth: UInt8
        var vibratoDelay: UInt8
        var table: [UInt8]
    }

    struct PositionVoice: Sendable {
        var track: Int
        var noteTranspose: Int8
        /// An envelope transpose, or with bit 7 set a position command.
        var envelopeTranspose: Int8
        /// Seven-voice modules only: stop, tempo, speed or volume fade.
        var command: UInt8 = 0
    }

    struct SubSong: Sendable {
        var startPosition: Int
        /// Exclusive: reaching it wraps the song to `startPosition`.
        var lastPosition: Int
        var speed: Int
    }

    struct Sample: Sendable {
        var name: String
        var data: [Int8]
        var loopStart: Int
        var loopLength: Int
        var loops: Bool { loopLength > 2 }
    }

    /// Voices of the four-voice players; seven-voice modules have 7.
    static let channelCount = 4
    static let sevenVoiceCount = 7
    static let paulaClock = 3_546_895.0

    static let standardPeriods: [Int] = [
        1712, 1616, 1524, 1440, 1356, 1280, 1208, 1140, 1076, 1016, 960, 906,
        856, 808, 762, 720, 678, 640, 604, 570, 538, 508, 480, 453,
        428, 404, 381, 360, 339, 320, 302, 285, 269, 254, 240, 226,
        214, 202, 190, 180, 170, 160, 151, 143, 135, 127, 120, 113,
        113, 113, 113, 113, 113, 113,
    ]

    static let extendedPeriods: [Int] = Array(standardPeriods.prefix(48))
        + Array(repeating: 113, count: 12)
        + [3424, 3232, 3048, 2880, 2712, 2560, 2416, 2280, 2152, 2032, 1920, 1812]

    var format: Format
    var variant: HippelPlayerVariant
    /// 4, or 7 for the seven-voice player, which mixes voices 4 to 7 in
    /// software onto one Paula channel.
    var voiceCount: Int
    var frequencies: [[UInt8]]
    var envelopes: [Envelope]
    var tracks: [[UInt8]]
    var positions: [[PositionVoice]]
    var subSongs: [SubSong]
    var samples: [Sample]
    /// Samples whose data runs past the end of the file, with the number of
    /// missing bytes, which play as silence.
    var missingSampleBytes: [Int: Int] = [:]

    init(data: Data) throws {
        let bytes = [UInt8](data)
        guard bytes.count >= 1024 else { throw HippelImportError.notHippelModule }
        if bytes.starts(with: Array("COSO".utf8)) {
            self = try Self.parseCOSO(bytes)
        } else {
            do {
                self = try Self.parseTFMX(bytes)
            } catch HippelImportError.notHippelModule {
                self = try Self.parseEmbeddedCOSO(bytes)
            }
        }
        guard !subSongs.isEmpty else { throw HippelImportError.emptySong }
    }

    /// Game rips that keep a COSO module inside their replay code: the first
    /// embedded module that reads in full, or the first one's error.
    private static func parseEmbeddedCOSO(_ bytes: [UInt8]) throws -> HippelModule {
        let tag = Array("COSO".utf8)
        var firstError: Error?
        var index = 2
        while index + 36 <= bytes.count {
            if bytes[index] == tag[0], Array(bytes[index..<index + 4]) == tag, Array(bytes[index + 32..<index + 36]) == Array("TFMX".utf8) {
                do {
                    return try parseCOSO(Array(bytes[index...]))
                } catch {
                    firstError = firstError ?? error
                }
            }
            index += 2
        }
        throw firstError ?? HippelImportError.notHippelModule
    }

    /// A module assembled from parsed parts, as tests build them without
    /// 68000 replay code.
    init(format: Format, variant: HippelPlayerVariant, frequencies: [[UInt8]], envelopes: [Envelope],
         tracks: [[UInt8]], positions: [[PositionVoice]], subSongs: [SubSong], samples: [Sample])
    {
        self.init(format: format, variant: variant, sections: Sections(
            frequencies: frequencies, envelopes: envelopes, tracks: tracks, positions: positions,
            subSongs: subSongs, samples: samples, voiceCount: positions.first?.count ?? Self.channelCount))
    }

    private init(format: Format, variant: HippelPlayerVariant, sections: Sections) {
        self.format = format
        self.variant = variant
        voiceCount = sections.voiceCount
        frequencies = sections.frequencies
        envelopes = sections.envelopes
        tracks = sections.tracks
        positions = sections.positions
        subSongs = sections.subSongs
        samples = sections.samples
        missingSampleBytes = sections.missingSampleBytes
    }

    private struct Sections {
        var frequencies: [[UInt8]] = []
        var envelopes: [Envelope] = []
        var tracks: [[UInt8]] = []
        var positions: [[PositionVoice]] = []
        var subSongs: [SubSong] = []
        var samples: [Sample] = []
        var voiceCount = HippelModule.channelCount
        var missingSampleBytes: [Int: Int] = [:]
    }

    /// Player ticks per second. The four-voice players run on the 50 Hz
    /// vertical blank; the seven-voice player's mixing interrupt sets its own
    /// rate from a tempo value, at first the first position's first envelope
    /// transpose (as NostalgicPlayer's `SetTempo` reads it).
    var tickRate: Double {
        guard voiceCount == Self.sevenVoiceCount, let first = positions.first?.first else { return 50 }
        return Self.sevenVoiceTickRate(tempo: first.envelopeTranspose)
    }

    static func sevenVoiceTickRate(tempo: Int8) -> Double {
        paulaClock / Double((Int(tempo) + 256) * 14_318) * 50
    }

    private struct Header {
        var frequencyCount: Int
        var envelopeCount: Int
        var trackCount: Int
        var positionCount: Int
        var bytesPerTrack: Int
        var subSongCount: Int
        var sampleCount: Int

        /// Reads the 32-byte "TFMX" header; the counts are stored minus one.
        init(_ reader: BigEndianReader, at offset: Int) throws {
            frequencyCount = try reader.u16(offset + 4) + 1
            envelopeCount = try reader.u16(offset + 6) + 1
            trackCount = try reader.u16(offset + 8) + 1
            positionCount = try reader.u16(offset + 10) + 1
            bytesPerTrack = try reader.u16(offset + 12)
            subSongCount = try reader.u16(offset + 16)
            sampleCount = try reader.u16(offset + 18)
        }
    }

    // MARK: - TFMX

    private static func parseTFMX(_ bytes: [UInt8]) throws -> HippelModule {
        let reader = BigEndianReader(bytes: bytes)
        // A bare seven-voice module, without replay code.
        if bytes.starts(with: Array("TFMX".utf8)), bytes.count > 4, bytes[4] != 0x20 {
            guard try hasSevenVoiceStructures(reader, headerIndex: 0) else { throw HippelImportError.notHippelModule }
            return try parseTFMXSections(reader, start: 0, variant: sevenVoiceVariant, voiceCount: sevenVoiceCount)
        }
        guard !bytes.starts(with: Array("SC68".utf8)) else { throw HippelImportError.notHippelModule }
        // NostalgicPlayer looks for the replay code's LEA of the header in
        // the first 16 KB for the four-voice player and in the first 32 KB
        // for the seven-voice one.
        let fourVoiceSearch = scanBuffer(bytes, length: 16_384)
        if let start = embeddedHeader(fourVoiceSearch), try !hasSevenVoiceStructures(reader, headerIndex: start) {
            guard var variant = HippelReplayScanner.variant(fourVoiceSearch, length: start) else {
                throw HippelImportError.unknownPlayerVariant
            }
            variant.positionEffects = false
            variant.frequencyResetCheck = false
            variant.volumeFade = false
            variant.convertEffects = false
            variant.resetSustain = true
            variant.portamentoVersion = 1
            return try parseTFMXSections(reader, start: start, variant: variant, voiceCount: channelCount)
        }
        let sevenVoiceSearch = scanBuffer(bytes, length: 32_768)
        if let start = embeddedHeader(sevenVoiceSearch), try hasSevenVoiceStructures(reader, headerIndex: start) {
            guard var variant = HippelReplayScanner.variant(sevenVoiceSearch, length: start) else {
                throw HippelImportError.unknownPlayerVariant
            }
            variant.positionEffects = false
            variant.frequencyResetCheck = true
            variant.volumeFade = true
            variant.convertEffects = false
            variant.resetSustain = true
            variant.portamentoVersion = 2
            return try parseTFMXSections(reader, start: start, variant: variant, voiceCount: sevenVoiceCount)
        }
        throw HippelImportError.notHippelModule
    }

    private static func scanBuffer(_ bytes: [UInt8], length: Int) -> ScanBuffer {
        ScanBuffer(bytes: Array(bytes.prefix(length)) + [UInt8](repeating: 0, count: max(0, length - bytes.count)))
    }

    /// The header a `LEA header(PC),A0` of the replay code points at; the
    /// search gives up at the first LEA that points outside the buffer.
    private static func embeddedHeader(_ search: ScanBuffer) -> Int? {
        var index = 0
        while index < search.count - 4 {
            if search[index] == 0x41, search[index + 1] == 0xfa {
                let target = search.word(index + 2) + index + 2
                guard target >= 0, target < search.count - 4 else { return nil }
                if search.matches("TFMX", at: target) { return target }
            }
            index += 2
        }
        return nil
    }

    /// NostalgicPlayer's `SetDefault7VoicesFeatures`: the seven-voice player
    /// of bare TFMX and COSO modules.
    static var sevenVoiceVariant: HippelPlayerVariant {
        var variant = HippelPlayerVariant()
        variant.frequencyFromPreviousInfo = true
        variant.frequencyResetCheck = true
        variant.volumeFade = true
        variant.effectLoop = true
        variant.skipSubSampleID = true
        variant.e9Ands = true
        variant.e9FixSample = true
        variant.resetSustain = true
        variant.vibratoVersion = 3
        variant.portamentoVersion = 2
        for command in [2, 3, 4, 6, 8, 9, 10] { variant.effects[command] = 1 }
        variant.effects[5] = 2
        variant.effects[7] = 2
        variant.periodTable = .extended
        return variant
    }

    private static func parseTFMXSections(_ reader: BigEndianReader, start: Int, variant: HippelPlayerVariant,
                                          voiceCount: Int) throws -> HippelModule
    {
        let header = try Header(reader, at: start)
        var sections = Sections()
        var offset = start + 32
        for _ in 0..<header.frequencyCount {
            sections.frequencies.append(try reader.bytes(offset, 64, "frequency sequences"))
            offset += 64
        }
        for _ in 0..<header.envelopeCount {
            sections.envelopes.append(try envelope(reader, at: offset, length: 64))
            offset += 64
        }
        for _ in 0..<header.trackCount {
            sections.tracks.append(try reader.bytes(offset, header.bytesPerTrack, "tracks"))
            offset += header.bytesPerTrack
        }
        sections.voiceCount = voiceCount
        sections.positions = try positions(reader, at: offset, count: header.positionCount, voices: voiceCount)
        offset += header.positionCount * voiceCount * positionEntrySize(voiceCount)
        sections.subSongs = try subSongs(reader, at: offset, count: header.subSongCount, voices: voiceCount)
        // Sub-songs and the padding after them.
        offset += (header.subSongCount + 1) * subSongEntrySize(voiceCount)

        var sampleOffsets: [Int] = []
        for _ in 0..<header.sampleCount {
            let nameBytes = try reader.bytes(offset, 18, "sample names").prefix { $0 != 0 }
            let name = String(decoding: nameBytes.map { $0 < 0x20 || $0 > 0x7e ? 0x20 : $0 }, as: UTF8.self)
            sampleOffsets.append(try reader.u32(offset + 18))
            let length = try reader.u16(offset + 22) * 2
            let loopStart = try reader.u16(offset + 26) & ~1
            let loopLength = try reader.u16(offset + 28) * 2
            sections.samples.append(Sample(name: name.trimmingCharacters(in: .whitespaces), data: Array(repeating: 0, count: length),
                                           loopStart: loopStart, loopLength: loopLength))
            offset += 30
        }
        try loadSampleData(reader, base: offset, offsets: sampleOffsets, into: &sections)
        return HippelModule(format: .tfmx, variant: variant, sections: sections)
    }

    private static func hasSevenVoiceStructures(_ reader: BigEndianReader, headerIndex: Int) throws -> Bool {
        var offset = 0x20
        offset += (try reader.u16(headerIndex + 4) + 1) * 64
        offset += (try reader.u16(headerIndex + 6) + 1) * 64
        let trackCount = try reader.u16(headerIndex + 8)
        let positionCount = try reader.u16(headerIndex + 10)
        let bytesPerTrack = try reader.u16(headerIndex + 12)
        let subSongCount = try reader.u16(headerIndex + 16)
        offset += (trackCount + 1) * bytesPerTrack + (positionCount + 1) * 4 * 7 + subSongCount * 8
        let base = headerIndex + offset
        guard base + 10 <= reader.count else { return false }
        guard try reader.u32(base) == 0, try reader.u32(base + 4) == 0 else { return false }
        let first = try reader.u8(base + 8)
        let second = try reader.u8(base + 9)
        return (0x20...0x7f).contains(first) && (0x20...0x7f).contains(second)
    }

    // MARK: - COSO

    private static func parseCOSO(_ bytes: [UInt8]) throws -> HippelModule {
        let reader = BigEndianReader(bytes: bytes)
        guard reader.matches("TFMX", at: 32) else { throw HippelImportError.notHippelModule }
        let sevenVoices = try hasSevenVoiceStructuresInCOSO(reader)
        let voiceCount = sevenVoices ? sevenVoiceCount : channelCount
        // Atari ST COSO modules have no samples, a non-zero word after the
        // sample count, or a sample table that does not fit the Amiga layout.
        let sampleCount = try reader.u16(50)
        if !sevenVoices {
            guard sampleCount != 0, try reader.u16(52) == 0 else { throw HippelImportError.atariSTModule }
            let probe = try reader.u32(24) + sampleCount * 4
            if probe + 4 <= reader.count, try reader.u16(probe) == 0, try reader.u16(probe + 2) == 0 {
                throw HippelImportError.atariSTModule
            }
        }

        let sectionOffsets = try (0..<7).map { try reader.u32(4 + $0 * 4) }
        let frequenciesOffset = sectionOffsets[0]
        let envelopesOffset = sectionOffsets[1]
        let tracksOffset = sectionOffsets[2]
        let positionsOffset = sectionOffsets[3]
        let subSongsOffset = sectionOffsets[4]
        let sampleInfoOffset = sectionOffsets[5]
        let sampleDataOffset = sectionOffsets[6]
        // Song sections of zero: a bank of instruments and samples that
        // songs elsewhere use.
        guard tracksOffset != 0, positionsOffset != 0, subSongsOffset != 0 else { throw HippelImportError.noSong }
        // The header has the sample data at the end of the file (or nowhere)
        // when the samples live in a separate file.
        guard sampleDataOffset != bytes.count, sampleDataOffset >= sampleInfoOffset + sampleCount * 10,
              sampleInfoOffset < bytes.count
        else { throw HippelImportError.externalSampleData }
        guard !sectionOffsets.prefix(6).contains(0) else { throw HippelImportError.truncated("section table") }

        let header = try Header(reader, at: 32)
        var sections = Sections()
        let frequencyOffsets = try (0..<header.frequencyCount).map { try reader.u16(frequenciesOffset + $0 * 2) } + [envelopesOffset]
        for index in 0..<header.frequencyCount {
            let length = packedLength(frequencyOffsets, index)
            sections.frequencies.append(length == 0 ? [] : try reader.bytes(frequencyOffsets[index], length, "frequency sequences"))
        }
        let envelopeOffsets = try (0..<header.envelopeCount).map { try reader.u16(envelopesOffset + $0 * 2) } + [tracksOffset]
        for index in 0..<header.envelopeCount {
            let length = packedLength(envelopeOffsets, index)
            sections.envelopes.append(length == 0
                ? Envelope(speed: 0, frequencyNumber: 0, vibratoSpeed: 0, vibratoDepth: 0, vibratoDelay: 0, table: [])
                : try envelope(reader, at: envelopeOffsets[index], length: length))
        }
        let trackOffsets = try (0..<header.trackCount).map { try reader.u16(tracksOffset + $0 * 2) } + [positionsOffset]
        for index in 0..<header.trackCount {
            sections.tracks.append(try reader.bytes(trackOffsets[index], max(0, trackOffsets[index + 1] - trackOffsets[index]), "tracks"))
        }
        sections.voiceCount = voiceCount
        sections.positions = try positions(reader, at: positionsOffset, count: header.positionCount, voices: voiceCount)
        sections.subSongs = try subSongs(reader, at: subSongsOffset, count: header.subSongCount, voices: voiceCount)

        var sampleOffsets: [Int] = []
        for index in 0..<header.sampleCount {
            let offset = sampleInfoOffset + index * 10
            sampleOffsets.append(try reader.u32(offset))
            let length = try reader.u16(offset + 4) * 2
            let loopStart = try reader.u16(offset + 6) & ~1
            let loopLength = try reader.u16(offset + 8) * 2
            sections.samples.append(Sample(name: "", data: Array(repeating: 0, count: length), loopStart: loopStart, loopLength: loopLength))
        }
        try loadSampleData(reader, base: sampleDataOffset, offsets: sampleOffsets, into: &sections)

        if sevenVoices { return HippelModule(format: .coso, variant: sevenVoiceVariant, sections: sections) }
        let checksumByte = try reader.u8(47)
        let checksum = sectionOffsets.reduce(0, +) + Int(checksumByte)
        return HippelModule(format: .coso, variant: cosoVariant(checksum: checksum), sections: sections)
    }

    /// A zero-length entry means the sequence runs on into the following
    /// entries; only the last part is stored.
    private static func packedLength(_ offsets: [Int], _ index: Int) -> Int {
        let count = offsets.count - 1
        var length = offsets[index + 1] - offsets[index]
        var next = 2
        while length == 0, index + next < count {
            length = offsets[index + next] - offsets[index]
            next += 1
        }
        return max(0, length)
    }

    /// Seven-voice sub-songs take 8 bytes, and 8 zero bytes then lead to the
    /// sample table.
    private static func hasSevenVoiceStructuresInCOSO(_ reader: BigEndianReader) throws -> Bool {
        let subSongOffset = try reader.u32(20) + reader.u16(48) * 8
        let sampleInfoOffset = try reader.u32(24)
        guard subSongOffset < reader.count, try reader.u16(50) != 0, subSongOffset + 8 <= reader.count else { return false }
        guard try reader.u32(subSongOffset) == 0, try reader.u32(subSongOffset + 4) == 0 else { return false }
        return subSongOffset + 8 == sampleInfoOffset
    }

    private static func cosoVariant(checksum: Int) -> HippelPlayerVariant {
        var variant = HippelPlayerVariant()
        switch checksum {
            case 22_660, 22_670, 18_845, 30_015, 22_469, 3_549:
                // Astaroth, Chambers of Shaolin, Over the Net.
                variant.muteOnTrigger = true
                variant.vibratoVersion = 1
                variant.portamentoVersion = 1
                for command in [2, 3, 4, 7, 8] { variant.effects[command] = 1 }
            case 16_948, 18_337, 13_704:
                // Dragonflight.
                variant.frequencyResetCheck = true
                variant.vibratoVersion = 1
                variant.portamentoVersion = 1
                for command in [2, 3, 4, 5, 8, 9] { variant.effects[command] = 1 }
                variant.effects[7] = 2
            case 18_548, 13_928, 8_764, 17_244, 11_397, 14_496, 14_394, 13_578, 6_524:
                // Wings of Death, Dragonflight.
                variant.frequencyResetCheck = true
                variant.convertEffects = true
                variant.vibratoVersion = 2
                variant.portamentoVersion = 1
                for command in [2, 3, 4, 6, 8, 9] { variant.effects[command] = 1 }
                variant.effects[5] = 2
                variant.effects[7] = 2
            default:
                variant.positionEffects = true
                variant.frequencyResetCheck = true
                variant.volumeFade = true
                variant.vibratoVersion = 3
                variant.portamentoVersion = 2
                for command in [2, 3, 4, 6, 8, 9, 10] { variant.effects[command] = 1 }
                variant.effects[5] = 2
                variant.effects[7] = 2
        }
        variant.frequencyFromPreviousInfo = true
        variant.skipSubSampleID = true
        variant.e9Ands = true
        variant.e9FixSample = true
        variant.effectLoop = true
        variant.resetSustain = false
        variant.periodTable = .extended
        variant.cosoChecksum = checksum
        return variant
    }

    // MARK: - Shared sections

    private static func envelope(_ reader: BigEndianReader, at offset: Int, length: Int) throws -> Envelope {
        let bytes = try reader.bytes(offset, max(5, length), "envelopes")
        return Envelope(speed: bytes[0], frequencyNumber: bytes[1], vibratoSpeed: bytes[2],
                        vibratoDepth: bytes[3], vibratoDelay: bytes[4], table: Array(bytes.dropFirst(5)))
    }

    /// Seven-voice positions add a command byte to each voice.
    private static func positionEntrySize(_ voices: Int) -> Int { voices == sevenVoiceCount ? 4 : 3 }

    /// Seven-voice sub-songs have two more bytes before the speed.
    private static func subSongEntrySize(_ voices: Int) -> Int { voices == sevenVoiceCount ? 8 : 6 }

    private static func positions(_ reader: BigEndianReader, at offset: Int, count: Int, voices: Int) throws -> [[PositionVoice]] {
        let size = positionEntrySize(voices)
        return try (0..<count).map { position in
            try (0..<voices).map { channel in
                let base = offset + (position * voices + channel) * size
                return PositionVoice(track: Int(try reader.u8(base)),
                                     noteTranspose: Int8(bitPattern: try reader.u8(base + 1)),
                                     envelopeTranspose: Int8(bitPattern: try reader.u8(base + 2)),
                                     command: size == 4 ? try reader.u8(base + 3) : 0)
            }
        }
    }

    private static func subSongs(_ reader: BigEndianReader, at offset: Int, count: Int, voices: Int) throws -> [SubSong] {
        let size = subSongEntrySize(voices)
        return try (0..<count).compactMap { index in
            let base = offset + index * size
            let song = SubSong(startPosition: try reader.u16(base), lastPosition: try reader.u16(base + 2) + 1,
                               speed: try reader.u16(base + size - 2))
            return song.speed != 0 && song.startPosition <= song.lastPosition ? song : nil
        }
    }

    /// Reads every sample's data. Data that runs past the end of the file
    /// (a damaged rip) is cut and padded with silence; a sample that starts
    /// past the end means the file is not what its header says.
    private static func loadSampleData(_ reader: BigEndianReader, base: Int, offsets: [Int], into sections: inout Sections) throws {
        for index in sections.samples.indices {
            let length = sections.samples[index].data.count
            let start = base + offsets[index]
            let available = min(length, reader.count - start)
            guard start >= 0, available > 0 || length == 0 else { throw HippelImportError.truncated("sample data") }
            if available < length { sections.missingSampleBytes[index] = length - available }
            let data = try reader.bytes(start, available, "sample data") + [UInt8](repeating: 0, count: length - available)
            sections.samples[index].data = data.map { Int8(bitPattern: $0) }
            if sections.samples[index].loopStart + sections.samples[index].loopLength > length {
                sections.samples[index].loopLength = max(0, length - sections.samples[index].loopStart)
            }
        }
    }
}

// MARK: - Replay-code scan

/// Finds the player switches in a TFMX module's 68000 replay code by the
/// instruction patterns NostalgicPlayer looks for.
enum HippelReplayScanner {
    static func variant(_ buffer: ScanBuffer, length: Int) -> HippelPlayerVariant? {
        var variant = HippelPlayerVariant()
        guard scanTrackReader(buffer, length, &variant),
              scanEffects(buffer, length, &variant),
              scanInitialisation(buffer, length)
        else { return nil }
        return variant
    }

    private static func scanTrackReader(_ b: ScanBuffer, _ length: Int, _ variant: inout HippelPlayerVariant) -> Bool {
        var index = 0
        while index < length - 6, !(b[index] == 0x3e && b[index + 1] == 0x3a && b[index + 4] == 0x22 && b[index + 5] == 0x68) {
            index += 2
        }
        guard index < length - 6 else { return false }
        while index < length - 4, !(b[index] == 0x4a && b[index + 1] == 0x00 && b[index + 2] == 0x6b) {
            index += 2
        }
        guard index < length - 4 else { return false }
        index += 4
        variant.muteOnTrigger = b[index] == 0x14 && b[index + 1] == 0x28
        let start = index
        while index < length, !(b[index] == 0x4e && b[index + 1] == 0x75) {
            index += 2
        }
        guard index < length - 2 else { return false }
        while index >= start, !(b[index] == 0x08 && b[index + 1] == 0x28) {
            index -= 2
        }
        variant.frequencyFromPreviousInfo = index > start
        return true
    }

    private static func scanEffects(_ b: ScanBuffer, _ length: Int, _ variant: inout HippelPlayerVariant) -> Bool {
        var index = 0
        while index < length - 8, !(b[index] == 0x4a && b[index + 1] == 0x28 && b[index + 6] == 0x53 && b[index + 7] == 0x28) {
            index += 2
        }
        guard index < length - 8 else { return false }
        index += 10
        guard b[index] == 0x60, b[index + 1] == 0x00 else { return false }
        let runEffects = b.word(index + 2) + index + 2
        variant.effects = Array(repeating: 0, count: 16)

        let start = index
        while index < length - 10, !(b[index] == 0x0c && b[index + 4] == 0x67 && b[index + 8] == 0x0c) {
            index += 2
        }
        if index < length - 10 {
            // A chain of cmp.b #$Ex,d0 / beq: one compare per enabled command.
            index += 8
            while index < length - 8, b[index] == 0x0c {
                let command = b.word(index + 2)
                guard (0xe0...0xef).contains(command) else { return false }
                variant.effects[command - 0xe0] = 1
                if command == 0xe6, b[index + 6] == 0x0c, b[index + 7] == 0x00 {
                    variant.effects[6] = 0
                } else if command == 0xe7, b[index + 12] == 0xb2, b[index + 13] == 0x28 {
                    variant.effects[7] = 2
                }
                let skip = b[index + 5] == 0x00 ? b.word(index + 6) : Int(b[index + 5])
                index += skip + 6
            }
            guard index < length - 8 else { return false }
            variant.skipSubSampleID = false
            variant.e9Ands = false
            variant.e9FixSample = false
            variant.effectLoop = false
        } else {
            // A jump table: every entry before the first handler is a command.
            index = start
            while index < length - 4, !(b[index] == 0x4e && b[index + 1] == 0xfb) {
                index += 2
            }
            guard index < length - 4 else { return false }
            let firstHandler = b.word(index + 2) + index + 2
            var command = 0
            var entry = index + 4
            while entry < firstHandler, command < 16 {
                variant.effects[command] = 1
                entry += 2
                command += 1
            }
            if variant.effects[5] != 0 { variant.effects[5] = 2 }
            if variant.effects[7] != 0 { variant.effects[7] = 2 }
            if variant.effects[9] != 0 {
                variant.e9Ands = true
                variant.e9FixSample = true
            }
            variant.skipSubSampleID = true
            variant.effectLoop = true
        }

        index = runEffects
        while index < length - 4, !(b[index] == 0x43 && b[index + 1] == 0xfa) {
            index += 2
        }
        guard index < length - 4 else { return false }
        let periods = b.word(index + 2) + index + 2
        guard periods <= length - 116, b[periods] == 0x06, b[periods + 1] == 0xb0 else { return false }
        if periods < length - 128, b[periods + 118] == 0x00, b[periods + 119] == 0x71, b[periods + 120] == 0x0d, b[periods + 121] == 0x60 {
            variant.periodTable = .extended
        } else {
            variant.periodTable = .standard
        }

        // NostalgicPlayer's condition reads `(a && b) || c`; kept as is.
        while index < length - 6, !((b[index] == 0x53 && b[index + 1] == 0x28) || b[index + 4] == 0x60) {
            index += 2
        }
        guard index < length - 6 else { return false }
        index += 6
        switch (b[index], b[index + 1], b[index + 2], b[index + 3]) {
            case (0x1a, 0x01, 0x18, 0x28): variant.vibratoVersion = 1
            case (0x78, 0x00, 0x7a, 0x00): variant.vibratoVersion = 2
            case (0x72, 0x00, 0x78, 0x00): variant.vibratoVersion = 3
            default: return false
        }
        return true
    }

    /// The initialisation routine must be present; NostalgicPlayer also reads
    /// the speed counter's start value there, which only delays the first row.
    private static func scanInitialisation(_ b: ScanBuffer, _ length: Int) -> Bool {
        var index = 0
        while index < length - 6,
              !((b[index] == 0x3c && b[index + 1] == 0xd9 && b[index + 2] == 0x61 && b[index + 3] == 0x00)
                || (b[index] == 0x3c && b[index + 1] == 0xe9 && b[index + 4] == 0x61 && b[index + 5] == 0x00))
        {
            index += 2
        }
        guard index < length - 6 else { return false }
        if b[index + 1] == 0xe9 { index += 2 }
        index = b.word(index + 4) + index + 4
        guard index >= 0, index < length else { return false }
        while index < length - 12, !(b[index] == 0x51 && b[index + 1] == 0xc8) {
            index += 2
        }
        return index < length - 12
    }
}

/// The replay-code search window; reads outside it return zero, like the
/// zero-padded buffer NostalgicPlayer scans.
struct ScanBuffer {
    let bytes: [UInt8]

    var count: Int { bytes.count }

    subscript(_ index: Int) -> UInt8 { bytes.indices.contains(index) ? bytes[index] : 0 }

    /// A sign-extended 68000 word, as used by PC-relative displacements.
    func word(_ index: Int) -> Int { Int(Int16(bitPattern: UInt16(self[index]) << 8 | UInt16(self[index + 1]))) }

    func matches(_ tag: String, at index: Int) -> Bool {
        Array(tag.utf8).enumerated().allSatisfy { self[index + $0.offset] == $0.element }
    }
}

struct BigEndianReader {
    let bytes: [UInt8]

    var count: Int { bytes.count }

    func u8(_ offset: Int) throws -> UInt8 {
        guard bytes.indices.contains(offset) else { throw HippelImportError.truncated("offset \(offset)") }
        return bytes[offset]
    }

    func u16(_ offset: Int) throws -> Int { try Int(u8(offset)) << 8 | Int(u8(offset + 1)) }

    func u32(_ offset: Int) throws -> Int { try u16(offset) << 16 | u16(offset + 2) }

    func bytes(_ offset: Int, _ length: Int, _ section: String) throws -> [UInt8] {
        guard offset >= 0, length >= 0, offset + length <= bytes.count else { throw HippelImportError.truncated(section) }
        return Array(bytes[offset..<(offset + length)])
    }

    func matches(_ tag: String, at offset: Int) -> Bool {
        let tagBytes = Array(tag.utf8)
        return offset >= 0 && offset + tagBytes.count <= bytes.count && Array(bytes[offset..<(offset + tagBytes.count)]) == tagBytes
    }
}
