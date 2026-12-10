import XCTest
@testable import PaulincheCore

final class SIDPlayerParityFixturesTests: XCTestCase {
    func testEveryFixtureCompilesAndClosesAPass() throws {
        let fixtures = SIDPlayerParityFixtures.all()
        XCTAssertEqual(Set(fixtures.map(\.id)).count, fixtures.count)

        for fixture in fixtures {
            let compilation = SIDProgramCompiler.compile(song: fixture.song)
            XCTAssertTrue(compilation.errors.isEmpty, "\(fixture.id): \(compilation.errors)")
            let program = try XCTUnwrap(compilation.program, fixture.id)
            let trace = SIDPlaybackReferencePlayer.traceOnePass(program: program, callLimit: 10_000)
            XCTAssertFalse(trace.calls.isEmpty, fixture.id)
            XCTAssertLessThan(trace.calls.count, 10_000, "\(fixture.id) never closes a pass")
        }
    }

    func testHardRestartFixtureCoversEveryVoiceCombination() throws {
        let fixture = try XCTUnwrap(SIDPlayerParityFixtures.all().first { $0.id == "sid-parity-hard-restart" })
        let program = try XCTUnwrap(SIDProgramCompiler.compile(song: fixture.song).program)
        let trace = SIDPlaybackReferencePlayer.traceOnePass(program: program)

        let masks = Set(trace.calls.map(\.transport.triggeredVoices)).subtracting([0])
        XCTAssertEqual(masks, Set(1...7))
        for call in trace.calls where call.transport.triggeredVoices != 0 {
            XCTAssertEqual(call.writes.filter { $0.delayCyclesBefore == 300 }.count, 1)
        }
    }

    func testPatternsLongerThanARowByteAreRejected() {
        var song = SIDSongFixture.song(instruments: [])
        song.patterns = [Pattern(id: Pattern.defaultID, rowCount: 257, channelCount: SIDVoiceLayout.channelCount)]

        let compilation = SIDProgramCompiler.compile(song: song)

        XCTAssertNil(compilation.program)
        XCTAssertEqual(compilation.errors.map(\.kind), [.patternRowCountOutOfRange(patternID: Pattern.defaultID, rowCount: 257)])
    }
}
