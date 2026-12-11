/// Compiles an editable SID song into the flat program the player kernel and
/// the 6510 player execute. Every value is range-checked here, so the kernel
/// can run without validation and without failure paths.
public enum SIDProgramCompiler {
    public static func compile(song: PaulincheSong, profile: SIDTargetProfile = .c64PAL) -> SIDCompilation {
        var context = Context(song: song, profile: profile)
        let program = context.compile()
        let hasErrors = context.issues.contains { $0.severity == .error }
        return SIDCompilation(program: hasErrors ? nil : program, issues: context.issues)
    }

    private static let tableLimit = 255
    private static let speedRange = 1...31
    private static let rowCountRange = 1...256
    private static let gateBit: UInt8 = 0x01
    private static let syncBit: UInt8 = 0x02
    private static let ringBit: UInt8 = 0x04
    /// One byte addresses a table row, and row 0 is the rest.
    private static let tableRowLimit = 256

    private struct Context {
        let song: PaulincheSong
        let profile: SIDTargetProfile
        let frequencyTable: SIDFrequencyTable
        var issues: [SIDCompileIssue] = []
        /// Song instrument index to its slot in the compiled chip-instrument
        /// or sample table.
        var chipSlots: [Int: Int] = [:]
        var sampleSlots: [Int: Int] = [:]
        var usesSampleVoice = false
        var pulseRows = [SIDCompiledProgram.ModulationRow.rest]
        var filterRows = [SIDCompiledProgram.ModulationRow.rest]
        /// Tables already in the row lists, by their rows, and where they
        /// start: instruments with the same table share it.
        var knownPulseTables: [[SIDCompiledProgram.ModulationRow]: Int] = [:]
        var knownFilterTables: [[SIDCompiledProgram.ModulationRow]: Int] = [:]

        init(song: PaulincheSong, profile: SIDTargetProfile) {
            self.song = song
            self.profile = profile
            self.frequencyTable = SIDFrequencyTable(clockHz: profile.clockHz)
        }

        mutating func report(_ kind: SIDCompileIssue.Kind, at location: SIDCompileIssue.Location? = nil) {
            let issue = SIDCompileIssue(kind, at: location)
            guard !issues.contains(issue) else { return }
            issues.append(issue)
        }

        mutating func compile() -> SIDCompiledProgram? {
            guard song.soundTarget == .commodoreSID else {
                report(.notASIDSong)
                return nil
            }
            if song.channelCount != SIDVoiceLayout.channelCount {
                report(.wrongChannelCount(song.channelCount))
            }
            if !speedRange.contains(song.speed) {
                report(.speedOutOfRange(song.speed))
            }
            for step in song.groove where !speedRange.contains(step) {
                report(.grooveStepOutOfRange(step))
            }

            let (instruments, samples) = compileInstruments()
            let (patterns, patternSlots) = compilePatterns()
            let orders = compileOrders(patternSlots: patternSlots)
            if usesSampleVoice, song.sidSettings.chipModel == .csg8580 {
                report(.sampleVoiceQuietOnChipModel(.csg8580))
            }
            guard !issues.contains(where: { $0.severity == .error }) else { return nil }

            let settings = song.sidSettings
            return SIDCompiledProgram(
                profile: profile,
                chipModel: settings.chipModel,
                masterVolume: UInt8(settings.masterVolume.clamped(to: SIDSongSettings.masterVolumeRange)),
                hardRestart: settings.hardRestart,
                idleFilterCutoff: UInt16(settings.idleFilter.cutoff.clamped(to: SIDFilterSetting.cutoffRange)),
                idleFilterResonance: UInt8(settings.idleFilter.resonance.clamped(to: SIDFilterSetting.resonanceRange)),
                idleFilterMode: settings.idleFilter.mode.rawValue,
                frequencyTable: frequencyTable,
                speed: UInt8(song.speed),
                groove: song.groove.map { UInt8($0) },
                instruments: instruments,
                pulseRows: pulseRows,
                filterRows: filterRows,
                samples: samples,
                patterns: patterns,
                orders: orders
            )
        }

        // MARK: Instruments

