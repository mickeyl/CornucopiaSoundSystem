import CryptoKit
import PaulincheCore
import PaulincheIO
import XCTest
@testable import PaulincheEngine

/// Bit-exact PCM tripwire for the OCS host renderers.
///
/// The four-channel OCS path is feature-complete; shared-code work for other
/// sound targets must leave its output untouched. These digests cover the
/// offline renderer and the realtime renderer over sample, MOD-effect and
/// wavetable material. They hash raw Float32 bit patterns, so a mismatch means
/// the rendered audio changed, however slightly.
///
/// A deliberate OCS fix re-records with `PAULINCHE_RECORD_GOLDEN=1`, which
/// prints the new table instead of asserting. A mismatch that appears without
/// a renderer change (new OS or toolchain moving libm results) is re-recorded
/// at a known-good revision, never at the revision under test.
final class OCSGoldenPCMTests: XCTestCase {
    private struct Fixture: Sendable {
        let name: String
        let song: @Sendable () throws -> PaulincheSong
    }

    private static let offlineDigests: [String: String] = [
        "wavetable-demo": "28c93b9da8bb04de7d2226958bdbf2bbc463595207617b364aa8fed30a7968a9",
        "percussive-chip-demo": "59d3908c75db907088d256db7292c1942fd7dc5c097c115791dc81585ebc6349",
        "the-flag": "a0514181c526f57addaaaa55ad03984ad751780d85b2ec70e8006ef9a777eb0c",
        "wavetable-synth-demo": "30bd89d22db4afba0cdbcd55a618e023285d06ec96947194e2d7b0497ba57df2",
    ]

    private static let realtimeDigests: [String: String] = [
        "wavetable-demo": "e941586cc2ac715e9b642a9753d484ed9ad4e49d8867577b230a6b066d718f20",
        "percussive-chip-demo": "78c7bdb4e1722fe0069ebb46dc824a78f033fa6e894313a61a73324dda17edfd",
        "the-flag": "bdbced4853449949a3bab96c62b18f1be0a201cbc5e69dc8c1703331eeff6f6a",
        "wavetable-synth-demo": "bfa29595db200c32405dfa3d9c75c4f7123c8d4e7a31a55e79a670f38c821254",
    ]

    private static let fixtures: [Fixture] = [
        Fixture(name: "wavetable-demo") { WavetableDemoSong.make() },
        Fixture(name: "percussive-chip-demo") { PercussiveChipDemoSong.make() },
        Fixture(name: "the-flag") { try MODImporter.importSong(from: dataURL("the-flag.mod")) },
        Fixture(name: "wavetable-synth-demo") { try ProjectStore.load(from: dataURL("wavetable-synth-demo.paulinche")) },
    ]

    private static var isRecording: Bool {
        ProcessInfo.processInfo.environment["PAULINCHE_RECORD_GOLDEN"] == "1"
    }

    func testOfflineRendererPCMIsUnchanged() throws {
        try verify(expected: Self.offlineDigests, label: "offlineDigests") { song in
            let audio = OfflineRenderer.render(
                song: song,
                options: OfflineRenderOptions(sampleRate: 44_100, maxSeconds: 12)
            )
            return Self.digest(of: audio)
        }
    }

    func testRealtimeRendererPCMIsUnchanged() throws {
        try verify(expected: Self.realtimeDigests, label: "realtimeDigests") { song in
            let renderer = RealtimeSongRenderer(song: song, sampleRate: 48_000, stereoSeparation: 0.7)
            var audio: [Float] = []
            audio.reserveCapacity(48_000 * 12 * 2)
            for _ in 0..<(48_000 * 12) {
                let sample = renderer.renderStereoOne()
                audio.append(sample.left)
                audio.append(sample.right)
            }
            return Self.digest(of: audio)
        }
    }

    private func verify(
        expected: [String: String],
        label: String,
        render: (PaulincheSong) -> String
    ) throws {
        var recorded: [(String, String)] = []
        for fixture in Self.fixtures {
            let digest = render(try fixture.song())
            recorded.append((fixture.name, digest))
            guard !Self.isRecording else { continue }
            XCTAssertEqual(
                digest,
                expected[fixture.name],
                "OCS host PCM changed for \(fixture.name) (\(label)); see the type comment before re-recording"
            )
        }
        guard Self.isRecording else { return }
        let table = recorded.map { "        \"\($0.0)\": \"\($0.1)\"," }.joined(separator: "\n")
        print("GOLDEN \(label):\n\(table)")
    }

    private static func digest(of audio: [Float]) -> String {
        let hash = audio.withUnsafeBytes { SHA256.hash(data: $0) }
        return hash.map { String(format: "%02x", $0) }.joined()
    }

    private static func dataURL(_ name: String) -> URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("Data/\(name)")
    }
}
