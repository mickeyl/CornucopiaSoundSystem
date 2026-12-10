import PaulincheCore

/// Hands the three chip voices to auditioned notes. A new note takes the
/// voice that was released longest ago, so release tails ring out as long as
/// possible; with every voice held it takes over the oldest note.
struct SIDAuditionVoiceAllocator {
    private struct Slot {
        var noteID: Int?
        var stamp: UInt64 = 0
    }

    private var slots = [Slot](repeating: Slot(), count: SIDVoiceLayout.chipVoiceCount)
    private var clock: UInt64 = 0

    mutating func voice(startingNote noteID: Int) -> Int {
        func oldest(_ candidates: [Int]) -> Int? {
            candidates.min { slots[$0].stamp < slots[$1].stamp }
        }
        let index = slots.firstIndex { $0.noteID == noteID }
            ?? oldest(slots.indices.filter { slots[$0].noteID == nil })
            ?? oldest(Array(slots.indices))
            ?? 0
        clock += 1
        slots[index] = Slot(noteID: noteID, stamp: clock)
        return index
    }

    mutating func voice(endingNote noteID: Int) -> Int? {
        guard let index = slots.firstIndex(where: { $0.noteID == noteID }) else { return nil }
        clock += 1
        slots[index] = Slot(noteID: nil, stamp: clock)
        return index
    }

    mutating func reset() {
        self = SIDAuditionVoiceAllocator()
    }
}
