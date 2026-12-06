import XCTest
@testable import PaulincheIO

final class TFMXReplayerTests: XCTestCase {
    /// FNV-1a of TFMXreplay's expected traces (`tests/expected`), which its
    /// author checked against the original replayers: every write to Paula,
    /// tick by tick, for each song on all nine replayer builds.
    private static let expectedTraces: [String: UInt64] = [
        "retrigger": 0x6F0E_FDB8_5DE8_0696,
        "tick_enders": 0x7052_B7EC_82F5_52A0,
        "effects": 0x4DF5_75AB_415D_9912,
        "sample_commands": 0xAA48_31FD_7E4C_A935,
        "loops": 0x5D72_9934_9017_95E3,
        "key_up": 0x0E60_4C6F_EFDC_1E61,
        "macro_flow": 0x2F2F_B8C8_6F8B_5F13,
        "pattern_flow": 0x177D_B7E2_DA39_9E05,
        "fades": 0xF002_91E7_080A_4FBE,
        "tempo_change": 0xEFA6_3AF9_E0D9_1CB4,
        "song_end": 0x1883_F003_6B63_0437,
        "sid": 0xF2A5_E893_1F93_F902,
        "seven_voice": 0x50D6_0452_63BF_9DC6,
    ]

    private static func fnv1a(_ text: String) -> UInt64 {
        var hash: UInt64 = 14_695_981_039_346_656_037
        for byte in text.utf8 { hash = (hash ^ UInt64(byte)) &* 1_099_511_628_211 }
        return hash
    }

    func testReplayerMatchesTheReferenceTraces() throws {
        for (name, build) in TFMXTestSongs.all {
            let trace = try TFMXTestSongs.trace(name, build)
            XCTAssertEqual(Self.fnv1a(trace), Self.expectedTraces[name], "the \(name) trace differs from TFMXreplay's")
        }
    }

    func testDetectsTheReplayerBuild() throws {
        var found: [String] = []
        for (name, build) in TFMXTestSongs.detection {
            let module = try TFMXModule(mdat: build(), smpl: TFMXTestSongs.samples())
            found.append("\(name)=\(TFMXVariant.detect(module).rawValue)")
        }
        XCTAssertEqual(found.joined(separator: " "), "rocknroll=5 masterblazer=3 7v=1 gemx=6 packed=1 xout=4 1.5=2")
    }

    func testReadsTheSongHeader() throws {
        let (mdat, _) = TFMXTestSongs.loops()
        XCTAssertTrue(TFMXModule.isMdat(mdat))
        XCTAssertFalse(TFMXModule.isMdat(Data(repeating: 0, count: 0x400)))
        let module = try TFMXModule(mdat: mdat, smpl: TFMXTestSongs.samples())
        XCTAssertEqual(module.text, "TFMXreplay test")
        XCTAssertEqual(module.subSongs, [TFMXModule.SubSong(number: 0, start: 0, end: 4, tempo: 0)])
        XCTAssertFalse(module.packed)
        XCTAssertEqual(module.trackstep, 0x800)
        XCTAssertEqual(module.smpl.count, 0x1000, "short sample data is padded")
    }

    func testSplitsSingleFileSongs() throws {
        let (mdat, _) = TFMXTestSongs.songEnd()
        let smpl = TFMXTestSongs.samples()
        var header = [UInt8](repeating: 0, count: 0x20)
        header.replaceSubrange(0..<4, with: Array("TFHD".utf8))
        func put(_ value: Int, at offset: Int) {
            for index in 0..<4 { header[offset + index] = UInt8((value >> (24 - 8 * index)) & 0xFF) }
        }
        put(0x20, at: 4)
        put(mdat.count, at: 0x0A)
        put(smpl.count, at: 0x0E)
        let parts = try XCTUnwrap(TFMXModule.splitTFHD(Data(header) + mdat + smpl))
        XCTAssertEqual(parts.mdat, mdat)
        XCTAssertEqual(parts.smpl, smpl)
        XCTAssertNil(TFMXModule.splitTFHD(mdat))
    }
}
