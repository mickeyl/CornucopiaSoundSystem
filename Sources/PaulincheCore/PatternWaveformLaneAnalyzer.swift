import Foundation

public struct PatternWaveformLaneBucket: Equatable, Sendable {
    public var minLevel: Double
    public var maxLevel: Double
    public var sampleLevel: Double
    public var peak: Double

    public init(minLevel: Double = 0, maxLevel: Double = 0, sampleLevel: Double = 0, peak: Double = 0) {
        self.minLevel = min(1, max(-1, minLevel))
        self.maxLevel = min(1, max(-1, maxLevel))
        self.sampleLevel = min(1, max(-1, sampleLevel))
        self.peak = min(1, max(0, peak))
    }

    public static var silence: PatternWaveformLaneBucket {
        PatternWaveformLaneBucket()
    }

    public func scaled(by scale: Double) -> PatternWaveformLaneBucket {
        PatternWaveformLaneBucket(
            minLevel: minLevel * scale,
            maxLevel: maxLevel * scale,
            sampleLevel: sampleLevel * scale,
            peak: peak * abs(scale)
        )
    }

    public func merged(with other: PatternWaveformLaneBucket) -> PatternWaveformLaneBucket {
        PatternWaveformLaneBucket(
            minLevel: min(minLevel, other.minLevel),
            maxLevel: max(maxLevel, other.maxLevel),
            sampleLevel: other.peak >= peak ? other.sampleLevel : sampleLevel,
            peak: max(peak, other.peak)
        )
    }

    public static func clippedMix(_ buckets: [PatternWaveformLaneBucket], scale: Double) -> PatternWaveformLaneBucket {
        var minLevel = 0.0
        var maxLevel = 0.0
        var sampleLevel = 0.0
        var peak = 0.0
        for bucket in buckets {
            minLevel += bucket.minLevel
            maxLevel += bucket.maxLevel
            sampleLevel += bucket.sampleLevel
            peak += bucket.peak
        }
        return PatternWaveformLaneBucket(
            minLevel: minLevel * scale,
            maxLevel: maxLevel * scale,
            sampleLevel: sampleLevel * scale,
            peak: peak * scale
        )
    }
}

public struct PatternWaveformLaneSnapshot: Equatable, Sendable {
    public var rowCount: Int
    public var channelCount: Int
    public var bucketsPerRow: Int
    public var channelBuckets: [[PatternWaveformLaneBucket]]
    public var mixBuckets: [PatternWaveformLaneBucket]

    public init(
        rowCount: Int,
        channelCount: Int,
        bucketsPerRow: Int,
        channelBuckets: [[PatternWaveformLaneBucket]],
        mixBuckets: [PatternWaveformLaneBucket]
    ) {
        self.rowCount = max(0, rowCount)
        self.channelCount = max(0, channelCount)
        self.bucketsPerRow = max(1, bucketsPerRow)
        self.channelBuckets = channelBuckets
        self.mixBuckets = mixBuckets
    }

    public static var empty: PatternWaveformLaneSnapshot {
        PatternWaveformLaneSnapshot(rowCount: 0, channelCount: 0, bucketsPerRow: 1, channelBuckets: [], mixBuckets: [])
    }

    public func bucket(channel: Int, row: Int, bucket: Int) -> Double {
        laneBucket(channel: channel, row: row, bucket: bucket).peak
    }

    public func laneBucket(channel: Int, row: Int, bucket: Int) -> PatternWaveformLaneBucket {
        let index = row * bucketsPerRow + bucket
        guard channelBuckets.indices.contains(channel),
              channelBuckets[channel].indices.contains(index)
        else { return .silence }
        return channelBuckets[channel][index]
    }

    public func mixBucket(row: Int, bucket: Int) -> Double {
        mixLaneBucket(row: row, bucket: bucket).peak
    }

    public func mixLaneBucket(row: Int, bucket: Int) -> PatternWaveformLaneBucket {
        let index = row * bucketsPerRow + bucket
        guard mixBuckets.indices.contains(index) else { return .silence }
        return mixBuckets[index]
    }
}

