import Foundation

public enum PaulincheCommandID: String, Codable, CaseIterable, Sendable {
    case transportPlay
    /// Stable legacy identifier; this command now means "Play from Cursor".
    case transportRestartPosition
    case transportStop
    case transportToggleRecord
    case transportRecordCountIn
    case transportToggleLoop
    case transportToggleMetronome
    case transportRunFromStart
    case transportRewind
    case transportFastForward
    case toggleAuditionVoiceMode
    case toggleChannelMute
    case toggleChannelSolo
    case cursorUp
    case cursorDown
    case cursorLeft
    case cursorRight
    case cursorFieldLeft
    case cursorFieldRight
    case moveCursorRows
    case selectOrder
    case changeOrderPattern
    case changeOrderRepeatCount
    case changePatternLength
    case setPatternLength
    case selectChannel
    case selectField
    case togglePatternColumnSelection
    case setPatternEventSelection
    case selectPatternChannelEvents
    case selectPatternRowsToBoundary
    case clearPatternEventSelection
    case replaceSelectedPatternInstrumentColumn
    case insertNote
    case clearFocusedField
    case clearCell
    case clearCellAndMoveUp
    case pasteCell
    case clearPatternEventRange
    case clearPatternChannelEvents
    case clearCurrentPattern
    case pastePatternEventBlock
    case nudgeCellRows
    case movePatternCell
    case nudgeNoteColumnRows
    case adjustFocusedField
    case transposeCellSemitones
    case transposeFocusedNotes
    case transposeCurrentPattern
    case rotateCurrentPatternRows
    case changeCellInstrument
    case changeCellVolume
    case changeCellEffectCommand
    case changeCellEffectArgument
    case setSampleOffsetEffect
    case applyPatternComposition
    case applyPatternContinuation
    case previewPatternGate
    case stopPatternGatePreview
    case setFocusedFieldValue
    case changeTempo
    case changeSpeed
    case generateSynthDemoSong
    case generatePercussiveChipDemoSong
    case generateHybridWavetableDemoSong
    case openDemoProject
    case setWavetableTimbreClock
    case setSongBankModulation
    case setInstrumentStepSequence
    case selectInstrument
    case selectNextInstrument
    case selectPreviousInstrument
    case createSampleInstrument
    case createSynthInstrument
    case importSampleInstruments
    case duplicateInstrument
    case createScanWavetableFromSample
    case setInstrumentColor
    case deleteSelectedInstrument
    case increaseStepSize
    case decreaseStepSize
    case appendPattern
    case duplicateCurrentPattern
    case reuseCurrentPattern
    case duplicatePatternTransposed
    case deleteCurrentOrder
    case clearArrangement
    case moveOrder
    case moveOrderUp
    case moveOrderDown
    case setOrderSelection
    case clearOrderSelection
    case deleteOrderRange
    case pasteOrders
    case duplicateOrderRange
    case renamePattern
    case duplicatePatternByID
    case clearPatternByID
    case deletePatternByID
    case appendOrderForPattern
    case deletePatternsByIDs
    case duplicatePatternsByIDs
}

public struct MoveOrderPayload: Equatable, Sendable {
    public var source: Int
    public var destination: Int

    public init(source: Int, destination: Int) {
        self.source = source
        self.destination = destination
    }
}

public struct PatternRenamePayload: Equatable, Sendable {
    public var patternID: Pattern.ID
    public var name: String

    public init(patternID: Pattern.ID, name: String) {
        self.patternID = patternID
        self.name = name
    }
}

public struct PatternCellMovePayload: Equatable, Sendable {
    public var sourceRow: Int
    public var sourceChannel: Int
    public var destinationRow: Int
    public var destinationChannel: Int

    public init(sourceRow: Int, sourceChannel: Int, destinationRow: Int, destinationChannel: Int) {
        self.sourceRow = sourceRow
        self.sourceChannel = sourceChannel
        self.destinationRow = destinationRow
        self.destinationChannel = destinationChannel
    }
}

public struct InstrumentColorAssignment: Equatable, Sendable {
    public var instrumentIndex: Int
    /// Nil restores the stable index-derived fallback color.
    public var color: InstrumentColor?

    public init(instrumentIndex: Int, color: InstrumentColor?) {
        self.instrumentIndex = instrumentIndex
        self.color = color
    }
}

public struct WavetableTimbreClockAssignment: Equatable, Sendable {
    public var instrumentIndex: Int
    public var clock: WavetableTimbreClock

    public init(instrumentIndex: Int, clock: WavetableTimbreClock) {
        self.instrumentIndex = instrumentIndex
        self.clock = clock
    }
}

public struct PatternGatePreviewRequest: Equatable, Sendable {
    public var row: Int
    public var channel: Int
    public var scope: PatternCompositionScope
    public var pattern: PatternGatePattern

    public init(
        row: Int,
        channel: Int,
        scope: PatternCompositionScope,
        pattern: PatternGatePattern
    ) {
        self.row = row
        self.channel = channel
        self.scope = scope
        self.pattern = pattern
    }
}

public struct PaulincheCommandDescriptor: Codable, Equatable, Sendable {
    public var id: PaulincheCommandID
    public var title: String
    public var category: String
    public var isUndoable: Bool
    public var requiresHardwareBinding: Bool

    public init(
        id: PaulincheCommandID,
        title: String,
        category: String,
        isUndoable: Bool,
        requiresHardwareBinding: Bool = true
    ) {
        self.id = id
        self.title = title
        self.category = category
        self.isUndoable = isUndoable
        self.requiresHardwareBinding = requiresHardwareBinding
    }
}

public enum PaulincheCommandPayload: Equatable, Sendable {
    case none
    case note(Note)
    case integer(Int)
    case integers([Int])
    case boolean(Bool)
    case orderMove(MoveOrderPayload)
    case patternCellMove(PatternCellMovePayload)
    case instruments([Instrument])
    case hybridDemoAttackBank(HybridDemoAttackBank)
    case demoSong(PaulincheSong)
    case wavetableTimbreClock(WavetableTimbreClockAssignment)
    case songBankModulation(SongBankModulation)
    case instrumentStepSequence(InstrumentStepSequenceAssignment)
    case instrumentColor(InstrumentColorAssignment)
    case patternCell(PatternCell)
    case patternColumnSelection(PatternColumnSelection)
    case patternEventSelection(PatternEventSelection)
    case patternEventBlock(PatternEventBlock)
    case orderSelection(OrderRangeSelection)
    case orders([OrderEntry])
    case channelTransposition([Int])
    case patternCompositionPlan(PatternCompositionPlan)
    case patternContinuationPlan(PatternContinuationPlan)
    case patternGatePreview(PatternGatePreviewRequest)
    case patternRename(PatternRenamePayload)

    public var logDescription: String {
        switch self {
            case .none:
                "none"
            case let .note(note):
                "note(\(note))"
            case let .integer(value):
                "integer(\(value))"
            case let .integers(values):
                "integers(\(values))"
            case let .boolean(value):
                "boolean(\(value))"
            case let .orderMove(move):
                "orderMove(source: \(move.source), destination: \(move.destination))"
            case let .patternCellMove(move):
                "patternCellMove(source: R\(move.sourceRow) C\(move.sourceChannel), destination: R\(move.destinationRow) C\(move.destinationChannel))"
            case let .instruments(instruments):
                "instruments(count: \(instruments.count))"
            case let .hybridDemoAttackBank(bank):
                "hybridDemoAttackBank(count: \(bank.count))"
            case let .demoSong(song):
                "demoSong(title: \(song.title))"
            case let .wavetableTimbreClock(assignment):
                "wavetableTimbreClock(index: \(assignment.instrumentIndex), clock: \(assignment.clock.rawValue))"
            case let .instrumentStepSequence(assignment):
                "instrumentStepSequence(instrument: \(assignment.instrumentID), steps: \(assignment.sequence.steps.count))"
            case let .songBankModulation(track):
                "songBankModulation(instrument: \(track.instrumentID), points: \(track.points.count))"
            case let .instrumentColor(assignment):
                "instrumentColor(index: \(assignment.instrumentIndex), color: \(assignment.color?.rawValue ?? "automatic"))"
            case let .patternCell(cell):
                "patternCell(empty: \(cell.isEmpty))"
            case let .patternColumnSelection(selection):
                "patternColumnSelection(channel: \(selection.channel), field: \(selection.field.shortLabel))"
            case let .patternEventSelection(selection):
                "patternEventSelection(anchor: \(selection.anchorRow), head: \(selection.headRow), scope: \(selection.channelScope))"
            case let .patternEventBlock(block):
                "patternEventBlock(rows: \(block.rowCount), channels: \(block.channelWidth))"
            case let .orderSelection(selection):
                "orderSelection(anchor: \(selection.anchorOrder), head: \(selection.headOrder))"
            case let .orders(entries):
                "orders(count: \(entries.count))"
            case let .channelTransposition(semitones):
                "channelTransposition(\(semitones))"
            case let .patternCompositionPlan(plan):
                "patternCompositionPlan(edits: \(plan.edits.count))"
            case let .patternContinuationPlan(plan):
                "patternContinuationPlan(rows: \(plan.targetRows.count), edits: \(plan.edits.count))"
            case let .patternGatePreview(request):
                "patternGatePreview(row: \(request.row), channel: \(request.channel), steps: \(request.pattern.steps.count), rate: \(request.pattern.rate.multiplier)x)"
            case let .patternRename(payload):
                "patternRename(id: \(payload.patternID), name: \(payload.name))"
        }
    }
}

public struct PaulincheCommandRegistry: Sendable {
    public var descriptors: [PaulincheCommandID: PaulincheCommandDescriptor]

    public init(descriptors: [PaulincheCommandDescriptor] = Self.defaultDescriptors) {
        self.descriptors = Dictionary(uniqueKeysWithValues: descriptors.map { ($0.id, $0) })
    }

