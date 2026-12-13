extension SIDRegisterCapture {
    /// Project whole source calls by absolute time, so fractional frames
    /// never accumulate into tempo drift. Original audio uses the source
    /// capture. Only the copy used to fit instruments is converted.
    func projectedToPAL() -> SIDRegisterCapture {
        let source = SIDTargetProfile.ntscRecording
        let target = SIDTargetProfile.c64PAL
        func frame(_ index: Int) -> Int {
            (2 * index + 1) * source.cyclesPerPlayerCall * target.clockHz / (2 * source.clockHz * target.cyclesPerPlayerCall)
        }
        let count = calls.isEmpty ? 0 : frame(calls.count - 1) + 1
        var output = [[SIDRegisterWrite]](repeating: [], count: count)
        var frequencies = [Int](repeating: 0, count: SIDVoiceLayout.chipVoiceCount)
        for (index, call) in calls.enumerated() {
            let slot = frame(index)
            for write in call {
                let voice = Int(write.register / SIDRegister.voiceStride)
                let offset = write.register % SIDRegister.voiceStride
                guard voice < frequencies.count, offset <= SIDRegister.frequencyHigh else {
                    output[slot].append(.init(register: write.register, value: write.value))
                    continue
                }
                // A low-byte-only change can carry into the high byte after
                // clock conversion. Update both bytes from the source latch.
                let shift = Int(offset) * 8
                frequencies[voice] = (frequencies[voice] & ~(255 << shift)) | (Int(write.value) << shift)
                let value = UInt16(clamping: (frequencies[voice] * source.clockHz + target.clockHz / 2) / target.clockHz)
                let base = write.register - offset
                output[slot].append(.init(register: base, value: UInt8(truncatingIfNeeded: value)))
                output[slot].append(.init(register: base + 1, value: UInt8(value >> 8)))
            }
        }
        return SIDRegisterCapture(calls: output)
    }
}
