extension SIDSoundFitter {
    struct FilterFit {
        var isRouted = false
        var program: SIDFilterProgram?
        /// Routed, but the filter does not start over with the sound.
        var isFree = false
    }

    /// The share of a group's notes that have to find the filter in the
    /// same state for that state to be the instrument's.
    static let shareOfEqualStarts = 0.6

    static func filter(of group: SIDSoundGroup, in context: Context, hasProgrammedGate: Bool,
                       fallbackStart: SIDFilterSetting? = nil) -> FilterFit {
        let allMembers = group.members.map { context.sounds[$0] }
        let held = allMembers.flatMap { $0.performance.frames.prefix(max(1, $0.performance.heldFrames)) }
        guard held.filter(\.isRouted).count * 2 > held.count else { return FilterFit() }
        if let setting = context.staticFilter {
            return FilterFit(isRouted: true, program: SIDFilterProgram(start: setting))
        }

        // A simultaneous filtered attack can write the same shared filter
        // into several otherwise unrelated sound groups. Learn from repeated
        // uncontested attacks when available, rather than memorizing the
        // other voice's accents as this instrument's continuing table.
        let uncontested = allMembers.filter { isUncontested($0, in: context) }
        let members = uncontested.count >= 4 ? uncontested : allMembers

        // Players write the filter a call late as often as not, so the
        // calls after the first decide whether the sound sets it. Several
        // of them, because a filter that runs free passes a value twice.
        // Short drum hits often have only three captured calls. Do not
        // let a minority of long release tails choose their filter attack.
        let shortHits = hasProgrammedGate && members.filter { $0.performance.frames.count < 4 }.count * 2 > members.count
        let attackCalls = 1..<(shortHits ? 3 : 4)
        guard let afterStart = usualFilters(of: members, at: attackCalls), afterStart.share >= shareOfEqualStarts else {
            return carriedFilter(of: group, in: context) ?? FilterFit(isRouted: true, isFree: true)
        }
        let atStart = usualFilters(of: members, at: 0..<1)
        let start = atStart.flatMap { $0.share >= shareOfEqualStarts ? $0.settings.first : nil }
            ?? fallbackStart
            ?? afterStart.settings.first
            ?? members[0].performance.frames[0].filter

        let candidates = members.filter {
            Array($0.performance.frames.dropFirst().prefix(attackCalls.count).map(\.filter)) == afterStart.settings
        }
        let windows = candidates.map { ($0, undisturbedFrames(of: $0, in: context, hasProgrammedGate: hasProgrammedGate)) }
        guard let (sound, window) = windows.max(by: { $0.1 < $1.1 }), window >= 2 else {
            return FilterFit(isRouted: true, program: SIDFilterProgram(start: start))
        }
        let startFrame = sound.performance.startFrame
        var settings = context.capture.frames[startFrame..<(startFrame + window)].map(\.filter)
        settings[0] = start
        return FilterFit(isRouted: true, program: SIDFilterProgram(start: start, table: table(for: settings)))
    }

    static func isUncontested(_ sound: SIDSoundTraits, in context: Context) -> Bool {
        !context.sounds.contains { other in
            other.performance.voice != sound.performance.voice
                && abs(other.performance.startFrame - sound.performance.startFrame) <= 1
                && other.performance.frames.prefix(3).contains(where: \.isRouted)
        }
    }

    /// A filter the sound's notes find in different states may carry on
    /// from one note to the next: then the calls in which the notes are
    /// held, one after the other, are one run of the table, because the
    /// player moves it only while a note holds the filter.
    private static func carriedFilter(of group: SIDSoundGroup, in context: Context) -> FilterFit? {
        guard group.members.count >= 3, let run = longestRun(of: group, in: context) else { return nil }
        let id = context.groupOfSound[group.representative]
        let settings = context.sounds.indices
            .filter { context.groupOfSound[$0] == id }
            .map { context.sounds[$0].performance }
            .filter { $0.voice == run.voice && run.frames.contains($0.startFrame) }
            .flatMap { $0.frames.prefix($0.heldFrames).map(\.filter) }
        guard settings.count >= 2 else { return nil }
        return FilterFit(
            isRouted: true,
            program: SIDFilterProgram(start: settings[0], table: table(for: settings, continuesAcrossNotes: true))
        )
    }

    /// The table that moves the filter through `settings`, one per call.
    private static func table(for settings: [SIDFilterSetting], continuesAcrossNotes: Bool = false) -> SIDFilterTable? {
        var changes = SIDFilterTable.changes(between: settings.map(\.cutoff))
        for index in changes.indices {
            let before = settings[index]
            let after = settings[index + 1]
            if before.resonance != after.resonance || before.mode != after.mode { changes[index] = .set(after) }
        }
        return .fitted(to: changes, continuesAcrossNotes: continuesAcrossNotes)
    }

    /// What most of the sounds have in the filter on `calls` of theirs.
    /// Sounds too short to show all of them say nothing.
    private static func usualFilters(
        of members: [SIDSoundTraits],
        at calls: Range<Int>
    ) -> (settings: [SIDFilterSetting], share: Double)? {
        let longEnough = members.filter { $0.performance.frames.count >= calls.upperBound }
        let series = (longEnough.isEmpty ? members : longEnough).map {
            Array($0.performance.frames.dropFirst(calls.lowerBound).prefix(calls.count).map(\.filter))
        }
        guard let usual = series.mostFrequent else { return nil }
        return (usual, Double(series.filter { $0 == usual }.count) / Double(series.count))
    }

    /// A programmed gate release does not relinquish filter ownership in
    /// the player. Keep its audible tail, including an attack's return.
    /// A filtered note on another voice can take over sooner.
    private static func undisturbedFrames(of sound: SIDSoundTraits, in context: Context, hasProgrammedGate: Bool) -> Int {
        let start = sound.performance.startFrame
        var held = hasProgrammedGate ? sound.performance.frames.count
            : max(1, min(sound.performance.heldFrames, sound.performance.frames.count))
        // The segmenter removes the next envelope's preparation from the
        // voice example. The shared filter still runs during those calls;
        // do not cut a short drum's sweep there as well.
        if hasProgrammedGate, let next = sound.performance.framesToNext,
           next - held <= SIDTraceSegmenter.leadInFrames, next <= SIDTraceSegmenter.longestSound {
            held = next
        }
        let intruder = context.sounds.lazy
            .filter { $0.performance.voice != sound.performance.voice && $0.performance.frames.prefix(3).contains(where: \.isRouted) }
            .map(\.performance.startFrame)
            .filter { $0 > start && $0 < start + held }
            .min()
        return (intruder ?? start + held) - start
    }
}
