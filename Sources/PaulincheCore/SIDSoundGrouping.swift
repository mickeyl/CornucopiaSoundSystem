/// Captured sounds that one instrument can play.
struct SIDSoundGroup: Sendable {
    /// Indices into the list of sounds, the longest sound first.
    var members: [Int]
    /// The sound's noise moves with the note instead of standing on fixed
    /// frequencies.
    var noiseFollowsNote = false

    var representative: Int { members[0] }

    func codes(of sound: SIDSoundTraits) -> [SIDSoundTraits.Code] {
        noiseFollowsNote ? sound.relativeSequenceCodes ?? sound.relativeCodes : sound.sequenceCodes ?? sound.codes
    }
}

/// Sorts captured sounds into instruments: same envelope, and control and
/// pitch programs that agree as far as the shorter sound goes. A short note
/// of an instrument is the beginning of a long one.
enum SIDSoundGrouping {
    /// Calls compared. Later ones are tables and sustained steps, which the
    /// fit takes from the longest sound anyway.
    static let comparedFrames = 128

    private struct Key: Hashable {
        var attackDecay: UInt8
        var sustainRelease: UInt8
        var first: SIDSoundTraits.Code
    }

    static func groups(of sounds: [SIDSoundTraits]) -> [SIDSoundGroup] {
        let fixed = groups(of: Array(sounds.indices), in: sounds, codes: \.codes)
        // Noise is taken as fixed first, which is what drums are. Groups
        // that differ only in that, on different notes, are one sound whose
        // noise follows the note.
        var merged: [SIDSoundGroup] = []
        for family in groups(of: fixed.map(\.representative), in: sounds, codes: \.relativeCodes) {
            let parts = family.members.map { representative in fixed.first { $0.representative == representative }! }
            let notes = Set(parts.map { sounds[$0.representative].note })
            guard parts.count > 1, notes.count > 1 else {
                merged += parts
                continue
            }
            let members = parts.flatMap(\.members).sorted {
                (sounds[$0].codes.count, $1) > (sounds[$1].codes.count, $0)
            }
            merged.append(SIDSoundGroup(members: members, noiseFollowsNote: true))
        }
        return merged.flatMap { splitFilterAttacks($0, in: sounds) }
    }

    private static func groups(
        of indices: [Int],
        in sounds: [SIDSoundTraits],
        codes: KeyPath<SIDSoundTraits, [SIDSoundTraits.Code]>
    ) -> [SIDSoundGroup] {
        let longestFirst = indices.sorted {
            (sounds[$0].codes.count, $1) > (sounds[$1].codes.count, $0)
        }
        var groups: [SIDSoundGroup] = []
        var groupsByKey: [Key: [Int]] = [:]
        for index in longestFirst {
            let sound = sounds[index]
            let own = sound[keyPath: codes].prefix(comparedFrames)
            let key = Key(attackDecay: sound.attackDecay, sustainRelease: sound.sustainRelease, first: own[0])
            let home = groupsByKey[key]?.first { group in
                sounds[groups[group].representative][keyPath: codes].prefix(own.count).elementsEqual(own)
            }
            if let home {
                groups[home].members.append(index)
            } else {
                groupsByKey[key, default: []].append(groups.count)
                groups.append(SIDSoundGroup(members: [index]))
            }
        }
        return groups
    }
}