    public static let defaultDescriptors: [PaulincheCommandDescriptor] = [
        PaulincheCommandDescriptor(id: .transportPlay, title: "Play Pattern / Pause", category: "Transport", isUndoable: false),
        PaulincheCommandDescriptor(id: .transportRestartPosition, title: "Play from Cursor", category: "Transport", isUndoable: false),
        PaulincheCommandDescriptor(id: .transportStop, title: "Stop", category: "Transport", isUndoable: false),
        PaulincheCommandDescriptor(id: .transportToggleRecord, title: "Toggle Record", category: "Transport", isUndoable: false),
        PaulincheCommandDescriptor(id: .transportRecordCountIn, title: "Record with Count-in", category: "Transport", isUndoable: false),
        PaulincheCommandDescriptor(id: .transportToggleLoop, title: "Cycle Loop Mode", category: "Transport", isUndoable: false),
        PaulincheCommandDescriptor(id: .transportToggleMetronome, title: "Toggle Metronome", category: "Transport", isUndoable: false),
        PaulincheCommandDescriptor(id: .transportRunFromStart, title: "Run From Start", category: "Transport", isUndoable: false),
        PaulincheCommandDescriptor(id: .transportRewind, title: "Previous Position", category: "Transport", isUndoable: false),
        PaulincheCommandDescriptor(id: .transportFastForward, title: "Next Position", category: "Transport", isUndoable: false),
        PaulincheCommandDescriptor(id: .toggleAuditionVoiceMode, title: "Cycle Key Mode", category: "Audition", isUndoable: false),
        PaulincheCommandDescriptor(id: .toggleChannelMute, title: "Toggle Channel Mute", category: "Mixer", isUndoable: false),
        PaulincheCommandDescriptor(id: .toggleChannelSolo, title: "Toggle Channel Solo", category: "Mixer", isUndoable: false),
        PaulincheCommandDescriptor(id: .cursorUp, title: "Cursor Up", category: "Pattern", isUndoable: false),
        PaulincheCommandDescriptor(id: .cursorDown, title: "Cursor Down", category: "Pattern", isUndoable: false),
        PaulincheCommandDescriptor(id: .cursorLeft, title: "Cursor Left", category: "Pattern", isUndoable: false),
        PaulincheCommandDescriptor(id: .cursorRight, title: "Cursor Right", category: "Pattern", isUndoable: false),
        PaulincheCommandDescriptor(id: .cursorFieldLeft, title: "Field Left", category: "Pattern", isUndoable: false),
        PaulincheCommandDescriptor(id: .cursorFieldRight, title: "Field Right", category: "Pattern", isUndoable: false),
        PaulincheCommandDescriptor(id: .moveCursorRows, title: "Move Cursor Rows", category: "Pattern", isUndoable: false),
        PaulincheCommandDescriptor(id: .selectOrder, title: "Select Position", category: "Pattern", isUndoable: false),
        PaulincheCommandDescriptor(id: .selectChannel, title: "Select Channel", category: "Pattern", isUndoable: false),
        PaulincheCommandDescriptor(id: .selectField, title: "Select Field", category: "Pattern", isUndoable: false),
        PaulincheCommandDescriptor(id: .togglePatternColumnSelection, title: "Toggle Pattern Column Selection", category: "Pattern", isUndoable: false),
        PaulincheCommandDescriptor(id: .setPatternEventSelection, title: "Set Pattern Rectangle Selection", category: "Pattern", isUndoable: false),
        PaulincheCommandDescriptor(id: .selectPatternChannelEvents, title: "Select Entire Pattern Channel", category: "Pattern", isUndoable: false),
        PaulincheCommandDescriptor(id: .selectPatternRowsToBoundary, title: "Select Pattern Rows to Boundary", category: "Pattern", isUndoable: false),
        PaulincheCommandDescriptor(id: .clearPatternEventSelection, title: "Clear Pattern Rectangle Selection", category: "Pattern", isUndoable: false),
        PaulincheCommandDescriptor(id: .replaceSelectedPatternInstrumentColumn, title: "Replace Selected Pattern Instrument Column", category: "Pattern", isUndoable: true),
        PaulincheCommandDescriptor(id: .insertNote, title: "Insert Note", category: "Pattern", isUndoable: true),
        PaulincheCommandDescriptor(id: .clearFocusedField, title: "Clear Focused Field", category: "Pattern", isUndoable: true, requiresHardwareBinding: false),
        PaulincheCommandDescriptor(id: .clearCell, title: "Clear Cell", category: "Pattern", isUndoable: true),
        PaulincheCommandDescriptor(id: .clearCellAndMoveUp, title: "Clear Cell and Move Up", category: "Pattern", isUndoable: true),
        PaulincheCommandDescriptor(id: .pasteCell, title: "Paste Cell", category: "Pattern", isUndoable: true),
        PaulincheCommandDescriptor(id: .clearPatternEventRange, title: "Clear Pattern Rectangle", category: "Pattern", isUndoable: true),
        PaulincheCommandDescriptor(id: .clearPatternChannelEvents, title: "Clear Pattern Channel", category: "Pattern", isUndoable: true),
        PaulincheCommandDescriptor(id: .clearCurrentPattern, title: "Clear Current Pattern", category: "Pattern", isUndoable: true),
        PaulincheCommandDescriptor(id: .pastePatternEventBlock, title: "Paste Pattern Event Block", category: "Pattern", isUndoable: true),
        PaulincheCommandDescriptor(id: .nudgeCellRows, title: "Nudge Cell Rows", category: "Pattern", isUndoable: true),
        PaulincheCommandDescriptor(id: .movePatternCell, title: "Move Pattern Cell", category: "Pattern", isUndoable: true),
        PaulincheCommandDescriptor(id: .nudgeNoteColumnRows, title: "Nudge Note Column Rows", category: "Pattern", isUndoable: true),
        PaulincheCommandDescriptor(id: .adjustFocusedField, title: "Adjust Focused Field", category: "Pattern", isUndoable: true),
        PaulincheCommandDescriptor(id: .transposeCellSemitones, title: "Transpose Cell", category: "Pattern", isUndoable: true),
        PaulincheCommandDescriptor(id: .transposeFocusedNotes, title: "Transpose Notes", category: "Pattern", isUndoable: true),
        PaulincheCommandDescriptor(id: .transposeCurrentPattern, title: "Transpose Current Pattern", category: "Pattern", isUndoable: true),
        PaulincheCommandDescriptor(id: .rotateCurrentPatternRows, title: "Rotate Current Pattern Rows", category: "Pattern", isUndoable: true),
        PaulincheCommandDescriptor(id: .changeCellInstrument, title: "Change Cell Instrument", category: "Pattern", isUndoable: true),
        PaulincheCommandDescriptor(id: .changeCellVolume, title: "Change Cell Volume", category: "Pattern", isUndoable: true),
        PaulincheCommandDescriptor(id: .changeCellEffectCommand, title: "Change Effect Command", category: "Pattern", isUndoable: true),
        PaulincheCommandDescriptor(id: .changeCellEffectArgument, title: "Change Effect Argument", category: "Pattern", isUndoable: true),
        PaulincheCommandDescriptor(id: .setSampleOffsetEffect, title: "Set Sample Offset Effect", category: "Pattern", isUndoable: true),
        PaulincheCommandDescriptor(id: .applyPatternComposition, title: "Apply Composition Tool", category: "Pattern", isUndoable: true),
        PaulincheCommandDescriptor(id: .applyPatternContinuation, title: "Continue Pattern", category: "Pattern", isUndoable: true),
        PaulincheCommandDescriptor(id: .previewPatternGate, title: "Preview Pattern Gate", category: "Audition", isUndoable: false, requiresHardwareBinding: false),
        PaulincheCommandDescriptor(id: .stopPatternGatePreview, title: "Stop Pattern Gate Preview", category: "Audition", isUndoable: false, requiresHardwareBinding: false),
        PaulincheCommandDescriptor(id: .setFocusedFieldValue, title: "Set Focused Field Value", category: "Pattern", isUndoable: true),
        PaulincheCommandDescriptor(id: .changeTempo, title: "Change Tempo", category: "Transport", isUndoable: true),
        PaulincheCommandDescriptor(id: .changeSpeed, title: "Change Speed", category: "Transport", isUndoable: true),
        PaulincheCommandDescriptor(
            id: .generateSynthDemoSong,
            title: "Generate Synth Engine Demo Song",
            category: "Project",
            isUndoable: false,
            requiresHardwareBinding: false
        ),
        PaulincheCommandDescriptor(
            id: .generatePercussiveChipDemoSong,
            title: "Generate Percussive Chip Demo Song",
            category: "Project",
            isUndoable: false,
            requiresHardwareBinding: false
        ),
        PaulincheCommandDescriptor(
            id: .generateHybridWavetableDemoSong,
            title: "Generate Hybrid Wavetable Demo Song",
            category: "Project",
            isUndoable: false,
            requiresHardwareBinding: false
        ),
        PaulincheCommandDescriptor(
            id: .openDemoProject,
            title: "Open Demo Project",
            category: "Project",
            isUndoable: false,
            requiresHardwareBinding: false
        ),
        PaulincheCommandDescriptor(id: .setInstrumentStepSequence, title: "Set Instrument Step Sequence", category: "Instrument", isUndoable: true, requiresHardwareBinding: false),
        PaulincheCommandDescriptor(id: .setSongBankModulation, title: "Set Song Bank Modulation", category: "Instrument", isUndoable: true, requiresHardwareBinding: false),
        PaulincheCommandDescriptor(id: .setWavetableTimbreClock, title: "Set Timbre Clock", category: "Instrument", isUndoable: true, requiresHardwareBinding: false),
        PaulincheCommandDescriptor(id: .selectInstrument, title: "Select Instrument", category: "Instrument", isUndoable: false),
        PaulincheCommandDescriptor(id: .selectNextInstrument, title: "Next Instrument", category: "Instrument", isUndoable: false),
        PaulincheCommandDescriptor(id: .selectPreviousInstrument, title: "Previous Instrument", category: "Instrument", isUndoable: false),
        PaulincheCommandDescriptor(id: .createSampleInstrument, title: "Create Sample Instrument", category: "Instrument", isUndoable: true),
        PaulincheCommandDescriptor(id: .createSynthInstrument, title: "Create Synth Instrument", category: "Instrument", isUndoable: true),
        PaulincheCommandDescriptor(id: .importSampleInstruments, title: "Import Sample Instruments", category: "Instrument", isUndoable: true),
        PaulincheCommandDescriptor(id: .duplicateInstrument, title: "Duplicate Instrument", category: "Instrument", isUndoable: true),
        PaulincheCommandDescriptor(id: .createScanWavetableFromSample, title: "Create Scan Wavetable from Sample", category: "Instrument", isUndoable: true),
        PaulincheCommandDescriptor(id: .setInstrumentColor, title: "Set Instrument Color", category: "Instrument", isUndoable: true),
        PaulincheCommandDescriptor(id: .deleteSelectedInstrument, title: "Delete Selected Instrument", category: "Instrument", isUndoable: true),
        PaulincheCommandDescriptor(id: .increaseStepSize, title: "Increase Step Size", category: "Pattern", isUndoable: false),
        PaulincheCommandDescriptor(id: .decreaseStepSize, title: "Decrease Step Size", category: "Pattern", isUndoable: false),
        PaulincheCommandDescriptor(id: .appendPattern, title: "Append Pattern", category: "Arranger", isUndoable: true),
        PaulincheCommandDescriptor(id: .duplicateCurrentPattern, title: "Duplicate Current Pattern", category: "Arranger", isUndoable: true),
        PaulincheCommandDescriptor(id: .reuseCurrentPattern, title: "Reuse Current Pattern", category: "Arranger", isUndoable: true),
        PaulincheCommandDescriptor(id: .duplicatePatternTransposed, title: "Duplicate Pattern Transposed", category: "Arranger", isUndoable: true),
        PaulincheCommandDescriptor(id: .deleteCurrentOrder, title: "Delete Current Position", category: "Arranger", isUndoable: true),
        PaulincheCommandDescriptor(id: .clearArrangement, title: "Clear Arrangement", category: "Arranger", isUndoable: true),
        PaulincheCommandDescriptor(id: .moveOrder, title: "Move Position", category: "Arranger", isUndoable: true),
        PaulincheCommandDescriptor(id: .moveOrderUp, title: "Move Position Up", category: "Arranger", isUndoable: true),
        PaulincheCommandDescriptor(id: .moveOrderDown, title: "Move Position Down", category: "Arranger", isUndoable: true),
        PaulincheCommandDescriptor(id: .changeOrderPattern, title: "Change Position Pattern", category: "Arranger", isUndoable: true),
        PaulincheCommandDescriptor(id: .changeOrderRepeatCount, title: "Change Repeat Count", category: "Arranger", isUndoable: true),
        PaulincheCommandDescriptor(id: .changePatternLength, title: "Change Pattern Length", category: "Arranger", isUndoable: true),
        PaulincheCommandDescriptor(id: .setPatternLength, title: "Set Pattern Length", category: "Arranger", isUndoable: true),
        PaulincheCommandDescriptor(id: .setOrderSelection, title: "Set Position Selection", category: "Arranger", isUndoable: false),
        PaulincheCommandDescriptor(id: .clearOrderSelection, title: "Clear Position Selection", category: "Arranger", isUndoable: false),
        PaulincheCommandDescriptor(id: .deleteOrderRange, title: "Delete Positions", category: "Arranger", isUndoable: true),
        PaulincheCommandDescriptor(id: .pasteOrders, title: "Paste Positions", category: "Arranger", isUndoable: true),
        PaulincheCommandDescriptor(id: .duplicateOrderRange, title: "Duplicate Positions", category: "Arranger", isUndoable: true),
        PaulincheCommandDescriptor(id: .renamePattern, title: "Rename Pattern", category: "Arranger", isUndoable: true),
        PaulincheCommandDescriptor(id: .duplicatePatternByID, title: "Duplicate Pattern", category: "Arranger", isUndoable: true),
        PaulincheCommandDescriptor(id: .clearPatternByID, title: "Clear Pattern", category: "Arranger", isUndoable: true),
        PaulincheCommandDescriptor(id: .deletePatternByID, title: "Delete Pattern", category: "Arranger", isUndoable: true),
        PaulincheCommandDescriptor(id: .deletePatternsByIDs, title: "Delete Patterns", category: "Arranger", isUndoable: true),
        PaulincheCommandDescriptor(id: .duplicatePatternsByIDs, title: "Duplicate Patterns", category: "Arranger", isUndoable: true),
        PaulincheCommandDescriptor(id: .appendOrderForPattern, title: "Append Position for Pattern", category: "Arranger", isUndoable: true),
    ]