        private mutating func compileInstruments() -> ([SIDCompiledProgram.Instrument], [SIDCompiledProgram.Sample]) {
            var instruments: [SIDCompiledProgram.Instrument] = []
            var samples: [SIDCompiledProgram.Sample] = []
            for (index, instrument) in song.instruments.enumerated() {
                switch instrument {
                    case let .sid(sid):
                        chipSlots[index] = instruments.count
                        instruments.append(compile(sid, index: index))
                    case let .sample(sample):
                        sampleSlots[index] = samples.count
                        samples.append(compile(sample, index: index))
                    case .wavetable:
                        report(.foreignInstrument(instrumentIndex: index))
                }
            }
            if instruments.count > tableLimit { report(.tooManyInstruments(instruments.count)) }
            if samples.count > tableLimit { report(.tooManyInstruments(samples.count)) }
            if pulseRows.count > tableRowLimit {
                report(.tooManyTableSegments(table: .pulse, count: pulseRows.count - 1))
            }
            if filterRows.count > tableRowLimit {
                report(.tooManyTableSegments(table: .filter, count: filterRows.count - 1))
            }
            return (instruments, samples)
        }

        private mutating func compile(_ sample: SampleInstrument, index: Int) -> SIDCompiledProgram.Sample {
            if sample.volumeEnvelope != nil {
                report(.sampleFeatureIgnored(instrumentIndex: index, feature: .volumeEnvelope))
            }
            if sample.variance != InstrumentVariance() {
                report(.sampleFeatureIgnored(instrumentIndex: index, feature: .variance))
            }
            let masterVolume = song.sidSettings.masterVolume.clamped(to: SIDSongSettings.masterVolumeRange)
            let packed = SIDSamplePacker.pack(sample, clockHz: profile.clockHz, masterVolume: masterVolume)
            return SIDCompiledProgram.Sample(
                sourceInstrumentIndex: index,
                name: sample.name,
                rootMIDINote: UInt8(sample.rootNote.midiNote.clamped(to: 0...frequencyTable.maximumMIDINote)),
                data: packed.data,
                loopStartByte: packed.loopStartByte
            )
        }

        private mutating func compile(_ sid: SIDInstrument, index: Int) -> SIDCompiledProgram.Instrument {
            func invalid(_ field: SIDCompileIssue.InstrumentField) -> SIDCompileIssue.Kind {
                .instrumentValueOutOfRange(instrumentIndex: index, field: field)
            }
            if !sid.adsr.isInRange { report(invalid(.adsr)) }
            if !SIDInstrument.pulseWidthRange.contains(sid.pulseWidth) { report(invalid(.pulseWidth)) }

            if let table = sid.pulseTable, !table.isInRange { report(invalid(.pulseTable)) }
            if let vibrato = sid.vibrato {
                let inRange = SIDVibrato.delayRange.contains(vibrato.delayCalls)
                    && SIDVibrato.halfPeriodRange.contains(vibrato.halfPeriodCalls)
                    && vibrato.halfPeriodCalls.isMultiple(of: 2)
                    && SIDVibrato.stepRange.contains(vibrato.step)
                if !inRange { report(invalid(.vibrato)) }
            }
            if !SIDInstrument.fineTuneRange.contains(sid.fineTune) { report(invalid(.fineTune)) }
            if let filter = sid.filterProgram, !filter.start.isInRange || !(filter.table?.isInRange ?? true) {
                report(invalid(.filterProgram))
            }
            let pulse = place(rows(of: sid.pulseTable) { _ in 0 }, in: \.pulseRows, known: \.knownPulseTables)
            let filter = place(
                rows(of: sid.filterProgram?.table) { UInt8(truncatingIfNeeded: ($0.resonance << 4) | Int($0.mode.rawValue >> 4)) },
                in: \.filterRows,
                known: \.knownFilterTables
            )

            let sequence = sid.sequence
            let loopInRange = sequence.loopStart.map(sequence.steps.indices.contains) ?? true
            if !SIDStepSequence.stepCountRange.contains(sequence.steps.count)
                || !SIDStepSequence.callsPerStepRange.contains(sequence.callsPerStep)
                || !loopInRange
            {
                report(invalid(.sequence))
            }
            let steps = sequence.steps.enumerated().map { stepIndex, step in
                compile(step, stepIndex: stepIndex, instrument: sid, instrumentIndex: index)
            }

            return SIDCompiledProgram.Instrument(
                sourceInstrumentIndex: index,
                attackDecay: UInt8(truncatingIfNeeded: (sid.adsr.attack << 4) | (sid.adsr.decay & 0x0f)),
                sustainRelease: UInt8(truncatingIfNeeded: (sid.adsr.sustain << 4) | (sid.adsr.release & 0x0f)),
                pulseWidth: UInt16(truncatingIfNeeded: sid.pulseWidth),
                pulseStart: pulse.start,
                pulseRowCount: pulse.count,
                pulseContinues: sid.pulseTable?.continuesAcrossNotes ?? false,
                vibratoStep: UInt8(truncatingIfNeeded: sid.vibrato?.step ?? 0),
                vibratoDelay: UInt8(truncatingIfNeeded: sid.vibrato?.delayCalls ?? 0),
                vibratoHalfPeriod: UInt8(truncatingIfNeeded: sid.vibrato?.halfPeriodCalls ?? 0),
                fineTune: Int16(truncatingIfNeeded: sid.fineTune),
                filterRouted: sid.filterRouted,
                claimsFilter: sid.filterProgram != nil,
                filterCutoff: UInt16(truncatingIfNeeded: sid.filterProgram?.start.cutoff ?? 0),
                filterResonance: UInt8(truncatingIfNeeded: sid.filterProgram?.start.resonance ?? 0),
                filterMode: sid.filterProgram?.start.mode.rawValue ?? 0,
                filterStart: filter.start,
                filterRowCount: filter.count,
                filterContinues: sid.filterProgram?.table?.continuesAcrossNotes ?? false,
                steps: steps,
                loopStart: UInt8(truncatingIfNeeded: sequence.loopStart ?? max(0, sequence.steps.count - 1)),
                callsPerStep: UInt8(truncatingIfNeeded: sequence.callsPerStep)
            )
        }