public enum PatternWaveformLaneAnalyzer {
    private static let palPaulaClock = 3_546_895.0

    public static func analyze(
        pattern: Pattern,
        song: PaulincheSong,
        bucketsPerRow: Int = 48,
        wavetableHeadroom: Double = WavetableInstrument.defaultOscillatorHeadroom
    ) -> PatternWaveformLaneSnapshot {
        let rowCount = pattern.rows.count
        guard rowCount > 0 else { return .empty }

        let channelCount = max(1, song.channelCount)
        let bucketsPerRow = max(1, bucketsPerRow)
        let totalBuckets = rowCount * bucketsPerRow
        let timeline = PatternRowTimeline(rowCount: rowCount, song: song)

        var channelBuckets = Array(
            repeating: Array(repeating: PatternWaveformLaneBucket.silence, count: totalBuckets),
            count: channelCount
        )
        var selectedInstrumentByChannel = Array<Int?>(repeating: nil, count: channelCount)

        for rowIndex in pattern.rows.indices {
            let row = pattern.rows[rowIndex]
            for channel in 0..<min(channelCount, row.cells.count) {
                let cell = row.cells[channel]
                if let instrument = cell.instrument, song.instruments.indices.contains(instrument) {
                    selectedInstrumentByChannel[channel] = instrument
                }

                guard let note = cell.note,
                      let instrumentIndex = selectedInstrumentByChannel[channel],
                      song.instruments.indices.contains(instrumentIndex)
                else { continue }

                let cutoffRow = nextNoteRow(
                    pattern: pattern,
                    channel: channel,
                    after: rowIndex
                ) ?? rowCount
                renderEvent(
                    instrument: song.instruments[instrumentIndex].resolvingBeatSyncedRates(
                        ticksPerBeat: PlaybackTiming.ticksPerBeat(baseSpeed: song.speed, groove: song.groove)
                    ),
                    note: note,
                    cell: cell,
                    channel: channel,
                    startRow: rowIndex,
                    cutoffRow: cutoffRow,
                    timeline: timeline,
                    bucketsPerRow: bucketsPerRow,
                    rowCount: rowCount,
                    wavetableHeadroom: wavetableHeadroom,
                    into: &channelBuckets
                )
            }
        }

        var mixBuckets = Array(repeating: PatternWaveformLaneBucket.silence, count: totalBuckets)
        let mixScale = 1.0 / max(1.0, sqrt(Double(channelCount)))
        for bucketIndex in 0..<totalBuckets {
            mixBuckets[bucketIndex] = PatternWaveformLaneBucket.clippedMix(
                channelBuckets.map { $0[bucketIndex] },
                scale: mixScale
            )
        }

        return PatternWaveformLaneSnapshot(
            rowCount: rowCount,
            channelCount: channelCount,
            bucketsPerRow: bucketsPerRow,
            channelBuckets: channelBuckets,
            mixBuckets: mixBuckets
        )
    }

    private static func renderEvent(
        instrument: Instrument,
        note: Note,
        cell: PatternCell,
        channel: Int,
        startRow: Int,
        cutoffRow: Int,
        timeline: PatternRowTimeline,
        bucketsPerRow: Int,
        rowCount: Int,
        wavetableHeadroom: Double,
        into channelBuckets: inout [[PatternWaveformLaneBucket]]
    ) {
        switch instrument {
            case let .sample(sample):
                renderSampleEvent(
                    sample: sample,
                    note: note,
                    cell: cell,
                    channel: channel,
                    startRow: startRow,
                    cutoffRow: cutoffRow,
                    timeline: timeline,
                    bucketsPerRow: bucketsPerRow,
                    rowCount: rowCount,
                    into: &channelBuckets
                )
            case let .wavetable(wavetable):
                renderWavetableEvent(
                    wavetable: wavetable,
                    cell: cell,
                    channel: channel,
                    startRow: startRow,
                    cutoffRow: cutoffRow,
                    timeline: timeline,
                    bucketsPerRow: bucketsPerRow,
                    wavetableHeadroom: wavetableHeadroom,
                    into: &channelBuckets
                )
            case .sid:
                // A chip voice has no stored waveform to summarize; its lane
                // stays empty until the SID renderer can supply one.
                break
        }
    }