    public func missingDescriptors() -> [PaulincheCommandID] {
        PaulincheCommandID.allCases.filter { descriptors[$0] == nil }
    }
}

public enum PaulincheCommandExecutor {
    public static func execute(_ id: PaulincheCommandID, payload: PaulincheCommandPayload = .none, state: inout PaulincheAppState) {
        switch id {
            case .transportPlay:
                if state.playback.isPlaying {
                    state.playback.isPlaying = false
                    state.playback.isPaused = true
                } else {
                    state.cursor.row = 0
                    state.playback.isPlaying = true
                    state.playback.isPaused = false
                }
            case .transportRestartPosition:
                if state.playback.isPlaying {
                    state.playback.isPlaying = false
                    state.playback.isPaused = true
                } else {
                    state.playback.isPlaying = true
                    state.playback.isPaused = false
                }
            case .transportStop:
                if state.playback.isTransportActive {
                    state.playback.isPlaying = false
                    state.playback.isPaused = false
                } else {
                    returnToSongStart(state: &state)
                }
            case .transportToggleRecord:
                state.playback.isRecording.toggle()
            case .transportRecordCountIn:
                state.cursor.row = 0
                state.playback.isRecording = true
                state.playback.isPlaying = false
                state.playback.isPaused = false
            case .transportToggleLoop:
                state.playback.loopMode = state.playback.loopMode.next
            case .transportToggleMetronome:
                state.playback.isMetronomeEnabled.toggle()
            case .transportRunFromStart:
                selectOrder(0, state: &state)
                state.playback.isPlaying = true
                state.playback.isPaused = false
            case .transportRewind:
                selectOrder(state.cursor.order - 1, state: &state)
            case .transportFastForward:
                selectOrder(state.cursor.order + 1, state: &state)
            case .toggleAuditionVoiceMode:
                // Audition mode is an app preference shared by three audio
                // engines, so PaulincheAppModel owns this command's side effect.
                break
            case .toggleChannelMute:
                guard case let .integer(channel) = payload else { return }
                toggle(channel: channel, in: &state.playback.mutedChannels, channelCount: state.song.channelCount)
            case .toggleChannelSolo:
                guard case let .integer(channel) = payload else { return }
                toggle(channel: channel, in: &state.playback.soloedChannels, channelCount: state.song.channelCount)
            case .cursorUp:
                state.cursor.row = max(0, state.cursor.row - max(1, state.stepSize))
            case .cursorDown:
                moveCursorDown(&state)
            case .cursorLeft:
                state.cursor.channel = max(0, state.cursor.channel - 1)
            case .cursorRight:
                state.cursor.channel = min(state.song.channelCount - 1, state.cursor.channel + 1)
            case .cursorFieldLeft:
                moveCursorField(by: -1, state: &state)
            case .cursorFieldRight:
                moveCursorField(by: 1, state: &state)
            case .moveCursorRows:
                guard case let .integer(delta) = payload else { return }
                moveCursorRows(delta, state: &state)
            case .selectOrder:
                guard case let .integer(order) = payload else { return }
                selectOrder(order, state: &state)
            case .changeOrderPattern:
                guard case let .integer(delta) = payload else { return }
                changeOrderPattern(delta, state: &state)
            case .changeOrderRepeatCount:
                guard case let .integer(delta) = payload else { return }
                changeOrderRepeatCount(delta, state: &state)
            case .changePatternLength:
                guard case let .integer(deltaSteps) = payload else { return }
                changePatternLength(deltaSteps: deltaSteps, state: &state)
            case .setPatternLength:
                guard case let .integer(rows) = payload else { return }
                setPatternLength(rows: rows, state: &state)
            case .selectChannel:
                guard case let .integer(channel) = payload else { return }
                state.cursor.channel = min(state.song.channelCount - 1, max(0, channel))
            case .selectField:
                guard case let .integer(rawValue) = payload, let field = TrackerField(rawValue: rawValue) else { return }
                state.cursor.field = field
            case .togglePatternColumnSelection:
                guard case let .patternColumnSelection(selection) = payload else { return }
                let normalizedSelection = PatternColumnSelection(
                    channel: min(state.song.channelCount - 1, max(0, selection.channel)),
                    field: selection.field
                )
                state.selectedPatternColumn = state.selectedPatternColumn == normalizedSelection ? nil : normalizedSelection
            case .setPatternEventSelection:
                guard case let .patternEventSelection(selection) = payload else { return }
                setPatternEventSelection(selection, state: &state)
            case .selectPatternChannelEvents:
                guard case let .integer(channel) = payload else { return }
                selectPatternChannelEvents(channel, state: &state)
            case .selectPatternRowsToBoundary:
                guard case let .integer(direction) = payload else { return }
                selectPatternRowsToBoundary(direction, state: &state)
            case .clearPatternEventSelection:
                state.selectedPatternEvents = nil
            case .replaceSelectedPatternInstrumentColumn:
                replaceSelectedPatternInstrumentColumn(state: &state)
            case .insertNote:
                guard case let .note(note) = payload else { return }
                let current = state.cell() ?? PatternCell()
                let instrument = state.selectedInstrument ?? current.instrument
                guard state.acceptsInstrument(instrument, onChannel: state.cursor.channel) else { return }
                state.setCell(PatternCell(
                    note: note,
                    instrument: instrument,
                    volume: current.volume,
                    effect: current.effect
                ))
                moveCursorDown(&state)
            case .clearFocusedField:
                clearFocusedField(state: &state)
            case .clearCell:
                state.setCell(PatternCell())
                moveCursorDown(&state)
            case .clearCellAndMoveUp:
                state.setCell(PatternCell())
                moveCursorRows(-max(1, state.stepSize), state: &state)
            case .pasteCell:
                guard case let .patternCell(cell) = payload else { return }
                state.setCell(cell)
                moveCursorDown(&state)
            case .clearPatternEventRange:
                clearSelectedPatternEventRange(state: &state)
            case .clearPatternChannelEvents:
                guard case let .integer(channel) = payload else { return }
                selectPatternChannelEvents(channel, state: &state)
                clearSelectedPatternEventRange(state: &state)
            case .clearCurrentPattern:
                clearCurrentPattern(state: &state)
            case .pastePatternEventBlock:
                guard case let .patternEventBlock(block) = payload else { return }
                pastePatternEventBlock(block, state: &state)
            case .nudgeCellRows:
                guard case let .integer(delta) = payload else { return }
                nudgeCurrentCellRows(by: delta, state: &state)
            case .movePatternCell:
                guard case let .patternCellMove(move) = payload else { return }
                movePatternCell(move, state: &state)
            case .nudgeNoteColumnRows:
                guard case let .integer(delta) = payload else { return }
                nudgeNoteColumnRows(by: delta, state: &state)
            case .adjustFocusedField:
                guard case let .integer(delta) = payload else { return }
                adjustFocusedField(by: delta, state: &state)
            case .transposeCellSemitones:
                guard case let .integer(delta) = payload else { return }
                transposeCurrentCell(by: delta, state: &state)
            case .transposeFocusedNotes:
                guard case let .integer(delta) = payload else { return }
                transposeFocusedNotes(by: delta, state: &state)
            case .transposeCurrentPattern:
                guard case let .integer(delta) = payload else { return }
                transposeCurrentPattern(by: delta, state: &state)
            case .rotateCurrentPatternRows:
                guard case let .integer(delta) = payload else { return }
                rotateCurrentPatternRows(by: delta, state: &state)
            case .changeCellInstrument:
                guard case let .integer(delta) = payload else { return }
                changeCurrentCellInstrument(by: delta, state: &state)
            case .changeCellVolume:
                guard case let .integer(delta) = payload else { return }
                changeCurrentCellVolume(by: delta, state: &state)
            case .changeCellEffectCommand:
                guard case let .integer(delta) = payload else { return }
                changeCurrentCellEffectCommand(by: delta, state: &state)
            case .changeCellEffectArgument:
                guard case let .integer(delta) = payload else { return }
                changeCurrentCellEffectArgument(by: delta, state: &state)
            case .setSampleOffsetEffect:
                guard case let .integer(frame) = payload else { return }
                setCurrentCellSampleOffsetEffect(frame: frame, state: &state)
            case .applyPatternComposition:
                guard case let .patternCompositionPlan(plan) = payload else { return }
                PatternCompositionTools.apply(plan, to: &state.song)
            case .applyPatternContinuation:
                guard case let .patternContinuationPlan(plan) = payload,
                      PatternContinuationTools.apply(plan, to: &state.song),
                      let patternIndex = state.song.patterns.firstIndex(where: { $0.id == plan.patternID })
                else { return }
                state.cursor.row = min(plan.targetRows.upperBound, state.song.patterns[patternIndex].rows.count - 1)
                state.cursor.channel = min(state.song.channelCount - 1, max(0, plan.channel))
                state.selectedPatternEvents = nil
            case .previewPatternGate, .stopPatternGatePreview:
                // These commands are handled by the app's audio host and do
                // not mutate the document state.
                break
            case .setFocusedFieldValue:
                guard case let .integer(value) = payload else { return }
                setFocusedFieldValue(value, state: &state)
            case .changeTempo:
                guard case let .integer(delta) = payload else { return }
                state.song.tempo = min(255, max(32, state.song.tempo + delta))
            case .changeSpeed:
                guard case let .integer(delta) = payload else { return }
                state.song.speed = min(31, max(1, state.song.speed + delta))
                state.song.tempo = PlaybackTiming.tempoMatchingOCSSpeed(speed: state.song.speed)
            case .generateSynthDemoSong:
                let song = WavetableDemoSong.make()
                state = PaulincheAppState(song: song, selectedInstrument: song.instruments.isEmpty ? nil : 0)
            case .generatePercussiveChipDemoSong:
                let song = PercussiveChipDemoSong.make()
                state = PaulincheAppState(song: song, selectedInstrument: song.instruments.isEmpty ? nil : 0)
            case .generateHybridWavetableDemoSong:
                guard case let .hybridDemoAttackBank(attacks) = payload else { return }
                let song = HybridWavetableDemoSong.make(attacks: attacks)
                state = PaulincheAppState(song: song, selectedInstrument: song.instruments.isEmpty ? nil : 0)
            case .openDemoProject:
                guard case let .demoSong(song) = payload else { return }
                state = PaulincheAppState(song: song, selectedInstrument: song.instruments.isEmpty ? nil : 0)
            case .setWavetableTimbreClock:
                guard case let .wavetableTimbreClock(assignment) = payload,
                      state.song.instruments.indices.contains(assignment.instrumentIndex),
                      case var .wavetable(wave) = state.song.instruments[assignment.instrumentIndex]
                else { return }
                wave.synthProgram.timbreClock = assignment.clock
                state.song.instruments[assignment.instrumentIndex] = .wavetable(wave)
            case .setInstrumentStepSequence:
                guard case let .instrumentStepSequence(assignment) = payload,
                      let index = state.song.instruments.firstIndex(where: { $0.id == assignment.instrumentID }),
                      case var .wavetable(wave) = state.song.instruments[index] else { return }
                wave.synthProgram.stepSequence = assignment.sequence.normalized()
                state.song.instruments[index] = .wavetable(wave)
            case .setSongBankModulation:
                guard case let .songBankModulation(track) = payload,
                      state.song.instruments.contains(where: { $0.id == track.instrumentID }) else { return }
                state.song.bankModulations.removeAll { $0.instrumentID == track.instrumentID }
                state.song.bankModulations.append(track.normalized())
            case .selectInstrument:
                guard case let .integer(index) = payload, state.song.instruments.indices.contains(index) else { return }
                state.selectedInstrument = index
            case .selectNextInstrument:
                selectInstrumentAdjacent(to: state.selectedInstrument, delta: 1, state: &state)
            case .selectPreviousInstrument:
                selectInstrumentAdjacent(to: state.selectedInstrument, delta: -1, state: &state)
            case .createSampleInstrument:
                appendInstrument(.sample(SampleInstrument(
                    name: "New Sample",
                    metadata: SampleMetadata(frameCount: 0, sampleRate: 44_100, channelCount: 1),
                    frames: [],
                    source: SampleSource(kind: .created)
                )), state: &state)
            case .createSynthInstrument:
                // The synth of a song is whatever its target synthesises with.
                let instrument: Instrument = switch state.song.soundTarget {
                    case .amigaOCS:
                        .wavetable(WavetableEditor.generatedInstrument(name: "New Synth", waveform: .pulse))
                    case .commodoreSID:
                        .sid(SIDInstrument(name: "New SID Voice"))
                }
                appendInstrument(instrument, state: &state)
            case .importSampleInstruments:
                guard case let .instruments(candidates) = payload else { return }
                let instruments = candidates.filter(state.song.soundTarget.accepts)
                guard !instruments.isEmpty else { return }
                let firstImportedIndex = state.song.instruments.count
                state.song.instruments.append(contentsOf: instruments)
                state.selectedInstrument = firstImportedIndex
            case .duplicateInstrument:
                let index: Int
                if case let .integer(value) = payload {
                    index = value
                } else if let selected = state.selectedInstrument {
                    index = selected
                } else {
                    return
                }
                guard state.song.instruments.indices.contains(index) else { return }
                // Append the copy so existing pattern instrument indices stay valid.
                state.song.instruments.append(state.song.instruments[index].duplicated())
                state.selectedInstrument = state.song.instruments.count - 1
            case .createScanWavetableFromSample:
                let index: Int
                if case let .integer(value) = payload {
                    index = value
                } else if let selected = state.selectedInstrument {
                    index = selected
                } else {
                    return
                }
                guard state.song.instruments.indices.contains(index),
                      case let .sample(sample) = state.song.instruments[index],
                      let scan = WavetableEditor.sampleScanInstrument(from: sample)
                else { return }
                appendInstrument(.wavetable(scan), state: &state)
            case .setInstrumentColor:
                guard case let .instrumentColor(assignment) = payload,
                      state.song.instruments.indices.contains(assignment.instrumentIndex)
                else { return }
                state.song.instruments[assignment.instrumentIndex].color = assignment.color
            case .deleteSelectedInstrument:
                deleteSelectedInstrument(state: &state)
            case .increaseStepSize:
                state.stepSize = min(16, state.stepSize + 1)
            case .decreaseStepSize:
                state.stepSize = max(0, state.stepSize - 1)
            case .appendPattern:
                _ = Arranger.appendEmptyPattern(afterOrder: state.cursor.order, in: &state.song)
                state.cursor.order = min(state.cursor.order + 1, state.song.orders.count - 1)
                state.cursor.row = 0
                state.selectedOrders = nil
            case .duplicateCurrentPattern:
                if Arranger.duplicatePatternReferencedByOrder(at: state.cursor.order, in: &state.song) != nil {
                    // Follow the copy, which was inserted directly behind the source order.
                    state.cursor.order = min(state.cursor.order + 1, state.song.orders.count - 1)
                }
                state.cursor.row = 0
                state.selectedOrders = nil
            case .reuseCurrentPattern:
                reuseCurrentPattern(state: &state)
            case .duplicatePatternTransposed:
                guard case let .channelTransposition(semitones) = payload else { return }
                duplicatePatternTransposed(semitones: semitones, state: &state)
            case .deleteCurrentOrder:
                Arranger.deleteOrder(at: state.cursor.order, in: &state.song)
                state.cursor.order = min(state.cursor.order, state.song.orders.count - 1)
                state.cursor.row = 0
                state.selectedOrders = nil
            case .clearArrangement:
                guard case let .boolean(deletePatternData) = payload else { return }
                clearArrangement(deletePatternData: deletePatternData, state: &state)
            case .moveOrder:
                guard case let .orderMove(move) = payload else { return }
                moveOrder(from: move.source, to: move.destination, state: &state)
            case .moveOrderUp:
                let source = state.cursor.order
                let destination = max(0, source - 1)
                moveOrder(from: source, to: destination, state: &state)
            case .moveOrderDown:
                let source = state.cursor.order
                let destination = min(state.song.orders.count - 1, source + 1)
                moveOrder(from: source, to: destination, state: &state)
            case .setOrderSelection:
                guard case let .orderSelection(selection) = payload else { return }
                setOrderSelection(selection, state: &state)
            case .clearOrderSelection:
                state.selectedOrders = nil
            case .deleteOrderRange:
                deleteOrderRange(state: &state)
            case .pasteOrders:
                guard case let .orders(entries) = payload else { return }
                pasteOrders(entries, state: &state)
            case .duplicateOrderRange:
                duplicateOrderRange(state: &state)
            case .renamePattern:
                guard case let .patternRename(rename) = payload else { return }
                renamePattern(rename, state: &state)
            case .duplicatePatternByID:
                guard case let .integer(patternID) = payload else { return }
                _ = Arranger.duplicatePattern(id: patternID, in: &state.song)
            case .clearPatternByID:
                guard case let .integer(patternID) = payload else { return }
                clearPattern(id: patternID, state: &state)
            case .deletePatternByID:
                guard case let .integer(patternID) = payload else { return }
                deletePattern(id: patternID, state: &state)
            case .appendOrderForPattern:
                guard case let .integer(patternID) = payload else { return }
                appendOrderForPattern(id: patternID, state: &state)
            case .deletePatternsByIDs:
                guard case let .integers(patternIDs) = payload else { return }
                deletePatterns(ids: patternIDs, state: &state)
            case .duplicatePatternsByIDs:
                guard case let .integers(patternIDs) = payload else { return }
                for id in patternIDs {
                    _ = Arranger.duplicatePattern(id: id, in: &state.song)
                }
        }
    }

