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

    static func filter(of group: SIDSoundGroup, in context: Context) -> FilterFit {
        let members = group.members.map { context.sounds[$0] }
        let held = members.flatMap { $0.performance.frames.prefix(max(1, $0.performance.heldFrames)) }
        guard held.filter(\.isRouted).count * 2 > held.count else { return FilterFit() }
        if let setting = context.staticFilter {
            return FilterFit(isRouted: true, program: SIDFilterProgram(start: setting))
        }

        // Players write the filter a call late as often as not, so the
        // calls after the first decide whether the sound sets it. Several
        // of them, because a filter that runs free passes a value twice.
        guard let afterStart = usualFilters(of: members, at: 1..<4), afterStart.share >= shareOfEqualStarts else {
            return carriedFilter(of: group, in: context) ?? FilterFit(isRouted: true, isFree: true)
        }
        let atStart = usualFilters(of: members, at: 0..<1)
        let start = atStart.flatMap { $0.share >= shareOfEqualStarts ? $0.settings.first : nil }
            ?? afterStart.settings.first
            ?? members[0].performance.frames[0].filter

        let candidates = members.filter {
            Array($0.performance.frames.dropFirst().prefix(3).map(\.filter)) == afterStart.settings
        }
        let windows = candidates.map { ($0, undisturbedFrames(of: $0, in: context)) }
        guard let (sound, window) = windows.max(by: { $0.1 < $1.1 }), window >= 2 else {
            return FilterFit(isRouted: true, program: SIDFilterProgram(start: start))
        }
        var settings = sound.performance.frames.prefix(window).map(\.filter)
        settings[0] = start
        return FilterFit(isRouted: true, program: SIDFilterProgram(start: start, table: table(for: settings)))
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

    /// Calls of a held sound before a filtered note on another voice
    /// starts: from there on the filter may be that note's.
    private static func undisturbedFrames(of sound: SIDSoundTraits, in context: Context) -> Int {
        let start = sound.performance.startFrame
        let held = max(1, sound.performance.heldFrames)
        let intruder = context.sounds.lazy
            .filter { $0.performance.voice != sound.performance.voice && $0.performance.frames[0].isRouted }
            .map(\.performance.startFrame)
            .filter { $0 > start && $0 < start + held }
            .min()
        return (intruder ?? start + held) - start
    }
}