    private static func renderSampleEvent(
        sample: SampleInstrument,
        note: Note,
        cell: PatternCell,
        channel: Int,
        startRow: Int,
        cutoffRow: Int,
        timeline: PatternRowTimeline,
        bucketsPerRow: Int,
        rowCount: Int,
        into channelBuckets: inout [[PatternWaveformLaneBucket]]
    ) {
        guard !sample.frames.isEmpty else { return }
        let effectiveSampleRate = effectiveSampleRate(sample: sample, note: note, amigaPeriod: cell.amigaPeriod)
        guard effectiveSampleRate > 0, effectiveSampleRate.isFinite else { return }

        let startBucket = startRow * bucketsPerRow
        let cutoffBucket = min(rowCount * bucketsPerRow, max(startBucket, cutoffRow * bucketsPerRow))
        let startOffset = sample.clampedStartOffsetFrame
        let volume = volumeScale(cell: cell, defaultVolume: sample.defaultVolume) * sample.outputLevel

        for bucketIndex in startBucket..<cutoffBucket {
            let bucketStartPosition = Double(bucketIndex) / Double(bucketsPerRow)
            let bucketEndPosition = Double(bucketIndex + 1) / Double(bucketsPerRow)
            let elapsedStart = timeline.elapsedSeconds(fromRow: startRow, toRowPosition: bucketStartPosition)
            let elapsedEnd = timeline.elapsedSeconds(fromRow: startRow, toRowPosition: bucketEndPosition)
            let sourceStart = startOffset + Int((elapsedStart * effectiveSampleRate).rounded(.down))
            let sourceEnd = startOffset + Int((elapsedEnd * effectiveSampleRate).rounded(.up))

            guard let bucket = sampleBucket(sample: sample, from: sourceStart, to: sourceEnd) else { break }
            channelBuckets[channel][bucketIndex] = channelBuckets[channel][bucketIndex].merged(
                with: bucket.scaled(by: volume)
            )
        }
    }

    private static func renderWavetableEvent(
        wavetable: WavetableInstrument,
        cell: PatternCell,
        channel: Int,
        startRow: Int,
        cutoffRow: Int,
        timeline: PatternRowTimeline,
        bucketsPerRow: Int,
        wavetableHeadroom: Double,
        into channelBuckets: inout [[PatternWaveformLaneBucket]]
    ) {
        let startBucket = startRow * bucketsPerRow
        let cutoffBucket = min(channelBuckets[channel].count, max(startBucket, cutoffRow * bucketsPerRow))
        guard startBucket < cutoffBucket else { return }

        let projection = WavetableVoiceEnvelopeProjection(instrument: wavetable)
        let outputScale = volumeScale(cell: cell, defaultVolume: 64)
            * wavetable.outputLevel
            * WavetableInstrument.clampedOscillatorHeadroom(wavetableHeadroom)
        for bucketIndex in startBucket..<cutoffBucket {
            let startPosition = Double(bucketIndex) / Double(bucketsPerRow)
            let endPosition = Double(bucketIndex + 1) / Double(bucketsPerRow)
            let midpoint = (startPosition + endPosition) / 2
            let startLevel = projection.heldLevel(
                at: timeline.elapsedSeconds(fromRow: startRow, toRowPosition: startPosition)
            ) * outputScale
            let midpointLevel = projection.heldLevel(
                at: timeline.elapsedSeconds(fromRow: startRow, toRowPosition: midpoint)
            ) * outputScale
            let endLevel = projection.heldLevel(
                at: timeline.elapsedSeconds(fromRow: startRow, toRowPosition: endPosition)
            ) * outputScale
            let peak = max(startLevel, midpointLevel, endLevel)
            guard peak > 0 else { continue }
            let bucket = PatternWaveformLaneBucket(
                minLevel: -peak,
                maxLevel: peak,
                sampleLevel: midpointLevel,
                peak: peak
            )
            channelBuckets[channel][bucketIndex] = channelBuckets[channel][bucketIndex].merged(with: bucket)
        }
    }