    private static func renamePattern(_ payload: PatternRenamePayload, state: inout PaulincheAppState) {
        guard let index = state.song.patterns.firstIndex(where: { $0.id == payload.patternID }) else { return }
        let trimmed = payload.name.trimmingCharacters(in: .whitespacesAndNewlines)
        state.song.patterns[index].name = trimmed.isEmpty ? "Pattern \(payload.patternID)" : trimmed
    }

    private static func clearPattern(id: Pattern.ID, state: inout PaulincheAppState) {
        guard let index = state.song.patterns.firstIndex(where: { $0.id == id }) else { return }
        let rowCount = state.song.patterns[index].rows.count
        state.song.patterns[index].rows = Array(
            repeating: PatternRow(channelCount: state.song.channelCount),
            count: max(1, rowCount)
        )
        if state.currentPatternIndex == index {
            state.selectedPatternEvents = nil
        }
    }

    private static func deletePattern(id: Pattern.ID, state: inout PaulincheAppState) {
        deletePatterns(ids: [id], state: &state)
    }

    private static func deletePatterns(ids: [Pattern.ID], state: inout PaulincheAppState) {
        let existing = ids.filter { id in state.song.patterns.contains { $0.id == id } }
        guard !existing.isEmpty else { return }
        for id in existing {
            Arranger.deletePattern(id: id, in: &state.song)
        }
        if state.song.orders.isEmpty || state.song.patterns.isEmpty {
            // Same rule as deleting every arranger position: one fresh empty
            // position survives, existing pattern data stays untouched.
            let patternID = nextAvailablePatternID(in: state.song)
            state.song.patterns.append(Pattern(id: patternID, channelCount: state.song.channelCount))
            if state.song.orders.isEmpty {
                state.song.orders = [OrderEntry(patternID: patternID)]
            }
        }
        state.selectedOrders = nil
        state.cursor.order = min(state.cursor.order, state.song.orders.count - 1)
        state.cursor.row = 0
    }

