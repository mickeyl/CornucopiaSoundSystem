import Foundation
import PaulincheCore

/// The 124-byte header of a `.sid` file, version 2, as SID players and the
/// High Voltage SID Collection read it. The C64 data follows it, led by its
/// own load address.
///
/// A song without samples is a PSID: the player calls `init` once and `play`
/// on every frame. A song with samples needs the real machine for its timer
/// interrupt, which is an RSID: there is no play address, and `init` sets up
/// its own frame interrupt.
public enum SIDFileHeader {
    public struct Info: Equatable, Sendable {
        public var title: String
        public var author: String
        public var released: String

        public init(title: String, author: String = SIDFileHeader.unknown, released: String = SIDFileHeader.unknown) {
            self.title = title
            self.author = author
            self.released = released
        }
    }

    /// How the collection writes a field nobody has filled in.
    public static let unknown = "<?>"
    public static let length = 0x7c
    static let fieldLength = 32

    private static let version: UInt16 = 2
    private static let palClockFlag: UInt16 = 0x04
    private static let mos6581Flag: UInt16 = 0x10
    private static let csg8580Flag: UInt16 = 0x20

    /// `playAddress` nil writes an RSID.
    public static func data(info: Info, chipModel: SIDChipModel, initAddress: Int, playAddress: Int?) -> Data {
        var data = Data()
        func word(_ value: UInt16) {
            data.append(UInt8(value >> 8))
            data.append(UInt8(value & 0xff))
        }
        data.append(contentsOf: Array((playAddress == nil ? "RSID" : "PSID").utf8))
        word(version)
        word(UInt16(length))
        // Zero: the load address leads the data.
        word(0)
        word(UInt16(initAddress))
        word(UInt16(playAddress ?? 0))
        // One song, which is the one to start with.
        word(1)
        word(1)
        // Speed bits clear: every song is called on the frame.
        word(0)
        word(0)
        for text in [info.title, info.author, info.released] {
            data.append(field(text))
        }
        word(palClockFlag | (chipModel == .mos6581 ? mos6581Flag : csg8580Flag))
        // No page stated for a player's own driver, no second or third chip.
        word(0)
        word(0)
        return data
    }

    /// Latin-1, cut to the field and padded with zeros; a field that is full
    /// has no terminator.
    static func field(_ text: String) -> Data {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let bytes = (trimmed.isEmpty ? unknown : trimmed).unicodeScalars.map { scalar -> UInt8 in
            (0x20...0x7e).contains(scalar.value) || (0xa0...0xff).contains(scalar.value) ? UInt8(scalar.value) : UInt8(ascii: "?")
        }
        return Data(bytes.prefix(fieldLength)) + Data(count: max(0, fieldLength - bytes.count))
    }
}
