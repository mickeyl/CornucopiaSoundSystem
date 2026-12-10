import PaulincheCore

/// The reference trace as text, one player call per line, for the parity
/// comparator and for reading a mismatch by eye:
///
///     12 o0 p0 r2 t0 : 05=00 06=00 04=08 +300 00=45 01=1d ...
///
/// The fields before the colon are call index, order, pattern, row and tick.
/// A write is `register=value` in hex; `+n` is the number of chip cycles the
/// player waits before the write that follows it.
public enum SIDReferenceTraceText {
    public static func text(of trace: SIDPlaybackReferenceTrace) -> String {
        var lines: [String] = []
        lines.reserveCapacity(trace.calls.count)
        for (index, call) in trace.calls.enumerated() {
            let transport = call.transport
            var fields = ["\(index) o\(transport.order) p\(transport.pattern) r\(transport.row) t\(transport.tick) :"]
            for write in call.writes {
                if write.delayCyclesBefore > 0 { fields.append("+\(write.delayCyclesBefore)") }
                fields.append("\(hexByte(write.register))=\(hexByte(write.value))")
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