    private static func appendOrderForPattern(id: Pattern.ID, state: inout PaulincheAppState) {
        guard state.song.patterns.contains(where: { $0.id == id }) else { return }
        state.song.orders.append(OrderEntry(patternID: id))
        state.cursor.order = state.song.orders.count - 1
        state.cursor.row = 0
        state.selectedOrders = nil
    }

    private static func moveCursorDown(_ state: inout PaulincheAppState) {
        let maxRow = state.currentPatternIndex.map { state.song.patterns[$0].rows.count - 1 } ?? 0
        state.cursor.row = min(maxRow, state.cursor.row + max(1, state.stepSize))
    }

    private static func clearFocusedField(state: inout PaulincheAppState) {
        guard var cell = state.cell() else { return }
        switch state.cursor.field {
            case .note:
                cell.note = nil
                cell.amigaPeriod = nil
            case .instrument:
                cell.instrument = nil
            case .volume:
                cell.volume = nil
            case .effectCommand, .effectArgument:
                cell.effect = nil
        }
        state.setCell(cell)
        moveCursorDown(&state)
    }

    private static func returnToSongStart(state: inout PaulincheAppState) {
        selectOrder(0, state: &state)
        state.cursor.row = 0
        state.playback.isPlaying = false
    }

    private static func moveCursorRows(_ delta: Int, state: inout PaulincheAppState) {
        let maxRow = state.currentPatternIndex.map { state.song.patterns[$0].rows.count - 1 } ?? 0
        state.cursor.row = min(maxRow, max(0, state.cursor.row + delta))
    }

    private static func setPatternEventSelection(_ selection: PatternEventSelection, state: inout PaulincheAppState) {
        guard let patternIndex = state.currentPatternIndex else { return }
        let rowCount = state.song.patterns[patternIndex].rows.count
        guard let normalizedSelection = selection.normalized(rowCount: rowCount, channelCount: state.song.channelCount) else {
            state.selectedPatternEvents = nil
            state.cursor.row = min(max(0, selection.headRow), max(0, rowCount - 1))
            return
        }
        state.selectedPatternEvents = normalizedSelection
        state.selectedPatternColumn = nil
        state.cursor.channel = normalizedSelection.channelScope.headChannel(channelCount: state.song.channelCount)
        state.cursor.field = .note
        state.cursor.row = min(max(0, normalizedSelection.headRow), max(0, rowCount - 1))
    }

    private static func selectPatternRowsToBoundary(_ direction: Int, state: inout PaulincheAppState) {
        guard direction != 0, let patternIndex = state.currentPatternIndex else { return }
        let rowCount = state.song.patterns[patternIndex].rows.count
        guard rowCount > 0 else { return }
        let row = min(max(0, state.cursor.row), rowCount - 1)
        let selection = if direction < 0 {
            PatternEventSelection(
                anchorRow: row + 1,
                headRow: 0,
                channelScope: .channel(state.cursor.channel)
            )
        } else {
            PatternEventSelection(
                anchorRow: row,
                headRow: rowCount,
                channelScope: .channel(state.cursor.channel)
            )
        }
        setPatternEventSelection(selection, state: &state)
    }

    private static func selectPatternChannelEvents(_ channel: Int, state: inout PaulincheAppState) {
        guard let patternIndex = state.currentPatternIndex else { return }
        let rowCount = state.song.patterns[patternIndex].rows.count
        guard rowCount > 0 else { return }
        let clampedChannel = min(max(0, channel), max(0, state.song.channelCount - 1))
        setPatternEventSelection(
            PatternEventSelection(
                anchorRow: 0,
                headRow: rowCount,
                channelScope: .channel(clampedChannel)
            ),
            state: &state
        )
    }

    private static func clearSelectedPatternEventRange(state: inout PaulincheAppState) {
        guard let patternIndex = state.currentPatternIndex,
              let selection = state.selectedPatternEvents?.normalized(
                rowCount: state.song.patterns[patternIndex].rows.count,
                channelCount: state.song.channelCount
              ),
              let rowRange = selection.rowRange(rowCount: state.song.patterns[patternIndex].rows.count)
        else { return }

        let channels = selectedPatternEventChannels(selection.channelScope, channelCount: state.song.channelCount)
        guard !channels.isEmpty else { return }

        for rowIndex in rowRange {
            guard state.song.patterns[patternIndex].rows.indices.contains(rowIndex) else { continue }
            for channel in channels where state.song.patterns[patternIndex].rows[rowIndex].cells.indices.contains(channel) {
                state.song.patterns[patternIndex].rows[rowIndex].cells[channel] = PatternCell()
            }
        }
        state.selectedPatternEvents = selection
    }

    private static func pastePatternEventBlock(_ block: PatternEventBlock, state: inout PaulincheAppState) {
        guard !block.isEmpty,
              let patternIndex = state.currentPatternIndex
        else { return }

        let rowCount = state.song.patterns[patternIndex].rows.count
        let targetRow = min(max(0, state.selectedPatternEvents?.headRow ?? state.cursor.row), rowCount)
        guard targetRow < rowCount else { return }

        let targetScope = targetPatternEventScope(for: block, state: state)
        let channels = selectedPatternEventChannels(targetScope, channelCount: state.song.channelCount)
        guard !channels.isEmpty else { return }

        let pasteRowCount = min(block.rowCount, rowCount - targetRow)
        guard pasteRowCount > 0 else { return }

        for offset in 0..<pasteRowCount {
            let rowIndex = targetRow + offset
            guard state.song.patterns[patternIndex].rows.indices.contains(rowIndex) else { continue }
            for (targetColumnOffset, channel) in channels.enumerated() where state.song.patterns[patternIndex].rows[rowIndex].cells.indices.contains(channel) {
                state.song.patterns[patternIndex].rows[rowIndex].cells[channel] = blockCell(
                    in: block,
                    rowOffset: offset,
                    targetColumnOffset: targetColumnOffset
                )
            }
        }

        let nextHead = targetRow + pasteRowCount
        state.selectedPatternEvents = PatternEventSelection(
            anchorRow: targetRow,
            headRow: nextHead,
            channelScope: targetScope
        ).normalized(rowCount: rowCount, channelCount: state.song.channelCount)
        state.selectedPatternColumn = nil
        state.cursor.channel = targetScope.anchorChannel(channelCount: state.song.channelCount)
        state.cursor.field = .note
        state.cursor.row = min(max(0, nextHead), max(0, rowCount - 1))
    }

    private static func blockCell(in block: PatternEventBlock, rowOffset: Int, targetColumnOffset: Int) -> PatternCell {
        guard block.rows.indices.contains(rowOffset), !block.rows[rowOffset].isEmpty else { return PatternCell() }
        let sourceColumn = min(targetColumnOffset, block.rows[rowOffset].count - 1)
        return block.rows[rowOffset][sourceColumn]
    }

    private static func targetPatternEventScope(for block: PatternEventBlock, state: PaulincheAppState) -> PatternEventChannelScope {
        let channelCount = max(1, state.song.channelCount)
        let cursorChannel = min(max(0, state.cursor.channel), channelCount - 1)
        let selectedChannels = state.selectedPatternEvents?.channelScope.channelRange(channelCount: channelCount)
        let startChannel = if let selectedChannels, selectedChannels.contains(cursorChannel) {
            selectedChannels.lowerBound
        } else {
            cursorChannel
        }
        let endChannel = min(channelCount - 1, startChannel + max(1, block.channelWidth) - 1)
        if startChannel == 0, endChannel == channelCount - 1 {
            return .allChannels
        }
        return startChannel == endChannel
            ? .channel(startChannel)
            : .channels(anchor: startChannel, head: endChannel)
    }

    private static func selectedPatternEventChannels(_ scope: PatternEventChannelScope, channelCount: Int) -> [Int] {
        Array(scope.channelRange(channelCount: max(1, channelCount)))
    }

