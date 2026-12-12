extension SIDSoundGrouping {
    private struct FilterRest: Hashable {
        var cutoff: Int
        var resonance: Int
        var mode: UInt8
    }

    private struct FilterAttack: Hashable {
        var cutoff: Int
        var rest: FilterRest
    }

    /// Repeated drum accents can share their entire voice program while
    /// differing in the short filter attack. Do not mix those attacks, or
    /// promote arbitrary positions of a freely moving filter to sounds.
    static func splitFilterAttacks(_ group: SIDSoundGroup, in sounds: [SIDSoundTraits]) -> [SIDSoundGroup] {
        var attacks: [Int: FilterAttack] = [:]
        for index in group.members {
            let sound = sounds[index].performance
            let held = sound.heldFrames
            guard (1...2).contains(held), sound.frames.count > held,
                  sound.frames[0].voice.hasTestBit else { continue }
            let peak = sound.frames[held - 1], rest = sound.frames[held]
            guard peak.isRouted, rest.isRouted,
                  peak.filter.mode == rest.filter.mode, peak.filter.resonance == rest.filter.resonance,
                  abs(peak.filter.cutoff - rest.filter.cutoff) > SIDFitScore.cutoffTolerance * 2 else { continue }
            attacks[index] = FilterAttack(cutoff: peak.filter.cutoff, rest: FilterRest(
                cutoff: rest.filter.cutoff, resonance: rest.filter.resonance, mode: rest.filter.mode.rawValue))
        }
        let rests = Dictionary(grouping: attacks.values, by: \.rest)
        guard let usual = rests.max(by: { $0.value.count < $1.value.count }),
              Double(usual.value.count) >= SIDSoundFitter.shareOfEqualStarts * Double(group.members.count) else { return [group] }
        let families = Dictionary(grouping: group.members.filter { attacks[$0]?.rest == usual.key }, by: { attacks[$0]! })
            .filter { $0.value.count >= 4 }
        guard families.count >= 2 else { return [group] }

        // Preserve the longest-first order and leave ambiguous cases in
        // their own group, rather than assigning the nearest filter accent.
        var partitions: [[Int]] = []
        var partitionOfAttack: [FilterAttack: Int] = [:]
        var other: [Int] = []
        for index in group.members {
            guard let attack = attacks[index], families[attack] != nil else { other.append(index); continue }
            if let partition = partitionOfAttack[attack] { partitions[partition].append(index) }
            else { partitionOfAttack[attack] = partitions.count; partitions.append([index]) }
        }
        if !other.isEmpty { partitions.append(other) }
        return partitions.map { SIDSoundGroup(members: $0, noiseFollowsNote: group.noiseFollowsNote) }
    }
}
