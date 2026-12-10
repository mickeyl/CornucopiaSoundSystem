import Foundation
import PaulincheCore

/// Estimates how loud each chip voice is from the registers the player
/// writes. The chip mixes its voices before anything can be tapped, so there
/// is no per-voice audio to measure; this follows gate and ADSR instead. It
/// shows activity, not amplitude: waveform, filter and pulse width do not
/// enter.
struct SIDVoiceActivityMeter {
    /// A single voice never fills the chip's output on its own; this keeps
    /// one voice clear of the meter's top.
    private static var fullScale: Double { 0.7 }
    /// Nominal attack times of the sixteen rate values; decay and release
    /// take three times as long.
    private static let attackSeconds: [Double] = [
        0.002, 0.008, 0.016, 0.024, 0.038, 0.056, 0.068, 0.080,
        0.100, 0.250, 0.500, 0.800, 1.0, 3.0, 5.0, 8.0,
    ]
    private static var decayFactor: Double { 3 }
    /// The chip's falling curve is exponential and its nominal time runs to
    /// silence; this many time constants fit into it.
    private static var decayTimeConstants: Double { 5 }
    private static var waveformBits: UInt8 { 0xf0 }

    private struct Voice {
        var attackDecay: UInt8 = 0
        var sustainRelease: UInt8 = 0
        var control: UInt8 = 0
        var envelope = 0.0
        var attacking = false
    }

    private var voices = [Voice](repeating: Voice(), count: SIDVoiceLayout.chipVoiceCount)
    private var volume: UInt8 = 0
    private let callSeconds: Double

    init(profile: SIDTargetProfile) {
        callSeconds = 1 / profile.playerCallsPerSecond
    }

    mutating func apply(_ write: SIDRegisterWrite) {
        guard write.register != SIDRegister.filterModeVolume else {
            volume = write.value & 0x0f
            return
        }
        let index = Int(write.register / SIDRegister.voiceStride)
        guard index < voices.count else { return }
        switch write.register % SIDRegister.voiceStride {
            case SIDRegister.attackDecay:
                voices[index].attackDecay = write.value
            case SIDRegister.sustainRelease:
                voices[index].sustainRelease = write.value
            case SIDRegister.control:
                let wasGated = voices[index].control & SIDRegister.gateBit != 0
                let isGated = write.value & SIDRegister.gateBit != 0
                if isGated != wasGated { voices[index].attacking = isGated }
                voices[index].control = write.value
            default:
                break
        }
    }

    /// Moves every envelope one player call ahead.
    mutating func advanceCall() {
        for index in voices.indices {
            let voice = voices[index]
            let isGated = voice.control & SIDRegister.gateBit != 0
            if isGated, voice.attacking {
                let attack = Self.attackSeconds[Int(voice.attackDecay >> 4)]
                voices[index].envelope = min(1, voice.envelope + callSeconds / attack)
                if voices[index].envelope >= 1 { voices[index].attacking = false }
                continue
            }
            let target = isGated ? Double(voice.sustainRelease >> 4) / 15 : 0
            let rate = isGated ? voice.attackDecay & 0x0f : voice.sustainRelease & 0x0f
            guard voice.envelope > target else { continue }
            let seconds = Self.attackSeconds[Int(rate)] * Self.decayFactor
            let remaining = (voice.envelope - target) * exp(-callSeconds * Self.decayTimeConstants / seconds)
            voices[index].envelope = remaining < 0.002 ? target : target + remaining
        }
    }

    func level(ofVoice index: Int) -> Double {
        let voice = voices[index]
        let isAudible = voice.control & Self.waveformBits != 0 && voice.control & SIDRegister.testBit == 0
        guard isAudible else { return 0 }
        return voice.envelope * Double(volume) / 15 * Self.fullScale
    }
}