    private static func nudgeCurrentCellRows(by delta: Int, state: inout PaulincheAppState) {
        guard delta != 0,
              let patternIndex = state.currentPatternIndex
        else { return }

        if state.selectedPatternEvents != nil {
            moveSelectedPatternEvents(byRows: delta, channels: 0, state: &state)
            return
        }

        guard state.song.patterns[patternIndex].rows.indices.contains(state.cursor.row) else { return }

        let targetRow = state.cursor.row + delta
        guard state.song.patterns[patternIndex].rows.indices.contains(targetRow) else { return }

        movePatternCell(PatternCellMovePayload(
            sourceRow: state.cursor.row,
            sourceChannel: state.cursor.channel,
            destinationRow: targetRow,
            destinationChannel: state.cursor.channel
        ), state: &state)
    }

    private static func movePatternCell(_ move: PatternCellMovePayload, state: inout PaulincheAppState) {
        let rowDelta = move.destinationRow - move.sourceRow
        let channelDelta = move.destinationChannel - move.sourceChannel
        guard rowDelta != 0 || channelDelta != 0 else { return }

        if state.selectedPatternEvents != nil {
            moveSelectedPatternEvents(byRows: rowDelta, channels: channelDelta, state: &state)
            return
        }

        guard let patternIndex = state.currentPatternIndex,
              state.song.patterns[patternIndex].rows.indices.contains(move.sourceRow),
              state.song.patterns[patternIndex].rows.indices.contains(move.destinationRow),
              state.song.patterns[patternIndex].rows[move.sourceRow].cells.indices.contains(move.sourceChannel),
              state.song.patterns[patternIndex].rows[move.destinationRow].cells.indices.contains(move.destinationChannel)
        else { return }

        let sourceCell = state.song.patterns[patternIndex].rows[move.sourceRow].cells[move.sourceChannel]
        guard !sourceCell.isEmpty else { return }

        state.song.patterns[patternIndex].rows[move.sourceRow].cells[move.sourceChannel] = PatternCell()
        state.song.patterns[patternIndex].rows[move.destinationRow].cells[move.destinationChannel] = sourceCell
        state.cursor.row = move.destinationRow
        state.cursor.channel = move.destinationChannel
    }

    private static func moveSelectedPatternEvents(
        byRows rowDelta: Int,
        channels channelDelta: Int,
        state: inout PaulincheAppState
    ) {
        guard rowDelta != 0 || channelDelta != 0,
              let patternIndex = state.currentPatternIndex
        else { return }

        let rowCount = state.song.patterns[patternIndex].rows.count
        let channelCount = state.song.channelCount
        guard let selection = state.selectedPatternEvents?.normalized(
            rowCount: rowCount,
            channelCount: channelCount
        ),
              let sourceRows = selection.rowRange(rowCount: rowCount)
        else { return }

        let sourceChannels = selection.channelScope.channelRange(channelCount: channelCount)
        let destinationRowLowerBound = sourceRows.lowerBound + rowDelta
        let destinationRowUpperBound = sourceRows.upperBound + rowDelta
        let destinationChannelLowerBound = sourceChannels.lowerBound + channelDelta
        let destinationChannelUpperBound = sourceChannels.upperBound + channelDelta
        guard destinationRowLowerBound >= 0,
              destinationRowUpperBound <= rowCount,
              destinationChannelLowerBound >= 0,
              destinationChannelUpperBound < channelCount
        else { return }

        let destinationRows = destinationRowLowerBound..<destinationRowUpperBound
        guard sourceRows.allSatisfy({ row in
            state.song.patterns[patternIndex].rows[row].cells.indices.contains(sourceChannels.upperBound)
        }),
              destinationRows.allSatisfy({ row in
                  state.song.patterns[patternIndex].rows[row].cells.indices.contains(destinationChannelUpperBound)
              })
        else { return }

        // Snapshot the complete rectangle, including empty cells, before clearing
        // the source so overlapping moves retain their exact shape.
        let cells = sourceRows.map { row in
            sourceChannels.map { channel in
                state.song.patterns[patternIndex].rows[row].cells[channel]
            }
        }
        guard cells.joined().contains(where: { !$0.isEmpty }) else { return }

        for row in sourceRows {
            for channel in sourceChannels {
                state.song.patterns[patternIndex].rows[row].cells[channel] = PatternCell()
            }
        }
        for (rowOffset, row) in cells.enumerated() {
            let destinationRow = destinationRowLowerBound + rowOffset
            for (channelOffset, cell) in row.enumerated() {
                let destinationChannel = destinationChannelLowerBound + channelOffset
                state.song.patterns[patternIndex].rows[destinationRow].cells[destinationChannel] = cell
            }
        }

        state.selectedPatternEvents = PatternEventSelection(
            anchorRow: selection.anchorRow + rowDelta,
            headRow: selection.headRow + rowDelta,
            channelScope: shiftedChannelScope(selection.channelScope, by: channelDelta)
        ).normalized(rowCount: rowCount, channelCount: channelCount)
        state.cursor.row = min(max(0, state.cursor.row + rowDelta), max(0, rowCount - 1))
        state.cursor.channel = min(max(0, state.cursor.channel + channelDelta), max(0, channelCount - 1))
    }

    private static func shiftedChannelScope(
        _ scope: PatternEventChannelScope,
        by delta: Int
    ) -> PatternEventChannelScope {
        switch scope {
            case let .channel(channel):
                .channel(channel + delta)
            case let .channels(anchor, head):
                .channels(anchor: anchor + delta, head: head + delta)
            case .allChannels:
                .allChannels
        }
    }

    private static func nudgeNoteColumnRows(by delta: Int, state: inout PaulincheAppState) {
        guard delta != 0,
              let patternIndex = state.currentPatternIndex,
              let channel = noteColumnChannel(in: state)
        else { return }

        let rowCount = state.song.patterns[patternIndex].rows.count
        guard rowCount > 1 else { return }

        let normalizedDelta = ((delta % rowCount) + rowCount) % rowCount
        guard normalizedDelta != 0 else { return }

        let sourceValues = state.song.patterns[patternIndex].rows.map { row -> (note: Note?, amigaPeriod: UInt16?, instrument: Int?, volume: UInt8?) in
            guard row.cells.indices.contains(channel) else { return (nil, nil, nil, nil) }
            let cell = row.cells[channel]
            return (cell.note, cell.amigaPeriod, cell.instrument, cell.volume)
        }

        for rowIndex in 0..<rowCount {
            let sourceIndex = (rowIndex - normalizedDelta + rowCount) % rowCount
            guard state.song.patterns[patternIndex].rows[rowIndex].cells.indices.contains(channel) else {
                continue
            }
            state.song.patterns[patternIndex].rows[rowIndex].cells[channel].note = sourceValues[sourceIndex].note
            state.song.patterns[patternIndex].rows[rowIndex].cells[channel].amigaPeriod = sourceValues[sourceIndex].amigaPeriod
            state.song.patterns[patternIndex].rows[rowIndex].cells[channel].instrument = sourceValues[sourceIndex].instrument
            state.song.patterns[patternIndex].rows[rowIndex].cells[channel].volume = sourceValues[sourceIndex].volume
        }
    }

    private static func noteColumnChannel(in state: PaulincheAppState) -> Int? {
        if let selectedColumn = state.selectedPatternColumn {
            guard selectedColumn.field == .note,
                  (0..<state.song.channelCount).contains(selectedColumn.channel) else {
                return nil
            }
            return selectedColumn.channel
        }
        guard state.cursor.field == .note,
              (0..<state.song.channelCount).contains(state.cursor.channel) else {
            return nil
        }
        return state.cursor.channel
    }

    private static func selectOrder(_ order: Int, state: inout PaulincheAppState) {
        guard !state.song.orders.isEmpty else { return }
        let target = min(state.song.orders.count - 1, max(0, order))

        // A pattern-event selection is scoped to the pattern it was drawn in, so a
        // move to a position that shows a different pattern must not leave its row
        // highlight behind. Two positions of the same pattern keep the selection.
        if !state.song.orders.indices.contains(state.cursor.order)
            || state.song.orders[target].patternID != state.song.orders[state.cursor.order].patternID {
            state.selectedPatternEvents = nil
        }

        state.cursor.order = target
        state.cursor.row = 0
        state.selectedOrders = nil
    }

    private static func changeOrderRepeatCount(_ delta: Int, state: inout PaulincheAppState) {
        guard state.song.orders.indices.contains(state.cursor.order) else { return }
        let current = state.song.orders[state.cursor.order].repeatCount
        state.song.orders[state.cursor.order].repeatCount = max(1, current + delta)
    }

    private static func changeOrderPattern(_ delta: Int, state: inout PaulincheAppState) {
        guard delta != 0,
              state.song.orders.indices.contains(state.cursor.order),
              !state.song.patterns.isEmpty
        else { return }
        let currentID = state.song.orders[state.cursor.order].patternID
        let current = state.song.patterns.firstIndex { $0.id == currentID } ?? 0
        let target = min(state.song.patterns.count - 1, max(0, current + delta))
        guard target != current else { return }
        state.song.orders[state.cursor.order].patternID = state.song.patterns[target].id
        state.cursor.row = min(state.cursor.row, max(0, state.song.patterns[target].rows.count - 1))
        state.selectedPatternEvents = nil
        state.selectedPatternColumn = nil
    }

    /// Resize the pattern under the cursor by whole bars (`deltaSteps` × 16 rows),
    /// clamped to 16…256. Lengths stay multiples of 16 so the beat grid and the
    /// globally-indexed groove stay phase-locked.
    private static func changePatternLength(deltaSteps: Int, state: inout PaulincheAppState) {
        guard let patternIndex = state.currentPatternIndex else { return }
        let current = state.song.patterns[patternIndex].rows.count
        let target = PaulincheConstants.clampedPatternRowCount(current + deltaSteps * PaulincheConstants.patternRowStep)
        guard target != current else { return }
        state.song.patterns[patternIndex].setRowCount(target, channelCount: state.song.channelCount)
        state.cursor.row = min(state.cursor.row, target - 1)
    }

    /// Sets the current pattern's length to an absolute row count, snapped to a
    /// whole bar and clamped to [minPatternRows, maxPatternRows]. Backs the
    /// inspector's direct-entry field, where the user types a target rather than
    /// nudging it a bar at a time.
    private static func setPatternLength(rows: Int, state: inout PaulincheAppState) {
        guard let patternIndex = state.currentPatternIndex else { return }
        let current = state.song.patterns[patternIndex].rows.count
        let target = PaulincheConstants.clampedPatternRowCount(rows)
        guard target != current else { return }
        state.song.patterns[patternIndex].setRowCount(target, channelCount: state.song.channelCount)
        state.cursor.row = min(state.cursor.row, target - 1)
    }

