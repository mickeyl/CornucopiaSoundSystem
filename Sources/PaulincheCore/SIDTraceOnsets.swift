/// Additional note boundaries supported by attacks already seen at real
/// gate openings. TEST and ADSR changes alone are not new instruments.
enum SIDTraceOnsets {
    private struct Attack: Hashable {
        var attackDecay: UInt8
        var sustainRelease: UInt8
        var control: UInt8
        var nextControl: UInt8
    }

    static func onsets(in capture: SIDRegisterCapture) -> [[Int]] {
        let gates = (0..<SIDVoiceLayout.chipVoiceCount).map { voice in
            capture.frames.indices.filter { capture.opensGate(voice: voice, frame: $0) }
        }
        var counts: [Attack: Int] = [:]
        for voice in gates.indices {
            for frame in gates[voice] {
                if let attack = attack(at: frame, voice: voice, in: capture) { counts[attack, default: 0] += 1 }
            }
        }
        let known = Set(counts.filter { $0.value >= 2 }.map(\.key))
        guard !known.isEmpty else { return gates }

        return gates.indices.map { voice in
            var result: [Int] = []
            for (index, start) in gates[voice].enumerated() {
                let end = index + 1 < gates[voice].count ? gates[voice][index + 1] : capture.frames.count
                result.append(start)
                guard end - start > SIDTraceSegmenter.leadInFrames + 1 else { continue }
                let candidates = (start + SIDTraceSegmenter.leadInFrames + 1..<end).filter { frame in
                    let before = capture.frames[frame - 1].voice(voice), now = capture.frames[frame].voice(voice)
                    guard before.isGated, now.isGated else { return false }
                    let reset = now.hasTestBit && !before.hasTestBit
                    let newEnvelope = (now.attackDecay != before.attackDecay || now.sustainRelease != before.sustainRelease)
                        && now.waveform != before.waveform && !now.waveform.isEmpty
                    guard reset || newEnvelope, let attack = attack(at: frame, voice: voice, in: capture) else { return false }
                    return known.contains(attack)
                }
                guard !candidates.isEmpty else { continue }
                // Preserve representable TEST ornaments and arpeggios. A
                // phrase with changing envelopes cannot be one instrument
                // in the current model, even if its pitch sequence fits.
                let hasEnvelopeChanges = (start + SIDTraceSegmenter.leadInFrames + 1..<end).contains { frame in
                    let before = capture.frames[frame - 1].voice(voice), now = capture.frames[frame].voice(voice)
                    return now.attackDecay != before.attackDecay || now.sustainRelease != before.sustainRelease
                }
                guard hasEnvelopeChanges || !isCompact(start..<end, voice: voice, in: capture) else { continue }
                for frame in candidates where frame - result[result.count - 1] > SIDTraceSegmenter.leadInFrames {
                    result.append(frame)
                }
            }
            return result
        }
    }

    /// Skip at most two TEST calls and identify the first two audible
    /// waveform states. Pitch, phase and the shared filter are not identity.
    private static func attack(at start: Int, voice: Int, in capture: SIDRegisterCapture) -> Attack? {
        var first = start
        while first < capture.frames.count, capture.frames[first].voice(voice).hasTestBit {
            first += 1
            if first - start > 2 { return nil }
        }
        guard first + 1 < capture.frames.count else { return nil }
        let a = capture.frames[first].voice(voice), b = capture.frames[first + 1].voice(voice)
        guard a.isGated, !a.waveform.isEmpty, !b.hasTestBit,
              a.attackDecay == b.attackDecay, a.sustainRelease == b.sustainRelease else { return nil }
        let articulation: UInt8 = SIDRegister.gateBit | SIDRegister.testBit
        return Attack(attackDecay: a.attackDecay, sustainRelease: a.sustainRelease,
                      control: a.control & ~articulation, nextControl: b.control & ~articulation)
    }

    private static func isCompact(_ range: Range<Int>, voice: Int, in capture: SIDRegisterCapture) -> Bool {
        let frames = capture.frames[range].map {
            CapturedSIDPerformance.Frame(voice: $0.voice(voice), filter: $0.filter, isRouted: $0.isRouted(voice: voice))
        }
        let held = frames.prefix { $0.voice.isGated }.count
        let traits = SIDSoundTraits(performance: .init(voice: voice, startFrame: range.lowerBound,
            frames: frames, heldFrames: held), tuningOffset: 0)
        return SIDSeriesShape.stepProgram(for: traits.sequenceCodes ?? traits.codes).isExact
    }
}