        /// A table as rows that name what follows them by their place in the
        /// table plus one, 0 for the end.
        private func rows<Target>(
            of table: SIDModulationTable<Target>?,
            parameter: (Target.Setting) -> UInt8
        ) -> [SIDCompiledProgram.ModulationRow] {
            guard let table else { return [] }
            return table.segments.enumerated().map { index, segment in
                let following = index + 1 < table.segments.count ? index + 1 : table.loopStart
                let next = UInt8(truncatingIfNeeded: following.map { $0 + 1 } ?? 0)
                return switch segment {
                    case let .set(setting):
                        SIDCompiledProgram.ModulationRow(
                            calls: 0,
                            value: UInt16(truncatingIfNeeded: Target.value(of: setting)),
                            parameter: parameter(setting),
                            next: next
                        )
                    case let .move(delta, calls):
                        SIDCompiledProgram.ModulationRow(
                            calls: UInt8(truncatingIfNeeded: calls),
                            value: UInt16(truncatingIfNeeded: delta),
                            parameter: 0,
                            next: next
                        )
                }
            }
        }

        /// Puts a table's rows into the song's list, unless an equal table
        /// is there already, and says where they start.
        private mutating func place(
            _ table: [SIDCompiledProgram.ModulationRow],
            in list: WritableKeyPath<Context, [SIDCompiledProgram.ModulationRow]>,
            known: WritableKeyPath<Context, [[SIDCompiledProgram.ModulationRow]: Int]>
        ) -> (start: UInt8, count: UInt8) {
            guard !table.isEmpty else { return (0, 0) }
            let count = UInt8(truncatingIfNeeded: table.count)
            if let start = self[keyPath: known][table] { return (UInt8(truncatingIfNeeded: start), count) }
            let start = self[keyPath: list].count
            self[keyPath: known][table] = start
            self[keyPath: list] += table.map { row in
                var placed = row
                placed.next = row.next == 0 ? 0 : UInt8(truncatingIfNeeded: start + Int(row.next) - 1)
                return placed
            }
            return (UInt8(truncatingIfNeeded: start), count)
        }

