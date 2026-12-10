import XCTest
import PaulincheCore
@testable import PaulincheEngine

final class SIDVoiceActivityMeterTests: XCTestCase {
    private func meter(volume: UInt8 = 15) -> SIDVoiceActivityMeter {
        var meter = SIDVoiceActivityMeter(profile: .c64PAL)
        meter.apply(SIDRegisterWrite(register: SIDRegister.filterModeVolume, value: 0x10 | volume))
        return meter
    }

    private func write(_ meter: inout SIDVoiceActivityMeter, voice: UInt8, attackDecay: UInt8, sustainRelease: UInt8, control: UInt8) {
        let base = voice * SIDRegister.voiceStride
        meter.apply(SIDRegisterWrite(register: base + SIDRegister.attackDecay, value: attackDecay))
        meter.apply(SIDRegisterWrite(register: base + SIDRegister.sustainRelease, value: sustainRelease))
        meter.apply(SIDRegisterWrite(register: base + SIDRegister.control, value: control))
    }

    func testAGatedVoiceRisesFallsToItsSustainAndReleasesToSilence() {
        var meter = meter()
        XCTAssertEqual(meter.level(ofVoice: 1), 0)

        // Attack 0 is done within one call; decay 0 reaches sustain 8 quickly.
        write(&meter, voice: 1, attackDecay: 0x00, sustainRelease: 0x80, control: 0x41)
        meter.advanceCall()
        let peak = meter.level(ofVoice: 1)
        XCTAssertEqual(peak, 0.7, accuracy: 1e-9)
        XCTAssertEqual(meter.level(ofVoice: 0), 0)
        XCTAssertEqual(meter.level(ofVoice: 2), 0)

        for _ in 0..<10 { meter.advanceCall() }
        XCTAssertEqual(meter.level(ofVoice: 1), 0.7 * 8 / 15, accuracy: 1e-6)

        write(&meter, voice: 1, attackDecay: 0x00, sustainRelease: 0x80, control: 0x40)
        for _ in 0..<10 { meter.advanceCall() }
        XCTAssertEqual(meter.level(ofVoice: 1), 0)
    }

    func testASlowAttackTakesItsTime() {
        var meter = meter()
        // Attack 9 lasts 250 ms: twelve and a half calls.
        write(&meter, voice: 0, attackDecay: 0x90, sustainRelease: 0xf0, control: 0x21)
        meter.advanceCall()
        let early = meter.level(ofVoice: 0)
        for _ in 0..<5 { meter.advanceCall() }
        let middle = meter.level(ofVoice: 0)
        for _ in 0..<8 { meter.advanceCall() }

        XCTAssertGreaterThan(early, 0)
        XCTAssertLessThan(early, 0.1)
        XCTAssertGreaterThan(middle, early)
        XCTAssertEqual(meter.level(ofVoice: 0), 0.7, accuracy: 1e-9)
    }

    func testMasterVolumeScalesAndTestBitOrMissingWaveformSilence() {
        var meter = meter(volume: 5)
        write(&meter, voice: 2, attackDecay: 0x00, sustainRelease: 0xf0, control: 0x11)
        meter.advanceCall()
        XCTAssertEqual(meter.level(ofVoice: 2), 0.7 * 5 / 15, accuracy: 1e-9)

        meter.apply(SIDRegisterWrite(register: 2 * SIDRegister.voiceStride + SIDRegister.control, value: 0x19))
        XCTAssertEqual(meter.level(ofVoice: 2), 0)

        meter.apply(SIDRegisterWrite(register: 2 * SIDRegister.voiceStride + SIDRegister.control, value: 0x01))
        XCTAssertEqual(meter.level(ofVoice: 2), 0)
    }

    func testAHardRestartStartsANewAttack() {
        var meter = meter()
        write(&meter, voice: 0, attackDecay: 0x0a, sustainRelease: 0x00, control: 0x41)
        meter.advanceCall()
        for _ in 0..<30 { meter.advanceCall() }
        let decayed = meter.level(ofVoice: 0)
        XCTAssertLessThan(decayed, 0.2)

        // The player's reset, then the new note, all within one call.
        write(&meter, voice: 0, attackDecay: 0x00, sustainRelease: 0x00, control: 0x08)
        write(&meter, voice: 0, attackDecay: 0x0a, sustainRelease: 0x00, control: 0x41)
        meter.advanceCall()
        XCTAssertEqual(meter.level(ofVoice: 0), 0.7, accuracy: 1e-9)
    }
}
