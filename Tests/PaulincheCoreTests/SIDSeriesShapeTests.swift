import XCTest
@testable import PaulincheCore

final class SIDSeriesShapeTests: XCTestCase {
    func testASeriesThatEndsOnOneStateHoldsIt() {
        let program = SIDSeriesShape.stepProgram(for: Array("abcccccccc"))

        XCTAssertEqual(program.steps, Array("abc"))
        XCTAssertNil(program.loopStart)
        XCTAssertEqual(program.callsPerStep, 1)
        XCTAssertTrue(program.isExact)
    }

    func testASeriesThatRepeatsLoops() {
        let program = SIDSeriesShape.stepProgram(for: Array("xabcabcabcab"))

        XCTAssertEqual(program.steps, Array("xabc"))
        XCTAssertEqual(program.loopStart, 1)
    }

    func testStatesThatStaySeveralCallsBecomeLongerSteps() {
        let program = SIDSeriesShape.stepProgram(for: Array("aaabbbcccaaabbbcccaaab"))

        XCTAssertEqual(program.steps, Array("abc"))
        XCTAssertEqual(program.loopStart, 0)
        XCTAssertEqual(program.callsPerStep, 3)
    }

    func testAPeriodSeenOnlyOnceIsNoLoop() {
        let program = SIDSeriesShape.stepProgram(for: Array("abca"))

        XCTAssertEqual(program.steps, Array("abca"))
        XCTAssertNil(program.loopStart)
    }

    func testASeriesTooLongForASequencePlaysItsBeginning() {
        let states = (0..<50).map { $0 * $0 % 47 }

        let program = SIDSeriesShape.stepProgram(for: states)

        XCTAssertEqual(program.steps, Array(states.prefix(32)))
        XCTAssertFalse(program.isExact)
    }

    // MARK: Tables

    func testATriangleComesBackAsALoopThatRunsOn() throws {
        let original = SIDPulseTable.triangle(from: 2_048, minimum: 1_024, maximum: 3_072, speed: 32)
        let heard = [2_048] + original.values(from: 2_048, calls: 300)

        let fitted = try XCTUnwrap(SIDPulseTable.fitted(to: SIDPulseTable.changes(between: heard)))

        XCTAssertEqual(fitted.values(from: 2_048, calls: 900), original.values(from: 2_048, calls: 900))
        XCTAssertLessThanOrEqual(fitted.segments.count, 3)
    }

    func testAValueThatStaysNeedsNoTable() {
        XCTAssertNil(SIDPulseTable.fitted(to: SIDPulseTable.changes(between: [500, 500, 500, 500])))
    }

    func testASweepThatStopsHoldsWhereItStopped() throws {
        let heard = [1_000, 900, 800, 700, 700, 700, 700]

        let fitted = try XCTUnwrap(SIDFilterTable.fitted(to: SIDFilterTable.changes(between: heard)))

        XCTAssertEqual(fitted.segments, [.move(delta: -100, calls: 3)])
        XCTAssertNil(fitted.loopStart)
    }

    func testAChangeTakesTheShortWayAroundTheRegister() {
        XCTAssertEqual(SIDPulseTable.changes(between: [4_090, 10, 4_000]), [.add(16), .add(-106)])
    }
}

extension SIDSeriesShapeTests {
    // MARK: Usual pulse movements

    /// A counter that players keep in the low byte of the pulse width.
    private func lowByteCounter(from start: Int, step: Int, calls: Int) -> [Int] {
        (0..<calls).reduce(into: [start]) { values, _ in
            let last = values[values.count - 1]
            values.append((last & ~0xff) | ((last + step) & 0xff))
        }
    }

    func testACounterInTheLowByteBecomesALoopFromAShortStretch() throws {
        let stretch = lowByteCounter(from: 0x156, step: 22, calls: 40)

        let table = try XCTUnwrap(SIDPulseTable.idiom(in: stretch))

        XCTAssertNotNil(table.loopStart)
        XCTAssertEqual([0x156] + table.values(from: 0x156, calls: 600), lowByteCounter(from: 0x156, step: 22, calls: 600))
    }

    func testATriangleWithSkippedCallsBecomesACleanTriangle() throws {
        var stretch = [1_536]
        var rising = true
        for call in 0..<200 {
            var value = stretch[stretch.count - 1]
            // Every fifth call is skipped, as a player does on the call
            // that reads a new row.
            if call % 5 != 4 {
                value += rising ? 32 : -32
                if value >= 2_304 || value <= 1_280 { rising.toggle() }
            }
            stretch.append(value)
        }

        let table = try XCTUnwrap(SIDPulseTable.idiom(in: stretch))

        XCTAssertEqual(table, .triangle(from: 1_536, minimum: 1_280, maximum: 2_304, speed: 32))
    }

    func testOtherMovementsAreNoIdiom() {
        XCTAssertNil(SIDPulseTable.idiom(in: [100, 100, 100, 100, 100, 100, 100, 100, 100, 100, 100]))
        XCTAssertNil(SIDPulseTable.idiom(in: (0..<40).map { $0 * $0 }))
        XCTAssertNil(SIDPulseTable.idiom(in: (0..<40).map { 500 + $0 * 16 }))
    }
}