        private mutating func compile(
            _ step: SIDStepSequence.Step,
            stepIndex: Int,
            instrument: SIDInstrument,
            instrumentIndex: Int
        ) -> SIDCompiledProgram.Step {
            let waveform = step.waveform ?? instrument.baseWaveform
            if waveform.combinesNoise {
                report(.noiseCombinedWithWaveform(instrumentIndex: instrumentIndex, step: stepIndex))
            }
            if step.ring, !waveform.contains(.triangle) {
                report(.ringWithoutTriangle(instrumentIndex: instrumentIndex, step: stepIndex))
            }
            let control = waveform.rawValue
                | (step.test ? SIDRegister.testBit : 0)
                | (step.ring ? ringBit : 0)
                | (step.sync ? syncBit : 0)
                | (step.gate ? gateBit : 0)

            switch step.pitch {
                case let .relative(semitones):
                    if !SIDStepSequence.Step.relativeSemitoneRange.contains(semitones) {
                        report(.instrumentValueOutOfRange(instrumentIndex: instrumentIndex, field: .sequence))
                    }
                    return SIDCompiledProgram.Step(control: control, isAbsolute: false, pitch: Int8(truncatingIfNeeded: semitones))
                case let .absolute(midiNote):
                    if !(0...frequencyTable.maximumMIDINote).contains(midiNote) {
                        report(.instrumentValueOutOfRange(instrumentIndex: instrumentIndex, field: .sequence))
                    }
                    return SIDCompiledProgram.Step(control: control, isAbsolute: true, pitch: Int8(truncatingIfNeeded: midiNote))
            }
        }

        // MARK: Patterns and orders

        private mutating func compilePatterns() -> ([SIDCompiledProgram.Pattern], [Int: Int]) {
            var patterns: [SIDCompiledProgram.Pattern] = []
            var slots: [Int: Int] = [:]
            // Only patterns the arrangement plays reach the target.
            for order in song.orders where slots[order.patternID] == nil {
                guard let pattern = song.patterns.first(where: { $0.id == order.patternID }) else {
                    report(.missingPattern(patternID: order.patternID))
                    continue
                }
                slots[pattern.id] = patterns.count
                patterns.append(compile(pattern))
            }
            if patterns.count > tableLimit { report(.tooManyPatterns(patterns.count)) }
            return (patterns, slots)
        }

        private mutating func compile(_ pattern: Pattern) -> SIDCompiledProgram.Pattern {
            if !rowCountRange.contains(pattern.rows.count) {
                report(.patternRowCountOutOfRange(patternID: pattern.id, rowCount: pattern.rows.count))
            }
            var cells: [SIDCompiledProgram.Cell] = []
            cells.reserveCapacity(pattern.rows.count * SIDVoiceLayout.channelCount)
            for (rowIndex, row) in pattern.rows.enumerated() {
                for channel in 0..<SIDVoiceLayout.channelCount {
                    let location = SIDCompileIssue.Location(patternID: pattern.id, row: rowIndex, channel: channel)
                    let cell = row.cells.indices.contains(channel) ? row.cells[channel] : PatternCell()
                    cells.append(compile(cell, at: location))
                }
            }
            return SIDCompiledProgram.Pattern(sourcePatternID: pattern.id, rowCount: pattern.rows.count, cells: cells)
        }

        private mutating func compile(_ cell: PatternCell, at location: SIDCompileIssue.Location) -> SIDCompiledProgram.Cell {
            var compiled = SIDCompiledProgram.Cell.empty
            let isSampleVoice = location.channel == SIDVoiceLayout.sampleVoiceChannel
            if cell.volume != nil { report(.volumeColumn, at: location) }

            var chipInstrument: SIDInstrument?
            var sampleInstrument: SampleInstrument?
            if let reference = cell.instrument {
                if !song.instruments.indices.contains(reference) {
                    report(.missingInstrument(reference: reference), at: location)
                } else if !SIDVoiceLayout.accepts(song.instruments[reference], onChannel: location.channel) {
                    report(.instrumentOnWrongVoice(instrumentIndex: reference), at: location)
                } else if let slot = isSampleVoice ? sampleSlots[reference] : chipSlots[reference] {
                    compiled.instrument = UInt8(truncatingIfNeeded: slot + 1)
                    if case let .sid(sid) = song.instruments[reference] { chipInstrument = sid }
                    if case let .sample(sample) = song.instruments[reference] { sampleInstrument = sample }
                }
            }

            if let note = cell.note {
                let range = noteRange(note.midiNote, through: chipInstrument)
                if range.lowerBound < 0 || range.upperBound > frequencyTable.maximumMIDINote {
                    report(.noteOutOfRange(midiNote: note.midiNote), at: location)
                } else if let sampleInstrument,
                          !SIDSampleVoice.noteRange(rootMIDINote: sampleInstrument.rootNote.midiNote).contains(note.midiNote) {
                    // A note that takes its sample from an earlier row is not
                    // checked here; the player holds it at the range's end.
                    report(.sampleNoteOutOfRange(midiNote: note.midiNote), at: location)
                } else {
                    compiled.note = UInt8(note.midiNote + 1)
                }
                if isSampleVoice { usesSampleVoice = true }
            }

            if let effect = cell.effect {
                (compiled.effect, compiled.argument) = compile(effect, at: location)
            }
            if compiled.effect.isVoiceEffect, compiled.effect != .noteCut, isSampleVoice {
                // The sample voice has no pitch state to bend and no gate.
                report(.unsupportedEffect(code: cell.effect?.code ?? "", argument: compiled.argument), at: location)
                compiled.effect = .none
                compiled.argument = 0
            }
            if compiled.effect == .noteDelay, compiled.note == SIDCompiledProgram.Cell.noNote {
                compiled.effect = .none
                compiled.argument = 0
            }
            return compiled
        }

