import Foundation
import PaulincheCore

extension SIDFileHeader {
    /// What the header of a `.sid` file says about its tunes.
    public struct Contents: Equatable, Sendable {
        public var isRSID: Bool
        public var version: Int
        public var songCount: Int
        /// The tune a player starts with, counted from 1.
        public var startSong: Int
        public var info: Info
        /// nil when the header names none or both.
        public var chipModel: SIDChipModel?
        /// VICE defaults to PAL for unspecified and dual-standard files.
        public var usesNTSC: Bool
        public var usesMoreThanOneChip: Bool

        /// nil for data that is no `.sid` file.
        public init?(data: Data) {
            let bytes = [UInt8](data.prefix(SIDFileHeader.length))
            guard bytes.count >= 0x76 else { return nil }
            let magic = String(decoding: bytes[0..<4], as: UTF8.self)
            guard magic == "PSID" || magic == "RSID" else { return nil }
            func word(_ offset: Int) -> Int { Int(bytes[offset]) << 8 | Int(bytes[offset + 1]) }
            func text(_ offset: Int) -> String {
                let field = bytes[offset..<(offset + SIDFileHeader.fieldLength)].prefix { $0 != 0 }
                return String(String.UnicodeScalarView(field.map { Unicode.Scalar($0) }))
            }
            isRSID = magic == "RSID"
            version = word(4)
            songCount = max(1, word(0x0e))
            startSong = min(max(1, word(0x10)), songCount)
            info = Info(title: text(0x16), author: text(0x36), released: text(0x56))
            let hasFlags = version >= 2 && bytes.count >= SIDFileHeader.length
            let flags = hasFlags ? word(0x76) : 0
            usesNTSC = (flags >> 2) & 3 == 2
            chipModel = switch (flags >> 4) & 3 {
                case 1: .mos6581
                case 2: .csg8580
                default: nil
            }
            usesMoreThanOneChip = hasFlags && version >= 3 && (bytes[0x7a] != 0 || bytes[0x7b] != 0)
        }
    }
}