    private static func sampleBucket(sample: SampleInstrument, from rawStart: Int, to rawEnd: Int) -> PatternWaveformLaneBucket? {
        guard sample.frames.count > 0 else { return nil }
        // Lanes must show what actually sounds, so the region end bounds the
        // one-shot tail and the loop exactly like the playback engines do.
        let regionEnd = sample.effectiveEndFrame

        if let loop = normalizedLoop(sample.loop, frameCount: regionEnd), rawStart >= loop.end {
            let start = loop.start + (rawStart - loop.end).positiveModulo(loop.length)
            let end = start + max(1, rawEnd - rawStart)
            return loopedBucket(frames: sample.frames, loop: loop, from: start, to: end)
        }

        guard rawStart < regionEnd else { return nil }
        let start = min(max(0, rawStart), regionEnd - 1)
        let end = min(regionEnd, max(start + 1, rawEnd))
        return bucket(frames: sample.frames, from: start, to: end)
    }

    private static func loopedBucket(frames: [Float], loop: NormalizedLoop, from rawStart: Int, to rawEnd: Int) -> PatternWaveformLaneBucket {
        var position = loop.start + (rawStart - loop.start).positiveModulo(loop.length)
        let sampleCount = max(1, rawEnd - rawStart)
        var remaining = sampleCount
        var result = PatternWaveformLaneBucket.silence

        while remaining > 0 {
            let segmentEnd = min(loop.end, position + remaining)
            result = result.merged(with: bucket(frames: frames, from: position, to: segmentEnd))
            remaining -= max(1, segmentEnd - position)
            position = loop.start
        }

        return result
    }

    private static func bucket(frames: [Float], from start: Int, to end: Int) -> PatternWaveformLaneBucket {
        let clampedStart = min(max(0, start), max(0, frames.count - 1))
        let clampedEnd = min(max(clampedStart + 1, end), frames.count)
        let sampleCount = clampedEnd - clampedStart
        let stride = max(1, sampleCount / 32)
        var minValue: Float = 1
        var maxValue: Float = -1
        var peakValue: Float = 0
        var index = clampedStart
        while index < clampedEnd {
            let value = frames[index]
            minValue = min(minValue, value)
            maxValue = max(maxValue, value)
            peakValue = max(peakValue, abs(value))
            index += stride
        }
        return PatternWaveformLaneBucket(
            minLevel: Double(minValue),
            maxLevel: Double(maxValue),
            sampleLevel: Double(frames[(clampedStart + clampedEnd - 1) / 2]),
            peak: Double(peakValue)
        )
    }

    private static func nextNoteRow(pattern: Pattern, channel: Int, after rowIndex: Int) -> Int? {
        guard rowIndex + 1 < pattern.rows.count else { return nil }
        for nextRow in (rowIndex + 1)..<pattern.rows.count {
            guard pattern.rows[nextRow].cells.indices.contains(channel) else { continue }
            if pattern.rows[nextRow].cells[channel].note != nil {
                return nextRow
            }
        }
        return nil
    }

    private static func normalizedLoop(_ loop: SampleLoop?, frameCount: Int) -> NormalizedLoop? {
        guard let loop else { return nil }
        let start = min(max(0, loop.startFrame), max(0, frameCount - 1))
        let end = min(max(start + 1, loop.endFrame), frameCount)
        guard end > start else { return nil }
        return NormalizedLoop(start: start, end: end)
    }

    private static func volumeScale(cell: PatternCell, defaultVolume: UInt8) -> Double {
        Double(min(cell.volume ?? defaultVolume, 64)) / 64.0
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

private struct NormalizedLoop {
    var start: Int
    var end: Int
    var length: Int { max(1, end - start) }
}

private extension Int {
    func positiveModulo(_ divisor: Int) -> Int {
        let positiveDivisor = Swift.max(1, divisor)
        let remainder = self % positiveDivisor
        return remainder >= 0 ? remainder : remainder + positiveDivisor
    }
}
