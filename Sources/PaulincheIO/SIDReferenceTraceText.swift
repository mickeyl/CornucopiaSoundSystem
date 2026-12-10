import PaulincheCore

/// The reference trace as text, one player call per line, for the parity
/// comparator and for reading a mismatch by eye:
///
///     12 o0 p0 r2 t0 : 05=00 06=00 04=08 +300 00=45 01=1d ...
///
/// The fields before the colon are call index, order, pattern, row and tick.
/// A write is `register=value` in hex; `+n` is the number of chip cycles the
/// player waits before the write that follows it.
///
/// A song with samples adds what the sample voice does. A call that starts a
/// sample carries `!start=<sample>,<period>`, the period in chip cycles
/// between two values, and a call that stops the voice `!stop`. The samples
/// come first, one line each:
///
///     #sample 0 once 8899aabb...
///     #sample 1 loop=64 89ab...
///
/// with one hex digit per value and, for a looping sample, the value the
/// stream continues at after the last one.
public enum SIDReferenceTraceText {
    public static func text(of trace: SIDPlaybackReferenceTrace, samples: [SIDCompiledProgram.Sample] = []) -> String {
        var lines: [String] = []
        lines.reserveCapacity(trace.calls.count + samples.count)
        for (index, sample) in samples.enumerated() {
            let ending = sample.loopStartByte.map { "loop=\($0 * 2)" } ?? "once"
            let values = (0..<sample.valueCount).map { String(sample.value(at: $0), radix: 16) }.joined()
            lines.append("#sample \(index) \(ending) \(values)")
        }
        for (index, call) in trace.calls.enumerated() {
            let transport = call.transport
            var fields = ["\(index) o\(transport.order) p\(transport.pattern) r\(transport.row) t\(transport.tick) :"]
            for write in call.writes {
                if write.delayCyclesBefore > 0 { fields.append("+\(write.delayCyclesBefore)") }
                fields.append("\(hexByte(write.register))=\(hexByte(write.value))")
            }
            switch transport.sampleCommand {
                case .none:
                    break
                case let .start(sample, midiNote):
                    guard samples.indices.contains(Int(sample)) else { break }
                    let root = Int(samples[Int(sample)].rootMIDINote)
                    fields.append("!start=\(sample),\(SIDSampleVoice.period(midiNote: Int(midiNote), rootMIDINote: root))")
                case .stop:
                    fields.append("!stop")
            }
            lines.append(fields.joined(separator: " "))
        }
        return lines.joined(separator: "\n") + "\n"
    }

    private static func hexByte(_ value: UInt8) -> String {
        let digits = String(value, radix: 16)
        return digits.count < 2 ? "0" + digits : digits
    }
}