        /// Lowest and highest MIDI note the instrument's relative steps reach
        /// from a tracker note. A cell without its own instrument is checked
        /// for the bare note; the kernel clamps whatever memory adds.
        private func noteRange(_ midiNote: Int, through instrument: SIDInstrument?) -> ClosedRange<Int> {
            let offsets = (instrument?.sequence.steps ?? []).compactMap { step -> Int? in
                guard case let .relative(semitones) = step.pitch else { return nil }
                return semitones
            }
            return (midiNote + min(0, offsets.min() ?? 0))...(midiNote + max(0, offsets.max() ?? 0))
        }

        private mutating func compile(
            _ effect: EffectCommand,
            at location: SIDCompileIssue.Location
        ) -> (SIDEffectOpcode, UInt8) {
            switch effect.code {
                case "F" where effect.argument >= 0x20:
                    report(.tempoEffect(argument: effect.argument), at: location)
                case "F" where effect.argument > 0:
                    return (.setSpeed, effect.argument)
                case "B":
                    guard Int(effect.argument) < song.orders.count else {
                        report(.jumpBeyondArrangement(order: Int(effect.argument)), at: location)
                        break
                    }
                    return (.positionJump, effect.argument)
                case "D":
                    // ProTracker writes the row in decimal digits.
                    let row = Int(effect.argument >> 4) * 10 + Int(effect.argument & 0x0f)
                    return (.patternBreak, UInt8(min(row, 255)))
                case EffectCommand.nativeNoteOffCode:
                    return (.noteOff, 0)
                case "0":
                    return effect.argument == 0 ? (.none, 0) : (.arpeggio, effect.argument)
                case "1":
                    return effect.argument == 0 ? (.none, 0) : (.slideUp, effect.argument)
                case "2":
                    return effect.argument == 0 ? (.none, 0) : (.slideDown, effect.argument)
                case "3":
                    return (.portamento, effect.argument)
                case "4":
                    return (.vibrato, effect.argument)
                case "E" where effect.argument >> 4 == 0xC:
                    return (.noteCut, effect.argument & 0x0f)
                case "E" where effect.argument >> 4 == 0xD:
                    // A delay of no calls is the note itself.
                    return effect.argument & 0x0f == 0 ? (.none, 0) : (.noteDelay, effect.argument & 0x0f)
                case EffectCommand.legatoCode:
                    return (.legato, 0)
                default:
                    report(.unsupportedEffect(code: effect.code, argument: effect.argument), at: location)
            }
            return (.none, 0)
        }

        private mutating func compileOrders(patternSlots: [Int: Int]) -> [SIDCompiledProgram.Order] {
            if song.orders.isEmpty { report(.emptyArrangement) }
            if song.orders.count > tableLimit { report(.tooManyOrders(song.orders.count)) }
            return song.orders.compactMap { order in
                guard let slot = patternSlots[order.patternID] else { return nil }
                if order.repeatCount > tableLimit { report(.repeatCountOutOfRange(order.repeatCount)) }
                return SIDCompiledProgram.Order(pattern: slot, repeatCount: UInt8(truncatingIfNeeded: max(1, order.repeatCount)))
            }
        }
    }
}
