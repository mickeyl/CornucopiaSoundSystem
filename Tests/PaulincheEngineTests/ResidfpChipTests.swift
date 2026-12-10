import XCTest
import PaulincheCore
@testable import PaulincheEngine

final class ResidfpChipTests: XCTestCase {
    private static let sampleRate = 44_100.0
    private static let triangle: UInt8 = 0x10
    private static let sawtooth: UInt8 = 0x20
    private static let pulse: UInt8 = 0x40
    private static let noise: UInt8 = 0x80

    /// Plays one held note on the first voice, straight on the registers.
    private func note(
        model: SIDChipModel = .mos6581,
        waveform: UInt8,
        gate: Bool = true,
        seconds: Double = 0.25
    ) throws -> [Int16] {
        let chip = try XCTUnwrap(ResidfpChip(model: model, sampleRate: Self.sampleRate))
        // A-4 on PAL, half pulse width, instant attack, full sustain.
        let writes: [(UInt8, UInt8)] = [
            (0x18, 0x0f), (0x00, 0x45), (0x01, 0x1d), (0x02, 0x00), (0x03, 0x08),
            (0x05, 0x00), (0x06, 0xf0), (0x04, waveform | (gate ? 0x01 : 0x00)),
        ]
        for (register, value) in writes {
            chip.write(register: register, value: value)
        }
        return clock(chip, cycles: Int(seconds * Double(SIDTargetProfile.c64PAL.clockHz)))
    }

    private func clock(_ chip: ResidfpChip, cycles: Int, chunk: Int = 1_024) -> [Int16] {
        var samples: [Int16] = []
        var scratch = [Int16](repeating: 0, count: chunk)
        var remaining = cycles
        while remaining > 0 {
            let step = min(remaining, chunk)
            let produced = scratch.withUnsafeMutableBufferPointer { chip.clock(cycles: step, into: $0) }
            samples.append(contentsOf: scratch.prefix(produced))
            remaining -= step
        }
        return samples
    }

    /// Loudness without the DC offset the 6581 output carries.
    private func level(_ samples: [Int16]) -> Double {
        // The first samples hold the switch-on transient of the output stage.
        let settled = samples.dropFirst(samples.count / 2).map(Double.init)
        let mean = settled.reduce(0, +) / Double(settled.count)
        return (settled.reduce(0) { $0 + ($1 - mean) * ($1 - mean) } / Double(settled.count)).squareRoot()
    }

    func testReportsTheVendoredVersion() {
        XCTAssertEqual(ResidfpChip.libraryVersion, "1.3.0")
    }

    func testRejectsUnusableRates() {
        XCTAssertNil(ResidfpChip(model: .mos6581, sampleRate: 0))
    }

    func testEveryBasicWaveformSoundsOnBothChipModels() throws {
        for model in [SIDChipModel.mos6581, .csg8580] {
            let silence = level(try note(model: model, waveform: Self.triangle, gate: false))
            for waveform in [Self.triangle, Self.sawtooth, Self.pulse, Self.noise] {
                let samples = try note(model: model, waveform: waveform)
                // The library's resampler runs a fraction of a percent fast.
                XCTAssertEqual(samples.count, Int(Self.sampleRate * 0.25), accuracy: 11)
                XCTAssertGreaterThan(level(samples), 1_500, "\(model) waveform \(waveform)")
                XCTAssertGreaterThan(level(samples), 3 * silence, "\(model) waveform \(waveform)")
            }
        }
    }

    func testChipModelsSoundDifferent() throws {
        let old = try note(model: .mos6581, waveform: Self.sawtooth)
        let new = try note(model: .csg8580, waveform: Self.sawtooth)

        XCTAssertNotEqual(old, new)
    }

    func testTheSameWritesGiveTheSameSamples() throws {
        XCTAssertEqual(try note(waveform: Self.pulse), try note(waveform: Self.pulse))
    }

    func testResetSilencesTheChip() throws {
        let chip = try XCTUnwrap(ResidfpChip(model: .csg8580, sampleRate: Self.sampleRate))
        for (register, value) in [(0x18, 0x0f), (0x01, 0x1d), (0x06, 0xf0), (0x04, 0x21)] as [(UInt8, UInt8)] {
            chip.write(register: register, value: value)
        }
        let sounding = level(clock(chip, cycles: 200_000))
        chip.reset()
        let afterReset = level(clock(chip, cycles: 200_000))

        XCTAssertGreaterThan(sounding, 1_500)
        XCTAssertLessThan(afterReset, sounding / 3)
    }

    func testAChunkNeverProducesMoreThanTheRuntimeAllowsFor() throws {
        for sampleRate in [8_000.0, 44_100.0, 48_000.0, 96_000.0, 192_000.0] {
            let chip = try XCTUnwrap(ResidfpChip(model: .mos6581, sampleRate: sampleRate), "\(sampleRate)")
            for chunk in [1, 7, 300, 1_024] {
                let nominal = Double(chunk) * sampleRate / Double(SIDTargetProfile.c64PAL.clockHz)
                var scratch = [Int16](repeating: 0, count: Int(nominal * 1.01) + 8)
                for _ in 0..<200 {
                    let produced = scratch.withUnsafeMutableBufferPointer { chip.clock(cycles: chunk, into: $0) }
                    XCTAssertLessThanOrEqual(Double(produced), nominal + 2)
                }
            }
        }
    }

    func testRendersFasterThanRealTime() throws {
        let chip = try XCTUnwrap(ResidfpChip(model: .mos6581, sampleRate: 48_000))
        chip.write(register: 0x18, value: 0x0f)
        chip.write(register: 0x04, value: 0x21)
        let seconds = 2.0

        let start = ContinuousClock.now
        _ = clock(chip, cycles: Int(seconds * Double(SIDTargetProfile.c64PAL.clockHz)))
        let elapsed = ContinuousClock.now - start

        // A third of real time leaves room for the rest of the audio thread.
        XCTAssertLessThan(elapsed, .seconds(seconds / 3))
    }

    func testOfflineRenderOfASongIsAudibleAndRepeatable() throws {
        let fixture = try XCTUnwrap(SIDPlayerParityFixtures.all().first { $0.id == "sid-parity-modulation" })
        let program = try XCTUnwrap(SIDProgramCompiler.compile(song: fixture.song).program)
        let render = { () throws -> [Float] in
            let chip = try XCTUnwrap(ResidfpChip(model: program.chipModel, sampleRate: 48_000))
            return SIDOfflineRenderer.render(program: program, chip: chip, sampleRate: 48_000, calls: 100)
        }

        let first = try render()

        XCTAssertEqual(first, try render())
        XCTAssertTrue(first.allSatisfy { $0.isFinite && abs($0) <= 1 })
        let mean = first.reduce(0, +) / Float(first.count)
        let power = first.reduce(0) { $0 + ($1 - mean) * ($1 - mean) } / Float(first.count)
        XCTAssertGreaterThan(power.squareRoot(), 0.02)
    }
}
