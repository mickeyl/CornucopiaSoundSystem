import Foundation

public struct PatternGhostFlag: Equatable, Sendable {
    public var channel: Int
    public var startRow: Int
    public var endRow: Double
    public var sourceRow: Int
    public var instrumentID: UUID?
    public var endReason: PatternGhostFlagEndReason

    public init(
        channel: Int,
        startRow: Int,
        endRow: Double,
        sourceRow: Int,
        instrumentID: UUID?,
        endReason: PatternGhostFlagEndReason
    ) {
        self.channel = channel
        self.startRow = startRow
        self.endRow = endRow
        self.sourceRow = sourceRow
        self.instrumentID = instrumentID
        self.endReason = endReason
    }
}

public enum PatternGhostFlagEndReason: Equatable, Sendable {
    case naturalEnd
    case cutByNote(row: Int)
    case continuesPastPattern
    case loopContinuesPastPattern
    case unknown
}

public enum PatternGhostFlagAnalyzer {
    private static let palPaulaClock = 3_546_895.0

    public static func analyze(pattern: Pattern, song: PaulincheSong) -> [PatternGhostFlag] {
        let rowCount = pattern.rows.count
        guard rowCount > 0 else { return [] }

        let channelCount = max(1, song.channelCount)
        let timeline = PatternRowTimeline(rowCount: rowCount, song: song)
        var selectedInstrumentByChannel = Array<Int?>(repeating: nil, count: channelCount)
        var activeFlagByChannel = Array<ActiveFlag?>(repeating: nil, count: channelCount)
        var flags: [PatternGhostFlag] = []

        for rowIndex in pattern.rows.indices {
            let row = pattern.rows[rowIndex]
            for channel in 0..<min(channelCount, row.cells.count) {
                let cell = row.cells[channel]
                if let instrument = cell.instrument, song.instruments.indices.contains(instrument) {
                    selectedInstrumentByChannel[channel] = instrument
                }

                guard let note = cell.note else { continue }

                if let activeFlag = activeFlagByChannel[channel] {
                    if let naturalEndRow = activeFlag.naturalEndRow, naturalEndRow <= Double(rowIndex) {
                        flags.append(activeFlag.resolved(endRow: naturalEndRow, endReason: .naturalEnd))
                    } else {
                        flags.append(activeFlag.resolved(endRow: Double(rowIndex), endReason: .cutByNote(row: rowIndex)))
                    }
                    activeFlagByChannel[channel] = nil
                }

                guard let instrumentIndex = selectedInstrumentByChannel[channel],
                      song.instruments.indices.contains(instrumentIndex)
                else { continue }

                let instrument = song.instruments[instrumentIndex].resolvingBeatSyncedRates(
                    ticksPerBeat: PlaybackTiming.ticksPerBeat(baseSpeed: song.speed, groove: song.groove)
                )
                activeFlagByChannel[channel] = makeActiveFlag(
                    instrument: instrument,
                    note: note,
                    cell: cell,
                    channel: channel,
                    rowIndex: rowIndex,
                    rowCount: rowCount,
                    timeline: timeline
                )
            }
        }

        for activeFlag in activeFlagByChannel.compactMap({ $0 }) {
            flags.append(activeFlag.resolvedAtPatternEnd(rowCount: rowCount))
        }

        return flags
    }

    private static func makeActiveFlag(
        instrument: Instrument,
        note: Note,
        cell: PatternCell,
        channel: Int,
        rowIndex: Int,
        rowCount: Int,
        timeline: PatternRowTimeline
    ) -> ActiveFlag {
        switch instrument {
            case let .sample(sample):
                let base = ActiveFlag(
                    channel: channel,
                    startRow: rowIndex,
                    instrumentID: sample.id,
                    naturalEndRow: nil,
                    continuesReason: sample.loop == nil ? .continuesPastPattern : .loopContinuesPastPattern
                )
                guard sample.loop == nil else { return base }
                guard let endRow = naturalEndRow(
                    sample: sample,
                    note: note,
                    cell: cell,
                    startRow: rowIndex,
                    timeline: timeline
                ) else {
                    return ActiveFlag(
                        channel: channel,
                        startRow: rowIndex,
                        instrumentID: sample.id,
                        naturalEndRow: nil,
                        continuesReason: .unknown
                    )
                }
                return ActiveFlag(
                    channel: channel,
                    startRow: rowIndex,
                    instrumentID: sample.id,
                    naturalEndRow: endRow,
                    continuesReason: .continuesPastPattern
                )
            case let .wavetable(wavetable):
                let projection = WavetableVoiceEnvelopeProjection(instrument: wavetable)
                return ActiveFlag(
                    channel: channel,
                    startRow: rowIndex,
                    instrumentID: wavetable.id,
                    naturalEndRow: projection.naturalEndSeconds.map {
                        timeline.rowPosition(startingAtRow: rowIndex, after: $0)
                    },
                    continuesReason: .loopContinuesPastPattern
                )
            case let .sid(sid):
                return ActiveFlag(
                    channel: channel,
                    startRow: rowIndex,
                    instrumentID: sid.id,
                    naturalEndRow: nil,
                    continuesReason: .loopContinuesPastPattern
                )
        }
    }

    private static func naturalEndRow(
        sample: SampleInstrument,
        note: Note,
        cell: PatternCell,
        startRow: Int,
        timeline: PatternRowTimeline
    ) -> Double? {
        let remainingFrames = max(0, sample.frames.count - sample.clampedStartOffsetFrame)
        guard remainingFrames > 0 else {
            return Double(startRow)
        }
        let effectiveSampleRate = Self.effectiveSampleRate(sample: sample, note: note, amigaPeriod: cell.amigaPeriod)
        guard effectiveSampleRate > 0, effectiveSampleRate.isFinite else { return nil }
        let seconds = Double(remainingFrames) / effectiveSampleRate
        return timeline.rowPosition(startingAtRow: startRow, after: seconds)
    }

    private static func effectiveSampleRate(sample: SampleInstrument, note: Note, amigaPeriod: UInt16?) -> Double {
        if sample.source?.kind == .importedMOD, let amigaPeriod, amigaPeriod > 0 {
            return palPaulaClock / Double(amigaPeriod)
        }

        let semitones = Double(note.midiNote - sample.rootNote.midiNote)
            + (Double(sample.finetune) / 128.0)
            + (Double(sample.fineTuneCents) / 100.0)
            + (Double(sample.variance.pitchCents) / 100.0)
        let sourceRate = sample.source?.kind == .importedXM ? 8_363.0 : sample.metadata.sampleRate
        return sourceRate * pow(2.0, semitones / 12.0)
    }
}

private struct ActiveFlag {
    var channel: Int
    var startRow: Int
    var instrumentID: UUID?
    var naturalEndRow: Double?
    var continuesReason: PatternGhostFlagEndReason

    func resolved(endRow: Double, endReason: PatternGhostFlagEndReason) -> PatternGhostFlag {
        PatternGhostFlag(
            channel: channel,
            startRow: startRow,
            endRow: endRow,
            sourceRow: startRow,
            instrumentID: instrumentID,
            endReason: endReason
        )
    }

    func resolvedAtPatternEnd(rowCount: Int) -> PatternGhostFlag {
        let patternEndRow = Double(rowCount)
        guard let naturalEndRow, naturalEndRow <= patternEndRow else {
            return resolved(endRow: patternEndRow, endReason: continuesReason)
        }
        return resolved(endRow: naturalEndRow, endReason: .naturalEnd)
    }
}