    /// The order indices an arranger edit verb targets: the range if one is selected,
    /// otherwise just the cursor position.
    private static func selectedOrderRange(in state: PaulincheAppState) -> ClosedRange<Int> {
        let count = state.song.orders.count
        if let selection = state.selectedOrders, let range = selection.orderRange(orderCount: count) {
            return range
        }
        let order = min(max(0, state.cursor.order), max(0, count - 1))
        return order...order
    }

    private static func setOrderSelection(_ selection: OrderRangeSelection, state: inout PaulincheAppState) {
        let count = state.song.orders.count
        guard count > 0, let normalized = selection.normalized(orderCount: count) else {
            state.selectedOrders = nil
            return
        }
        state.selectedOrders = normalized
        state.cursor.order = min(max(0, normalized.headOrder), count - 1)
        state.cursor.row = 0
    }

    private static func deleteOrderRange(state: inout PaulincheAppState) {
        let count = state.song.orders.count
        guard count > 0 else { return }
        let range = selectedOrderRange(in: state)
        guard !range.isEmpty else { return }
        // Deleting every position replaces the arrangement with one fresh
        // empty position instead of arbitrarily sparing the range's last
        // entry untouched; pattern data survives, matching the arranger's
        // non-destructive Clear Arrangement default.
        if range.count >= count {
            clearArrangement(deletePatternData: false, state: &state)
            return
        }
        for _ in 0..<range.count {
            state.song.orders.remove(at: range.lowerBound)
        }
        state.selectedOrders = nil
        state.cursor.order = min(range.lowerBound, state.song.orders.count - 1)
        state.cursor.row = 0
    }

    private static func pasteOrders(_ entries: [OrderEntry], state: inout PaulincheAppState) {
        guard !entries.isEmpty else { return }
        let range = selectedOrderRange(in: state)
        let insertionIndex = min(range.upperBound + 1, state.song.orders.count)
        state.song.orders.insert(contentsOf: entries, at: insertionIndex)
        let lastInserted = insertionIndex + entries.count - 1
        state.selectedOrders = OrderRangeSelection(anchorOrder: insertionIndex, headOrder: lastInserted)
        state.cursor.order = min(lastInserted, state.song.orders.count - 1)
        state.cursor.row = 0
    }

    private static func duplicateOrderRange(state: inout PaulincheAppState) {
        guard !state.song.orders.isEmpty else { return }
        let range = selectedOrderRange(in: state)
        let entries = range.compactMap { state.song.orders.indices.contains($0) ? state.song.orders[$0] : nil }
        guard !entries.isEmpty else { return }
        let insertionIndex = min(range.upperBound + 1, state.song.orders.count)
        state.song.orders.insert(contentsOf: entries, at: insertionIndex)
        let lastInserted = insertionIndex + entries.count - 1
        state.selectedOrders = OrderRangeSelection(anchorOrder: insertionIndex, headOrder: lastInserted)
        state.cursor.order = min(lastInserted, state.song.orders.count - 1)
        state.cursor.row = 0
    }

    private static func replaceSelectedPatternInstrumentColumn(state: inout PaulincheAppState) {
        guard let selectedInstrument = state.selectedInstrument,
              state.song.instruments.indices.contains(selectedInstrument),
              let selectedColumn = state.selectedPatternColumn,
              selectedColumn.field == .instrument,
              let patternIndex = state.currentPatternIndex,
              (0..<state.song.channelCount).contains(selectedColumn.channel)
        else { return }

        for rowIndex in state.song.patterns[patternIndex].rows.indices {
            guard state.song.patterns[patternIndex].rows[rowIndex].cells.indices.contains(selectedColumn.channel) else {
                continue
            }
            guard state.song.patterns[patternIndex].rows[rowIndex].cells[selectedColumn.channel].instrument != nil else {
                continue
            }
            state.song.patterns[patternIndex].rows[rowIndex].cells[selectedColumn.channel].instrument = selectedInstrument
        }
    }

    private static func clearCurrentPattern(state: inout PaulincheAppState) {
        guard let patternIndex = state.currentPatternIndex,
              state.song.patterns.indices.contains(patternIndex)
        else { return }
        let rowCount = state.song.patterns[patternIndex].rows.count
        state.song.patterns[patternIndex].rows = Array(
            repeating: PatternRow(channelCount: state.song.channelCount),
            count: max(1, rowCount)
        )
        state.selectedPatternEvents = nil
    }

    /// Inserts a new arrangement occurrence that points at the exact same
    /// pattern data as the current position. Unlike duplicateCurrentPattern,
    /// this deliberately creates no new Pattern value.
    private static func reuseCurrentPattern(state: inout PaulincheAppState) {
        guard state.song.orders.indices.contains(state.cursor.order) else { return }
        let source = state.song.orders[state.cursor.order]
        let insertionIndex = state.cursor.order + 1
        state.song.orders.insert(source, at: insertionIndex)
        state.cursor.order = insertionIndex
        state.cursor.row = 0
        state.selectedOrders = nil
    }

    private static func moveOrder(from source: Int, to destination: Int, state: inout PaulincheAppState) {
        guard state.song.orders.indices.contains(source) else { return }
        let target = min(max(0, destination), state.song.orders.count - 1)
        guard source != target else { return }
        Arranger.moveOrder(from: source, to: target, in: &state.song)
        state.cursor.order = target
        state.cursor.row = 0
        state.selectedOrders = nil
    }

    private static func clearArrangement(deletePatternData: Bool, state: inout PaulincheAppState) {
        let patternID = deletePatternData ? Pattern.defaultID : nextAvailablePatternID(in: state.song)
        let emptyPattern = Pattern(id: patternID, channelCount: state.song.channelCount)
        if deletePatternData {
            state.song.patterns = [emptyPattern]
        } else {
            state.song.patterns.append(emptyPattern)
        }
        state.song.orders = [OrderEntry(patternID: patternID)]
        state.cursor.order = 0
        state.cursor.row = 0
        state.cursor.channel = min(state.cursor.channel, state.song.channelCount - 1)
        state.selectedOrders = nil
    }

    private static func nextAvailablePatternID(in song: PaulincheSong) -> Pattern.ID {
        (song.patterns.map(\.id).max() ?? -1) + 1
    }

    private static func selectInstrumentAdjacent(to selectedInstrument: Int?, delta: Int, state: inout PaulincheAppState) {
        let visibleIndices = state.song.instruments.indices.filter { state.song.instruments[$0].isVisibleInInstrumentList }
        guard !visibleIndices.isEmpty else { return }

        let currentVisiblePosition: Int
        if let selectedInstrument, let position = visibleIndices.firstIndex(of: selectedInstrument) {
            currentVisiblePosition = position
        } else if delta > 0 {
            currentVisiblePosition = -1
        } else {
            currentVisiblePosition = visibleIndices.count
        }

        let targetPosition = min(visibleIndices.count - 1, max(0, currentVisiblePosition + delta))
        state.selectedInstrument = visibleIndices[targetPosition]
    }

    /// The one place a single new instrument enters a song, so a song never
    /// holds an instrument its sound target cannot play.
    private static func appendInstrument(_ instrument: Instrument, state: inout PaulincheAppState) {
        guard state.song.soundTarget.accepts(instrument) else { return }
        state.song.instruments.append(instrument)
        state.selectedInstrument = state.song.instruments.count - 1
    }

    private static func deleteSelectedInstrument(state: inout PaulincheAppState) {
        guard let selectedInstrument = state.selectedInstrument,
              state.song.instruments.indices.contains(selectedInstrument)
        else { return }

        let removedID = state.song.instruments[selectedInstrument].id
        state.song.bankModulations.removeAll { $0.instrumentID == removedID }
        state.song.instruments.remove(at: selectedInstrument)
        for patternIndex in state.song.patterns.indices {
            for rowIndex in state.song.patterns[patternIndex].rows.indices {
                for cellIndex in state.song.patterns[patternIndex].rows[rowIndex].cells.indices {
                    guard let instrument = state.song.patterns[patternIndex].rows[rowIndex].cells[cellIndex].instrument else {
                        continue
                    }
                    if instrument == selectedInstrument {
                        state.song.patterns[patternIndex].rows[rowIndex].cells[cellIndex].instrument = nil
                    } else if instrument > selectedInstrument {
                        state.song.patterns[patternIndex].rows[rowIndex].cells[cellIndex].instrument = instrument - 1
                    }
                }
            }
        }

        if state.song.instruments.isEmpty {
            state.selectedInstrument = nil
        } else {
            state.selectedInstrument = min(selectedInstrument, state.song.instruments.count - 1)
        }
    }

    private static func toggle(channel: Int, in channels: inout Set<Int>, channelCount: Int) {
        guard (0..<max(1, channelCount)).contains(channel) else { return }
        if channels.contains(channel) {
            channels.remove(channel)
        } else {
            channels.insert(channel)
        }
    }

    private static func moveCursorField(by delta: Int, state: inout PaulincheAppState) {
        guard let first = TrackerField.allCases.first?.rawValue,
              let last = TrackerField.allCases.last?.rawValue
        else { return }
        let nextRawValue = min(last, max(first, state.cursor.field.rawValue + delta))
        if let nextField = TrackerField(rawValue: nextRawValue) {
            state.cursor.field = nextField
        }
    }

    private static func adjustFocusedField(by delta: Int, state: inout PaulincheAppState) {
        switch state.cursor.field {
            case .note:
                transposeCurrentCell(by: delta, state: &state)
            case .instrument:
                changeCurrentCellInstrument(by: delta, state: &state)
            case .volume:
                changeCurrentCellVolume(by: delta, state: &state)
            case .effectCommand:
                changeCurrentCellEffectCommand(by: delta, state: &state)
            case .effectArgument:
                changeCurrentCellEffectArgument(by: delta, state: &state)
        }
    }

    private static func transposeCurrentCell(by delta: Int, state: inout PaulincheAppState) {
        guard delta != 0 else { return }
        let current = state.cell() ?? PatternCell()
        let sourceNote = current.note ?? Note(.c, octave: 4)
        guard let transposed = transposedNote(sourceNote, by: delta) else { return }
        state.setCell(PatternCell(
            note: transposed,
            instrument: entryInstrument(for: current, state: state),
            volume: current.volume,
            effect: current.effect
        ))
    }

