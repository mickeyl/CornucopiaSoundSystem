import XCTest
@testable import PaulincheCore

final class SIDFrequencyTableTests: XCTestCase {
    private let table = SIDFrequencyTable(clockHz: SIDTargetProfile.c64PAL.clockHz)

    func testPALProfileUsesExactFrameCycles() {
        XCTAssertEqual(SIDTargetProfile.c64PAL.cyclesPerPlayerCall, 19_656)
        XCTAssertEqual(SIDTargetProfile.c64PAL.playerCallsPerSecond, 50.1245, accuracy: 0.0001)
    }

    func testConcertPitchMatchesThePALRegisterValue() {
        // 440 Hz * 2^24 / 985248 Hz = 7492.50; the reference-octave entry
        // 29970 is shifted down two octaves with rounding.
        XCTAssertEqual(table.frequency(forPitch: SIDFrequencyTable.pitch(midiNote: 69)), 7_493)
    }

    func testOctavesAreExactShiftsOfTheReferenceOctave() {
        let reference = table.frequency(forPitch: SIDFrequencyTable.pitch(midiNote: 84))

        XCTAssertEqual(reference, table.entries[0])
        XCTAssertEqual(table.frequency(forPitch: SIDFrequencyTable.pitch(midiNote: 96)), reference << 1)
        XCTAssertEqual(table.frequency(forPitch: SIDFrequencyTable.pitch(midiNote: 72)), (reference >> 1) + (reference & 1))
    }

    func testEveryPitchStaysWithinTwoCentsOfEqualTemperamentAboveTheBassRange() {
        // Below MIDI 36 one register step is already wider than that.
        for midiNote in 36...table.maximumMIDINote {
            let ideal = 440 * pow(2, (Double(midiNote) - 69) / 12) * 16_777_216 / 985_248
            let actual = Double(table.frequency(forPitch: SIDFrequencyTable.pitch(midiNote: midiNote)))
            XCTAssertEqual(1_200 * log2(actual / ideal), 0, accuracy: 2, "MIDI \(midiNote)")
        }
    }

    func testFrequencyRisesMonotonicallyAndClampsAtTheRegisterLimit() {
        var previous: UInt16 = 0
        for pitch in stride(from: 0, through: table.maximumPitch, by: 16) {
            let frequency = table.frequency(forPitch: pitch)
            XCTAssertGreaterThanOrEqual(frequency, previous)
            previous = frequency
        }

        XCTAssertEqual(table.maximumMIDINote, 106)
        XCTAssertEqual(table.frequency(forPitch: table.maximumPitch + 5_000), table.frequency(forPitch: table.maximumPitch))
        XCTAssertEqual(table.frequency(forPitch: -40), table.frequency(forPitch: 0))
    }
}