    private static func transposeFocusedNotes(by delta: Int, state: inout PaulincheAppState) {
        guard delta != 0 else { return }
        if transposeSelectedPatternEvents(by: delta, state: &state) {
            return
        }
        transposeCurrentExistingNote(by: delta, state: &state)
    }

    private static func transposeCurrentPattern(by delta: Int, state: inout PaulincheAppState) {
        guard delta != 0, let patternIndex = state.currentPatternIndex else { return }
        for rowIndex in state.song.patterns[patternIndex].rows.indices {
            for channel in state.song.patterns[patternIndex].rows[rowIndex].cells.indices {
                guard let note = state.song.patterns[patternIndex].rows[rowIndex].cells[channel].note,
                      let transposed = transposedNote(note, by: delta)
                else { continue }
                state.song.patterns[patternIndex].rows[rowIndex].cells[channel].note = transposed
                state.song.patterns[patternIndex].rows[rowIndex].cells[channel].amigaPeriod = nil
            }
        }
    }

    /// Rotates complete rows with wraparound. Negative values move rows up;
    /// positive values move them down, matching the command-bar labels.
    private static func rotateCurrentPatternRows(by delta: Int, state: inout PaulincheAppState) {
        guard delta != 0, let patternIndex = state.currentPatternIndex else { return }
        let rows = state.song.patterns[patternIndex].rows
        guard rows.count > 1 else { return }
        let rightShift = ((delta % rows.count) + rows.count) % rows.count
        guard rightShift != 0 else { return }
        let split = rows.count - rightShift
        state.song.patterns[patternIndex].rows = Array(rows[split...]) + Array(rows[..<split])
        state.selectedPatternEvents = nil
    }

    private static func transposeSelectedPatternEvents(by delta: Int, state: inout PaulincheAppState) -> Bool {
        guard let patternIndex = state.currentPatternIndex,
              let selection = state.selectedPatternEvents?.normalized(
                rowCount: state.song.patterns[patternIndex].rows.count,
                channelCount: state.song.channelCount
              ),
              let rowRange = selection.rowRange(rowCount: state.song.patterns[patternIndex].rows.count)
        else { return false }

        let channels = selectedPatternEventChannels(selection.channelScope, channelCount: state.song.channelCount)
        guard !channels.isEmpty else { return true }

        for rowIndex in rowRange {
            guard state.song.patterns[patternIndex].rows.indices.contains(rowIndex) else { continue }
            for channel in channels where state.song.patterns[patternIndex].rows[rowIndex].cells.indices.contains(channel) {
                guard let note = state.song.patterns[patternIndex].rows[rowIndex].cells[channel].note,
                      let transposed = transposedNote(note, by: delta)
                else { continue }
                state.song.patterns[patternIndex].rows[rowIndex].cells[channel].note = transposed
                state.song.patterns[patternIndex].rows[rowIndex].cells[channel].amigaPeriod = nil
            }
        }
        state.selectedPatternEvents = selection
        return true
    }

    private static func transposeCurrentExistingNote(by delta: Int, state: inout PaulincheAppState) {
        guard let patternIndex = state.currentPatternIndex,
              state.song.patterns[patternIndex].rows.indices.contains(state.cursor.row),
              state.song.patterns[patternIndex].rows[state.cursor.row].cells.indices.contains(state.cursor.channel),
              let note = state.song.patterns[patternIndex].rows[state.cursor.row].cells[state.cursor.channel].note,
              let transposed = transposedNote(note, by: delta)
        else { return }

        state.song.patterns[patternIndex].rows[state.cursor.row].cells[state.cursor.channel].note = transposed
        state.song.patterns[patternIndex].rows[state.cursor.row].cells[state.cursor.channel].amigaPeriod = nil
    }

    private static func transposedNote(_ note: Note, by delta: Int) -> Note? {
        Note(midiNote: min(127, max(0, note.midiNote + delta)))
    }

    /// Duplicates the pattern under the cursor's order (like duplicateCurrentPattern)
    /// and shifts each channel of the copy by its own semitone offset. This is the
    /// musical-duplicate path: e.g. copy a riff a fifth up on one voice while leaving
    /// the bass untouched. Channels without an offset (or beyond the array) are copied
    /// verbatim; the cursor follows the copy.
    private static func duplicatePatternTransposed(semitones: [Int], state: inout PaulincheAppState) {
        guard let newID = Arranger.duplicatePatternReferencedByOrder(at: state.cursor.order, in: &state.song),
              let copyIndex = state.song.patterns.firstIndex(where: { $0.id == newID })
        else { return }

        for rowIndex in state.song.patterns[copyIndex].rows.indices {
            for channel in state.song.patterns[copyIndex].rows[rowIndex].cells.indices {
                let delta = channel < semitones.count ? semitones[channel] : 0
                guard delta != 0,
                      let note = state.song.patterns[copyIndex].rows[rowIndex].cells[channel].note,
                      let transposed = transposedNote(note, by: delta)
                else { continue }
                state.song.patterns[copyIndex].rows[rowIndex].cells[channel].note = transposed
                state.song.patterns[copyIndex].rows[rowIndex].cells[channel].amigaPeriod = nil
            }
        }

        // Follow the copy, inserted directly behind the source order.
        state.cursor.order = min(state.cursor.order + 1, state.song.orders.count - 1)
        state.cursor.row = 0
        state.selectedOrders = nil
    }

    /// The instrument an edit gives a cell that names none: the selected
    /// one, unless the cell's voice cannot play it.
    private static func entryInstrument(for current: PatternCell, state: PaulincheAppState) -> Int? {
        if let instrument = current.instrument { return instrument }
        guard state.acceptsInstrument(state.selectedInstrument, onChannel: state.cursor.channel) else { return nil }
        return state.selectedInstrument
    }

    private static func changeCurrentCellInstrument(by delta: Int, state: inout PaulincheAppState) {
        guard delta != 0 else { return }
        let current = state.cell() ?? PatternCell()
        let maxInstrument = state.song.instruments.isEmpty ? 63 : state.song.instruments.count - 1
        let source = current.instrument ?? state.selectedInstrument ?? 0
        var nextInstrument = min(maxInstrument, max(0, source + delta))
        // In a SID song the step skips instruments the voice cannot play.
        let direction = delta < 0 ? -1 : 1
        while !state.acceptsInstrument(nextInstrument, onChannel: state.cursor.channel) {
            nextInstrument += direction
            guard (0...maxInstrument).contains(nextInstrument) else { return }
        }
        state.setCell(PatternCell(
            note: current.note,
            instrument: nextInstrument,
            volume: current.volume,
            effect: current.effect
        ))
        if state.song.instruments.indices.contains(nextInstrument) {
            state.selectedInstrument = nextInstrument
        }
    }

    private static func changeCurrentCellVolume(by delta: Int, state: inout PaulincheAppState) {
        guard delta != 0 else { return }
        let current = state.cell() ?? PatternCell()
        let nextVolume = UInt8(min(64, max(0, Int(current.volume ?? 64) + delta)))
        state.setCell(PatternCell(
            note: current.note,
            instrument: entryInstrument(for: current, state: state),
            volume: nextVolume,
            effect: current.effect
        ))
    }

    private static func changeCurrentCellEffectCommand(by delta: Int, state: inout PaulincheAppState) {
        guard delta != 0 else { return }
        let commands = EffectCommand.editableCodes
        let current = state.cell() ?? PatternCell()
        let currentCode = current.effect?.code.uppercased() ?? "0"
        let currentIndex = commands.firstIndex(of: currentCode) ?? 0
        let nextIndex = min(commands.count - 1, max(0, currentIndex + delta))
        let nextEffect = EffectCommand(code: commands[nextIndex], argument: current.effect?.argument ?? 0)
        state.setCell(PatternCell(
            note: current.note,
            instrument: entryInstrument(for: current, state: state),
            volume: current.volume,
            effect: nextEffect
        ))
    }

    private static func changeCurrentCellEffectArgument(by delta: Int, state: inout PaulincheAppState) {
        guard delta != 0 else { return }
        let current = state.cell() ?? PatternCell()
        let currentArgument = Int(current.effect?.argument ?? 0)
        let nextArgument = UInt8(min(255, max(0, currentArgument + delta)))
        let nextEffect = EffectCommand(code: current.effect?.code ?? "0", argument: nextArgument)
        state.setCell(PatternCell(
            note: current.note,
            instrument: entryInstrument(for: current, state: state),
            volume: current.volume,
            effect: nextEffect
        ))
    }

    private static func setCurrentCellSampleOffsetEffect(frame: Int, state: inout PaulincheAppState) {
        let current = state.cell() ?? PatternCell()
        state.setCell(PatternCell(
            note: current.note,
            instrument: current.instrument,
            volume: current.volume,
            effect: EffectCommand.sampleOffset(frame: frame),
            amigaPeriod: current.amigaPeriod
        ))
        state.cursor.field = .effectCommand
        state.selectedPatternEvents = nil
    }

    /// Sets the cursor's focused field to an absolute value (keyboard digit entry).
    /// Notes are entered via `insertNote`, so the note field is a no-op here.
    private static func setFocusedFieldValue(_ value: Int, state: inout PaulincheAppState) {
        var cell = state.cell() ?? PatternCell()
        switch state.cursor.field {
            case .note:
                return
            case .instrument:
                let maximumVisibleInstrument = state.song.instruments.isEmpty ? 64 : state.song.instruments.count
                let visibleInstrument = min(maximumVisibleInstrument, max(0, value))
                cell.instrument = visibleInstrument > 0 ? visibleInstrument - 1 : nil
                if let instrument = cell.instrument,
                   state.song.instruments.indices.contains(instrument)
                {
                    state.selectedInstrument = instrument
                }
            case .volume:
                cell.volume = UInt8(min(64, max(0, value)))
            case .effectCommand:
                let commands = EffectCommand.editableCodes
                let index = min(commands.count - 1, max(0, value))
                cell.effect = EffectCommand(code: commands[index], argument: cell.effect?.argument ?? 0)
            case .effectArgument:
                let argument = UInt8(min(255, max(0, value)))
                cell.effect = EffectCommand(code: cell.effect?.code ?? "0", argument: argument)
        }
        state.setCell(cell)
    }
}
