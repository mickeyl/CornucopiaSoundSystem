import Foundation
import AppKit
import CornucopiaCore
import Observation
import PaulincheCore
import PaulincheControl
import PaulincheEngine
import PaulincheIO
import UniformTypeIdentifiers

enum TrackerFocusArea: String, Sendable {
    case library
    case pattern
    case arrangement
    case instruments

    static let keyboardOrder: [TrackerFocusArea] = [
        .library,
        .arrangement,
        .instruments,
        .pattern,
    ]
}

private extension WavetableFrameShape {
    var editorStatusName: String {
        switch self {
            case .sine: "sine"
            case .triangle: "triangle"
            case .saw: "saw"
            case .square: "square"
            case .noise: "noise"
            case .silence: "silent"
        }
    }
}

private extension WavetableFrameTransform {
    var editorStatusName: String {
        switch self {
            case .normalize: "normalization"
            case .removeDC: "DC removal"
            case .smooth: "smoothing"
            case .invert: "inversion"
            case .reverse: "reversal"
        }
    }
}

enum TrackerCursorDirection: Sendable {
    case up
    case down
    case left
    case right
}

enum TrackerCursorBoundary: Sendable {
    case start
    case end
}

/// What the focus-routed Cut/Copy/Paste verbs carry. Paste is type-aware: each
/// focused area only accepts the clipboard kinds it understands.
enum EditClipboard: Sendable {
    case cell(PatternCell)
    case eventBlock(PatternEventBlock)
    case instruments([Instrument])
    case orders([OrderEntry])
}

struct MIDIInputCaptureState: Identifiable, Equatable {
    let id: UUID
    var title: String
    var prompt: String
    var maximumAcceptedEventCount: Int
    var acceptedEventCount: Int = 0
    var capturedValue: String?
    var surfaceSceneID: ControlSurfaceSceneID

    var isComplete: Bool { acceptedEventCount >= maximumAcceptedEventCount }

    var captureFeedback: String? {
        guard let capturedValue else { return nil }
        guard maximumAcceptedEventCount > 1 else { return capturedValue }
        return "\(capturedValue) (\(acceptedEventCount)/\(maximumAcceptedEventCount))"
    }

    var surfaceOverlay: SurfaceInputCaptureOverlay {
        SurfaceInputCaptureOverlay(title: title, prompt: prompt, capturedValue: captureFeedback)
    }
}

struct PendingPatternCompositionConflict: Identifiable, Sendable {
    let id = UUID()
    var plan: PatternCompositionPlan
    var volumeConflictCount: Int
    var effectConflictCount: Int
}

enum TargetLabAssistantPage: String, CaseIterable, Sendable {
    case check
    case findings
    case compile
    case export

    var title: String {
        switch self {
            case .check: "Check"
            case .findings: "Findings"
            case .compile: "Compile"
            case .export: "Export"
        }
    }
}

private enum UnsavedCloseDecision {
    case save
    case discard
    case cancel
}

private enum ProjectResetIntent: Equatable {
    case close
    case closeForSIDSoundImport
    case newProject
    case newSIDProject
    case synthDemoSong
    case percussiveChipDemoSong
    case hybridWavetableDemoSong
    case demoProject(BundledDemoProject)
    case importedSIDSounds(tune: String, arrangement: Bool = false)

    var promptVerb: String {
        switch self {
            case .close, .closeForSIDSoundImport: "Close"
            case .newProject, .newSIDProject: "Create New"
            case .synthDemoSong: "Generate Demo"
            case .percussiveChipDemoSong: "Generate Demo"
            case .hybridWavetableDemoSong: "Generate Demo"
            case .demoProject: String(localized: "Open Demo", table: "DemoProjects", bundle: .module)
            case .importedSIDSounds: "Replace"
        }
    }

    var promptAction: String {
        switch self {
            case .close, .closeForSIDSoundImport: "closing"
            case .newProject, .newSIDProject: "creating a new project"
            case .synthDemoSong: "generating the synth engine demo song"
            case .percussiveChipDemoSong: "generating the percussive chip demo song"
            case .hybridWavetableDemoSong: "generating the hybrid wavetable demo song"
            case let .demoProject(demo): String(localized: "opening the \(demo.rawValue) demo project", table: "DemoProjects", bundle: .module)
            case .importedSIDSounds(_, true): SIDStrings.text("importing the SID arrangement")
            case let .importedSIDSounds(tune, false): "importing the sounds of \(tune)"
        }
    }

    var saveButtonTitle: String {
        switch self {
            case .importedSIDSounds(_, true): SIDStrings.text("Save & Import")
            case .closeForSIDSoundImport: SIDStrings.text("Save & Close")
            default: "Save & \(promptVerb)"
        }
    }

    var discardButtonTitle: String {
        switch self {
            case .importedSIDSounds(_, true): SIDStrings.text("Import Without Saving")
            case .closeForSIDSoundImport: SIDStrings.text("Close Without Saving")
            default: "\(promptVerb) Without Saving"
        }
    }

    var cancelButtonTitle: String {
        switch self {
            case .closeForSIDSoundImport, .importedSIDSounds(_, true): SIDStrings.text("Cancel")
            default: "Cancel"
        }
    }

    var alertMessageText: String {
        switch self {
            case .importedSIDSounds(_, true): SIDStrings.text("Replace the current song with the recorded arrangement?")
            case .closeForSIDSoundImport: SIDStrings.text("Close the current song to import sounds from a SID file?")
            default: "\(promptVerb) \(visibleProjectTypeName)?"
        }
    }

    var alertInformativeText: String {
        switch self {
            case .closeForSIDSoundImport, .importedSIDSounds(_, true):
                SIDStrings.text("The current song has unsaved edits. Save before closing it, continue without saving, or cancel.")
            default:
                "The current song has unsaved edits. Save before \(promptAction), continue without saving, or cancel."
        }
    }

    var cancelledStatus: String {
        switch self {
            case .close: "Close cancelled"
            case .closeForSIDSoundImport: SIDStrings.text("Sound import cancelled")
            case .newProject, .newSIDProject: "New project cancelled"
            case .synthDemoSong: "Demo song generation cancelled"
            case .percussiveChipDemoSong: "Demo song generation cancelled"
            case .hybridWavetableDemoSong: "Demo song generation cancelled"
            case .demoProject: String(localized: "Demo project opening cancelled", table: "DemoProjects", bundle: .module)
            case .importedSIDSounds(_, true): SIDStrings.text("Song import cancelled")
            case .importedSIDSounds(_, false): SIDStrings.text("Sound import cancelled")
        }
    }

    var completedStatus: String {
        switch self {
            case .close: FileMenuStrings.text("Closed song")
            case .closeForSIDSoundImport, .newSIDProject: SIDStrings.text("Created new C64 song")
            case .newProject: FileMenuStrings.text("Created new AMIGA song")
            case .synthDemoSong: "Generated OCS-compatible synth engine demo song"
            case .percussiveChipDemoSong: "Generated OCS-compatible percussive chip demo song"
            case .hybridWavetableDemoSong: "Generated OCS-compatible hybrid wavetable demo song"
            case let .demoProject(demo): String(localized: "Opened \(demo.rawValue) demo project", table: "DemoProjects", bundle: .module)
            case let .importedSIDSounds(tune, true): SIDStrings.text("Opened the recorded arrangement of \(tune)")
            case let .importedSIDSounds(tune, false): SIDStrings.text("Imported the sounds of \(tune)")
        }
    }
}

enum WavetableModulationBlock: Equatable, Sendable {
    case pwm
    case vibrato
    case frameScan
    case filterBank
    case ringMod
    case timbreSweep
    case tremolo
    case amplitudeEnvelope
    case pitchEnvelope

    var title: String {
        switch self {
            case .pwm:
                "PWM"
            case .vibrato:
                "Vibrato"
            case .frameScan:
                "Frame Scan"
            case .filterBank:
                "Filter Bank"
            case .ringMod:
                "Ring Mod"
            case .timbreSweep:
                "Timbre Sweep"
            case .tremolo:
                "Tremolo"
            case .amplitudeEnvelope:
                "Amplitude"
            case .pitchEnvelope:
                "Pitch"
        }
    }

    var requiresFrameRegenerationOnInit: Bool {
        switch self {
            case .pwm, .frameScan, .filterBank, .ringMod, .timbreSweep:
                true
            case .vibrato, .tremolo, .amplitudeEnvelope, .pitchEnvelope:
                false
        }
    }

    var requiresFrameRegenerationOnRandomize: Bool {
        requiresFrameRegenerationOnInit
    }
}

@MainActor
@Observable
final class PaulincheAppModel {
    private let logger = Cornucopia.Core.Logger(subsystem: "Paulinche", category: "PaulincheAppModel")

    // `state` is a facade over per-field storage so SwiftUI observation stays
    // granular: the playhead mutates `cursor` many times per second during
    // playback, and a monolithic stored `state` would invalidate every view,
    // menu, and the window title on each row advance. The setter only assigns
    // fields whose value actually changed, because @Observable publishes on
    // assignment, not on difference.
    var state: PaulincheAppState {
        get {
            PaulincheAppState(
                song: stateSong,
                cursor: stateCursor,
                playback: statePlayback,
                selectedInstrument: stateSelectedInstrument,
                selectedPatternColumn: stateSelectedPatternColumn,
                selectedPatternEvents: stateSelectedPatternEvents,
                selectedOrders: stateSelectedOrders,
                stepSize: stateStepSize
            )
        }
        set {
            guard !isImportingModule else { return }
            PaulinchePerformanceDiagnostics.measureAndReport("StateSetter", thresholdMs: 4) {
                var changed = false
                var referencePositionChanged = false
                if stateSong != newValue.song {
                    stateSong = newValue.song
                    changed = true
                    referencePositionChanged = true
                }
                if stateCursor != newValue.cursor {
                    referencePositionChanged = referencePositionChanged
                        || stateCursor.order != newValue.cursor.order || stateCursor.row != newValue.cursor.row
                    stateCursor = newValue.cursor
                    if cursorOrder != newValue.cursor.order { cursorOrder = newValue.cursor.order }
                    changed = true
                }
                if statePlayback != newValue.playback { statePlayback = newValue.playback; changed = true }
                if stateSelectedInstrument != newValue.selectedInstrument { stateSelectedInstrument = newValue.selectedInstrument; changed = true }
                if stateSelectedPatternColumn != newValue.selectedPatternColumn { stateSelectedPatternColumn = newValue.selectedPatternColumn; changed = true }
                if stateSelectedPatternEvents != newValue.selectedPatternEvents { stateSelectedPatternEvents = newValue.selectedPatternEvents; changed = true }
                if stateSelectedOrders != newValue.selectedOrders { stateSelectedOrders = newValue.selectedOrders; changed = true }
                if stateStepSize != newValue.stepSize { stateStepSize = newValue.stepSize; changed = true }
                if changed {
                    refreshMenuProjection()
                    if referencePositionChanged, referenceVideo.attachment != nil,
                       (!playbackEngine.isTransportActive || playbackEngine.isPaused), !isStartingPlayback {
                        synchronizeReferenceVideoPreview()
                    }
                }
            }
        }
    }
    let referenceVideo = ReferenceVideoController()
    @ObservationIgnored private var songRevision: UInt64 = 0
    private var stateSong: PaulincheSong {
        didSet {
            songRevision &+= 1
            referenceVideo.invalidateTimeline()
        }
    }
    private var stateCursor: TrackerCursor
    /// Row-insensitive mirror of `state.cursor.order` for views that only track
    /// the arrangement position (order tiles); republished only when the order
    /// itself changes, not on every playhead row advance.
    private(set) var cursorOrder: Int

    // Granular read access for view bodies. Views must never READ through
    // `state` — its getter composes all backing fields, which registers
    // observation on every field (including the playhead cursor) and defeats
    // the per-field granularity. Writes still go through `state`; these are
    // get-only, so the compiler rejects accidental mutation through them.
    var song: PaulincheSong { stateSong }
    var cursor: TrackerCursor { stateCursor }
    var playback: PlaybackState { statePlayback }
    var selectedInstrument: Int? { stateSelectedInstrument }
    var selectedPatternColumn: PatternColumnSelection? { stateSelectedPatternColumn }
    var selectedPatternEvents: PatternEventSelection? { stateSelectedPatternEvents }
    var selectedOrders: OrderRangeSelection? { stateSelectedOrders }
    var stepSize: Int { stateStepSize }
    var currentPatternIndex: Int? {
        guard stateSong.orders.indices.contains(cursorOrder) else { return nil }
        let patternID = stateSong.orders[cursorOrder].patternID
        return stateSong.patterns.firstIndex { $0.id == patternID }
    }
    private var statePlayback: PlaybackState
    private var stateSelectedInstrument: Int?
    private var stateSelectedPatternColumn: PatternColumnSelection?
    private var stateSelectedPatternEvents: PatternEventSelection?
    private var stateSelectedOrders: OrderRangeSelection?
    private var stateStepSize: Int
    var surfaceFrame: ControlSurfaceFrame
    var statusMessage: String
    var isStartingPlayback: Bool
    var isCountingIn: Bool
    var isPatternGatePreviewPlaying = false
    var isShowingAbout: Bool
    var isShowingSampleImportAssistant: Bool
    var isShowingTargetLabReport: Bool
    var isShowingReplaceSongConfirmation: Bool
    var targetLabReport: TargetLabReport?
    var sidTargetReport: SIDTargetReport?
    var targetLabPackage: CompiledOCSPackage?
    var targetLabAutoFixes: [CompiledOCSAutoFix]
    var targetLabCompilationResult: TargetLabCompilationResult?
    var targetLabProfileID: String
    var targetLabAssistantPage: TargetLabAssistantPage
    var targetLabDisplayMode: OCSDisplayMode
    var lastOCSTestProjectURL: URL?
    var isInstrumentEditorVisible: Bool
    /// Which scene the tracker source projects to the hardware: the pattern grid
    /// (`.pattern`) or the arrangement (`.song`). The instrument editor is a
    /// separate, higher-priority view driven by `isInstrumentEditorVisible`.
    @ObservationIgnored private var surfaceMode: SurfaceSceneMode = .pattern
    /// PAGE LEFT/RIGHT select a stable sound-design page while the wavetable
    /// editor owns the hardware. It intentionally does not alter the project.
    @ObservationIgnored private var instrumentSequenceStep = 0
    @ObservationIgnored private var wavetableHardwarePage: SurfaceWavetableEditorPage = .source
    /// SETUP shows the ABOUT identity artwork on the hardware; the projection
    /// re-presents it each refresh until the user leaves via SETUP/PATTERN/SCENE.
    /// Independent of the macOS About dialog (`isShowingAbout`).
    @ObservationIgnored private var isShowingSurfaceAbout = false
    /// Scene the surface last actually received; equal scenes skip the DSL
    /// render entirely (the bridge deliberately over-observes via the state
    /// facade, so this gate keeps surface-irrelevant changes free).
    @ObservationIgnored private var lastRenderedScene: SurfaceScene?
    /// The observation bridge: `@Observable` state drives the projection like
    /// SwiftUI drives a view body. See OBSERVATION_BRIDGE_PLAN.md.
    @ObservationIgnored private var projectionScheduler: SurfaceProjectionScheduler?
    @ObservationIgnored private var instrumentEditorFocusObserver: NSObjectProtocol?
    var instrumentEditorOpenRequestID: UUID?
    var pendingSongOpen: PendingSongOpen?
    private(set) var importingModuleFileName: String?
    /// The SID file being recorded in the emulator for its sounds.
    var importingSIDSoundsFileName: String?
    var isImportingSIDSounds: Bool { importingSIDSoundsFileName != nil }
    /// The tune the sound lab shows; it stays until another is recorded.
    var sidSoundLab: SIDSoundLabSession?
    var sidSoundLabOpenRequestID: UUID?
    /// Why the lab's last recording, command or play did nothing, for the
    /// lab to show: the status line is in another window.
    var sidSoundLabFailure: String?
    var isImportingModule: Bool { importingModuleFileName != nil }
    var isShowingWhatsNew = false
    @ObservationIgnored private var moduleImportRequest: UUID?
    @ObservationIgnored private(set) var moduleImportTask: Task<Void, Never>?
    // Injected in lifecycle tests so conversion completion can be controlled.
    @ObservationIgnored var tfmxSongLoader: @Sendable (URL) async throws -> PaulincheSong = { url in
        try await ModuleImportWorker.load { try TFMXImporter.importSong(from: url) }
    }
    @ObservationIgnored var hippelSongLoader: @Sendable (URL) async throws -> PaulincheSong = { url in
        try await ModuleImportWorker.load { try HippelImporter.importSong(from: url) }
    }
    var pendingSliceEditorAudioLoad: PendingSliceEditorAudioLoad?
    var recentSongs: [RecentSongItem]
    var loadedSongFormatLabel: String
    var channelLevelBins: [UInt8]
    var channelPeakBins: [UInt8]
    var controlSurfaceConnectionState: ControlSurfaceConnectionState
    /// Per-surface states when a composite port drives several controllers;
    /// nil in single-surface operation so the badge keeps its one-device form.
    var controlSurfaceFleet: CompositeControlSurfacePort.FleetState?
    /// Provenance of the most recent hardware event, for diagnostics and the
    /// per-surface input pairing rules of dual operation.
    var lastControlSurfaceEventSource: SurfaceID?
    var lastSurfaceInputSummary: String
    var lastMIDIInputSummary: String
    /// Increments on every MIDI-sourced event (key, pressure, CC, pitch bend, ribbon) so a
    /// view can flash an activity LED with `.onChange(of:)` without diffing event payloads.
    var midiActivityTick: Int
    /// Which part of the app the most recent MIDI activity was routed to, so a future
    /// per-panel MIDI icon can highlight only the panel that currently owns input focus.
    var midiActivityFocus: ControlSurfaceSceneID
    /// Momentary, app-owned capture state mirrored into the SwiftUI and hardware scenes.
    var midiInputCapture: MIDIInputCaptureState?
    @ObservationIgnored let instrumentPreviewState = InstrumentPreviewState()
    /// The sound lab's own, so that a preview elsewhere cannot take the
    /// playhead of a lab sound that is still heard, nor the lab theirs.
    @ObservationIgnored let sidSoundLabPreviewState = InstrumentPreviewState()
    @ObservationIgnored let sidInstrumentPreviews = SIDInstrumentPreviewStore()
    @ObservationIgnored let instrumentLibraryPreviewState = InstrumentPreviewState()
    /// Drives the mix/resample sheet when one instrument is dropped onto another.
    var pendingInstrumentMix: PendingInstrumentMix?
    /// Drives the AU effect chain sheet opened from the sample instrument editor.
    var pendingEffectChainBake: PendingEffectChainBake?
    /// Drives the compact custom Vibrato/Tremolo recipe editor opened from a
    /// note cell. Presets bypass this and execute the same recipe command directly.
    var pendingPatternModulationEditor: PatternModulationEditorModel? = nil
    /// Drives the visual step editor for a custom rhythmic gate recipe.
    var pendingPatternGateEditor: PatternGateEditorModel? = nil
    /// Drives the pattern-local, non-destructive note delay recipe editor.
    var pendingPatternDelayEditor: PatternDelayEditorModel? = nil
    /// Drives the undo-safe confirmation shown before a composition recipe
    /// overwrites existing volume or effect data.
    var pendingPatternCompositionConflict: PendingPatternCompositionConflict? = nil
    /// Drives the AU instrument import sheet opened from the Import menu.
    /// Non-nil while the AU Studio window is open. Keybed and pad events
    /// route to it (see `handleAUStudioControlEvent`) for as long as it lives.
    var auStudio: AUStudioModel?
    /// User library of saved AU chains, shared by the AU Studio and the
    /// effect-chain bake sheet. The store is itself observable.
    @ObservationIgnored let auChainPresetStore = AUChainPresetStore()
    /// Source instrument of an in-progress row drag. Set at drag-start, read on drop —
    /// the drop payload itself doesn't survive the AppKit-drag → SwiftUI-drop boundary.
    @ObservationIgnored var draggingInstrumentID: UUID?
    private var isLeftSidebarVisibleStorage: Bool
    private var isRightSidebarVisibleStorage: Bool
    var focusedTrackerArea: TrackerFocusArea {
        didSet { refreshMenuProjection() }
    }
    var instrumentLibraryViewMode: InstrumentLibraryViewMode {
        didSet { refreshMenuProjection() }
    }
    var instrumentLibraryRootURLs: [URL]
    var instrumentLibraryRootEntries: [InstrumentLibraryRootEntry]
    var instrumentLibraryEntries: [InstrumentLibraryEntry]
    var selectedInstrumentLibraryRootID: String?
    var selectedInstrumentLibraryEntryID: String?
    var instrumentLibrarySearchText: String
    var isScanningInstrumentLibrary: Bool
    var instrumentLibrarySkippedCount: Int
    var editOctave: Int = SurfaceUIState.defaultNoteInputOctave
    var copiedWavetableSynthProgram: WavetableSynthProgram?
    var editClipboard: EditClipboard? {
        didSet { refreshMenuProjection() }
    }
    private var arrangementKeyboardColumnCount: Int
    private var meterHoldSecondsStorage: Double
    private var meterFallSecondsStorage: Double
    private var phosphorPersistenceSecondsStorage: Double
    private var controlSurfaceMeterStyleStorage: ControlSurfaceMeterStyle
    private var flashInstrumentButtonsDuringPlaybackStorage: Bool
    private var stereoSeparationStorage: Double
    private var masterGainStorage: Double
    private var wavetableHeadroomStorage: Double
    private var patternChannelSeparationStyleStorage: PatternChannelSeparationStyle
    private var showPatternGhostFlagsStorage: Bool
    private var patternWaveformLaneDisplayModeStorage: PatternWaveformLaneDisplayMode
    private var patternPageStepStorage: Int
    private var stepEditOverwritesExistingCellsStorage: Bool
    private var snapLoopDragToZeroCrossingsStorage: Bool
    private var isFixedVelocityEnabledStorage: Bool
    private var auditionVoiceModeStorage: AuditionVoiceMode
    private var performancePadModeStorage: PerformancePadMode
    @ObservationIgnored private var chordRecordingContext = ChordRecordingContext()
    @ObservationIgnored private var rowPreviewNoteOffTask: Task<Void, Never>?
    @ObservationIgnored private var lastPushedArpeggioTickSeconds: Double?
    @ObservationIgnored private var heldPerformancePads: [Int: PerformancePadTarget] = [:]
    @ObservationIgnored private var auStudioHeldPads: [Int: Note] = [:]
    @ObservationIgnored private var performancePadActivityVelocities: [Int: UInt8] = [:]
    @ObservationIgnored private var performancePadActivityGenerations: [Int: UInt64] = [:]
    @ObservationIgnored private var performancePadActivityTasks: [Int: Task<Void, Never>] = [:]
    @ObservationIgnored private var performancePadModeAnnouncement: String? = nil
    @ObservationIgnored private var performancePadModeAnnouncementTask: Task<Void, Never>? = nil
    @ObservationIgnored private var midiInputCaptureHandler: ((ControlSurfaceEvent) -> String?)?
    private var autosaveEnabledStorage: Bool
    private var autoloadEnabledStorage: Bool
    private var currentProjectURL: URL?
    @ObservationIgnored private var projectWorkspaceStateSaveTask: Task<Void, Never>? = nil
    @ObservationIgnored private var lastWorkspaceProjectURL: URL? = nil
    @ObservationIgnored private var lastPersistedProjectWorkspaceState: ProjectWorkspaceState? = nil
    @ObservationIgnored private var trackedProjectWorkspaceState: ProjectWorkspaceState? = nil
    var isDocumentEdited: Bool {
        stateSong != cleanSongBaseline
    }
    var windowTitle: String {
        PaulinchePerformanceDiagnostics.measure("Model.windowTitle") {
            let editedSuffix = isDocumentEdited ? " (Edited)" : ""
            return "\(visibleApplicationName) – \(stateSong.windowTitleSummary(formatLabel: loadedSongFormatLabel))\(editedSuffix)"
        }
    }
    var meterHoldSeconds: Double {
        get {
            meterHoldSecondsStorage
        }
        set {
            let clampedValue = Self.clampedMeterHoldSeconds(newValue)
            guard meterHoldSecondsStorage != clampedValue else { return }
            meterHoldSecondsStorage = clampedValue
            UserDefaults.standard.set(clampedValue, forKey: meterHoldSecondsKey)
            if playbackEngine.isPlaying {
                startPlaybackPositionUpdates()
            }
        }
    }
    var meterFallSeconds: Double {
        get {
            meterFallSecondsStorage
        }
        set {
            let clampedValue = AudioMeterBallistics.clampedLevelFallSeconds(newValue)
            guard meterFallSecondsStorage != clampedValue else { return }
            meterFallSecondsStorage = clampedValue
            UserDefaults.standard.set(clampedValue, forKey: meterFallSecondsKey)
            if playbackEngine.isPlaying {
                startPlaybackPositionUpdates()
            }
        }
    }
    var phosphorPersistenceSeconds: Double {
        get {
            phosphorPersistenceSecondsStorage
        }
        set {
            let clampedValue = Self.clampedPhosphorPersistenceSeconds(newValue)
            guard phosphorPersistenceSecondsStorage != clampedValue else { return }
            phosphorPersistenceSecondsStorage = clampedValue
            UserDefaults.standard.set(clampedValue, forKey: phosphorPersistenceSecondsKey)
        }
    }
    var controlSurfaceMeterStyle: ControlSurfaceMeterStyle {
        get {
            controlSurfaceMeterStyleStorage
        }
        set {
            guard controlSurfaceMeterStyleStorage != newValue else { return }
            controlSurfaceMeterStyleStorage = newValue
            UserDefaults.standard.set(newValue.rawValue, forKey: controlSurfaceMeterStyleKey)
            publishControlSurfaceMeters()
        }
    }
    var flashInstrumentButtonsDuringPlayback: Bool {
        get {
            flashInstrumentButtonsDuringPlaybackStorage
        }
        set {
            guard flashInstrumentButtonsDuringPlaybackStorage != newValue else { return }
            flashInstrumentButtonsDuringPlaybackStorage = newValue
            UserDefaults.standard.set(newValue, forKey: flashInstrumentButtonsDuringPlaybackKey)
            publishControlSurfaceLightGuide(controlSurfaceActiveTones)
        }
    }
    var stereoSeparation: Double {
        get {
            stereoSeparationStorage
        }
        set {
            let clampedValue = Self.clampedStereoSeparation(newValue)
            guard stereoSeparationStorage != clampedValue else { return }
            stereoSeparationStorage = clampedValue
            UserDefaults.standard.set(clampedValue, forKey: stereoSeparationKey)
            playbackEngine.setStereoSeparation(clampedValue)
            patternGatePreviewEngine.setStereoSeparation(clampedValue)
        }
    }
    var masterGain: Double {
        get {
            masterGainStorage
        }
        set {
            let clampedValue = RealtimePlaybackEngine.clampedMasterGain(newValue)
            guard masterGainStorage != clampedValue else { return }
            masterGainStorage = clampedValue
            UserDefaults.standard.set(clampedValue, forKey: masterGainKey)
            playbackEngine.setMasterGain(clampedValue)
            patternGatePreviewEngine.setMasterGain(clampedValue)
            auditionEngine.setMasterGain(clampedValue)
            sidAuditionEngine.setMasterGain(clampedValue)
            performancePadAuditionEngine.setMasterGain(clampedValue)
            instrumentPreviewEngine.setMasterGain(clampedValue)
            instrumentLibraryPreviewEngine.setMasterGain(clampedValue)
            sidSoundLabEngine.setMasterGain(clampedValue)
        }
    }
    var wavetableHeadroom: Double {
        get {
            wavetableHeadroomStorage
        }
        set {
            let clampedValue = WavetableInstrument.clampedOscillatorHeadroom(newValue)
            guard wavetableHeadroomStorage != clampedValue else { return }
            wavetableHeadroomStorage = clampedValue
            UserDefaults.standard.set(clampedValue, forKey: wavetableHeadroomKey)
            playbackEngine.setWavetableHeadroom(clampedValue)
            patternGatePreviewEngine.setWavetableHeadroom(clampedValue)
        }
    }
    var patternChannelSeparationStyle: PatternChannelSeparationStyle {
        get {
            patternChannelSeparationStyleStorage
        }
        set {
            guard patternChannelSeparationStyleStorage != newValue else { return }
            patternChannelSeparationStyleStorage = newValue
            UserDefaults.standard.set(newValue.rawValue, forKey: patternChannelSeparationStyleKey)
        }
    }
    var showPatternGhostFlags: Bool {
        get {
            showPatternGhostFlagsStorage
        }
        set {
            guard showPatternGhostFlagsStorage != newValue else { return }
            showPatternGhostFlagsStorage = newValue
            UserDefaults.standard.set(newValue, forKey: showPatternGhostFlagsKey)
        }
    }
    var patternWaveformLaneDisplayMode: PatternWaveformLaneDisplayMode {
        get {
            patternWaveformLaneDisplayModeStorage
        }
        set {
            guard patternWaveformLaneDisplayModeStorage != newValue else { return }
            patternWaveformLaneDisplayModeStorage = newValue
            UserDefaults.standard.set(newValue.rawValue, forKey: patternWaveformLaneDisplayModeKey)
        }
    }
    var patternPageStep: Int {
        get {
            patternPageStepStorage
        }
        set {
            let clampedValue = Self.clampedPatternPageStep(newValue)
            guard patternPageStepStorage != clampedValue else { return }
            patternPageStepStorage = clampedValue
            UserDefaults.standard.set(clampedValue, forKey: patternPageStepKey)
        }
    }
    var stepEditOverwritesExistingCells: Bool {
        get {
            stepEditOverwritesExistingCellsStorage
        }
        set {
            guard stepEditOverwritesExistingCellsStorage != newValue else { return }
            stepEditOverwritesExistingCellsStorage = newValue
            UserDefaults.standard.set(newValue, forKey: stepEditOverwritesExistingCellsKey)
        }
    }
    var snapLoopDragToZeroCrossings: Bool {
        get {
            snapLoopDragToZeroCrossingsStorage
        }
        set {
            guard snapLoopDragToZeroCrossingsStorage != newValue else { return }
            snapLoopDragToZeroCrossingsStorage = newValue
            UserDefaults.standard.set(newValue, forKey: snapLoopDragToZeroCrossingsKey)
        }
    }
    var autosaveEnabled: Bool {
        get {
            autosaveEnabledStorage
        }
        set {
            guard autosaveEnabledStorage != newValue else { return }
            autosaveEnabledStorage = newValue
            UserDefaults.standard.set(newValue, forKey: autosaveEnabledKey)
        }
    }
    var autoloadEnabled: Bool {
        get {
            autoloadEnabledStorage
        }
        set {
            guard autoloadEnabledStorage != newValue else { return }
            autoloadEnabledStorage = newValue
            UserDefaults.standard.set(newValue, forKey: autoloadEnabledKey)
        }
    }
    var isLeftSidebarVisible: Bool {
        get {
            isLeftSidebarVisibleStorage
        }
        set {
            guard isLeftSidebarVisibleStorage != newValue else { return }
            isLeftSidebarVisibleStorage = newValue
            UserDefaults.standard.set(newValue, forKey: leftSidebarVisibleKey)
        }
    }
    var isRightSidebarVisible: Bool {
        get {
            isRightSidebarVisibleStorage
        }
        set {
            guard isRightSidebarVisibleStorage != newValue else { return }
            isRightSidebarVisibleStorage = newValue
            UserDefaults.standard.set(newValue, forKey: rightSidebarVisibleKey)
        }
    }

    private let router = ControlInputRouter()
    // All persistent audio clients share one AVAudioEngine (one IOProc, one
    // device clock, one configuration-change recovery path); each hangs on the
    // host's mixer as its own source node and renders silence when idle.
    private let audioHost: AudioEngineHost
    let audioOutput: AudioOutputController
    private let playbackEngine: RealtimePlaybackEngine
    private let patternGatePreviewEngine: RealtimePlaybackEngine
    /// Kept separate from keybed audition so MASCHINE PAD MODE and KONTROL
    /// KEY MODE remain genuinely independent, including while both are held.
    private let performancePadAuditionEngine: InstrumentAuditionEngine
    private let auditionEngine: InstrumentAuditionEngine
    private let sidAuditionEngine: SIDAuditionEngine
    private let instrumentPreviewEngine: InstrumentAuditionEngine
    private let instrumentLibraryPreviewEngine: InstrumentAuditionEngine
    /// Plays the sound lab's renders at the level a SID song plays at. The
    /// instrument preview plays a sample at a tracker channel's quarter of
    /// the bus, which would set a recording far below its own song.
    private let sidSoundLabEngine: InstrumentAuditionEngine
    private var sidSoundLabPlayheadTask: Task<Void, Never>?
    private var controlSurface: PaulincheControlSurfacePort?
    private var controlSurfaceConnectionTask: Task<Void, Never>?
    private var controlSurfaceFleetTask: Task<Void, Never>?
    private var playbackPositionTask: Task<Void, Never>?
    @ObservationIgnored private var controlSurfaceActiveTones: [RealtimePlaybackTone]?
    private var patternPreviewStopTask: Task<Void, Never>?
    @ObservationIgnored private var playbackStartTask: Task<Void, Never>?
    private var instrumentPreviewTask: Task<Void, Never>?
    private var instrumentPreviewStopTask: Task<Void, Never>?
    private var isSIDInstrumentPreviewHeld = false
    private var instrumentLibraryScanTask: Task<Void, Never>?
    private var hybridDemoGenerationTask: Task<Void, Never>?
    private var instrumentLibraryPreviewTask: Task<Void, Never>?
    private var instrumentLibraryPreviewStopTask: Task<Void, Never>?
    private var instrumentLibraryNoteOffTasks: [Int: Task<Void, Never>] = [:]
    private var patternAuditionNoteOffTasks: [Int: Task<Void, Never>] = [:]
    private var instrumentShortcutAuditionNote: Note?
    private var instrumentShortcutAuditionTask: Task<Void, Never>?
    private var instrumentLibraryInstrumentCache: [String: Instrument] = [:]
    @ObservationIgnored private var patternWaveformLaneCache = PatternWaveformLaneCache()
    @ObservationIgnored private var patternGhostFlagCache = PatternGhostFlagCache()
    @ObservationIgnored private var patternWaveformLaneRefreshTask: Task<Void, Never>?
    @ObservationIgnored private var deferredProjectionTask: Task<Void, Never>?
    /// A rotary edit is one gesture, not one undo step per hardware report.
    /// The sample key permits LOOP, START and END to be adjusted together.
    @ObservationIgnored private var continuousSampleEditInstrumentID: UUID?
    @ObservationIgnored private var continuousSampleEditTask: Task<Void, Never>?
    /// Pointer drawing streams many frame replacements, but it remains one
    /// musical edit and therefore one undo step.
    @ObservationIgnored private var continuousWavetableEditInstrumentID: UUID?
    @ObservationIgnored private var continuousWavetableEditHasSnapshot = false
    /// High-resolution hardware encoder streams form one undoable gesture.
    @ObservationIgnored private var continuousWavetableParameterInstrumentID: UUID?
    @ObservationIgnored private var continuousWavetableParameterEditTask: Task<Void, Never>?
    @ObservationIgnored private var continuousSIDSettingsEditTask: Task<Void, Never>?
    @ObservationIgnored let exportedProjectRunner = ExportedProjectRunner()
    /// Builds `.sid` files; apart from the runner above so that a build does
    /// not end the emulator a song is playing in.
    @ObservationIgnored let sidFileBuildRunner = ExportedProjectRunner()
    private var patternWaveformLaneRefreshTick = 0
    /// FIXED VEL: incoming keybed notes are forced to full velocity before any
    /// recording/audition path sees them. Input policy, deliberately client-side.
    var isFixedVelocityEnabled: Bool {
        get {
            isFixedVelocityEnabledStorage
        }
        set {
            guard isFixedVelocityEnabledStorage != newValue else { return }
            isFixedVelocityEnabledStorage = newValue
            UserDefaults.standard.set(newValue, forKey: fixedVelocityEnabledKey)
        }
    }
    var auditionVoiceMode: AuditionVoiceMode {
        auditionVoiceModeStorage
    }
    var performancePadMode: PerformancePadMode {
        performancePadModeStorage
    }
    @ObservationIgnored private var instrumentEncoderScaler = SurfaceEncoderScaler()
    private var cleanSongBaseline: PaulincheSong
    private let recentSongsKey = "PaulincheRecentSongs"
    private let meterHoldSecondsKey = "PaulincheMeterHoldSeconds"
    private let meterFallSecondsKey = "PaulincheMeterFallSeconds"
    private let phosphorPersistenceSecondsKey = "PaulinchePhosphorPersistenceSeconds"
    private let controlSurfaceMeterStyleKey = "PaulincheControlSurfaceMeterStyle"
    private let flashInstrumentButtonsDuringPlaybackKey = "PaulincheFlashInstrumentButtonsDuringPlayback"
    /// Read-only migration source for builds that stored the former on/off toggle.
    private let controlSurfaceChannelMetersEnabledKey = "PaulincheControlSurfaceChannelMetersEnabled"
    private let stereoSeparationKey = "PaulincheStereoSeparation"
    private let masterGainKey = "PaulincheMasterGain"
    private let wavetableHeadroomKey = "PaulincheWavetableHeadroom"
    private let patternChannelSeparationStyleKey = "PaulinchePatternChannelSeparationStyle"
    private let showPatternGhostFlagsKey = "PaulincheShowPatternGhostFlags"
    private let patternWaveformLaneDisplayModeKey = "PaulinchePatternWaveformLaneDisplayMode"
    private let patternPageStepKey = "PaulinchePatternPageStep"
    private let stepEditOverwritesExistingCellsKey = "PaulincheStepEditOverwritesExistingCells"
    private let snapLoopDragToZeroCrossingsKey = "PaulincheSnapLoopDragToZeroCrossings"
    private let fixedVelocityEnabledKey = "PaulincheFixedVelocityEnabled"
    private let auditionVoiceModeKey = "PaulincheAuditionVoiceMode"
    private let performancePadModeKey = "PaulinchePerformancePadMode"
    private let autosaveEnabledKey = "PaulincheAutosaveEnabled"
    private let autoloadEnabledKey = "PaulincheAutoloadEnabled"
    private let leftSidebarVisibleKey = "PaulincheLeftSidebarVisible"
    private let rightSidebarVisibleKey = "PaulincheRightSidebarVisible"
    private let lastAutoloadProjectURLKey = "PaulincheLastAutoloadProjectURL"
    private let instrumentLibraryRootURLKey = "PaulincheInstrumentLibraryRootURL"
    private let instrumentLibraryRootURLsKey = "PaulincheInstrumentLibraryRootURLs"
    private let meterSegmentCount = 12

    init(state: PaulincheAppState = PaulincheAppState()) {
        let audioHost = AudioEngineHost()
        self.audioHost = audioHost
        self.audioOutput = AudioOutputController()
        self.playbackEngine = RealtimePlaybackEngine(host: audioHost)
        self.patternGatePreviewEngine = RealtimePlaybackEngine(host: audioHost)
        self.performancePadAuditionEngine = InstrumentAuditionEngine(host: audioHost)
        self.auditionEngine = InstrumentAuditionEngine(host: audioHost)
        self.sidAuditionEngine = SIDAuditionEngine(host: audioHost)
        self.instrumentPreviewEngine = InstrumentAuditionEngine(host: audioHost)
        self.instrumentLibraryPreviewEngine = InstrumentAuditionEngine(host: audioHost)
        self.sidSoundLabEngine = InstrumentAuditionEngine(
            outputGain: Double(SIDSongRenderer<ResidfpChip>.outputScale), host: audioHost
        )
        self.stateSong = state.song
        self.stateCursor = state.cursor
        self.cursorOrder = state.cursor.order
        self.statePlayback = state.playback
        self.stateSelectedInstrument = state.selectedInstrument
        self.stateSelectedPatternColumn = state.selectedPatternColumn
        self.stateSelectedPatternEvents = state.selectedPatternEvents
        self.stateSelectedOrders = state.selectedOrders
        self.stateStepSize = state.stepSize
        self.surfaceFrame = ControlSurfaceProjector.frame(for: state)
        self.statusMessage = "Ready"
        self.isStartingPlayback = false
        self.isCountingIn = false
        self.isShowingAbout = false
        self.isShowingSampleImportAssistant = false
        self.isShowingTargetLabReport = false
        self.isShowingReplaceSongConfirmation = false
        self.targetLabReport = nil
        self.targetLabPackage = nil
        self.targetLabAutoFixes = []
        self.targetLabCompilationResult = nil
        self.targetLabProfileID = TargetProfile.amiga500OCSPAL512K.id
        self.targetLabAssistantPage = .check
        self.targetLabDisplayMode = .debug
        self.lastOCSTestProjectURL = nil
        self.isInstrumentEditorVisible = false
        self.instrumentEditorOpenRequestID = nil
        self.pendingSongOpen = nil
        self.pendingSliceEditorAudioLoad = nil
        self.recentSongs = Self.loadRecentSongs()
        self.loadedSongFormatLabel = ".PAULINCHE"
        self.channelLevelBins = Array(repeating: 0, count: state.song.channelCount)
        self.channelPeakBins = Array(repeating: 0, count: state.song.channelCount)
        self.controlSurfaceConnectionState = .stopped
        self.lastSurfaceInputSummary = "--"
        self.lastMIDIInputSummary = "--"
        self.midiActivityTick = 0
        self.midiActivityFocus = .tracker
        self.midiInputCapture = nil
        let defaults = UserDefaults.standard
        self.isLeftSidebarVisibleStorage = defaults.object(forKey: leftSidebarVisibleKey) as? Bool ?? true
        self.isRightSidebarVisibleStorage = defaults.object(forKey: rightSidebarVisibleKey) as? Bool ?? true
        self.focusedTrackerArea = .pattern
        self.instrumentLibraryViewMode = .content
        self.instrumentLibraryRootURLs = []
        self.instrumentLibraryRootEntries = []
        self.instrumentLibraryEntries = []
        self.selectedInstrumentLibraryRootID = nil
        self.selectedInstrumentLibraryEntryID = nil
        self.instrumentLibrarySearchText = ""
        self.isScanningInstrumentLibrary = false
        self.instrumentLibrarySkippedCount = 0
        self.copiedWavetableSynthProgram = nil
        self.editClipboard = nil
        self.arrangementKeyboardColumnCount = 1
        let storedHold = UserDefaults.standard.object(forKey: meterHoldSecondsKey) as? Double
        self.meterHoldSecondsStorage = Self.clampedMeterHoldSeconds(storedHold ?? 0.35)
        let storedFall = UserDefaults.standard.object(forKey: meterFallSecondsKey) as? Double
        self.meterFallSecondsStorage = AudioMeterBallistics.clampedLevelFallSeconds(
            storedFall ?? AudioMeterBallistics.defaultLevelFallSeconds
        )
        let storedPhosphor = UserDefaults.standard.object(forKey: phosphorPersistenceSecondsKey) as? Double
        self.phosphorPersistenceSecondsStorage = Self.clampedPhosphorPersistenceSeconds(
            storedPhosphor ?? Design.Oscilloscope.defaultPersistenceSeconds
        )
        if let rawStyle = defaults.string(forKey: controlSurfaceMeterStyleKey),
           let style = ControlSurfaceMeterStyle(rawValue: rawStyle) {
            self.controlSurfaceMeterStyleStorage = style
        } else if defaults.object(forKey: controlSurfaceChannelMetersEnabledKey) as? Bool == true {
            self.controlSurfaceMeterStyleStorage = .functionKeys
        } else {
            self.controlSurfaceMeterStyleStorage = .off
        }
        self.flashInstrumentButtonsDuringPlaybackStorage = defaults.object(
            forKey: flashInstrumentButtonsDuringPlaybackKey
        ) as? Bool ?? false
        self.controlSurfaceActiveTones = nil
        let storedStereoSeparation = UserDefaults.standard.object(forKey: stereoSeparationKey) as? Double
        self.stereoSeparationStorage = Self.clampedStereoSeparation(storedStereoSeparation ?? 1.0)
        let storedMasterGain = UserDefaults.standard.object(forKey: masterGainKey) as? Double
        self.masterGainStorage = RealtimePlaybackEngine.clampedMasterGain(storedMasterGain ?? RealtimePlaybackEngine.defaultMasterGain)
        let storedWavetableHeadroom = UserDefaults.standard.object(forKey: wavetableHeadroomKey) as? Double
        self.wavetableHeadroomStorage = WavetableInstrument.clampedOscillatorHeadroom(storedWavetableHeadroom ?? WavetableInstrument.defaultOscillatorHeadroom)
        let storedChannelSeparationStyle = UserDefaults.standard.string(forKey: patternChannelSeparationStyleKey)
        self.patternChannelSeparationStyleStorage = PatternChannelSeparationStyle(rawValue: storedChannelSeparationStyle ?? "") ?? .verticalRules
        self.showPatternGhostFlagsStorage = defaults.object(forKey: showPatternGhostFlagsKey) as? Bool ?? true
        let storedWaveformLaneDisplayMode = defaults.string(forKey: patternWaveformLaneDisplayModeKey)
        self.patternWaveformLaneDisplayModeStorage = PatternWaveformLaneDisplayMode(rawValue: storedWaveformLaneDisplayMode ?? "") ?? .energy
        let storedPatternPageStep = UserDefaults.standard.object(forKey: patternPageStepKey) as? Int
        self.patternPageStepStorage = Self.clampedPatternPageStep(storedPatternPageStep ?? 16)
        self.stepEditOverwritesExistingCellsStorage = defaults.object(forKey: stepEditOverwritesExistingCellsKey) as? Bool ?? true
        self.snapLoopDragToZeroCrossingsStorage = defaults.object(forKey: snapLoopDragToZeroCrossingsKey) as? Bool ?? true
        self.isFixedVelocityEnabledStorage = defaults.object(forKey: fixedVelocityEnabledKey) as? Bool ?? false
        self.auditionVoiceModeStorage = AuditionVoiceMode(
            rawValue: defaults.string(forKey: auditionVoiceModeKey) ?? ""
        ) ?? .polyphonic
        self.performancePadModeStorage = PerformancePadMode(
            rawValue: defaults.string(forKey: performancePadModeKey) ?? ""
        ) ?? .chromaticMonophonic
        self.autosaveEnabledStorage = defaults.object(forKey: autosaveEnabledKey) as? Bool ?? true
        self.autoloadEnabledStorage = defaults.object(forKey: autoloadEnabledKey) as? Bool ?? true
        self.currentProjectURL = nil
        self.trackedProjectWorkspaceState = Self.makeProjectWorkspaceState(
            song: state.song,
            cursor: state.cursor,
            selectedInstrument: state.selectedInstrument
        )
        self.cleanSongBaseline = state.song
        restorePersistedInstrumentLibraryRoots(defaults: defaults)
        refreshMenuProjection()

        auditionEngine.setMasterGain(masterGainStorage)
        sidAuditionEngine.setMasterGain(masterGainStorage)
        instrumentPreviewEngine.setMasterGain(masterGainStorage)
        instrumentLibraryPreviewEngine.setMasterGain(masterGainStorage)
        sidSoundLabEngine.setMasterGain(masterGainStorage)
        performancePadAuditionEngine.setMasterGain(masterGainStorage)
        performancePadAuditionEngine.setVoiceMode(performancePadModeStorage.auditionVoiceMode)
        auditionEngine.setVoiceMode(auditionVoiceModeStorage)
        instrumentPreviewEngine.setVoiceMode(auditionVoiceModeStorage)
        instrumentLibraryPreviewEngine.setVoiceMode(auditionVoiceModeStorage)

        // Spin up the audio hardware off-main during launch so the first Play
        // doesn't pay the cold-start cost; the engine then stays hot for good.
        // The audition engines are prewarmed alongside the playback engine so
        // the first pad strike does not pay the AVAudioEngine spin-up cost
        // either — without this, a fast drum roll's first hits land late while
        // the engine starts, then the render callback's lock contention
        // compounds the delay on subsequent hits.
        let playbackEngine = playbackEngine
        let patternGatePreviewEngine = patternGatePreviewEngine
        let performancePadAuditionEngine = performancePadAuditionEngine
        let auditionEngine = auditionEngine
        let instrumentPreviewEngine = instrumentPreviewEngine
        let instrumentLibraryPreviewEngine = instrumentLibraryPreviewEngine
        let sidAuditionEngine = sidAuditionEngine
        Task.detached(priority: .utility) {
            playbackEngine.prewarm(startHost: false)
            patternGatePreviewEngine.prewarm(startHost: false)
            performancePadAuditionEngine.prewarm(startHost: false)
            auditionEngine.prewarm(startHost: false)
            instrumentPreviewEngine.prewarm(startHost: false)
            instrumentLibraryPreviewEngine.prewarm(startHost: true)
            sidAuditionEngine.prewarm()
        }
    }

    // MARK: - Undo / Redo

    private struct CommandUndoSnapshot {
        var song: PaulincheSong
        var cursor: TrackerCursor
        var selectedPatternColumn: PatternColumnSelection?
        var selectedPatternEvents: PatternEventSelection?
    }

    private static let undoableCommandIDs: Set<PaulincheCommandID> = Set(
        PaulincheCommandRegistry.defaultDescriptors.filter(\.isUndoable).map(\.id)
    )

    private var undoStack: [CommandUndoSnapshot] = []
    private var redoStack: [CommandUndoSnapshot] = []
    private let maxUndoLevels = 128

    var canUndo: Bool { !isImportingModule && !undoStack.isEmpty }
    var canRedo: Bool { !isImportingModule && !redoStack.isEmpty }

    var canTransposeFocusedPatternNotes: Bool {
        focusedTrackerArea == .pattern && hasFocusedPatternNotes
    }

    func undo() {
        guard !isImportingModule else { return }
        endContinuousSampleEdit()
        endContinuousWavetableEdit()
        endContinuousWavetableParameterEdit()
        guard let snapshot = undoStack.popLast() else { return }
        redoStack.append(currentUndoSnapshot())
        restore(snapshot)
    }

    func redo() {
        guard !isImportingModule else { return }
        endContinuousSampleEdit()
        endContinuousWavetableEdit()
        endContinuousWavetableParameterEdit()
        guard let snapshot = redoStack.popLast() else { return }
        undoStack.append(currentUndoSnapshot())
        restore(snapshot)
    }

    private func restore(_ snapshot: CommandUndoSnapshot) {
        state.song = snapshot.song
        state.cursor = snapshot.cursor
        state.selectedPatternColumn = snapshot.selectedPatternColumn
        state.selectedPatternEvents = snapshot.selectedPatternEvents
        updatePlaybackChannelMix()
        refreshRealtimeSongIfPlaying()
        scheduleProjectWorkspaceStateSave()
        refreshProjection()
    }

    /// Snapshots pre-mutation state for undoable commands. `Song` is copy-on-write,
    /// so a pattern edit only duplicates the patterns array; sample frames stay shared.
    private func captureUndoSnapshot(for command: PaulincheCommandID) {
        guard Self.undoableCommandIDs.contains(command) else { return }
        captureManualUndoSnapshot()
    }

    private func captureManualUndoSnapshot() {
        guard !isImportingModule else { return }
        endContinuousSampleEdit()
        endContinuousWavetableEdit()
        endContinuousWavetableParameterEdit()
        endContinuousSIDSettingsEdit()
        appendUndoSnapshot()
    }

    private func appendUndoSnapshot() {
        guard !isImportingModule else { return }
        undoStack.append(currentUndoSnapshot())
        if undoStack.count > maxUndoLevels {
            undoStack.removeFirst(undoStack.count - maxUndoLevels)
        }
        redoStack.removeAll()
    }

    /// Groups rapid START, END and LOOP updates from one hardware rotary edit.
    /// A touch release ends the group when available; the timeout handles the
    /// 4-D encoder and any surface that does not report touch state.
    private func captureContinuousSampleEditUndoSnapshot(at index: Int) {
        guard song.instruments.indices.contains(index) else { return }
        let instrumentID = song.instruments[index].id
        if continuousSampleEditInstrumentID != instrumentID {
            endContinuousSampleEdit()
            appendUndoSnapshot()
            continuousSampleEditInstrumentID = instrumentID
        }
        continuousSampleEditTask?.cancel()
        continuousSampleEditTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(350))
            guard !Task.isCancelled else { return }
            self?.endContinuousSampleEdit()
        }
    }

    private func endContinuousSampleEdit() {
        continuousSampleEditTask?.cancel()
        continuousSampleEditTask = nil
        continuousSampleEditInstrumentID = nil
    }

    private func endContinuousWavetableEdit() {
        continuousWavetableEditInstrumentID = nil
        continuousWavetableEditHasSnapshot = false
    }

    private func captureContinuousWavetableParameterUndoSnapshot(at index: Int) {
        guard song.instruments.indices.contains(index) else { return }
        let instrumentID = song.instruments[index].id
        if continuousWavetableParameterInstrumentID != instrumentID {
            endContinuousWavetableParameterEdit()
            appendUndoSnapshot()
            continuousWavetableParameterInstrumentID = instrumentID
        }
        continuousWavetableParameterEditTask?.cancel()
        continuousWavetableParameterEditTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(350))
            guard !Task.isCancelled else { return }
            self?.endContinuousWavetableParameterEdit()
        }
    }

    private func endContinuousWavetableParameterEdit() {
        continuousWavetableParameterEditTask?.cancel()
        continuousWavetableParameterEditTask = nil
        continuousWavetableParameterInstrumentID = nil
    }

    private func captureContinuousSIDSettingsUndoSnapshot() {
        if continuousSIDSettingsEditTask == nil {
            appendUndoSnapshot()
        }
        continuousSIDSettingsEditTask?.cancel()
        continuousSIDSettingsEditTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(350))
            guard !Task.isCancelled else { return }
            self?.endContinuousSIDSettingsEdit()
        }
    }

    private func endContinuousSIDSettingsEdit() {
        continuousSIDSettingsEditTask?.cancel()
        continuousSIDSettingsEditTask = nil
    }

    private func currentUndoSnapshot() -> CommandUndoSnapshot {
        CommandUndoSnapshot(
            song: state.song,
            cursor: state.cursor,
            selectedPatternColumn: state.selectedPatternColumn,
            selectedPatternEvents: state.selectedPatternEvents
        )
    }

    func execute(_ command: PaulincheCommandID, payload: PaulincheCommandPayload = .none) {
        guard !isImportingModule else { return }
        PaulinchePerformanceDiagnostics.measure("CommandExecute") {
            logger.trace("execute command=\(command.rawValue) payload=\(payload.logDescription)")
            if command == .toggleAuditionVoiceMode {
                toggleAuditionVoiceMode()
                return
            }
            if command == .previewPatternGate {
                guard case let .patternGatePreview(request) = payload else { return }
                previewPatternGate(request)
                return
            }
            if command == .stopPatternGatePreview {
                stopPatternGatePreview()
                return
            }
            if command.isTransportCommand {
                stopAuditionsForTransport()
            }
            let workspaceStateBefore = currentProjectWorkspaceState
            captureUndoSnapshot(for: command)
            PaulincheCommandExecutor.execute(command, payload: payload, state: &state)
            if command == .transportToggleRecord || command == .transportRecordCountIn {
                // A record session owns one chord gesture. Never carry held
                // notes or a pending grace-window transition across disarm or
                // a fresh count-in.
                chordRecordingContext.reset()
            }
            updatePlaybackChannelMix()
            if playbackEngine.isTransportActive, command.refreshesRealtimeSong {
                playbackEngine.updateSong(state.song)
            }
            if command == .transportToggleMetronome || command == .changeTempo {
                updateMetronomePlayback()
            }
            // Arming record targets the pattern grid — pull the keyboard focus
            // there so the next key strokes land where the recording happens.
            if command == .transportToggleRecord || command == .transportRecordCountIn,
               state.playback.isRecording {
                focusTrackerArea(.pattern)
            }
            if command == .transportToggleLoop {
                updateLoopModeDuringPlayback()
            }
            if command == .setInstrumentColor {
                publishControlSurfaceLightGuide(controlSurfaceActiveTones)
            }
            logger.trace("state cursor=O\(state.cursor.order) R\(state.cursor.row) C\(state.cursor.channel + 1) field=\(state.cursor.field.shortLabel) playback=\(state.playback)")
            if command.persistsWorkspaceStateChanges,
               currentProjectWorkspaceState != workspaceStateBefore {
                scheduleProjectWorkspaceStateSave()
            }
            refreshProjection()
        }
    }

    private func refreshRealtimeSongIfPlaying() {
        guard playbackEngine.isTransportActive else { return }
        playbackEngine.updateSong(state.song)
    }

    func focusTrackerArea(_ area: TrackerFocusArea) {
        focusedTrackerArea = area
    }

    func advanceTrackerFocus(reverse: Bool = false) {
        let order = TrackerFocusArea.keyboardOrder
        guard let currentIndex = order.firstIndex(of: focusedTrackerArea) else {
            focusedTrackerArea = order.first ?? .arrangement
            return
        }
        let offset = reverse ? -1 : 1
        focusedTrackerArea = order[(currentIndex + offset + order.count) % order.count]
    }

    var visibleInstrumentLibraryEntries: [InstrumentLibraryEntry] {
        let query = instrumentLibrarySearchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !query.isEmpty else { return instrumentLibraryEntries }
        return instrumentLibraryEntries.filter { $0.searchableText.contains(query) }
    }

    var visibleInstrumentLibraryRoots: [InstrumentLibraryRootEntry] {
        let query = instrumentLibrarySearchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !query.isEmpty else { return instrumentLibraryRootEntries }
        return instrumentLibraryRootEntries.filter { $0.searchableText.contains(query) }
    }

    var hasInstrumentLibraryRoots: Bool {
        !instrumentLibraryRootURLs.isEmpty
    }

    func setInstrumentLibraryViewMode(_ mode: InstrumentLibraryViewMode) {
        focusTrackerArea(.library)
        instrumentLibraryViewMode = mode
        ensureVisibleInstrumentLibrarySelection()
    }

    func setInstrumentLibrarySearchText(_ text: String) {
        instrumentLibrarySearchText = text
        ensureVisibleInstrumentLibrarySelection()
    }

    func chooseInstrumentLibraryRootWithPanel() {
        let panel = NSOpenPanel()
        panel.title = "Add Instrument Library"
        panel.prompt = "Add"
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = true
        guard panel.runModal() == .OK else { return }
        addInstrumentLibraryRoots(panel.urls)
    }

    func scanInstrumentLibraryRoot(_ url: URL, persist: Bool = true, focus: Bool = true) {
        addInstrumentLibraryRoot(url, persist: persist, focus: focus)
    }

    func addInstrumentLibraryRoots(_ urls: [URL], persist: Bool = true, focus: Bool = true) {
        var added = 0
        for url in urls {
            if addInstrumentLibraryRoot(url, persist: false, focus: false, rescan: false) {
                added += 1
            }
        }

        if focus {
            focusTrackerArea(.library)
        }
        if persist {
            persistInstrumentLibraryRoots()
        }
        if added > 0 {
            scanInstrumentLibraries(focus: focus)
        } else if urls.isEmpty {
            statusMessage = "No library folder selected"
        } else {
            statusMessage = "Library already added"
        }
    }

    @discardableResult
    func addInstrumentLibraryRoot(
        _ url: URL,
        persist: Bool = true,
        focus: Bool = true,
        rescan: Bool = true
    ) -> Bool {
        let rootURL = url.standardizedFileURL
        guard Self.isExistingDirectory(rootURL) else {
            statusMessage = "Library folder not found"
            return false
        }

        if focus {
            focusTrackerArea(.library)
        }
        guard !instrumentLibraryRootURLs.contains(rootURL) else {
            selectedInstrumentLibraryRootID = rootURL.path
            statusMessage = "Library already added"
            return false
        }

        instrumentLibraryRootURLs.append(rootURL)
        instrumentLibraryRootURLs.sort {
            $0.path.localizedStandardCompare($1.path) == .orderedAscending
        }
        selectedInstrumentLibraryRootID = rootURL.path
        if persist {
            persistInstrumentLibraryRoots()
        }
        if rescan {
            scanInstrumentLibraries(focus: focus)
        }
        return true
    }

    func scanInstrumentLibraries(focus: Bool = true) {
        guard !instrumentLibraryRootURLs.isEmpty else {
            instrumentLibraryEntries = []
            instrumentLibraryRootEntries = []
            selectedInstrumentLibraryEntryID = nil
            selectedInstrumentLibraryRootID = nil
            instrumentLibrarySkippedCount = 0
            instrumentLibraryInstrumentCache = [:]
            isScanningInstrumentLibrary = false
            statusMessage = "No libraries"
            return
        }

        if focus {
            focusTrackerArea(.library)
        }
        instrumentLibraryEntries = []
        instrumentLibraryRootEntries = []
        selectedInstrumentLibraryEntryID = nil
        instrumentLibrarySkippedCount = 0
        instrumentLibraryInstrumentCache = [:]
        isScanningInstrumentLibrary = true
        statusMessage = instrumentLibraryRootURLs.count == 1
            ? "Scanning \(instrumentLibraryRootURLs[0].lastPathComponent)"
            : "Scanning \(instrumentLibraryRootURLs.count) libraries"

        let rootURLs = instrumentLibraryRootURLs
        instrumentLibraryScanTask?.cancel()
        instrumentLibraryScanTask = Task { @MainActor [weak self] in
            let result = await Task.detached(priority: .userInitiated) {
                rootURLs.map { rootURL in
                    (rootURL: rootURL, scanResult: InstrumentLibraryScanner.scan(rootURL: rootURL))
                }
            }.value
            guard !Task.isCancelled else { return }
            self?.applyInstrumentLibraryScanResults(result)
        }
    }

    private func restorePersistedInstrumentLibraryRoots(defaults: UserDefaults) {
        let storedPaths = defaults.stringArray(forKey: instrumentLibraryRootURLsKey)
            ?? defaults.string(forKey: instrumentLibraryRootURLKey).map { [$0] }
            ?? []
        let urls = storedPaths
            .map { URL(fileURLWithPath: $0).standardizedFileURL }
            .filter(Self.isExistingDirectory)
        guard !urls.isEmpty else { return }
        instrumentLibraryRootURLs = Array(Set(urls)).sorted {
            $0.path.localizedStandardCompare($1.path) == .orderedAscending
        }
        selectedInstrumentLibraryRootID = instrumentLibraryRootURLs.first?.path
        persistInstrumentLibraryRoots()
        scanInstrumentLibraries(focus: false)
    }

    private func persistInstrumentLibraryRoots() {
        let paths = instrumentLibraryRootURLs.map(\.standardizedFileURL.path)
        UserDefaults.standard.set(paths, forKey: instrumentLibraryRootURLsKey)
        if let firstPath = paths.first {
            UserDefaults.standard.set(firstPath, forKey: instrumentLibraryRootURLKey)
        } else {
            UserDefaults.standard.removeObject(forKey: instrumentLibraryRootURLKey)
        }
    }

    private func applyInstrumentLibraryScanResults(_ results: [(rootURL: URL, scanResult: InstrumentLibraryScanResult)]) {
        let scannedRootURLs = results.map(\.rootURL)
        guard scannedRootURLs == instrumentLibraryRootURLs else { return }
        instrumentLibraryEntries = results.flatMap(\.scanResult.entries).sorted {
            if $0.url.deletingLastPathComponent().path != $1.url.deletingLastPathComponent().path {
                return $0.id.localizedStandardCompare($1.id) == .orderedAscending
            }
            return $0.relativePath.localizedStandardCompare($1.relativePath) == .orderedAscending
        }
        instrumentLibraryRootEntries = results.map { rootURL, scanResult in
            InstrumentLibraryRootEntry(
                url: rootURL,
                itemCount: scanResult.entries.count,
                skippedCount: scanResult.skippedCount
            )
        }
        selectedInstrumentLibraryEntryID = instrumentLibraryEntries.first?.id
        if selectedInstrumentLibraryRootID == nil ||
            !instrumentLibraryRootEntries.contains(where: { $0.id == selectedInstrumentLibraryRootID }) {
            selectedInstrumentLibraryRootID = instrumentLibraryRootEntries.first?.id
        }
        instrumentLibrarySkippedCount = results.reduce(0) { $0 + $1.scanResult.skippedCount }
        isScanningInstrumentLibrary = false
        statusMessage = instrumentLibraryEntries.isEmpty
            ? "No instruments found in libraries"
            : "Library: \(instrumentLibraryEntries.count) items in \(instrumentLibraryRootEntries.count) libraries"
    }

    func rescanInstrumentLibrary() {
        guard hasInstrumentLibraryRoots else {
            chooseInstrumentLibraryRootWithPanel()
            return
        }
        scanInstrumentLibraries()
    }

    func selectInstrumentLibraryEntry(_ entry: InstrumentLibraryEntry) {
        focusTrackerArea(.library)
        selectedInstrumentLibraryEntryID = entry.id
    }

    func selectInstrumentLibraryRoot(_ root: InstrumentLibraryRootEntry) {
        focusTrackerArea(.library)
        selectedInstrumentLibraryRootID = root.id
    }

    func removeSelectedInstrumentLibraryRoot() {
        guard let root = selectedInstrumentLibraryRoot else { return }
        removeInstrumentLibraryRoot(root)
    }

    func removeInstrumentLibraryRoot(_ root: InstrumentLibraryRootEntry) {
        guard confirmDeletion(
            title: "Remove Library?",
            message: "Remove \(root.name) from Paulinche's Library list? Files stay untouched on disk."
        ) else { return }

        instrumentLibraryRootURLs.removeAll { $0.standardizedFileURL.path == root.id }
        selectedInstrumentLibraryRootID = instrumentLibraryRootURLs.first?.path
        persistInstrumentLibraryRoots()
        statusMessage = "Removed \(root.name) from library"
        scanInstrumentLibraries(focus: false)
    }

    func importSelectedInstrumentLibraryEntry() {
        guard instrumentLibraryViewMode == .content else { return }
        guard let entry = selectedInstrumentLibraryEntry else { return }
        importInstrumentLibraryEntry(entry)
    }

    func importInstrumentLibraryEntry(_ entry: InstrumentLibraryEntry) {
        focusTrackerArea(.library)
        selectedInstrumentLibraryEntryID = entry.id
        statusMessage = "Importing \(entry.name)"
        Task { @MainActor [weak self] in
            guard let self else { return }
            do {
                let instrument = try await loadInstrumentLibraryInstrument(for: entry)
                focusTrackerArea(.instruments)
                execute(.importSampleInstruments, payload: .instruments([instrument]))
                statusMessage = "Imported \(instrument.name)"
            } catch {
                statusMessage = "Library import failed: \(entry.name)"
            }
        }
    }

    func importLibraryFilesAsInstruments(_ urls: [URL]) {
        let entries = urls.compactMap { url -> InstrumentLibraryEntry? in
            guard let kind = InstrumentLibraryScanner.entryKind(for: url) else { return nil }
            return InstrumentLibraryEntry(url: url, rootURL: url.deletingLastPathComponent(), kind: kind)
        }
        guard !entries.isEmpty else {
            statusMessage = "Drop a supported sample or instrument file"
            return
        }

        focusTrackerArea(.instruments)
        statusMessage = entries.count == 1 ? "Importing \(entries[0].name)" : "Importing \(entries.count) instruments"
        Task { @MainActor [weak self] in
            guard let self else { return }
            let loaded = await Task.detached(priority: .userInitiated) {
                entries.compactMap { entry -> Instrument? in
                    try? InstrumentLibraryImporter.loadInstrument(from: entry)
                }
            }.value
            guard !loaded.isEmpty else {
                statusMessage = "No supported instruments imported"
                return
            }
            execute(.importSampleInstruments, payload: .instruments(loaded))
            statusMessage = loaded.count == 1 ? "Imported \(loaded[0].name)" : "Imported \(loaded.count) instruments"
        }
    }

    func toggleInstrumentLibraryPreview(for entry: InstrumentLibraryEntry, looped: Bool) {
        focusTrackerArea(.library)
        selectedInstrumentLibraryEntryID = entry.id

        if let cached = instrumentLibraryInstrumentCache[entry.id],
           instrumentLibraryPreviewState.instrumentID == cached.id,
           instrumentLibraryPreviewState.isLooped == looped {
            stopInstrumentLibraryPreview()
            return
        }

        statusMessage = "Previewing \(entry.name)"
        Task { @MainActor [weak self] in
            guard let self else { return }
            do {
                let instrument = try await loadInstrumentLibraryInstrument(for: entry)
                startInstrumentLibraryPreview(instrument, looped: looped)
            } catch {
                stopInstrumentLibraryPreview()
                statusMessage = "Library preview failed: \(entry.name)"
            }
        }
    }

    func previewSelectedInstrumentLibraryEntry(looped: Bool) {
        guard instrumentLibraryViewMode == .content else {
            statusMessage = "Switch to Content to preview library items"
            return
        }
        guard let entry = selectedInstrumentLibraryEntry else { return }
        toggleInstrumentLibraryPreview(for: entry, looped: looped)
    }

    func isPreviewingInstrumentLibraryEntry(_ entry: InstrumentLibraryEntry) -> Bool {
        guard let instrument = instrumentLibraryInstrumentCache[entry.id] else { return false }
        return instrumentLibraryPreviewState.isPreviewing(instrument.id)
    }

    func instrumentLibraryPlayheadProgress(for entry: InstrumentLibraryEntry) -> Double? {
        guard let instrument = instrumentLibraryInstrumentCache[entry.id] else { return nil }
        return instrumentLibraryPreviewState.playheadProgress(for: instrument.id)
    }

    private var selectedInstrumentLibraryEntry: InstrumentLibraryEntry? {
        guard let selectedInstrumentLibraryEntryID else { return visibleInstrumentLibraryEntries.first }
        return visibleInstrumentLibraryEntries.first { $0.id == selectedInstrumentLibraryEntryID }
            ?? instrumentLibraryEntries.first { $0.id == selectedInstrumentLibraryEntryID }
    }

    private var selectedInstrumentLibraryRoot: InstrumentLibraryRootEntry? {
        guard let selectedInstrumentLibraryRootID else { return visibleInstrumentLibraryRoots.first }
        return visibleInstrumentLibraryRoots.first { $0.id == selectedInstrumentLibraryRootID }
            ?? instrumentLibraryRootEntries.first { $0.id == selectedInstrumentLibraryRootID }
    }

    private func loadInstrumentLibraryInstrument(for entry: InstrumentLibraryEntry) async throws -> Instrument {
        if let cached = instrumentLibraryInstrumentCache[entry.id] {
            return cached
        }
        let instrument = try await Task.detached(priority: .userInitiated) {
            try InstrumentLibraryImporter.loadInstrument(from: entry)
        }.value
        instrumentLibraryInstrumentCache[entry.id] = instrument
        return instrument
    }

    private func moveInstrumentLibrarySelection(_ direction: TrackerCursorDirection) {
        if instrumentLibraryViewMode == .libraries {
            moveInstrumentLibraryRootSelection(direction)
            return
        }

        switch direction {
            case .up, .left:
                moveInstrumentLibrarySelection(by: -1)
            case .down, .right:
                moveInstrumentLibrarySelection(by: 1)
        }
    }

    private func moveInstrumentLibrarySelection(by delta: Int) {
        if instrumentLibraryViewMode == .libraries {
            moveInstrumentLibraryRootSelection(by: delta)
            return
        }

        let entries = visibleInstrumentLibraryEntries
        guard !entries.isEmpty else { return }
        guard delta != 0 else {
            selectedInstrumentLibraryEntryID = selectedInstrumentLibraryEntryID ?? entries.first?.id
            return
        }
        let currentIndex = selectedInstrumentLibraryEntryID.flatMap { id in
            entries.firstIndex { $0.id == id }
        } ?? (delta > 0 ? -1 : entries.count)
        let targetIndex = min(entries.count - 1, max(0, currentIndex + delta))
        selectedInstrumentLibraryEntryID = entries[targetIndex].id
    }

    private func moveInstrumentLibraryRootSelection(_ direction: TrackerCursorDirection) {
        switch direction {
            case .up, .left:
                moveInstrumentLibraryRootSelection(by: -1)
            case .down, .right:
                moveInstrumentLibraryRootSelection(by: 1)
        }
    }

    private func moveInstrumentLibraryRootSelection(by delta: Int) {
        let roots = visibleInstrumentLibraryRoots
        guard !roots.isEmpty else { return }
        guard delta != 0 else {
            selectedInstrumentLibraryRootID = selectedInstrumentLibraryRootID ?? roots.first?.id
            return
        }
        let currentIndex = selectedInstrumentLibraryRootID.flatMap { id in
            roots.firstIndex { $0.id == id }
        } ?? (delta > 0 ? -1 : roots.count)
        let targetIndex = min(roots.count - 1, max(0, currentIndex + delta))
        selectedInstrumentLibraryRootID = roots[targetIndex].id
    }

    private func visibleInstrumentLibraryBoundary(_ boundary: TrackerCursorBoundary) -> InstrumentLibraryEntry? {
        switch boundary {
            case .start:
                visibleInstrumentLibraryEntries.first
            case .end:
                visibleInstrumentLibraryEntries.last
        }
    }

    private func visibleInstrumentLibraryRootBoundary(_ boundary: TrackerCursorBoundary) -> InstrumentLibraryRootEntry? {
        switch boundary {
            case .start:
                visibleInstrumentLibraryRoots.first
            case .end:
                visibleInstrumentLibraryRoots.last
        }
    }

    private func ensureVisibleInstrumentLibrarySelection() {
        if instrumentLibraryViewMode == .libraries {
            ensureVisibleInstrumentLibraryRootSelection()
            return
        }

        guard !visibleInstrumentLibraryEntries.isEmpty else {
            selectedInstrumentLibraryEntryID = nil
            return
        }
        if let selectedInstrumentLibraryEntryID,
           visibleInstrumentLibraryEntries.contains(where: { $0.id == selectedInstrumentLibraryEntryID }) {
            return
        }
        selectedInstrumentLibraryEntryID = visibleInstrumentLibraryEntries.first?.id
    }

    private func ensureVisibleInstrumentLibraryRootSelection() {
        guard !visibleInstrumentLibraryRoots.isEmpty else {
            selectedInstrumentLibraryRootID = nil
            return
        }
        if let selectedInstrumentLibraryRootID,
           visibleInstrumentLibraryRoots.contains(where: { $0.id == selectedInstrumentLibraryRootID }) {
            return
        }
        selectedInstrumentLibraryRootID = visibleInstrumentLibraryRoots.first?.id
    }

    private func auditionSelectedInstrumentLibraryEntry(semitoneOffset: Int) {
        guard instrumentLibraryViewMode == .content else { return }
        guard let entry = selectedInstrumentLibraryEntry else { return }
        let midiNote = Note(.c, octave: editOctave).midiNote + semitoneOffset
        guard let note = Note(midiNote: min(127, max(0, midiNote))) else { return }

        Task { @MainActor [weak self] in
            guard let self else { return }
            do {
                let instrument = try await loadInstrumentLibraryInstrument(for: entry)
                try auditionInstrumentLibraryInstrument(instrument, note: note)
            } catch {
                statusMessage = "Library audition failed: \(entry.name)"
            }
        }
    }

    private func auditionInstrumentLibraryInstrument(_ instrument: Instrument, note: Note) throws {
        stopInstrumentLibraryPreview()
        let midiNote = note.midiNote
        let timing = InstrumentPreviewTiming(
            instrument: instrument,
            note: note,
            looped: instrument.usesLoopForAudition
        )
        instrumentLibraryNoteOffTasks[midiNote]?.cancel()
        try instrumentLibraryPreviewEngine.noteOn(
            note,
            velocity: 112,
            instrument: beatSyncResolved(instrument),
            mode: timing.auditionPlaybackMode
        )
        instrumentLibraryPreviewState.start(instrumentID: instrument.id, looped: timing.isLooped, initialPlayhead: initialPreviewPlayhead(for: instrument))
        startInstrumentLibraryPreviewPlayhead(for: instrument.id, timing: timing)
        statusMessage = "\(instrument.name) \(note.trackerName)"

        instrumentLibraryNoteOffTasks[midiNote] = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(timing.auditionDurationMilliseconds))
            guard self?.instrumentLibraryPreviewState.instrumentID == instrument.id else { return }
            self?.stopInstrumentLibraryPreview()
        }
    }

    private func startInstrumentLibraryPreview(_ instrument: Instrument, looped: Bool) {
        guard !isImportingModule else { return }
        guard !looped || instrument.supportsLoopedPreview else {
            stopInstrumentLibraryPreview()
            statusMessage = "Library sample has no loop"
            return
        }

        do {
            stopInstrumentLibraryPreview()
            let previewNote = auditionNote(for: instrument)
            try instrumentLibraryPreviewEngine.noteOn(
                previewNote,
                velocity: 112,
                instrument: beatSyncResolved(instrument),
                mode: looped ? .sustained : .oneShot
            )
            instrumentLibraryPreviewState.start(instrumentID: instrument.id, looped: looped, initialPlayhead: initialPreviewPlayhead(for: instrument))
            let timing = InstrumentPreviewTiming(instrument: instrument, note: previewNote, looped: looped)
            startInstrumentLibraryPreviewPlayhead(for: instrument.id, timing: timing)

            if !looped {
                instrumentLibraryPreviewStopTask = Task { @MainActor [weak self] in
                    try? await Task.sleep(for: .milliseconds(Int(timing.oneShotDurationSeconds * 1_000)))
                    guard self?.instrumentLibraryPreviewState.instrumentID == instrument.id,
                          self?.instrumentLibraryPreviewState.isLooped == false
                    else { return }
                    self?.stopInstrumentLibraryPreview()
                }
            }
        } catch {
            stopInstrumentLibraryPreview()
            statusMessage = "Library preview failed: \(error)"
        }
    }

    func stopInstrumentLibraryPreview() {
        instrumentLibraryPreviewTask?.cancel()
        instrumentLibraryPreviewTask = nil
        instrumentLibraryPreviewStopTask?.cancel()
        instrumentLibraryPreviewStopTask = nil
        for task in instrumentLibraryNoteOffTasks.values {
            task.cancel()
        }
        instrumentLibraryNoteOffTasks = [:]
        // reset(), not stop(): the engine stays hot and renders silence, so the
        // next preview starts instantly instead of paying an AVAudioEngine
        // spin-up — switching previews goes through this path on every entry.
        instrumentLibraryPreviewEngine.reset()
        instrumentLibraryPreviewState.stop()
    }

    private func startInstrumentLibraryPreviewPlayhead(
        for instrumentID: UUID,
        timing: InstrumentPreviewTiming? = nil
    ) {
        instrumentLibraryPreviewTask?.cancel()
        let instrumentLibraryPreviewEngine = instrumentLibraryPreviewEngine
        instrumentLibraryPreviewTask = WaveformPlayheadDriver.start(
            poll: {
                instrumentLibraryPreviewEngine.playhead(forInstrumentID: instrumentID)
            },
            publish: { [weak self] playhead in
                self?.instrumentLibraryPreviewState.updatePlayhead(playhead, for: instrumentID) ?? false
            },
            onFinish: { [weak self] in
                guard self?.instrumentLibraryPreviewState.instrumentID == instrumentID else { return }
                if timing?.isLooped != true {
                    self?.stopInstrumentLibraryPreview()
                }
            }
        )
    }

    var selectedTargetLabProfile: TargetProfile {
        TargetProfile.standardProfiles.first { $0.id == targetLabProfileID } ?? .amiga500OCSPAL512K
    }

    func setTargetLabProfile(id: String) {
        guard targetLabProfileID != id else { return }
        targetLabProfileID = id
        targetLabReport = nil
        targetLabPackage = nil
        targetLabAutoFixes = []
        targetLabCompilationResult = nil
        lastOCSTestProjectURL = nil
        targetLabAssistantPage = .check
        statusMessage = "Target Lab: profile changed"
    }

    var canCompileOCSPackage: Bool {
        guard let targetLabReport,
              targetLabReport.profile.id == selectedTargetLabProfile.id
        else { return false }
        return true
    }

    func runTargetLabCheck(profile: TargetProfile? = nil) {
        guard state.song.soundTarget != .commodoreSID else {
            runSIDTargetCheck()
            return
        }
        let profile = profile ?? selectedTargetLabProfile
        let report = TargetLabAnalyzer.analyze(song: state.song, profile: profile)
        targetLabReport = report
        targetLabPackage = nil
        targetLabAutoFixes = []
        targetLabCompilationResult = nil
        lastOCSTestProjectURL = nil
        isShowingTargetLabReport = true
        targetLabAssistantPage = report.findings.isEmpty ? .compile : .findings
        statusMessage = "Target Lab: \(report.status.rawValue.uppercased())"
    }

    /// Target Lab analyses and packages OCS songs. A SID song has a report
    /// of its own, which the same popover shows.
    private func runSIDTargetCheck() {
        let report = SIDTargetAnalyzer.analyze(song: state.song)
        sidTargetReport = report
        isShowingTargetLabReport = true
        let errors = report.issues.filter { $0.severity == .error }
        let warnings = report.issues.filter { $0.severity == .warning }
        statusMessage = if !errors.isEmpty {
            SIDStrings.text("C64 check failed: \(SIDCompileIssueDescription.summary(of: errors))")
        } else if !warnings.isEmpty {
            SIDStrings.text("C64 check passed with notes: \(SIDCompileIssueDescription.summary(of: warnings))")
        } else {
            SIDStrings.text("C64 check passed: the song compiles for the SID player.")
        }
    }

    func compileOCSPackage() {
        guard state.song.soundTarget == .amigaOCS else { return }
        let profile = selectedTargetLabProfile
        let result = TargetLabCompiler.compileWithAutoFixes(song: state.song, profile: profile)
        targetLabReport = result.report
        targetLabPackage = result.package
        targetLabAutoFixes = result.autoFixes
        targetLabCompilationResult = result
        lastOCSTestProjectURL = nil
        targetLabAssistantPage = result.package == nil ? .findings : .export
        statusMessage = result.package == nil ? "Target Lab: compile blocked" : "Target Lab: OCS package compiled"
    }

    func exportOCSPackageWithPanel() {
        guard validateOCSExportChannelCount() else { return }
        guard let targetLabCompilationResult,
              targetLabCompilationResult.package != nil
        else {
            statusMessage = "Target Lab: compile before export"
            return
        }
        let panel = NSSavePanel()
        panel.title = "Export OCS Package"
        panel.allowedContentTypes = [.paulincheOCSPackage]
        let trimmedTitle = state.song.title.trimmingCharacters(in: .whitespacesAndNewlines)
        let baseName = trimmedTitle.isEmpty ? "Untitled" : trimmedTitle
        panel.nameFieldStringValue = "\(baseName).ocs-package"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            _ = try OCSPackageExporter.export(targetLabCompilationResult, to: url)
            statusMessage = "Exported \(url.lastPathComponent)"
        } catch {
            statusMessage = "OCS export failed: \(error)"
        }
    }

    func exportOCSTestProjectWithPanel(opensEmulator: Bool = false) {
        guard validateOCSExportChannelCount() else { return }
        guard let targetLabCompilationResult,
              targetLabCompilationResult.package != nil
        else {
            statusMessage = "Target Lab: compile before export"
            return
        }
        let panel = NSSavePanel()
        panel.title = "Export OCS Test Project"
        panel.allowedContentTypes = [.paulincheOCSTestProject]
        let trimmedTitle = state.song.title.trimmingCharacters(in: .whitespacesAndNewlines)
        let baseName = trimmedTitle.isEmpty ? "Untitled" : trimmedTitle
        panel.nameFieldStringValue = "\(baseName).ocs-test"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            _ = try OCSTestProjectExporter.export(
                targetLabCompilationResult,
                to: url,
                displayMode: targetLabDisplayMode,
                wavetableHeadroom: wavetableHeadroom
            )
            lastOCSTestProjectURL = url
            statusMessage = "Exported \(targetLabDisplayMode.title): \(url.lastPathComponent)"
            if opensEmulator {
                openOCSTestProjectInEmulator(url)
            }
        } catch {
            statusMessage = "OCS test project export failed: \(error)"
        }
    }

    private func validateOCSExportChannelCount() -> Bool {
        guard song.soundTarget == .amigaOCS, song.channelCount <= TargetProfile.maximumOCSChannels else {
            runTargetLabCheck()
            return false
        }
        return true
    }

    func openLastOCSTestProjectInEmulator() {
        guard let lastOCSTestProjectURL else {
            statusMessage = "Export an OCS test project first"
            return
        }
        openOCSTestProjectInEmulator(lastOCSTestProjectURL)
    }

    private func openOCSTestProjectInEmulator(_ url: URL) {
        let makefileURL = url.appendingPathComponent("Makefile")
        let scriptURL = url.appendingPathComponent("run-emulator.sh")
        guard FileManager.default.fileExists(atPath: makefileURL.path) else {
            statusMessage = "OCS test project is missing its Makefile"
            return
        }
        guard FileManager.default.isExecutableFile(atPath: scriptURL.path) else {
            statusMessage = "OCS test project is missing run-emulator.sh"
            return
        }
        do {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/make")
            process.arguments = ["run"]
            process.currentDirectoryURL = url
            var environment = ProcessInfo.processInfo.environment
            let inheritedPath = environment["PATH"] ?? "/usr/bin:/bin:/usr/sbin:/sbin"
            environment["PATH"] = ["/opt/homebrew/bin", "/usr/local/bin", inheritedPath]
                .joined(separator: ":")
            process.environment = environment
            process.terminationHandler = { [weak self] process in
                guard process.terminationStatus != 0 else { return }
                Task { @MainActor in
                    self?.statusMessage = "OCS build or FS-UAE launch failed (exit \(process.terminationStatus))"
                }
            }
            try process.run()
            statusMessage = "Building and opening \(url.lastPathComponent) in FS-UAE"
        } catch {
            statusMessage = "FS-UAE launch failed: \(error)"
        }
    }

    func updateArrangementKeyboardColumnCount(_ count: Int) {
        arrangementKeyboardColumnCount = max(1, count)
    }

    func moveFocusedTrackerCursor(_ direction: TrackerCursorDirection) {
        switch focusedTrackerArea {
            case .library:
                moveInstrumentLibrarySelection(direction)
            case .pattern:
                movePatternCursor(direction)
            case .arrangement:
                if arrangementPaneShowsPatterns {
                    movePatternManagerSelection(direction)
                } else {
                    moveArrangementCursor(direction)
                }
            case .instruments:
                moveInstrumentSelection(direction)
        }
    }

    func moveFocusedTrackerPage(up: Bool) {
        switch focusedTrackerArea {
            case .library:
                moveInstrumentLibrarySelection(by: up ? -patternPageStep : patternPageStep)
            case .pattern:
                execute(.moveCursorRows, payload: .integer(up ? -patternPageStep : patternPageStep))
            case .arrangement:
                if arrangementPaneShowsPatterns {
                    movePatternManagerSelection(by: up ? -patternPageStep : patternPageStep)
                } else {
                    execute(.selectOrder, payload: .integer(state.cursor.order + (up ? -patternPageStep : patternPageStep)))
                }
            case .instruments:
                moveInstrumentSelection(by: up ? -patternPageStep : patternPageStep)
        }
    }

    func moveFocusedTrackerToBoundary(_ boundary: TrackerCursorBoundary) {
        switch focusedTrackerArea {
            case .library:
                if instrumentLibraryViewMode == .libraries {
                    guard let root = visibleInstrumentLibraryRootBoundary(boundary) else { return }
                    selectedInstrumentLibraryRootID = root.id
                } else {
                    guard let entry = visibleInstrumentLibraryBoundary(boundary) else { return }
                    selectedInstrumentLibraryEntryID = entry.id
                }
            case .pattern:
                execute(.moveCursorRows, payload: .integer(patternBoundaryRow(boundary) - state.cursor.row))
            case .arrangement:
                if arrangementPaneShowsPatterns {
                    movePatternManagerSelectionToBoundary(boundary)
                } else {
                    let order = boundary == .start ? 0 : max(0, state.song.orders.count - 1)
                    execute(.selectOrder, payload: .integer(order))
                }
            case .instruments:
                guard let instrument = visibleInstrumentBoundary(boundary) else { return }
                execute(.selectInstrument, payload: .integer(instrument))
        }
    }

    func playFocusedElement(looped: Bool) {
        switch focusedTrackerArea {
            case .library:
                previewSelectedInstrumentLibraryEntry(looped: looped)
            case .pattern:
                if looped {
                    auditionFocusedPatternChannel()
                } else {
                    auditionFocusedPatternRow()
                }
            case .arrangement:
                if arrangementPaneShowsPatterns {
                    playSelectedManagedPattern(looped: looped)
                } else {
                    playSelectedPattern(looped: looped)
                }
            case .instruments:
                previewSelectedInstrument(looped: looped)
        }
    }

    func transposeFocusedPatternNotes(by delta: Int) {
        guard delta != 0, canTransposeFocusedPatternNotes else { return }
        execute(.transposeFocusedNotes, payload: .integer(delta))
        auditionFocusedPatternTransposeResult()
    }

    func deleteFocusedSelection() {
        switch focusedTrackerArea {
            case .library:
                if instrumentLibraryViewMode == .libraries {
                    removeSelectedInstrumentLibraryRoot()
                } else {
                    statusMessage = "Switch to Libraries to remove a library"
                }
            case .pattern:
                if state.selectedPatternEvents != nil {
                    execute(.clearPatternEventRange)
                } else {
                    execute(.clearCell)
                }
            case .arrangement:
                // Every branch confirms — arrangement deletion is destructive
                // whether a range, the cursor position, or a pattern dies.
                if arrangementPaneShowsPatterns {
                    confirmAndDeleteSelectedManagedPatterns()
                } else {
                    confirmAndDeleteSelectedOrders()
                }
            case .instruments:
                confirmAndDeleteSelectedInstrument()
        }
    }

    // MARK: - Focus-routed edit verbs

    /// The universal Cut/Copy/Paste/Delete/Duplicate/Select-All verbs act on whatever
    /// object the focused area currently exposes. When a text field is editing, the
    /// verb defers to the standard text-editing responder instead (covers the menu-click
    /// case; the field editor already wins the keyboard equivalent on its own).

    private var editingTextResponderIsActive: Bool {
        guard let responder = NSApp.keyWindow?.firstResponder else { return false }
        return responder is NSTextView || responder is NSTextField
    }

    @discardableResult
    private func forwardToTextEditing(_ selector: Selector) -> Bool {
        guard editingTextResponderIsActive else { return false }
        return NSApp.sendAction(selector, to: nil, from: nil)
    }

    func editCopy() {
        guard !forwardToTextEditing(#selector(NSText.copy(_:))) else { return }
        switch focusedTrackerArea {
            case .pattern:
                copyPatternCell()
            case .instruments:
                copySelectedInstrument()
            case .arrangement:
                copySelectedOrders()
            case .library:
                break
        }
    }

    func editCut() {
        guard !forwardToTextEditing(#selector(NSText.cut(_:))) else { return }
        switch focusedTrackerArea {
            case .pattern:
                cutPatternCell()
            case .arrangement:
                cutSelectedOrders()
            case .instruments, .library:
                break
        }
    }

    func editPaste() {
        guard !forwardToTextEditing(#selector(NSText.paste(_:))) else { return }
        switch focusedTrackerArea {
            case .pattern:
                pastePatternCell()
            case .instruments:
                pasteInstrumentsFromClipboard()
            case .arrangement:
                pasteOrdersFromClipboard()
            case .library:
                break
        }
    }

    func editDelete() {
        guard !forwardToTextEditing(#selector(NSText.delete(_:))) else { return }
        deleteFocusedSelection()
    }

    func editDuplicate() {
        switch focusedTrackerArea {
            case .instruments:
                guard let index = state.selectedInstrument else { return }
                duplicateInstrument(at: index)
            case .arrangement:
                if arrangementPaneShowsPatterns {
                    duplicateSelectedManagedPatterns()
                } else {
                    duplicateSelectedOrders()
                }
            case .pattern, .library:
                break
        }
    }

    func editSelectAll() {
        guard !forwardToTextEditing(#selector(NSText.selectAll(_:))) else { return }
        switch focusedTrackerArea {
            case .pattern:
                let rowCount = currentPatternRowCount
                guard rowCount > 0 else { return }
                let selection = PatternEventSelection(anchorRow: 0, headRow: rowCount, channelScope: .allChannels)
                execute(.setPatternEventSelection, payload: .patternEventSelection(selection))
                statusMessage = "Selected all \(patternBlockDescription(rows: rowCount, channels: song.channelCount))"
            case .arrangement:
                if arrangementPaneShowsPatterns {
                    selectAllManagedPatterns()
                    return
                }
                let count = state.song.orders.count
                guard count > 0 else { return }
                execute(.setOrderSelection, payload: .orderSelection(OrderRangeSelection(anchorOrder: 0, headOrder: count - 1)))
                statusMessage = "Selected all \(count) positions"
            case .instruments, .library:
                break
        }
    }

    func selectEntirePatternChannel(_ channel: Int? = nil) {
        guard currentPatternRowCount > 0 else { return }
        let targetChannel = min(max(0, channel ?? state.cursor.channel), max(0, song.channelCount - 1))
        focusTrackerArea(.pattern)
        execute(.selectPatternChannelEvents, payload: .integer(targetChannel))
        statusMessage = "Selected Channel \(targetChannel + 1)"
    }

    func clearEntirePatternChannel(_ channel: Int? = nil) {
        guard currentPatternRowCount > 0 else { return }
        let targetChannel = min(max(0, channel ?? state.cursor.channel), max(0, song.channelCount - 1))
        focusTrackerArea(.pattern)
        execute(.clearPatternChannelEvents, payload: .integer(targetChannel))
        statusMessage = "Cleared Channel \(targetChannel + 1)"
    }

    // MARK: Edit-verb capability & labels (menu enablement + contextual titles)

    /// Snapshot of everything the main menu reads. The menu must observe this
    /// cached value instead of the live edit-verb properties: those read the
    /// cell under the cursor, and the playhead moves the cursor many times per
    /// second during playback — binding the menu to them would rebuild the
    /// entire menu bar on every row advance. The projection is recomputed on
    /// each relevant mutation but only republished when its value changes.
    struct MenuProjection: Equatable {
        var canEditCut = false
        var canEditCopy = false
        var canEditPaste = false
        var canEditDelete = false
        var canEditDuplicate = false
        var canEditSelectAll = false
        var canTransposeFocusedPatternNotes = false
        var editCutTitle = "Cut"
        var editCopyTitle = "Copy"
        var editPasteTitle = "Paste"
        var editDeleteTitle = "Delete"
        var editDuplicateTitle = "Duplicate"
    }

    private(set) var menuProjection = MenuProjection()

    private func refreshMenuProjection() {
        PaulinchePerformanceDiagnostics.measure("RefreshMenuProjection") {
            let projection = MenuProjection(
                canEditCut: canEditCut,
                canEditCopy: canEditCopy,
                canEditPaste: canEditPaste,
                canEditDelete: canEditDelete,
                canEditDuplicate: canEditDuplicate,
                canEditSelectAll: canEditSelectAll,
                canTransposeFocusedPatternNotes: canTransposeFocusedPatternNotes,
                editCutTitle: editCutTitle,
                editCopyTitle: editCopyTitle,
                editPasteTitle: editPasteTitle,
                editDeleteTitle: editDeleteTitle,
                editDuplicateTitle: editDuplicateTitle
            )
            guard menuProjection != projection else { return }
            menuProjection = projection
        }
    }

    var canEditCopy: Bool {
        switch focusedTrackerArea {
            case .pattern:     true
            case .instruments: state.selectedInstrument != nil
            case .arrangement: !state.song.orders.isEmpty
            case .library:     false
        }
    }

    var canEditCut: Bool {
        switch focusedTrackerArea {
            case .pattern:     true
            case .arrangement: state.song.orders.count > 1
            case .instruments, .library: false
        }
    }

    var canEditPaste: Bool {
        guard let editClipboard else { return false }
        switch focusedTrackerArea {
            case .pattern:
                switch editClipboard {
                    case .cell, .eventBlock:     return true
                    case .instruments, .orders:  return false
                }
            case .instruments:
                switch editClipboard {
                    case .instruments:                   return true
                    case .cell, .eventBlock, .orders:    return false
                }
            case .arrangement:
                switch editClipboard {
                    case .orders:                            return true
                    case .cell, .eventBlock, .instruments:   return false
                }
            case .library:
                return false
        }
    }

    var canEditDelete: Bool {
        switch focusedTrackerArea {
            case .pattern:     true
            case .instruments: state.selectedInstrument != nil
            case .arrangement: !state.song.orders.isEmpty
            case .library:     instrumentLibraryViewMode == .libraries
        }
    }

    var canEditDuplicate: Bool {
        switch focusedTrackerArea {
            case .instruments: state.selectedInstrument != nil
            case .arrangement: !state.song.orders.isEmpty
            case .pattern, .library: false
        }
    }

    var canEditSelectAll: Bool {
        switch focusedTrackerArea {
            case .pattern:     currentPatternRowCount > 0
            case .arrangement: !state.song.orders.isEmpty
            case .instruments, .library: false
        }
    }

    /// Noun for the object the source verbs (Copy/Cut/Delete/Duplicate) act on.
    private var focusedEditObjectNoun: String? {
        switch focusedTrackerArea {
            case .pattern:
                if let dimensions = selectedPatternDimensions {
                    patternBlockDescription(
                        rows: dimensions.rows,
                        channels: dimensions.channels,
                        capitalizesUnits: true
                    )
                } else {
                    "Cell"
                }
            case .instruments:
                state.selectedInstrument != nil ? "Instrument" : nil
            case .arrangement:
                if let count = selectedOrderCount, count > 1 { "\(count) Positions" } else { "Position" }
            case .library:
                nil
        }
    }

    /// Noun for what Paste would insert — derived from the clipboard, not the focus.
    private var clipboardObjectNoun: String? {
        switch editClipboard {
            case .cell:                  "Cell"
            case let .eventBlock(block): patternBlockDescription(
                rows: block.rowCount,
                channels: block.channelWidth,
                capitalizesUnits: true
            )
            case let .instruments(items): items.count == 1 ? "Instrument" : "\(items.count) Instruments"
            case let .orders(entries):   entries.count == 1 ? "Position" : "\(entries.count) Positions"
            case .none:                  nil
        }
    }

    private var selectedPatternDimensions: (rows: Int, channels: Int)? {
        guard let patternIndex = currentPatternIndex,
              let selection = selectedPatternEvents?.normalized(
                rowCount: song.patterns[patternIndex].rows.count,
                channelCount: song.channelCount
              ),
              let range = selection.rowRange(rowCount: song.patterns[patternIndex].rows.count)
        else { return nil }
        let channels = selection.channelScope.channelRange(channelCount: song.channelCount)
        return (range.count, channels.count)
    }

    private func patternBlockDescription(
        rows: Int,
        channels: Int,
        capitalizesUnits: Bool = false
    ) -> String {
        let rowUnit = switch (capitalizesUnits, rows == 1) {
            case (true, true): "Row"
            case (true, false): "Rows"
            case (false, true): "row"
            case (false, false): "rows"
        }
        let channelUnit = switch (capitalizesUnits, channels == 1) {
            case (true, true): "Channel"
            case (true, false): "Channels"
            case (false, true): "channel"
            case (false, false): "channels"
        }
        return "\(AppUnitFormatter.integer(channels, unit: channelUnit)) × \(AppUnitFormatter.integer(rows, unit: rowUnit))"
    }

    private var selectedOrderCount: Int? {
        selectedOrders?.orderRange(orderCount: song.orders.count)?.count
    }

    var editCopyTitle: String { focusedEditObjectNoun.map { "Copy \($0)" } ?? "Copy" }
    var editCutTitle: String { focusedEditObjectNoun.map { "Cut \($0)" } ?? "Cut" }
    var editPasteTitle: String { clipboardObjectNoun.map { "Paste \($0)" } ?? "Paste" }
    var editDeleteTitle: String { focusedEditObjectNoun.map { "Delete \($0)" } ?? "Delete" }
    var editDuplicateTitle: String {
        guard canEditDuplicate, let noun = focusedEditObjectNoun else { return "Duplicate" }
        return "Duplicate \(noun)"
    }

    func handleTrackerKeyboardEvent(_ event: NSEvent) -> Bool {
        guard !isImportingModule else { return false }
        guard shouldHandleTrackerKeyboardEvent(event) else { return false }
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        let semanticFlags = flags.subtracting([.numericPad, .function])
        if event.keyCode == 15, semanticFlags == [.command] {
            runFromStart()
            return true
        }
        // ⌘X/⌘C/⌘V deliberately fall through to the Edit-menu key equivalents
        // (editCut/Copy/Paste) so menu and shortcut share one focus-routed path.
        if semanticFlags == [.command, .shift], focusedTrackerArea == .pattern {
            switch event.keyCode {
                case TrackerKeyboardKey.up:
                    execute(.selectPatternRowsToBoundary, payload: .integer(-1))
                    return true
                case TrackerKeyboardKey.down:
                    execute(.selectPatternRowsToBoundary, payload: .integer(1))
                    return true
                default:
                    break
            }
        }
        if semanticFlags == [.command], focusedTrackerArea == .pattern {
            switch event.keyCode {
                case TrackerKeyboardKey.up:
                    execute(.nudgeCellRows, payload: .integer(-1))
                    return true
                case TrackerKeyboardKey.down:
                    execute(.nudgeCellRows, payload: .integer(1))
                    return true
                case TrackerKeyboardKey.left:
                    moveFocusedPatternCell(channelDelta: -1)
                    return true
                case TrackerKeyboardKey.right:
                    moveFocusedPatternCell(channelDelta: 1)
                    return true
                default:
                    break
            }
        }

        let hasShift = semanticFlags.contains(.shift)
        if semanticFlags.isDisjoint(with: [.command, .control]), handleFocusedOctaveKey(event) {
            return true
        }
        let hasOption = semanticFlags.contains(.option)
        guard semanticFlags.subtracting([.shift, .option]).isEmpty else { return false }

        if hasOption && focusedTrackerArea == .pattern {
            let semitones = hasShift ? 12 : 1
            switch event.keyCode {
                case TrackerKeyboardKey.up:
                    transposeFocusedPatternNotes(by: semitones)
                    return true
                case TrackerKeyboardKey.down:
                    transposeFocusedPatternNotes(by: -semitones)
                    return true
                default:
                    break
            }
        }

        if !hasShift {
            if handlePatternKeyEntry(event) {
                return true
            }
            if handleInstrumentLibraryKeyEntry(event) {
                return true
            }
        }

        switch event.keyCode {
            case 49:
                performTransportCommand(hasShift ? .transportRestartPosition : .transportPlay)
                return true
            case 48:
                if hasOption {
                    advanceTrackerFocus(reverse: hasShift)
                } else if focusedTrackerArea == .pattern {
                    movePatternColumnByTab(reverse: hasShift)
                } else {
                    return false
                }
                return true
            case TrackerKeyboardKey.returnKey where hasOption && focusedTrackerArea == .pattern,
                 TrackerKeyboardKey.keypadReturn where hasOption && focusedTrackerArea == .pattern:
                openInstrumentEditorForFocusedPatternInstrument()
                return true
            case TrackerKeyboardKey.returnKey, TrackerKeyboardKey.keypadReturn:
                playFocusedElement(looped: hasShift)
                return true
            case TrackerKeyboardKey.delete where hasOption && !hasShift && focusedTrackerArea == .pattern:
                execute(.clearFocusedField)
                return true
            case TrackerKeyboardKey.delete where hasShift && focusedTrackerArea == .pattern:
                execute(.clearCellAndMoveUp)
                return true
            case TrackerKeyboardKey.delete where !hasShift:
                deleteFocusedSelection()
                return true
            case TrackerKeyboardKey.up where hasShift && focusedTrackerArea == .pattern:
                extendPatternEventSelectionByRows(-1, allChannels: hasOption)
                return true
            case TrackerKeyboardKey.down where hasShift && focusedTrackerArea == .pattern:
                extendPatternEventSelectionByRows(1, allChannels: hasOption)
                return true
            case TrackerKeyboardKey.left where hasShift && focusedTrackerArea == .pattern:
                extendPatternEventSelectionByChannels(-1)
                return true
            case TrackerKeyboardKey.right where hasShift && focusedTrackerArea == .pattern:
                extendPatternEventSelectionByChannels(1)
                return true
            case TrackerKeyboardKey.left where hasShift && focusedTrackerArea == .arrangement:
                if arrangementPaneShowsPatterns {
                    extendPatternManagerSelection(.left)
                } else {
                    extendOrderSelection(by: -1)
                }
                return true
            case TrackerKeyboardKey.right where hasShift && focusedTrackerArea == .arrangement:
                if arrangementPaneShowsPatterns {
                    extendPatternManagerSelection(.right)
                } else {
                    extendOrderSelection(by: 1)
                }
                return true
            case TrackerKeyboardKey.up where hasShift && focusedTrackerArea == .arrangement:
                if arrangementPaneShowsPatterns {
                    extendPatternManagerSelection(.up)
                } else {
                    extendOrderSelection(by: -arrangementKeyboardColumnCount)
                }
                return true
            case TrackerKeyboardKey.down where hasShift && focusedTrackerArea == .arrangement:
                if arrangementPaneShowsPatterns {
                    extendPatternManagerSelection(.down)
                } else {
                    extendOrderSelection(by: arrangementKeyboardColumnCount)
                }
                return true
            case TrackerKeyboardKey.up where !hasShift:
                moveFocusedTrackerCursor(.up)
                return true
            case TrackerKeyboardKey.down where !hasShift:
                moveFocusedTrackerCursor(.down)
                return true
            case TrackerKeyboardKey.left where !hasShift:
                moveFocusedTrackerCursor(.left)
                return true
            case TrackerKeyboardKey.right where !hasShift:
                moveFocusedTrackerCursor(.right)
                return true
            case TrackerKeyboardKey.home where !hasShift:
                moveFocusedTrackerToBoundary(.start)
                return true
            case TrackerKeyboardKey.end where !hasShift:
                moveFocusedTrackerToBoundary(.end)
                return true
            case TrackerKeyboardKey.pageUp where !hasShift:
                moveFocusedTrackerPage(up: true)
                return true
            case TrackerKeyboardKey.pageDown where !hasShift:
                moveFocusedTrackerPage(up: false)
                return true
            default:
                return false
        }
    }

    func moveFocusedPatternCell(channelDelta: Int) {
        let destinationChannel = state.cursor.channel + channelDelta
        guard state.selectedPatternEvents != nil
            || (0..<state.song.channelCount).contains(destinationChannel)
        else { return }
        execute(.movePatternCell, payload: .patternCellMove(PatternCellMovePayload(
            sourceRow: state.cursor.row,
            sourceChannel: state.cursor.channel,
            destinationRow: state.cursor.row,
            destinationChannel: destinationChannel
        )))
    }

    func copyPatternCell() {
        if let block = selectedPatternEventBlock() {
            editClipboard = .eventBlock(block)
            statusMessage = "Copied \(patternBlockDescription(rows: block.rowCount, channels: block.channelWidth))"
            return
        }
        guard let cell = state.cell() else { return }
        editClipboard = .cell(cell)
        statusMessage = cell.isEmpty ? "Copied empty cell" : "Copied cell"
    }

    func cutPatternCell() {
        if let block = selectedPatternEventBlock() {
            editClipboard = .eventBlock(block)
            execute(.clearPatternEventRange)
            statusMessage = "Cut \(patternBlockDescription(rows: block.rowCount, channels: block.channelWidth))"
            return
        }
        guard let cell = state.cell() else { return }
        editClipboard = .cell(cell)
        execute(.clearCell)
        statusMessage = cell.isEmpty ? "Cut empty cell" : "Cut cell"
    }

    func pastePatternCell() {
        guard let editClipboard else {
            statusMessage = "Clipboard is empty"
            return
        }
        switch editClipboard {
            case let .cell(cell):
                execute(.pasteCell, payload: .patternCell(cell))
                statusMessage = cell.isEmpty ? "Pasted empty cell" : "Pasted cell"
            case let .eventBlock(block):
                execute(.pastePatternEventBlock, payload: .patternEventBlock(block))
                statusMessage = "Pasted \(patternBlockDescription(rows: block.rowCount, channels: block.channelWidth))"
            case .instruments:
                statusMessage = "Clipboard holds instruments, not pattern data"
            case .orders:
                statusMessage = "Clipboard holds positions, not pattern data"
        }
    }

    func copySelectedInstrument() {
        guard let index = state.selectedInstrument,
              state.song.instruments.indices.contains(index)
        else { return }
        let instrument = state.song.instruments[index]
        editClipboard = .instruments([instrument])
        statusMessage = "Copied instrument \(index + 1) \(instrument.name)"
    }

    func pasteInstrumentsFromClipboard() {
        guard case let .instruments(instruments)? = editClipboard, !instruments.isEmpty else {
            statusMessage = "Clipboard has no instruments"
            return
        }
        // Fresh identities so a paste never collides with the copied source's UUID.
        let copies = instruments.map { $0.duplicated() }
        execute(.importSampleInstruments, payload: .instruments(copies))
        statusMessage = copies.count == 1 ? "Pasted instrument" : "Pasted \(copies.count) instruments"
    }

    // MARK: - Arranger position selection & clipboard

    /// The `OrderEntry` values an arranger verb targets: the selected range, or the
    /// single cursor position when no range is active.
    private var selectedOrderEntries: [OrderEntry] {
        let count = state.song.orders.count
        guard count > 0 else { return [] }
        let range: ClosedRange<Int>
        if let selection = state.selectedOrders, let selected = selection.orderRange(orderCount: count) {
            range = selected
        } else {
            let order = min(max(0, state.cursor.order), count - 1)
            range = order...order
        }
        return range.compactMap { state.song.orders.indices.contains($0) ? state.song.orders[$0] : nil }
    }

    func copySelectedOrders() {
        let entries = selectedOrderEntries
        guard !entries.isEmpty else { return }
        editClipboard = .orders(entries)
        statusMessage = entries.count == 1 ? "Copied position" : "Copied \(entries.count) positions"
    }

    func cutSelectedOrders() {
        let entries = selectedOrderEntries
        guard !entries.isEmpty, state.song.orders.count > 1 else { return }
        editClipboard = .orders(entries)
        execute(.deleteOrderRange)
        statusMessage = entries.count == 1 ? "Cut position" : "Cut \(entries.count) positions"
    }

    func pasteOrdersFromClipboard() {
        guard case let .orders(entries)? = editClipboard, !entries.isEmpty else {
            statusMessage = "Clipboard has no positions"
            return
        }
        execute(.pasteOrders, payload: .orders(entries))
        statusMessage = entries.count == 1 ? "Pasted position" : "Pasted \(entries.count) positions"
    }

    func duplicateSelectedOrders() {
        let count = selectedOrderEntries.count
        guard count > 0 else { return }
        execute(.duplicateOrderRange)
        statusMessage = count == 1 ? "Duplicated position" : "Duplicated \(count) positions"
    }

    /// Whether an arranger position tile should render as selected — a member of the
    /// active range, or the cursor position when no range is set.
    func isOrderPositionSelected(_ index: Int) -> Bool {
        if let selection = state.selectedOrders {
            return selection.contains(order: index, orderCount: state.song.orders.count)
        }
        return cursorOrder == index
    }

    /// Plain click on an arranger position (or Shift-click to extend the range).
    func selectOrderPosition(_ index: Int, extendingRange: Bool) {
        focusTrackerArea(.arrangement)
        if extendingRange {
            extendOrderSelection(toOrder: index)
        } else {
            execute(.selectOrder, payload: .integer(index))
        }
    }

    private var orderSelectionAnchor: Int {
        state.selectedOrders?.anchorOrder ?? state.cursor.order
    }

    private var orderSelectionHead: Int {
        state.selectedOrders?.headOrder ?? state.cursor.order
    }

    func extendOrderSelection(toOrder index: Int) {
        let count = state.song.orders.count
        guard count > 0 else { return }
        let clamped = min(max(0, index), count - 1)
        execute(.setOrderSelection, payload: .orderSelection(
            OrderRangeSelection(anchorOrder: orderSelectionAnchor, headOrder: clamped)
        ))
    }

    func extendOrderSelection(by delta: Int) {
        let count = state.song.orders.count
        guard count > 0 else { return }
        let newHead = min(max(0, orderSelectionHead + delta), count - 1)
        execute(.setOrderSelection, payload: .orderSelection(
            OrderRangeSelection(anchorOrder: orderSelectionAnchor, headOrder: newHead)
        ))
    }

    /// Mouse-lasso drag over the arranger grid: anchor at the press tile, head at
    /// the tile currently under the pointer.
    func updateMouseOrderSelection(anchor: Int, current: Int) {
        focusTrackerArea(.arrangement)
        let count = state.song.orders.count
        guard count > 0 else { return }
        execute(.setOrderSelection, payload: .orderSelection(
            OrderRangeSelection(
                anchorOrder: min(max(0, anchor), count - 1),
                headOrder: min(max(0, current), count - 1)
            )
        ))
    }

    func selectPatternCell(row: Int, channel: Int, field: TrackerField?, extendingRange: Bool, allChannels: Bool) {
        focusTrackerArea(.pattern)
        if extendingRange {
            extendPatternEventSelection(toRow: row, channel: channel, allChannels: allChannels)
            return
        }
        execute(.clearPatternEventSelection)
        execute(.moveCursorRows, payload: .integer(row - state.cursor.row))
        execute(.selectChannel, payload: .integer(channel))
        if let field {
            execute(.selectField, payload: .integer(field.rawValue))
        }
        auditionPatternCell(row: row, channel: channel)
    }

    func applyPatternComposition(
        _ recipe: PatternCompositionRecipe,
        row: Int,
        channel: Int,
        scope explicitScope: PatternCompositionScope? = nil
    ) {
        focusTrackerArea(.pattern)
        pendingPatternCompositionConflict = nil
        guard song.orders.indices.contains(cursor.order) else {
            statusMessage = "No arrangement position selected"
            return
        }
        let source = PatternTimelineLocation(
            order: cursor.order,
            row: row,
            channel: channel,
            patternID: song.orders[cursor.order].patternID
        )
        let scope = explicitScope ?? patternCompositionScope(for: recipe, row: row, channel: channel)

        do {
            let plan = try makePatternCompositionPlan(
                recipe,
                source: source,
                scope: scope,
                effectConflictPolicy: .replaceMatchingCommand
            )
            guard !plan.edits.isEmpty else {
                statusMessage = plan.delayReport == nil
                    ? compositionAlreadyAppliedMessage(for: recipe)
                    : compositionSuccessMessage(for: plan)
                return
            }
            execute(.applyPatternComposition, payload: .patternCompositionPlan(plan))
            statusMessage = compositionSuccessMessage(for: plan)
        } catch let error as PatternCompositionToolError {
            switch error {
                case .occupiedEffect, .occupiedVolume:
                    presentPatternCompositionConflict(
                        recipe,
                        source: source,
                        scope: scope
                    )
                default:
                    statusMessage = compositionErrorMessage(for: error)
            }
        } catch {
            statusMessage = "Composition tool failed: \(error.localizedDescription)"
        }
    }

    private func makePatternCompositionPlan(
        _ recipe: PatternCompositionRecipe,
        source: PatternTimelineLocation,
        scope: PatternCompositionScope,
        effectConflictPolicy: PatternCompositionEffectConflictPolicy
    ) throws -> PatternCompositionPlan {
        if case let .insertDelay(settings) = recipe {
            let selection: PatternEventSelection?
            if case .selectedRows = scope,
               let patternIndex = song.patterns.firstIndex(where: { $0.id == source.patternID }),
               let normalized = selectedPatternEvents?.normalized(
                   rowCount: song.patterns[patternIndex].rows.count,
                   channelCount: song.channelCount
               ),
               normalized.contains(
                   row: source.row,
                   channel: source.channel,
                   rowCount: song.patterns[patternIndex].rows.count,
                   channelCount: song.channelCount
               )
            {
                selection = normalized
            } else {
                selection = nil
            }
            return try PatternCompositionTools.planDelay(
                settings,
                in: song,
                from: source,
                selection: selection
            )
        }
        if case let .convertSelectionToLegato(arrival) = recipe {
            guard let patternIndex = song.patterns.firstIndex(where: { $0.id == source.patternID }),
                  let selection = selectedPatternEvents?.normalized(
                      rowCount: song.patterns[patternIndex].rows.count,
                      channelCount: song.channelCount
                  ),
                  selection.contains(
                      row: source.row,
                      channel: source.channel,
                      rowCount: song.patterns[patternIndex].rows.count,
                      channelCount: song.channelCount
                  )
            else { throw PatternCompositionToolError.invalidRowSelection }
            return try PatternCompositionTools.planLegatoSelection(
                arrival: arrival,
                in: song,
                at: source.order,
                selection: selection,
                effectConflictPolicy: effectConflictPolicy
            )
        }
        if case let .nativeNoteOff(decrescendo) = recipe, decrescendo {
            guard let patternIndex = song.patterns.firstIndex(where: { $0.id == source.patternID }),
                  let selection = selectedPatternEvents?.normalized(
                      rowCount: song.patterns[patternIndex].rows.count,
                      channelCount: song.channelCount
                  ),
                  selection.contains(
                      row: source.row,
                      channel: source.channel,
                      rowCount: song.patterns[patternIndex].rows.count,
                      channelCount: song.channelCount
                  )
            else {
                return try PatternCompositionTools.plan(
                    recipe,
                    in: song,
                    from: source,
                    scope: scope,
                    effectConflictPolicy: effectConflictPolicy
                )
            }
            return try PatternCompositionTools.planNativeNoteOffSelection(
                decrescendo: true,
                in: song,
                at: source.order,
                selection: selection,
                effectConflictPolicy: effectConflictPolicy
            )
        }
        return try PatternCompositionTools.plan(
            recipe,
            in: song,
            from: source,
            scope: scope,
            effectConflictPolicy: effectConflictPolicy
        )
    }

    func continuePattern(row explicitRow: Int? = nil, channel explicitChannel: Int? = nil) {
        focusTrackerArea(.pattern)
        guard song.orders.indices.contains(cursor.order),
              let patternIndex = currentPatternIndex
        else {
            statusMessage = "No arrangement position selected"
            return
        }

        let pattern = song.patterns[patternIndex]
        let row = min(max(0, explicitRow ?? cursor.row), pattern.rows.count - 1)
        let channel = min(max(0, explicitChannel ?? cursor.channel), song.channelCount - 1)
        let source = PatternTimelineLocation(
            order: cursor.order,
            row: row,
            channel: channel,
            patternID: song.orders[cursor.order].patternID
        )

        do {
            let plan = try PatternContinuationTools.plan(
                in: song,
                from: source,
                targetRows: patternContinuationTargetRows(
                    startingAt: row,
                    channel: channel,
                    patternIndex: patternIndex
                )
            )
            execute(.applyPatternContinuation, payload: .patternContinuationPlan(plan))
            statusMessage = patternContinuationSuccessMessage(for: plan)
        } catch let error as PatternContinuationToolError {
            statusMessage = patternContinuationErrorMessage(for: error)
        } catch {
            statusMessage = "Continue failed: \(error.localizedDescription)"
        }
    }

    private func patternContinuationTargetRows(
        startingAt row: Int,
        channel: Int,
        patternIndex: Int
    ) -> Range<Int>? {
        let pattern = song.patterns[patternIndex]
        guard let selection = selectedPatternEvents?.normalized(
            rowCount: pattern.rows.count,
            channelCount: song.channelCount
        ),
              selection.contains(
                row: row,
                channel: channel,
                rowCount: pattern.rows.count,
                channelCount: song.channelCount
              ),
              let rows = selection.rowRange(rowCount: pattern.rows.count),
              rows.lowerBound == row
        else { return nil }
        return rows
    }

    private func patternContinuationSuccessMessage(for plan: PatternContinuationPlan) -> String {
        let strategy = switch plan.analysis.strategy {
            case .matchedCycle:
                "matched"
            case .transposedCycle:
                "transposed \(plan.analysis.pitchDelta.signedSummary)"
            case .repeatedPhrase:
                "repeated"
        }
        let droppedEffectUnit = plan.analysis.droppedEffectCount == 1 ? "unsafe effect" : "unsafe effects"
        let skipped = plan.analysis.droppedEffectCount > 0
            ? "; skipped \(AppUnitFormatter.integer(plan.analysis.droppedEffectCount, unit: droppedEffectUnit))"
            : ""
        let phraseRowUnit = plan.analysis.phraseLength == 1 ? "row" : "rows"
        let targetRowUnit = plan.targetRows.count == 1 ? "row" : "rows"
        let phraseRows = AppUnitFormatter.integer(plan.analysis.phraseLength, unit: phraseRowUnit)
        let targetRows = AppUnitFormatter.integer(plan.targetRows.count, unit: targetRowUnit)
        return "Continued motif of \(phraseRows) across \(targetRows) (\(strategy))\(skipped)"
    }

    private func patternContinuationErrorMessage(for error: PatternContinuationToolError) -> String {
        switch error {
            case .invalidSource:
                "The Continue cursor position is no longer available"
            case .invalidTargetRange:
                "Continue needs at least one target row inside the current pattern"
            case .insufficientHistory:
                "Continue needs musical events before the cursor"
            case .noContinuableEvents:
                "No continuable motif was found before the cursor"
            case let .occupiedTarget(row, channel):
                "Continue stopped at occupied row \(String(format: "%02X", row)), channel \(channel + 1)"
            case let .noteOutOfRange(midiNote):
                "Continue would create an out-of-range MIDI note (\(midiNote))"
        }
    }

    private func presentPatternCompositionConflict(
        _ recipe: PatternCompositionRecipe,
        source: PatternTimelineLocation,
        scope: PatternCompositionScope
    ) {
        do {
            let plan = try makePatternCompositionPlan(
                recipe,
                source: source,
                scope: scope,
                effectConflictPolicy: .replaceAll
            )
            let volumeConflictCount = plan.edits.count { edit in
                edit.originalCell.volume != nil
                    && edit.originalCell.volume != edit.replacementCell.volume
            }
            let effectConflictCount = plan.edits.count { edit in
                edit.originalCell.effect != nil
                    && edit.originalCell.effect != edit.replacementCell.effect
            }
            pendingPatternCompositionConflict = PendingPatternCompositionConflict(
                plan: plan,
                volumeConflictCount: volumeConflictCount,
                effectConflictCount: effectConflictCount
            )
        } catch let error as PatternCompositionToolError {
            statusMessage = compositionErrorMessage(for: error)
        } catch {
            statusMessage = "Composition tool failed: \(error.localizedDescription)"
        }
    }

    func confirmPatternCompositionConflict() {
        guard let conflict = pendingPatternCompositionConflict else { return }
        pendingPatternCompositionConflict = nil
        execute(.applyPatternComposition, payload: .patternCompositionPlan(conflict.plan))
        statusMessage = compositionSuccessMessage(for: conflict.plan)
    }

    func cancelPatternCompositionConflict() {
        guard pendingPatternCompositionConflict != nil else { return }
        pendingPatternCompositionConflict = nil
        statusMessage = "Composition tool cancelled"
    }

    func patternCompositionConflictMessage(_ conflict: PendingPatternCompositionConflict) -> String {
        var conflicts: [String] = []
        if conflict.volumeConflictCount > 0 {
            conflicts.append(AppUnitFormatter.integer(
                conflict.volumeConflictCount,
                unit: conflict.volumeConflictCount == 1 ? "volume value" : "volume values"
            ))
        }
        if conflict.effectConflictCount > 0 {
            conflicts.append(AppUnitFormatter.integer(
                conflict.effectConflictCount,
                unit: conflict.effectConflictCount == 1 ? "effect" : "effects"
            ))
        }
        let summary = conflicts.joined(separator: " and ")
        let channels = conflict.plan.edits.map(\.channel)
        let channelDescription: String
        if let first = channels.min(), let last = channels.max(), first != last {
            channelDescription = "channels \(first + 1)-\(last + 1)"
        } else {
            channelDescription = "channel \((channels.first ?? conflict.plan.source.location.channel) + 1)"
        }
        return "\(compositionRecipeName(conflict.plan.recipe)) would overwrite \(summary) in \(channelDescription). This can be undone."
    }

    func presentPatternModulationEditor(_ kind: PatternModulationKind, row: Int, channel: Int) {
        focusTrackerArea(.pattern)
        let prototype: PatternCompositionRecipe = switch kind {
            case .vibrato: .vibratoToNextNote(parameter: 0x35)
            case .tremolo: .tremoloToNextNote(parameter: 0x35)
        }
        pendingPatternModulationEditor = PatternModulationEditorModel(
            kind: kind,
            row: row,
            channel: channel,
            scope: patternCompositionScope(for: prototype, row: row, channel: channel)
        )
    }

    func commitPatternModulationEditor(_ editor: PatternModulationEditorModel) {
        let recipe: PatternCompositionRecipe = switch editor.kind {
            case .vibrato: .vibratoToNextNote(parameter: editor.parameter)
            case .tremolo: .tremoloToNextNote(parameter: editor.parameter)
        }
        pendingPatternModulationEditor = nil
        applyPatternComposition(recipe, row: editor.row, channel: editor.channel, scope: editor.scope)
    }

    func presentPatternGateEditor(row: Int, channel: Int) {
        focusTrackerArea(.pattern)
        let prototype = PatternCompositionRecipe.rhythmicGate(
            PatternGatePattern(steps: [true, false])
        )
        pendingPatternGateEditor = PatternGateEditorModel(
            row: row,
            channel: channel,
            scope: patternCompositionScope(for: prototype, row: row, channel: channel)
        )
    }

    func commitPatternGateEditor(_ editor: PatternGateEditorModel) {
        stopPatternGatePreview()
        pendingPatternGateEditor = nil
        applyPatternComposition(
            .rhythmicGate(editor.gatePattern),
            row: editor.row,
            channel: editor.channel,
            scope: editor.scope
        )
    }

    func dismissPatternGateEditor() {
        stopPatternGatePreview()
        pendingPatternGateEditor = nil
    }

    func presentPatternDelayEditor(row: Int, channel: Int) {
        focusTrackerArea(.pattern)
        let prototype = PatternCompositionRecipe.insertDelay(PatternDelaySettings())
        pendingPatternDelayEditor = PatternDelayEditorModel(
            row: row,
            channel: channel,
            scope: patternCompositionScope(for: prototype, row: row, channel: channel)
        )
    }

    func commitPatternDelayEditor(_ editor: PatternDelayEditorModel) {
        pendingPatternDelayEditor = nil
        applyPatternComposition(
            .insertDelay(editor.settings),
            row: editor.row,
            channel: editor.channel,
            scope: editor.scope
        )
    }

    private func previewPatternGate(_ request: PatternGatePreviewRequest) {
        if isTransportActive {
            stop()
        }
        guard song.orders.indices.contains(cursor.order) else {
            stopPatternGatePreview()
            statusMessage = "No arrangement position selected"
            return
        }

        let source = PatternTimelineLocation(
            order: cursor.order,
            row: request.row,
            channel: request.channel,
            patternID: song.orders[cursor.order].patternID
        )

        do {
            let plan = try PatternCompositionTools.plan(
                .rhythmicGate(request.pattern),
                in: song,
                from: source,
                scope: request.scope,
                effectConflictPolicy: .replaceAll
            )
            guard let patternIndex = song.patterns.firstIndex(where: { $0.id == plan.source.location.patternID }),
                  let instrument = effectiveInstrument(
                    patternIndex: patternIndex,
                    row: plan.source.location.row,
                    channel: plan.source.location.channel,
                    cell: plan.source.cell
                  )
            else {
                stopPatternGatePreview()
                statusMessage = "Gate preview needs an instrument for the source note"
                return
            }

            let previewSong = try PatternGatePreviewBuilder.makeSong(
                pattern: request.pattern,
                note: plan.source.note,
                amigaPeriod: plan.source.cell.amigaPeriod,
                instrument: instrument,
                tempo: song.tempo,
                speed: song.speed,
                playbackMode: song.playbackMode,
                groove: song.groove
            )
            stopPatternAudition()
            stopInstrumentPreview()
            stopInstrumentLibraryPreview()
            try patternGatePreviewEngine.play(
                song: previewSong,
                loopMode: .pattern,
                stereoSeparation: stereoSeparationStorage,
                wavetableHeadroom: wavetableHeadroomStorage,
                masterGain: masterGainStorage
            )
            isPatternGatePreviewPlaying = true
            statusMessage = "Previewing rhythmic gate"
        } catch let error as PatternCompositionToolError {
            stopPatternGatePreview()
            statusMessage = compositionErrorMessage(for: error)
        } catch {
            stopPatternGatePreview()
            statusMessage = "Gate preview failed: \(error.localizedDescription)"
        }
    }

    private func stopPatternGatePreview() {
        patternGatePreviewEngine.stop()
        isPatternGatePreviewPlaying = false
    }

    private func compositionSuccessMessage(for plan: PatternCompositionPlan) -> String {
        let source = plan.source.note.trackerName
        let destination = plan.destination?.note.trackerName
        let span = compositionSpanDescription(for: plan)
        switch plan.recipe {
            case .crescendo:
                let firstRow = plan.edits.map(\.row).min() ?? plan.source.location.row
                let lastRow = plan.edits.map(\.row).max() ?? firstRow
                let rowCount = lastRow - firstRow + 1
                return "Moved \(source) to the start and inserted crescendo across \(AppUnitFormatter.integer(rowCount, unit: "rows"))"
            case let .glideToNextNote(arrival):
                let speed = plan.glideSpeed.map { String(format: "%02X", $0) } ?? "--"
                let arrivalName = arrival == .legato ? "legato" : "with arrival retrigger"
                return "Inserted \(arrivalName) glide \(source) → \(destination ?? "--"), G\(speed) across \(AppUnitFormatter.integer(plan.edits.count, unit: "rows"))"
            case let .convertSelectionToLegato(arrival):
                let count = plan.glideCount ?? 0
                let mode = switch arrival {
                    case .legato: "without retrigger"
                    case .retrigger: "with note retrigger"
                    case .tie: "as tied notes"
                }
                return "Connected \(AppUnitFormatter.integer(count, unit: count == 1 ? "note transition" : "note transitions")) \(mode)"
            case let .arpeggioToNextNote(chord):
                return "Inserted \(compositionChordName(chord)) arpeggio \(span)"
            case .vibratoToNextNote:
                return "Inserted vibrato \(span)"
            case .tremoloToNextNote:
                return "Inserted tremolo \(span)"
            case let .rhythmicGate(pattern):
                let rate = pattern.rate == .row ? "" : " at \(pattern.rate.multiplier)× rate"
                return "Inserted \(pattern.steps.count)-step rhythmic gate\(rate) \(span)"
            case .insertDelay:
                let report = plan.delayReport ?? PatternDelayReport(
                    sourceCount: 1,
                    insertedCount: plan.edits.count,
                    occupiedCount: 0,
                    clippedCount: 0
                )
                var message = "Inserted \(AppUnitFormatter.integer(report.insertedCount, unit: report.insertedCount == 1 ? "delay repeat" : "delay repeats")) from \(AppUnitFormatter.integer(report.sourceCount, unit: report.sourceCount == 1 ? "source note" : "source notes"))"
                let skipped = report.occupiedCount + report.clippedCount
                if skipped > 0 {
                    message += "; skipped \(AppUnitFormatter.integer(skipped, unit: skipped == 1 ? "target" : "targets"))"
                }
                return message
            case let .nativeNoteOff(decrescendo):
                guard decrescendo else {
                    return "Inserted Paulinche note off"
                }
                let channelCount = Set(plan.edits.map(\.channel)).count
                return channelCount == 1
                    ? "Inserted decrescendo and Paulinche note off at the selection end"
                    : "Inserted decrescendos and Paulinche note offs in \(channelCount) selected channels"
        }
    }

    private func compositionAlreadyAppliedMessage(for recipe: PatternCompositionRecipe) -> String {
        "\(compositionRecipeName(recipe)) is already present"
    }

    private func compositionRecipeName(_ recipe: PatternCompositionRecipe) -> String {
        switch recipe {
            case .crescendo:
                "Crescendo"
            case .glideToNextNote:
                "Glide"
            case .convertSelectionToLegato:
                "Convert selection to legato"
            case let .arpeggioToNextNote(chord):
                "\(compositionChordName(chord).capitalized) arpeggio"
            case .vibratoToNextNote:
                "Vibrato"
            case .tremoloToNextNote:
                "Tremolo"
            case .rhythmicGate:
                "Rhythmic gate"
            case .insertDelay:
                "Insert delay"
            case let .nativeNoteOff(decrescendo):
                decrescendo ? "Decrescendo and Paulinche note off" : "Paulinche note off"
        }
    }

    private func compositionSpanDescription(for plan: PatternCompositionPlan) -> String {
        switch plan.scope {
            case .toNextNote:
                if let destination = plan.destination?.note.trackerName {
                    return "through \(destination)"
                }
                return "to the next note"
            case let .selectedRows(rows):
                return "across the rectangle’s \(AppUnitFormatter.integer(rows.count, unit: "rows"))"
        }
    }

    private func patternCompositionScope(
        for recipe: PatternCompositionRecipe,
        row: Int,
        channel: Int
    ) -> PatternCompositionScope {
        guard recipe.supportsRowSelection,
              let patternIndex = currentPatternIndex,
              let selection = selectedPatternEvents?.normalized(
                rowCount: song.patterns[patternIndex].rows.count,
                channelCount: song.channelCount
              ),
              selection.contains(
                row: row,
                channel: channel,
                rowCount: song.patterns[patternIndex].rows.count,
                channelCount: song.channelCount
              ),
              let rows = selection.rowRange(rowCount: song.patterns[patternIndex].rows.count)
        else { return .toNextNote }
        return .selectedRows(rows)
    }

    private func compositionErrorMessage(for error: PatternCompositionToolError) -> String {
        switch error {
            case .invalidSource:
                "The selected pattern cell is no longer available"
            case .sourceHasNoNote:
                "Composition tools require a note at the clicked cell"
            case .previousGlideNoteNotFound:
                "Glide needs a previous note in this channel"
            case .previousGateNoteNotFound:
                "Rhythmic gate needs a held note before the selection"
            case .previousNoteOffNoteNotFound:
                "Paulinche note off needs a held note in this channel"
            case .nextNoteNotFound:
                "No next note exists in this channel"
            case let .nextNoteRequiresArrangementDecision(destination):
                "Next note is at position \(String(format: "%02d", destination.order)), row \(String(format: "%02X", destination.row)); choose how to handle the pattern boundary first"
            case let .selectionEndHasNoNote(row, channel):
                "Crescendo needs a note at selection-end row \(String(format: "%02X", row)), channel \(channel + 1)"
            case .invalidRowSelection:
                "The selected rectangle is no longer available"
            case .insufficientRows:
                "The next note is too close for this composition tool"
            case let .occupiedNote(row, channel):
                "Crescendo range already contains a note at row \(String(format: "%02X", row)), channel \(channel + 1)"
            case let .occupiedInstrument(row, channel):
                "Crescendo range contains an instrument change at row \(String(format: "%02X", row)), channel \(channel + 1)"
            case let .occupiedEffect(row, channel):
                "Effect conflict at row \(String(format: "%02X", row)), channel \(channel + 1)"
            case let .occupiedVolume(row, channel):
                "Volume conflict at row \(String(format: "%02X", row)), channel \(channel + 1)"
            case let .glideTooSteep(requiredSpeed):
                "The glide needs speed \(requiredSpeed), beyond the Gxx range"
            case .selectionNeedsMultipleNotes:
                "Convert Selection to Legato needs at least two selected notes in one channel"
            case .selectionHasNoNotes:
                "Insert Delay needs at least one note in the selected rectangle"
            case let .retriggerGlideNeedsGap(row, channel):
                "Retrigger legato needs an empty lead-in row before row \(String(format: "%02X", row)), channel \(channel + 1)"
        }
    }

    private func compositionChordName(_ chord: PatternArpeggioChord) -> String {
        switch chord {
            case .major: "major"
            case .minor: "minor"
            case .suspendedSecond: "sus2"
            case .suspendedFourth: "sus4"
            case .diminished: "diminished"
            case .augmented: "augmented"
        }
    }

    /// Left-clicking a row number moves the cursor to that row and previews the
    /// whole row — every channel — rather than the single cell the row gutter
    /// would otherwise snap onto.
    func selectPatternRow(row: Int) {
        focusTrackerArea(.pattern)
        execute(.clearPatternEventSelection)
        execute(.moveCursorRows, payload: .integer(row - state.cursor.row))
        auditionFocusedPatternRow()
    }

    func updateMousePatternEventSelection(
        anchorRow: Int,
        currentRow: Int,
        anchorChannel: Int,
        currentChannel: Int,
        allChannels: Bool
    ) {
        focusTrackerArea(.pattern)
        let rowCount = currentPatternRowCount
        guard rowCount > 0 else { return }
        let clampedAnchor = min(max(0, anchorRow), rowCount - 1)
        let clampedCurrent = min(max(0, currentRow), rowCount - 1)
        let channelScope = patternEventChannelScope(
            anchor: anchorChannel,
            head: currentChannel,
            allChannels: allChannels
        )
        let selection: PatternEventSelection
        if clampedCurrent >= clampedAnchor {
            selection = PatternEventSelection(
                anchorRow: clampedAnchor,
                headRow: min(rowCount, clampedCurrent + 1),
                channelScope: channelScope
            )
        } else {
            selection = PatternEventSelection(
                anchorRow: min(rowCount, clampedAnchor + 1),
                headRow: clampedCurrent,
                channelScope: channelScope
            )
        }
        execute(.setPatternEventSelection, payload: .patternEventSelection(selection))
    }

    private func extendPatternEventSelectionByRows(_ delta: Int, allChannels: Bool) {
        guard delta != 0 else { return }
        let rowCount = currentPatternRowCount
        guard rowCount > 0 else { return }
        let existing = state.selectedPatternEvents
        let anchor = existing?.anchorRow ?? state.cursor.row
        let currentHead = existing?.headRow ?? state.cursor.row
        let nextHead = min(max(0, currentHead + delta), rowCount)
        let scope: PatternEventChannelScope
        if allChannels {
            scope = .allChannels
        } else if let existing {
            scope = existing.channelScope
        } else {
            scope = .channel(state.cursor.channel)
        }
        execute(.setPatternEventSelection, payload: .patternEventSelection(PatternEventSelection(
            anchorRow: anchor,
            headRow: nextHead,
            channelScope: scope
        )))
    }

    private func extendPatternEventSelectionByChannels(_ delta: Int) {
        guard delta != 0 else { return }
        let rowCount = currentPatternRowCount
        let channelCount = max(1, state.song.channelCount)
        guard rowCount > 0 else { return }

        let existing = state.selectedPatternEvents
        let anchorRow = existing?.anchorRow ?? state.cursor.row
        let headRow = existing?.headRow ?? min(rowCount, state.cursor.row + 1)
        let anchorChannel = existing?.channelScope.anchorChannel(channelCount: channelCount) ?? state.cursor.channel
        let currentHeadChannel = existing?.channelScope.headChannel(channelCount: channelCount) ?? state.cursor.channel
        let nextHeadChannel = min(max(0, currentHeadChannel + delta), channelCount - 1)
        let scope = patternEventChannelScope(
            anchor: anchorChannel,
            head: nextHeadChannel,
            allChannels: false
        )
        execute(.setPatternEventSelection, payload: .patternEventSelection(PatternEventSelection(
            anchorRow: anchorRow,
            headRow: headRow,
            channelScope: scope
        )))
    }

    private func extendPatternEventSelection(toRow row: Int, channel: Int, allChannels: Bool) {
        let rowCount = currentPatternRowCount
        guard rowCount > 0 else { return }
        let existing = state.selectedPatternEvents
        let anchor = existing?.anchorRow ?? state.cursor.row
        let clampedRow = min(max(0, row), rowCount - 1)
        let head = clampedRow >= anchor ? min(rowCount, clampedRow + 1) : clampedRow
        let anchorChannel = existing?.channelScope.anchorChannel(channelCount: state.song.channelCount)
            ?? state.cursor.channel
        let scope = patternEventChannelScope(
            anchor: anchorChannel,
            head: channel,
            allChannels: allChannels
        )
        execute(.setPatternEventSelection, payload: .patternEventSelection(PatternEventSelection(
            anchorRow: anchor,
            headRow: head,
            channelScope: scope
        )))
    }

    private func patternEventChannelScope(
        anchor: Int,
        head: Int,
        allChannels: Bool
    ) -> PatternEventChannelScope {
        guard !allChannels else { return .allChannels }
        let lastChannel = max(0, state.song.channelCount - 1)
        let clampedAnchor = min(max(0, anchor), lastChannel)
        let clampedHead = min(max(0, head), lastChannel)
        return clampedAnchor == clampedHead
            ? .channel(clampedAnchor)
            : .channels(anchor: clampedAnchor, head: clampedHead)
    }

    private func selectedPatternEventBlock() -> PatternEventBlock? {
        guard let patternIndex = currentPatternIndex,
              let selection = selectedPatternEvents?.normalized(
                rowCount: song.patterns[patternIndex].rows.count,
                channelCount: song.channelCount
              ),
              let rowRange = selection.rowRange(rowCount: song.patterns[patternIndex].rows.count)
        else { return nil }

        let channels = Array(selection.channelScope.channelRange(channelCount: song.channelCount))

        let rows = rowRange.map { rowIndex in
            channels.map { channel in
                guard song.patterns[patternIndex].rows.indices.contains(rowIndex),
                      song.patterns[patternIndex].rows[rowIndex].cells.indices.contains(channel)
                else { return PatternCell() }
                return song.patterns[patternIndex].rows[rowIndex].cells[channel]
            }
        }
        let block = PatternEventBlock(rows: rows)
        return block.isEmpty ? nil : block
    }

    private var hasFocusedPatternNotes: Bool {
        guard let patternIndex = currentPatternIndex else { return false }

        if let selection = selectedPatternEvents?.normalized(
            rowCount: song.patterns[patternIndex].rows.count,
            channelCount: song.channelCount
        ) {
            guard let rowRange = selection.rowRange(rowCount: song.patterns[patternIndex].rows.count) else {
                return false
            }
            let channels = selectedPatternEventChannels(for: selection)
            for rowIndex in rowRange where song.patterns[patternIndex].rows.indices.contains(rowIndex) {
                for channel in channels where song.patterns[patternIndex].rows[rowIndex].cells.indices.contains(channel) {
                    if song.patterns[patternIndex].rows[rowIndex].cells[channel].note != nil {
                        return true
                    }
                }
            }
            return false
        }

        guard song.patterns[patternIndex].rows.indices.contains(cursor.row),
              song.patterns[patternIndex].rows[cursor.row].cells.indices.contains(cursor.channel)
        else { return false }
        return song.patterns[patternIndex].rows[cursor.row].cells[cursor.channel].note != nil
    }

    private func selectedPatternEventChannels(for selection: PatternEventSelection) -> [Int] {
        Array(selection.channelScope.channelRange(channelCount: state.song.channelCount))
    }

    func confirmAndDeleteCurrentOrder() {
        guard state.song.orders.indices.contains(state.cursor.order) else { return }
        guard state.song.orders.count > 1 else {
            statusMessage = "Cannot delete the only position"
            return
        }

        let order = state.cursor.order
        let patternID = state.song.orders[order].patternID
        guard confirmDeletion(
            title: "Delete Position?",
            message: "Delete position \(String(format: "%02d", order)) with pattern \(patternID) from the arrangement?"
        ) else { return }

        execute(.deleteCurrentOrder)
        statusMessage = "Deleted position \(String(format: "%02d", order))"
    }

    // MARK: - Pattern manager (the arrangement pane's Patterns mode)

    /// Every pattern in the song by ascending id — including the ones no
    /// arrangement position references, which are invisible everywhere else.
    var managedPatterns: [PaulincheCore.Pattern] {
        state.song.patterns.sorted { $0.id < $1.id }
    }

    /// Mirrors the arrangement pane's mode toggle so the focus-routed keyboard
    /// verbs know whether .arrangement means positions or patterns right now.
    var arrangementPaneShowsPatterns = false

    /// Anchor/head range over the id-sorted `managedPatterns` — the pattern
    /// grid's counterpart to `OrderRangeSelection`. Stored by pattern id so
    /// the selection survives unrelated inserts and deletes.
    struct ManagedPatternSelection: Equatable {
        var anchorID: Int
        var headID: Int
    }

    var managedPatternSelection: ManagedPatternSelection?
    @ObservationIgnored private var patternKeyboardColumnCount = 1

    func updatePatternKeyboardColumnCount(_ count: Int) {
        patternKeyboardColumnCount = max(1, count)
    }

    /// The contiguous id span between anchor and head — empty when either end
    /// no longer exists (e.g. after a delete).
    var selectedManagedPatternIDs: [Int] {
        let patterns = managedPatterns
        guard let selection = managedPatternSelection,
              let anchor = patterns.firstIndex(where: { $0.id == selection.anchorID }),
              let head = patterns.firstIndex(where: { $0.id == selection.headID })
        else { return [] }
        return patterns[min(anchor, head)...max(anchor, head)].map(\.id)
    }

    func isManagedPatternSelected(_ id: Int) -> Bool {
        selectedManagedPatternIDs.contains(id)
    }

    /// Number of patterns a context action on `id` targets: the active range
    /// when the tile is part of it, otherwise just the tile.
    func managedPatternSelectionCount(containing id: Int) -> Int {
        let ids = selectedManagedPatternIDs
        guard ids.count > 1, ids.contains(id) else { return 1 }
        return ids.count
    }

    /// Plain click on a pattern tile (or Shift-click to extend the range).
    func selectManagedPattern(_ id: Int, extendingRange: Bool) {
        focusTrackerArea(.arrangement)
        guard managedPatterns.contains(where: { $0.id == id }) else { return }
        let anchorID = managedPatternSelection?.anchorID ?? effectiveManagedPatternID
        if extendingRange, let anchorID, managedPatterns.contains(where: { $0.id == anchorID }) {
            managedPatternSelection = ManagedPatternSelection(anchorID: anchorID, headID: id)
        } else {
            managedPatternSelection = ManagedPatternSelection(anchorID: id, headID: id)
        }
    }

    func selectAllManagedPatterns() {
        let patterns = managedPatterns
        guard let first = patterns.first, let last = patterns.last else { return }
        managedPatternSelection = ManagedPatternSelection(anchorID: first.id, headID: last.id)
        statusMessage = "Selected all \(patterns.count) patterns"
    }

    /// The head the keyboard operates on: the explicit selection, falling
    /// back to the pattern under the arranger cursor.
    private var effectiveManagedPatternID: Int? {
        if let id = managedPatternSelection?.headID, state.song.patterns.contains(where: { $0.id == id }) {
            return id
        }
        guard state.song.orders.indices.contains(state.cursor.order) else {
            return managedPatterns.first?.id
        }
        return state.song.orders[state.cursor.order].patternID
    }

    private func patternManagerDelta(for direction: TrackerCursorDirection) -> Int {
        switch direction {
            case .up: -patternKeyboardColumnCount
            case .down: patternKeyboardColumnCount
            case .left: -1
            case .right: 1
        }
    }

    private func movePatternManagerHead(by delta: Int, extending: Bool) {
        let patterns = managedPatterns
        guard !patterns.isEmpty else { return }
        let headID = effectiveManagedPatternID
        let current = headID.flatMap { id in patterns.firstIndex { $0.id == id } } ?? 0
        let target = min(max(0, current + delta), patterns.count - 1)
        let targetID = patterns[target].id
        if extending {
            let anchorID = managedPatternSelection?.anchorID ?? headID ?? targetID
            let validAnchorID = patterns.contains(where: { $0.id == anchorID }) ? anchorID : targetID
            managedPatternSelection = ManagedPatternSelection(anchorID: validAnchorID, headID: targetID)
        } else {
            managedPatternSelection = ManagedPatternSelection(anchorID: targetID, headID: targetID)
        }
    }

    func movePatternManagerSelection(by delta: Int) {
        movePatternManagerHead(by: delta, extending: false)
    }

    func movePatternManagerSelection(_ direction: TrackerCursorDirection) {
        movePatternManagerHead(by: patternManagerDelta(for: direction), extending: false)
    }

    func extendPatternManagerSelection(_ direction: TrackerCursorDirection) {
        movePatternManagerHead(by: patternManagerDelta(for: direction), extending: true)
    }

    func movePatternManagerSelectionToBoundary(_ boundary: TrackerCursorBoundary) {
        let patterns = managedPatterns
        guard !patterns.isEmpty else { return }
        let id = boundary == .start ? patterns[0].id : patterns[patterns.count - 1].id
        managedPatternSelection = ManagedPatternSelection(anchorID: id, headID: id)
    }

    /// Return in the Patterns grid: put the cursor on a position using the
    /// pattern (appending one for orphans, like double-click) and audition it.
    func playSelectedManagedPattern(looped: Bool) {
        guard let id = effectiveManagedPatternID else { return }
        managedPatternSelection = ManagedPatternSelection(anchorID: id, headID: id)
        let wasReferenced = firstOrder(withPattern: id) != nil
        openPatternInTracker(id)
        if wasReferenced {
            playSelectedPattern(looped: looped)
        }
    }

    /// Keyboard delete in the Patterns grid: the whole range when one is
    /// active, otherwise the single effective pattern.
    func confirmAndDeleteSelectedManagedPatterns() {
        let ids = selectedManagedPatternIDs
        guard ids.count > 1 else {
            guard let id = ids.first ?? effectiveManagedPatternID else { return }
            managedPatternSelection = ManagedPatternSelection(anchorID: id, headID: id)
            confirmAndDeleteManagedPattern(id)
            return
        }
        confirmAndDeleteManagedPatterns(ids)
    }

    func confirmAndDeleteManagedPatterns(_ ids: [Int]) {
        guard ids.count > 1 else {
            if let id = ids.first { confirmAndDeleteManagedPattern(id) }
            return
        }
        let usage = ids.reduce(0) { $0 + patternUsageCount($1) }
        var message = usage == 0
            ? "None of the \(ids.count) patterns is used in the arrangement."
            : "The \(ids.count) patterns and their \(usage) arrangement \(usage == 1 ? "position" : "positions") will be removed."
        if usage >= state.song.orders.count {
            message += "\nThe arrangement is replaced by a single empty position."
        }
        guard confirmDeletion(title: "Delete \(ids.count) Patterns?", message: message) else { return }
        execute(.deletePatternsByIDs, payload: .integers(ids))
        managedPatternSelection = nil
        statusMessage = "Deleted \(ids.count) patterns"
    }

    /// Cmd-D in the Patterns grid: duplicates every selected pattern in one
    /// undoable step; without a range it is the single-pattern flow.
    func duplicateSelectedManagedPatterns() {
        let ids = selectedManagedPatternIDs
        guard ids.count > 1 else {
            guard let id = ids.first ?? effectiveManagedPatternID else { return }
            managedPatternSelection = ManagedPatternSelection(anchorID: id, headID: id)
            duplicateManagedPattern(id)
            return
        }
        execute(.duplicatePatternsByIDs, payload: .integers(ids))
        statusMessage = "Duplicated \(ids.count) patterns"
    }

    func patternUsageCount(_ id: PaulincheCore.Pattern.ID) -> Int {
        state.song.orders.filter { $0.patternID == id }.count
    }

    func firstOrder(withPattern id: PaulincheCore.Pattern.ID) -> Int? {
        state.song.orders.firstIndex { $0.patternID == id }
    }

    /// Double-click in the Patterns grid: jump the cursor to the first
    /// position using this pattern; an unreferenced pattern first gains an
    /// appended position (undoable) so the tracker can show it.
    func openPatternInTracker(_ id: PaulincheCore.Pattern.ID) {
        if let order = firstOrder(withPattern: id) {
            selectOrderPosition(order, extendingRange: false)
        } else {
            execute(.appendOrderForPattern, payload: .integer(id))
            statusMessage = "Appended position for pattern \(id)"
        }
    }

    func appendPositionForPattern(_ id: PaulincheCore.Pattern.ID) {
        execute(.appendOrderForPattern, payload: .integer(id))
        statusMessage = "Appended position for pattern \(id)"
    }

    func duplicateManagedPattern(_ id: PaulincheCore.Pattern.ID) {
        execute(.duplicatePatternByID, payload: .integer(id))
        statusMessage = "Duplicated pattern \(id)"
    }

    func renamePatternWithPrompt(_ id: PaulincheCore.Pattern.ID) {
        guard let pattern = state.song.patterns.first(where: { $0.id == id }) else { return }
        let alert = NSAlert()
        alert.messageText = "Rename Pattern \(id)"
        alert.informativeText = "An empty name restores the default."
        alert.addButton(withTitle: "Rename")
        alert.addButton(withTitle: "Cancel")
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 240, height: 24))
        field.stringValue = pattern.name
        alert.accessoryView = field
        alert.window.initialFirstResponder = field
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        execute(.renamePattern, payload: .patternRename(PatternRenamePayload(patternID: id, name: field.stringValue)))
    }

    func confirmAndClearManagedPattern(_ id: PaulincheCore.Pattern.ID) {
        guard let pattern = state.song.patterns.first(where: { $0.id == id }) else { return }
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = "Clear pattern \(id) \(pattern.name)?"
        alert.informativeText = "All events in this pattern will be removed. Its length and arrangement positions stay unchanged."
        alert.addButton(withTitle: "Clear Pattern")
        alert.addButton(withTitle: "Cancel")
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        execute(.clearPatternByID, payload: .integer(id))
        statusMessage = "Cleared pattern \(id)"
    }

    func confirmAndDeleteManagedPattern(_ id: PaulincheCore.Pattern.ID) {
        guard let pattern = state.song.patterns.first(where: { $0.id == id }) else { return }
        let usage = patternUsageCount(id)
        var message: String
        if usage == 0 {
            message = "Pattern \(id) \(pattern.name) is not used in the arrangement."
        } else {
            let positionWord = usage == 1 ? "position" : "positions"
            message = "Pattern \(id) \(pattern.name) and its \(usage) arrangement \(positionWord) will be removed."
        }
        if usage >= state.song.orders.count {
            message += "\nThe arrangement is replaced by a single empty position."
        }
        guard confirmDeletion(title: "Delete Pattern \(id)?", message: message) else { return }
        execute(.deletePatternByID, payload: .integer(id))
        statusMessage = usage == 0
            ? "Deleted pattern \(id)"
            : "Deleted pattern \(id) and \(usage) \(usage == 1 ? "position" : "positions")"
    }

    /// Number of positions an arranger context action at `index` targets: the
    /// active range when the tile is part of it, otherwise just the tile.
    func orderSelectionCount(containing index: Int) -> Int {
        guard let selection = state.selectedOrders,
              let range = selection.orderRange(orderCount: state.song.orders.count),
              range.contains(index), range.count > 1 else { return 1 }
        return range.count
    }

    /// Deletes the active arranger range selection after confirmation; without
    /// a multi-position range this is the single-position flow.
    func confirmAndDeleteSelectedOrders() {
        let count = state.song.orders.count
        guard let selection = state.selectedOrders,
              let range = selection.orderRange(orderCount: count),
              range.count > 1 else {
            confirmAndDeleteCurrentOrder()
            return
        }
        let deletesEverything = range.count >= count
        var message = "Delete positions \(String(format: "%02d", range.lowerBound))–\(String(format: "%02d", range.upperBound)) from the arrangement?"
        if deletesEverything {
            message += "\nThe arrangement is replaced by a single empty position; pattern data stays."
        }
        guard confirmDeletion(title: "Delete \(range.count) Positions?", message: message) else { return }
        execute(.deleteOrderRange)
        statusMessage = deletesEverything
            ? "Cleared arrangement to one empty position"
            : "Deleted \(range.count) positions"
    }

    func confirmAndDeleteSelectedInstrument() {
        guard let selectedInstrument = state.selectedInstrument,
              state.song.instruments.indices.contains(selectedInstrument)
        else { return }

        let name = state.song.instruments[selectedInstrument].name
        let patternIDs = patternsUsingInstrument(selectedInstrument)
        let message: String
        if patternIDs.isEmpty {
            message = "Delete instrument \(selectedInstrument + 1) \(name)?\nIt is not used in any pattern."
        } else {
            let numbers = patternIDs.map(String.init).joined(separator: ", ")
            let patternWord = patternIDs.count == 1 ? "pattern" : "patterns"
            message = "Delete instrument \(selectedInstrument + 1) \(name)?\nUsed in \(patternIDs.count) \(patternWord): \(numbers).\nThose pattern references will be cleared."
        }
        guard confirmDeletion(title: "Delete Instrument?", message: message) else { return }

        stopInstrumentPreview()
        execute(.deleteSelectedInstrument)
        statusMessage = "Deleted instrument \(selectedInstrument + 1) \(name)"
    }

    /// Context menus identify their row directly, while the Delete key acts
    /// on the current selection. Route both through the same confirmation and
    /// command path after making the menu row the active instrument.
    func confirmAndDeleteInstrument(at index: Int) {
        guard state.song.instruments.indices.contains(index) else { return }
        if state.selectedInstrument != index {
            focusTrackerArea(.instruments)
            execute(.selectInstrument, payload: .integer(index))
        }
        confirmAndDeleteSelectedInstrument()
    }

    /// Pattern numbers whose cells reference the instrument at `index`, for the delete prompt.
    private func patternsUsingInstrument(_ index: Int) -> [PaulincheCore.Pattern.ID] {
        state.song.patterns.compactMap { pattern in
            let used = pattern.rows.contains { row in
                row.cells.contains { $0.instrument == index }
            }
            return used ? pattern.id : nil
        }
        .sorted()
    }

    private func confirmDeletion(title: String, message: String) -> Bool {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = title
        alert.informativeText = message
        alert.addButton(withTitle: "Delete")
        alert.addButton(withTitle: "Cancel")
        return alert.runModal() == .alertFirstButtonReturn
    }

    private func movePatternCursor(_ direction: TrackerCursorDirection) {
        execute(.clearPatternEventSelection)
        switch direction {
            case .up:
                execute(.moveCursorRows, payload: .integer(-1))
            case .down:
                execute(.moveCursorRows, payload: .integer(1))
            case .left:
                execute(.cursorLeft)
            case .right:
                execute(.cursorRight)
        }
    }

    private func movePatternColumnByTab(reverse: Bool) {
        let fields = TrackerField.allCases
        guard !fields.isEmpty,
              let fieldIndex = fields.firstIndex(of: cursor.field)
        else { return }

        let channelCount = max(1, song.channelCount)
        let columnCount = channelCount * fields.count
        let currentIndex = (min(max(0, cursor.channel), channelCount - 1) * fields.count) + fieldIndex
        let nextIndex = (currentIndex + (reverse ? -1 : 1) + columnCount) % columnCount
        let nextChannel = nextIndex / fields.count
        let nextField = fields[nextIndex % fields.count]

        execute(.clearPatternEventSelection)
        execute(.selectChannel, payload: .integer(nextChannel))
        execute(.selectField, payload: .integer(nextField.rawValue))
    }

    private func moveArrangementCursor(_ direction: TrackerCursorDirection) {
        let delta: Int
        switch direction {
            case .up:
                delta = -arrangementKeyboardColumnCount
            case .down:
                delta = arrangementKeyboardColumnCount
            case .left:
                delta = -1
            case .right:
                delta = 1
        }
        execute(.selectOrder, payload: .integer(state.cursor.order + delta))
    }

    private func moveInstrumentSelection(_ direction: TrackerCursorDirection) {
        switch direction {
            case .up, .left:
                execute(.selectPreviousInstrument)
            case .down, .right:
                execute(.selectNextInstrument)
        }
    }

    private func moveInstrumentSelection(by delta: Int) {
        guard delta != 0 else { return }
        let visibleIndices = state.song.instruments.indices.filter { state.song.instruments[$0].isVisibleInInstrumentList }
        guard !visibleIndices.isEmpty else { return }
        let currentPosition: Int
        if let selectedInstrument = state.selectedInstrument,
           let position = visibleIndices.firstIndex(of: selectedInstrument) {
            currentPosition = position
        } else {
            currentPosition = delta > 0 ? -1 : visibleIndices.count
        }
        let targetPosition = min(visibleIndices.count - 1, max(0, currentPosition + delta))
        execute(.selectInstrument, payload: .integer(visibleIndices[targetPosition]))
    }

    private func patternBoundaryRow(_ boundary: TrackerCursorBoundary) -> Int {
        switch boundary {
            case .start:
                return 0
            case .end:
                return max(0, currentPatternRowCount - 1)
        }
    }

    private var currentPatternRowCount: Int {
        guard let patternIndex = currentPatternIndex else { return PaulincheConstants.defaultPatternRows }
        return max(1, song.patterns[patternIndex].rows.count)
    }

    /// Length (in rows) of the pattern under the cursor's order — the value the
    /// inspector's length field reads and writes. Since length is a pattern
    /// property, editing it here changes every arrangement position that plays
    /// this pattern.
    var currentPatternLength: Int { currentPatternRowCount }

    var currentPatternName: String {
        guard let patternIndex = currentPatternIndex else { return "--" }
        return song.patterns[patternIndex].name
    }

    /// Repeat count of the selected arrangement slot. This deliberately reads
    /// the order entry rather than the referenced pattern, so two positions of
    /// the same pattern can carry different repeat counts.
    var currentOrderRepeatCount: Int {
        guard state.song.orders.indices.contains(state.cursor.order) else { return 1 }
        return max(1, state.song.orders[state.cursor.order].repeatCount)
    }

    var hasCurrentOrder: Bool { state.song.orders.indices.contains(state.cursor.order) }
    var hasCurrentPattern: Bool { currentPatternIndex != nil }

    /// Direct-entry set from the inspector. The existing relative command is
    /// shared with hardware encoder E2, keeping both surfaces on one edit path.
    func setCurrentOrderRepeatCount(_ repeatCount: Int) {
        guard hasCurrentOrder else { return }
        let target = max(1, repeatCount)
        let delta = target - currentOrderRepeatCount
        guard delta != 0 else { return }
        execute(.changeOrderRepeatCount, payload: .integer(delta))
    }

    /// Stepper nudge from the inspector; hardware encoder E2 sends the same
    /// command directly through ControlInputRouter.
    func nudgeCurrentOrderRepeatCount(by delta: Int) {
        guard delta != 0, hasCurrentOrder else { return }
        guard currentOrderRepeatCount > 1 || delta > 0 else { return }
        execute(.changeOrderRepeatCount, payload: .integer(delta))
    }

    /// Direct-entry set from the inspector: snaps to a whole bar and clamps.
    func setCurrentPatternLength(_ rows: Int) {
        execute(.setPatternLength, payload: .integer(rows))
    }

    /// Stepper nudge from the inspector: grows or shrinks by whole bars.
    func nudgeCurrentPatternLength(bars: Int) {
        execute(.changePatternLength, payload: .integer(bars))
    }

    /// Renames the pattern under the cursor's order. Editable in the app only;
    /// the hardware surface shows the name read-only. Mirrors renameSong.
    func renameCurrentPattern(to name: String) {
        guard let patternIndex = currentPatternIndex,
              state.song.patterns[patternIndex].name != name else { return }
        state.song.patterns[patternIndex].name = name
        statusMessage = "Renamed pattern"
        noteProjectionChanged()
    }

    private func visibleInstrumentBoundary(_ boundary: TrackerCursorBoundary) -> Int? {
        let visibleIndices = state.song.instruments.indices.filter { state.song.instruments[$0].isVisibleInInstrumentList }
        switch boundary {
            case .start:
                return visibleIndices.first
            case .end:
                return visibleIndices.last
        }
    }

    private func previewSelectedInstrument(looped: Bool) {
        guard let selectedInstrument = state.selectedInstrument,
              state.song.instruments.indices.contains(selectedInstrument)
        else { return }
        toggleInstrumentPreview(at: selectedInstrument, looped: looped)
    }

    private func shouldHandleTrackerKeyboardEvent(_ event: NSEvent) -> Bool {
        guard event.type == .keyDown else { return false }
        guard NSApp.modalWindow == nil else { return false }
        guard NSApp.keyWindow?.attachedSheet == nil else { return false }
        if event.window != nil, event.window !== NSApp.keyWindow {
            return false
        }
        if event.window?.identifier?.rawValue == PaulincheWindowID.waveformSliceEditor
            || event.window?.title == "Audio Slice Editor" {
            return false
        }

        let isLibraryPreviewKey = focusedTrackerArea == .library
            && (event.keyCode == TrackerKeyboardKey.returnKey || event.keyCode == TrackerKeyboardKey.keypadReturn)

        if let responder = event.window?.firstResponder,
           responder is NSTextView || responder is NSTextField {
            if isLibraryPreviewKey {
                return true
            }
            return false
        }

        return true
    }

    // MARK: - Pattern waveform lanes

    func patternWaveformLanes() -> PatternWaveformLaneSnapshot {
        guard let patternIndex = currentPatternIndex else { return .empty }
        // Observable dependency so views re-evaluate when a debounced refresh lands.
        _ = patternWaveformLaneRefreshTick
        let (snapshot, freshness) = patternWaveformLaneCache.snapshot(
            pattern: song.patterns[patternIndex],
            song: song,
            wavetableHeadroom: wavetableHeadroom
        )
        if freshness == .needsDebouncedRefresh {
            schedulePatternWaveformLaneRefresh()
        }
        return snapshot
    }

    func patternGhostFlags() -> [PatternGhostFlag] {
        guard showPatternGhostFlags, let patternIndex = currentPatternIndex else { return [] }
        return patternGhostFlagCache.flags(
            pattern: song.patterns[patternIndex],
            song: song
        )
    }

    /// Every call resets the timer, so a spinning region/loop encoder keeps
    /// pushing the recompute out until the turn settles.
    private func schedulePatternWaveformLaneRefresh() {
        patternWaveformLaneRefreshTask?.cancel()
        patternWaveformLaneRefreshTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(500))
            guard !Task.isCancelled, let self, let patternIndex = self.currentPatternIndex else { return }
            self.patternWaveformLaneCache.recompute(
                pattern: self.song.patterns[patternIndex],
                song: self.song,
                wavetableHeadroom: self.wavetableHeadroom
            )
            self.patternWaveformLaneRefreshTick += 1
        }
    }

    // MARK: - Pattern keyboard entry

    private struct FieldEntryAccumulator {
        var cursor: TrackerCursor
        var field: TrackerField
        var value: Int
        var digits: Int
    }

    private var fieldEntry: FieldEntryAccumulator?

    /// Gate for non-note field entry (effect code / value digits). These
    /// are explicit cursor edits, so they do not require record to be armed; undo
    /// still covers every write. Keep them stopped-only so live playback cannot be
    /// changed by accidental numeric typing.
    private var isPatternDataEntryActive: Bool {
        !state.playback.isPlaying && !isCountingIn
    }

    func setEditOctave(_ octave: Int) {
        let clampedOctave = SurfaceUIState.clampedNoteInputOctave(octave)
        guard editOctave != clampedOctave else { return }
        editOctave = clampedOctave
        refreshProjection()
    }

    /// Tracker-style note / value entry for the pattern area. Returns true when the
    /// key was consumed as pattern input.
    private func handlePatternKeyEntry(_ event: NSEvent) -> Bool {
        guard focusedTrackerArea == .pattern else { return false }

        if handleFocusedOctaveKey(event) {
            return true
        }

        if state.cursor.field == .note {
            guard let offset = PatternNoteKeyMap.semitoneOffset(forKeyCode: event.keyCode) else { return false }
            insertPatternNote(semitoneOffset: offset)
            return true
        }

        guard isPatternDataEntryActive, let character = event.charactersIgnoringModifiers?.first else { return false }
        return handlePatternDataEntry(character: character)
    }

    private func handleInstrumentLibraryKeyEntry(_ event: NSEvent) -> Bool {
        guard focusedTrackerArea == .library else { return false }

        if handleFocusedOctaveKey(event) {
            return true
        }

        guard let offset = PatternNoteKeyMap.semitoneOffset(forKeyCode: event.keyCode) else { return false }
        auditionSelectedInstrumentLibraryEntry(semitoneOffset: offset)
        return true
    }

    private func handleFocusedOctaveKey(_ event: NSEvent) -> Bool {
        guard focusedTrackerArea == .pattern || focusedTrackerArea == .library else { return false }

        switch patternOctaveDelta(for: event) {
            case 1:
                setEditOctave(editOctave + 1)
                return true
            case -1:
                setEditOctave(editOctave - 1)
                return true
            default:
                return false
        }
    }

    private func patternOctaveDelta(for event: NSEvent) -> Int? {
        if let characters = event.characters, characters.contains("]") {
            return 1
        }
        if let characters = event.characters, characters.contains("[") {
            return -1
        }

        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        let semanticFlags = flags.subtracting([.numericPad, .function])
        guard semanticFlags.isEmpty else { return nil }

        switch event.keyCode {
            case PatternNoteKeyMap.octaveUpKeyCode:
                return 1
            case PatternNoteKeyMap.octaveDownKeyCode:
                return -1
            default:
                return nil
        }
    }

    /// One-key effect-command or two-key decimal/hex value entry into the focused
    /// data field, with a live partial write and a row advance once the column's
    /// last digit lands. The accumulator resets when the cursor moves.
    private func handlePatternDataEntry(character: Character) -> Bool {
        let field = state.cursor.field
        if field == .effectCommand {
            guard let codeIndex = EffectCommand.editableCodeIndex(for: character) else { return false }
            fieldEntry = nil
            execute(.setFocusedFieldValue, payload: .integer(codeIndex))
            execute(.cursorDown)
            return true
        }

        guard let config = patternDataFieldConfig(for: field) else { return false }
        guard let digit = character.hexDigitValue, digit < config.radix else { return false }

        var entry = fieldEntry
        if entry == nil || entry?.cursor != state.cursor || entry?.field != field {
            entry = FieldEntryAccumulator(cursor: state.cursor, field: field, value: 0, digits: 0)
        }
        guard var current = entry else { return false }

        current.value = current.value * config.radix + digit
        current.digits += 1
        execute(.setFocusedFieldValue, payload: .integer(min(config.clampMax, current.value)))

        if current.digits >= config.maxDigits {
            fieldEntry = nil
            execute(.cursorDown)
        } else {
            fieldEntry = current
        }
        return true
    }

    private func patternDataFieldConfig(for field: TrackerField) -> (radix: Int, maxDigits: Int, clampMax: Int)? {
        switch field {
            case .instrument:
                (10, 2, state.song.instruments.isEmpty ? 64 : state.song.instruments.count)
            case .volume:
                (10, 2, 64)
            case .effectCommand:
                nil
            case .effectArgument:
                (16, 2, 255)
            case .note:
                nil
        }
    }

    private func insertPatternNote(semitoneOffset: Int) {
        let midiNote = Note(.c, octave: editOctave).midiNote + semitoneOffset
        guard let note = Note(midiNote: min(127, max(0, midiNote))) else { return }
        auditionPatternNote(note)
        // Record whenever record is armed — both step-record (playback stopped) and
        // live-record (playing), matching MIDI input. During live playback the cursor
        // tracks the playhead (applyPlaybackTelemetry), so the note lands on the current row.
        if state.playback.isRecording, !isCountingIn {
            guard state.acceptsInstrument(state.selectedInstrument ?? state.cell()?.instrument, onChannel: state.cursor.channel) else {
                statusMessage = state.cursor.channel == SIDVoiceLayout.sampleVoiceChannel
                    ? String(localized: "The sample voice plays samples only. Select a sample instrument.", table: "SID", bundle: .module)
                    : String(localized: "A chip voice plays SID instruments only. Samples belong on channel 4.", table: "SID", bundle: .module)
                return
            }
            execute(.insertNote, payload: .note(note))
        }
    }

    private func auditionPatternNote(_ note: Note) {
        guard let instrument = selectedSongInstrument() else { return }
        auditionPatternNote(note, instrument: instrument)
    }

    private func auditionPatternNote(_ note: Note, instrument: Instrument) {
        auditionPatternNote(note, instrument: instrument, effectOffsetFrames: nil)
    }

    private func auditionPatternNote(
        _ note: Note,
        instrument: Instrument,
        effectOffsetFrames: Int?,
        trackerVolume: UInt8? = nil
    ) {
        let timing = InstrumentPreviewTiming(
            instrument: instrument,
            note: note,
            looped: instrument.usesLoopForAudition,
            effectOffsetFrames: effectOffsetFrames
        )

        patternAuditionNoteOffTasks[note.midiNote]?.cancel()
        let resolvedInstrument = beatSyncResolved(instrument)
        sidAuditionNoteOn(note, instrument: resolvedInstrument)
        if let trackerVolume {
            try? auditionEngine.noteOn(
                note,
                trackerVolume: trackerVolume,
                instrument: resolvedInstrument,
                mode: timing.auditionPlaybackMode,
                effectOffsetFrames: effectOffsetFrames.map(Double.init)
            )
        } else {
            try? auditionEngine.noteOn(
                note,
                velocity: 112,
                instrument: resolvedInstrument,
                mode: timing.auditionPlaybackMode,
                effectOffsetFrames: effectOffsetFrames.map(Double.init)
            )
        }
        patternAuditionNoteOffTasks[note.midiNote] = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(timing.auditionDurationMilliseconds))
            self?.auditionEngine.noteOff(note)
            self?.sidAuditionNoteOff(note)
            self?.patternAuditionNoteOffTasks[note.midiNote] = nil
        }
    }

    private func stopPatternAudition() {
        for task in patternAuditionNoteOffTasks.values {
            task.cancel()
        }
        patternAuditionNoteOffTasks = [:]
        stopInstrumentShortcutAudition()
        // reset() keeps the engine hot so the next pad strike or step audition
        // after a transport stop does not pay the AVAudioEngine spin-up cost.
        auditionEngine.reset()
        sidAuditionEngine.reset()
        performancePadAuditionEngine.reset()
    }

    private func stopAuditionsForTransport() {
        stopPatternGatePreview()
        stopPatternAudition()
        stopInstrumentPreview()
        stopInstrumentLibraryPreview()
    }

    private func auditionFocusedPatternTransposeResult() {
        guard let target = focusedPatternAuditionTarget() else { return }
        auditionPatternNote(target)
    }

    private func auditionFocusedPatternRow() {
        auditionRenderedRow(row: cursor.row, soloChannel: nil)
    }

    private func auditionFocusedPatternChannel() {
        auditionRenderedRow(row: cursor.row, soloChannel: cursor.channel)
    }

    private func auditionPatternCell(row: Int, channel: Int) {
        auditionRenderedRow(row: row, soloChannel: channel)
    }

    /// Row and cell auditions render the actual row through the song renderer
    /// — every effect, the groove phase, and the instrument memory of the
    /// rows before it — and play the buffer as a one-shot audition voice.
    private func auditionRenderedRow(row: Int, soloChannel: Int?) {
        guard state.song.soundTarget != .commodoreSID else {
            auditionSIDRow(row: row, soloChannel: soloChannel)
            return
        }
        let buffer = PatternRowPreviewRenderer.render(
            song: state.song,
            order: state.cursor.order,
            row: row,
            soloChannel: soloChannel,
            mutedChannels: state.playback.mutedChannels
        )
        guard !buffer.isEmpty else { return }
        let preview = SampleInstrument(
            name: "Row Preview",
            metadata: SampleMetadata(frameCount: buffer.count, sampleRate: 44_100, channelCount: 1),
            frames: buffer,
            rootNote: Note(.c, octave: 4)
        )
        let note = Note(.c, octave: 4)
        rowPreviewNoteOffTask?.cancel()
        try? auditionEngine.noteOn(
            note,
            trackerVolume: 64,
            instrument: .sample(preview),
            mode: .oneShot,
            voiceID: .patternRowPreview
        )
        let durationMilliseconds = Int(Double(buffer.count) / 44.1) + 60
        rowPreviewNoteOffTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(durationMilliseconds))
            guard !Task.isCancelled else { return }
            self?.auditionEngine.noteOff(note, voiceID: .patternRowPreview)
            self?.rowPreviewNoteOffTask = nil
        }
    }

    /// A SID row has no rendered buffer to play. Its notes go to the chip
    /// audition instead, one audition voice per chip voice of the row.
    private func auditionSIDRow(row: Int, soloChannel: Int?) {
        guard let patternIndex = currentPatternIndex else { return }
        let channels = soloChannel.map { [$0] } ?? Array(0..<SIDVoiceLayout.chipVoiceCount)
        for channel in channels {
            guard let target = patternAuditionTarget(patternIndex: patternIndex, row: row, channel: channel) else {
                continue
            }
            auditionPatternNote(target)
        }
    }

    /// SID instruments sound through the chip audition. The Paula audition
    /// engine ignores them, so call sites hand a note to both.
    private func sidAuditionNoteOn(_ note: Note, instrument: Instrument?, voiceID: AuditionVoiceID? = nil) {
        guard case let .sid(sid)? = instrument,
              let index = state.song.instruments.firstIndex(where: { $0.id == sid.id })
        else { return }
        sidAuditionEngine.updateSong(state.song)
        sidAuditionEngine.noteOn(
            midiNote: note.midiNote,
            instrumentIndex: index,
            noteID: voiceID?.rawValue ?? note.midiNote
        )
    }

    private func sidAuditionNoteOff(_ note: Note, voiceID: AuditionVoiceID? = nil) {
        sidAuditionEngine.noteOff(noteID: voiceID?.rawValue ?? note.midiNote)
    }

    private struct PatternAuditionTarget {
        var note: Note
        var instrument: Instrument
        var trackerVolume: UInt8
        var effectOffsetFrames: Int?
    }

    private func auditionPatternNote(_ target: PatternAuditionTarget) {
        auditionPatternNote(
            target.note,
            instrument: target.instrument,
            effectOffsetFrames: target.effectOffsetFrames,
            trackerVolume: target.trackerVolume
        )
    }

    private func focusedPatternAuditionTarget() -> PatternAuditionTarget? {
        guard let patternIndex = currentPatternIndex else { return nil }
        guard let selection = selectedPatternEvents?.normalized(
            rowCount: song.patterns[patternIndex].rows.count,
            channelCount: song.channelCount
        ),
              let rowRange = selection.rowRange(rowCount: song.patterns[patternIndex].rows.count)
        else {
            return patternAuditionTarget(patternIndex: patternIndex, row: cursor.row, channel: cursor.channel)
        }

        let channels = Array(selection.channelScope.channelRange(channelCount: song.channelCount))

        if rowRange.contains(cursor.row),
           channels.contains(cursor.channel),
           let target = patternAuditionTarget(patternIndex: patternIndex, row: cursor.row, channel: cursor.channel) {
            return target
        }

        for row in rowRange {
            for channel in channels {
                if let target = patternAuditionTarget(patternIndex: patternIndex, row: row, channel: channel) {
                    return target
                }
            }
        }
        return nil
    }

    private func patternAuditionTarget(patternIndex: Int, row: Int, channel: Int) -> PatternAuditionTarget? {
        guard song.patterns.indices.contains(patternIndex),
              song.patterns[patternIndex].rows.indices.contains(row),
              song.patterns[patternIndex].rows[row].cells.indices.contains(channel)
        else { return nil }

        let cell = song.patterns[patternIndex].rows[row].cells[channel]
        guard let note = cell.note,
              let instrument = effectiveInstrument(patternIndex: patternIndex, row: row, channel: channel, cell: cell)
        else { return nil }
        let defaultVolume: UInt8 = switch instrument {
            case let .sample(sample): sample.defaultVolume
            case .wavetable, .sid: 64
        }
        return PatternAuditionTarget(
            note: note,
            instrument: instrument,
            trackerVolume: cell.resolvedTrackerVolume(defaultVolume: defaultVolume),
            effectOffsetFrames: cell.effect?.sampleOffsetFrame
        )
    }

    private func patternInstrumentIndex(patternIndex: Int, row: Int, channel: Int) -> Int? {
        guard song.patterns.indices.contains(patternIndex),
              song.patterns[patternIndex].rows.indices.contains(row),
              song.patterns[patternIndex].rows[row].cells.indices.contains(channel)
        else { return nil }

        let rows = song.patterns[patternIndex].rows
        let cell = rows[row].cells[channel]
        guard cell.note != nil else { return nil }

        if let instrumentIndex = cell.instrument,
           song.instruments.indices.contains(instrumentIndex) {
            return instrumentIndex
        }

        let startRow = min(max(0, row), rows.count - 1)
        for previousRow in stride(from: startRow, through: 0, by: -1) {
            guard rows[previousRow].cells.indices.contains(channel),
                  let instrumentIndex = rows[previousRow].cells[channel].instrument,
                  song.instruments.indices.contains(instrumentIndex)
            else { continue }
            return instrumentIndex
        }

        return nil
    }

    private func effectiveInstrument(patternIndex: Int, row: Int, channel: Int, cell: PatternCell) -> Instrument? {
        if let instrumentIndex = patternInstrumentIndex(patternIndex: patternIndex, row: row, channel: channel) {
            return state.song.instruments[instrumentIndex]
        }

        return selectedSongInstrument()
    }

    private enum TrackerKeyboardKey {
        static let x: UInt16 = 7
        static let c: UInt16 = 8
        static let v: UInt16 = 9
        static let left: UInt16 = 123
        static let right: UInt16 = 124
        static let down: UInt16 = 125
        static let up: UInt16 = 126
        static let home: UInt16 = 115
        static let end: UInt16 = 119
        static let pageUp: UInt16 = 116
        static let pageDown: UInt16 = 121
        static let delete: UInt16 = 51
        static let returnKey: UInt16 = 36
        static let keypadReturn: UInt16 = 76
    }

    // MK2-SURFACE-REINTRO: neutral surface hook, currently unused after MK1 removal. The MK2
    // surface adapter should be attached here (see PaulincheApp startCompleteControlIfNeeded history).
    func attachControlSurface(_ surface: PaulincheControlSurfacePort) {
        logger.info("attaching control surface state=\(surface.connectionState.title)")
        controlSurface = surface
        controlSurfaceConnectionTask?.cancel()
        controlSurfaceFleetTask?.cancel()
        controlSurfaceConnectionState = surface.connectionState
        controlSurfaceConnectionTask = Task { @MainActor in
            for await state in surface.connectionStates {
                logger.info("control surface connection update: \(state.title) - \(state.detail)")
                controlSurfaceConnectionState = state
                // Device identity determines whether the semantic scene becomes
                // KONTROL chrome or the MASCHINE pad/KEYBOARD realization.
                lastRenderedScene = nil
                refreshProjection()
            }
        }
        if let composite = surface as? CompositeControlSurfacePort {
            controlSurfaceFleet = composite.fleetState
            controlSurfaceFleetTask = Task { @MainActor in
                var lastStates: [SurfaceID: ControlSurfaceConnectionState] = [:]
                for await fleet in composite.fleetStates {
                    // The aggregate log line above names whichever member wins
                    // the collapse; incidents need the per-surface transition.
                    for entry in fleet.entries where lastStates[entry.id] != entry.state {
                        lastStates[entry.id] = entry.state
                        logger.info("surface [\(entry.id)] -> \(entry.state.title): \(entry.state.detail)")
                    }
                    controlSurfaceFleet = fleet
                }
            }
        } else {
            controlSurfaceFleet = nil
            controlSurfaceFleetTask = nil
        }
        lastRenderedScene = nil
        surface.render(activeControlSurfaceScene())
        publishControlSurfaceMeters()
        if state.playback.isPlaying {
            publishControlSurfaceLightGuide(playbackEngine.currentSnapshot().activeTones)
        } else {
            publishControlSurfaceLightGuide(nil)
        }
    }

    func openSupportedSongFile(_ url: URL) {
        if SupportedSongFile.opensSoundLab(url) {
            importSIDSounds(from: url)
            return
        }
        guard let kind = SupportedSongFile.kind(for: url) else {
            statusMessage = "Unsupported file: \(url.lastPathComponent)"
            return
        }

        requestSongOpen(PendingSongOpen(url: url, kind: kind))
    }

    func importModule(from url: URL) {
        guard let kind = SupportedSongFile.kind(for: url), case .module = kind else {
            statusMessage = "Unsupported module: \(url.lastPathComponent)"
            return
        }
        requestSongOpen(PendingSongOpen(url: url, kind: kind))
    }

    func importMOD(from url: URL) {
        requestSongOpen(PendingSongOpen(url: url, kind: .module(.mod)))
    }

    func importXM(from url: URL) {
        requestSongOpen(PendingSongOpen(url: url, kind: .module(.xm)))
    }

    func importS3M(from url: URL) {
        requestSongOpen(PendingSongOpen(url: url, kind: .module(.s3m)))
    }

    func importHippel(from url: URL) {
        requestSongOpen(PendingSongOpen(url: url, kind: .module(.hippel)))
    }

    func importTFMX(from url: URL) {
        requestSongOpen(PendingSongOpen(url: url, kind: .module(.tfmx)))
    }

    func importModuleWithPanel() {
        let panel = NSOpenPanel()
        panel.title = "Import Module"
        panel.allowedContentTypes = [.amigaMOD, .fastTrackerXM, .screamTrackerS3M, .hippelModule, .tfmxModule, .data]
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        guard panel.runModal() == .OK, let url = panel.url else { return }
        importModule(from: url)
    }

    func importMODWithPanel() {
        importModuleWithPanel()
    }

    func showSampleImportAssistant() {
        isShowingSampleImportAssistant = true
    }

    func importSampleInstruments(_ instruments: [Instrument]) {
        guard !instruments.isEmpty else {
            statusMessage = "No samples selected"
            return
        }
        execute(.importSampleInstruments, payload: .instruments(instruments))
        statusMessage = "Imported \(AppUnitFormatter.integer(instruments.count, unit: "samples")) into current song"
    }

    func importAudioFilesAsSampleInstruments(_ urls: [URL]) {
        let audioURLs = urls.filter(SupportedAudioSampleFile.isLikelyAudioSample)
        guard !audioURLs.isEmpty else {
            statusMessage = "Drop a supported audio file to create a sample instrument"
            return
        }

        focusTrackerArea(.instruments)
        statusMessage = audioURLs.count == 1
            ? "Importing \(audioURLs[0].lastPathComponent)"
            : "Importing \(audioURLs.count) audio files"

        Task { @MainActor in
            let result = await Task.detached(priority: .userInitiated) { () -> (instruments: [Instrument], failedNames: [String]) in
                var instruments: [Instrument] = []
                var failedNames: [String] = []

                for url in audioURLs {
                    do {
                        let sample = try SampleImporter.importSampleInstrument(from: url)
                        instruments.append(.sample(sample))
                    } catch {
                        failedNames.append(url.lastPathComponent)
                    }
                }

                return (instruments, failedNames)
            }.value

            guard !result.instruments.isEmpty else {
                statusMessage = result.failedNames.isEmpty
                    ? "No supported audio samples imported"
                    : "Sample import failed: \(result.failedNames.joined(separator: ", "))"
                return
            }

            execute(.importSampleInstruments, payload: .instruments(result.instruments))
            let importedCount = result.instruments.count
            if result.failedNames.isEmpty {
                statusMessage = importedCount == 1
                    ? "Imported sample instrument"
                    : "Imported \(AppUnitFormatter.integer(importedCount, unit: "sample instruments"))"
            } else {
                statusMessage = "Imported \(importedCount), failed \(result.failedNames.count)"
            }
        }
    }

    func queueAudioFilesForSliceEditor(_ urls: [URL]) {
        let audioURLs = urls.filter(SupportedAudioSampleFile.isLikelyAudioSample)
        guard !audioURLs.isEmpty else {
            statusMessage = "Drop a supported audio file to slice"
            return
        }

        pendingSliceEditorAudioLoad = PendingSliceEditorAudioLoad(urls: audioURLs)
        statusMessage = audioURLs.count == 1
            ? "Opening \(audioURLs[0].lastPathComponent) in slice editor"
            : "Opening \(audioURLs.count) files in slice editor"
    }

    func consumePendingSliceEditorAudioLoad() -> [URL]? {
        guard let pendingSliceEditorAudioLoad else { return nil }
        self.pendingSliceEditorAudioLoad = nil
        return pendingSliceEditorAudioLoad.urls
    }

    func createSampleInstrument() {
        focusTrackerArea(.instruments)
        execute(.createSampleInstrument)
        statusMessage = "Created sample instrument"
    }

    func createSynthInstrument() {
        focusTrackerArea(.instruments)
        execute(.createSynthInstrument)
        statusMessage = state.song.soundTarget == .commodoreSID
            ? SIDStrings.text("Created SID instrument")
            : "Created synth instrument"
    }

    /// The editor edits whatever instrument is selected — one selection state
    /// shared between the app UI and the remote control, so changing either
    /// side keeps both in sync.
    var editingInstrumentIndex: Int? {
        guard isInstrumentEditorVisible else { return nil }
        return state.selectedInstrument
    }

    /// The hardware shows the instrument editor scene while the editor window
    /// holds key focus — with several windows visible at once, focus is the one
    /// honest signal of intent, and it matches how the Mac keyboard routes too.
    /// App deactivation only resigns key without a new key window appearing, so
    /// the scene deliberately stays put until focus moves inside the app.
    func installInstrumentEditorFocusTrackingIfNeeded() {
        guard instrumentEditorFocusObserver == nil else { return }
        instrumentEditorFocusObserver = NotificationCenter.default.addObserver(
            forName: NSWindow.didBecomeKeyNotification,
            object: nil,
            queue: .main
        ) { [weak self] notification in
            let window = notification.object as? NSWindow
            MainActor.assumeIsolated {
                let isEditor = window?.identifier?.rawValue == PaulincheWindowID.instrumentEditor
                guard let self, self.isInstrumentEditorVisible != isEditor else { return }
                self.isInstrumentEditorVisible = isEditor
                self.refreshProjection()
            }
        }
    }

    // PLUGIN and PATTERN act as view selectors (radio, not toggle), matching the
    // hardware's native BROWSER/PLUGIN/MIXER semantics: pressing the button of
    // the already-active view is a no-op, and each button always leads to the
    // same place. The scene itself follows window focus.

    func showInstrumentEditorFromSurface() {
        isShowingSurfaceAbout = false
        guard !isInstrumentEditorVisible else { return }
        guard let index = state.selectedInstrument ?? (state.song.instruments.isEmpty ? nil : 0) else { return }
        openInstrumentEditor(at: index)
        instrumentEditorOpenRequestID = UUID()
    }

    func showTrackerFromSurface() {
        // Set the scene state eagerly: while another app is active, key-window
        // notifications don't fire, so the focus observer can't do it for us —
        // and hardware view switches must not depend on the app being active.
        isShowingSurfaceAbout = false
        isInstrumentEditorVisible = false
        // PATTERN also drills into the selected order: the cursor already sits on
        // that order, so returning to the pattern grid shows its pattern.
        surfaceMode = .pattern
        refreshProjection()
        NSApp.windows.first { $0.identifier?.rawValue == "main" }?.makeKeyAndOrderFront(nil)
    }

    func showArrangementFromSurface() {
        isShowingSurfaceAbout = false
        isInstrumentEditorVisible = false
        surfaceMode = .song
        refreshProjection()
        NSApp.windows.first { $0.identifier?.rawValue == "main" }?.makeKeyAndOrderFront(nil)
    }

    /// SETUP toggles the ABOUT identity artwork on the hardware.
    func toggleAboutFromSurface() {
        isShowingSurfaceAbout.toggle()
        if isShowingSurfaceAbout {
            // Present once; the artwork is static, so later refreshes leave it be.
            controlSurface?.showAbout(artwork: aboutArtworkData)
        } else {
            refreshProjection()
        }
    }

    private var aboutArtworkData: Data? {
        Bundle.module.url(forResource: "splash-hardware", withExtension: "png").flatMap { try? Data(contentsOf: $0) }
    }

    func openInstrumentEditor(at index: Int) {
        guard state.song.instruments.indices.contains(index) else { return }
        focusTrackerArea(.instruments)
        execute(.selectInstrument, payload: .integer(index))
        isInstrumentEditorVisible = true
        refreshProjection()
    }

    func openInstrumentEditorForFocusedPatternInstrument() {
        openInstrumentEditorForPatternCell(row: cursor.row, channel: cursor.channel)
    }

    func openInstrumentEditorForPatternCell(row: Int, channel: Int) {
        guard let patternIndex = currentPatternIndex,
              let instrumentIndex = patternInstrumentIndex(patternIndex: patternIndex, row: row, channel: channel)
        else {
            statusMessage = "No instrument on this channel"
            return
        }

        openInstrumentEditor(at: instrumentIndex)
        instrumentEditorOpenRequestID = UUID()
    }

    func closeInstrumentEditor() {
        isInstrumentEditorVisible = false
        // The mirror of the stuck-note case above: a note still held when the
        // editor closes lives in the preview engine, whose noteOff routing
        // just went away with the editor.
        stopInstrumentPreview()
        sidAuditionEngine.reset()
        refreshProjection()
    }

    /// Trim crops to the active region [start, end): the audible range and the
    /// kept range are the same thing by construction.
    func applyInstrumentEditorTrim(at index: Int) {
        guard state.song.instruments.indices.contains(index),
              case let .sample(sample) = state.song.instruments[index]
        else { return }
        trimSample(at: index, startFrame: sample.clampedStartOffsetFrame, endFrame: sample.effectiveEndFrame)
    }

    func canTrimSample(at index: Int) -> Bool {
        guard state.song.instruments.indices.contains(index),
              case let .sample(sample) = state.song.instruments[index],
              sample.metadata.frameCount > 1
        else { return false }
        return sample.clampedStartOffsetFrame > 0 || sample.endFrame != nil
    }

    func renameSong(to title: String) {
        guard state.song.title != title else { return }
        state.song.title = title
        statusMessage = "Renamed project"
        noteProjectionChanged()
    }

    /// Absolute tempo/speed setters for the Song Settings screen. They route
    /// through the delta-based transport commands so undo, realtime refresh,
    /// and the metronome stay in sync without duplicating that plumbing.
    func setSongTempo(_ tempo: Int) {
        let clamped = min(255, max(32, tempo))
        let delta = clamped - state.song.tempo
        guard delta != 0 else { return }
        execute(.changeTempo, payload: .integer(delta))
    }

    func setSongSpeed(_ speed: Int) {
        let clamped = min(31, max(1, speed))
        let delta = clamped - state.song.speed
        guard delta != 0 else { return }
        execute(.changeSpeed, payload: .integer(delta))
    }

    func setSongGroove(_ groove: [Int]) {
        let sanitized = PaulincheSong.sanitizedGroove(groove)
        guard sanitized != state.song.groove else { return }
        captureManualUndoSnapshot()
        state.song.groove = sanitized
        statusMessage = sanitized.isEmpty ? "Cleared groove" : "Set groove \(sanitized.map(String.init).joined(separator: "-"))"
        refreshRealtimeSongIfPlaying()
        noteProjectionChanged()
    }

    func setSongPlaybackMode(_ mode: SongPlaybackMode) {
        guard mode != state.song.playbackMode else { return }
        captureManualUndoSnapshot()
        state.song.playbackMode = mode
        statusMessage = "Set playback mode to \(mode.displayName)"
        refreshRealtimeSongIfPlaying()
        noteProjectionChanged()
    }

    /// The one funnel for the chip-wide settings of a SID song. A slider drag
    /// arrives as `continuous` and becomes one undo step.
    func setSIDSongSettings(continuous: Bool = false, _ mutate: (inout SIDSongSettings) -> Void) {
        guard state.song.soundTarget == .commodoreSID else { return }
        var settings = state.song.sidSettings
        mutate(&settings)
        settings = settings.normalized()
        guard settings != state.song.sidSettings else { return }
        if continuous {
            captureContinuousSIDSettingsUndoSnapshot()
        } else {
            captureManualUndoSnapshot()
        }
        state.song.sidSettings = settings
        refreshRealtimeSongIfPlaying()
        sidAuditionEngine.updateSong(state.song)
        noteProjectionChanged()
    }

    /// The one funnel for edits to a SID instrument.
    func updateSIDInstrument(at index: Int, continuous: Bool = false, _ mutate: (inout SIDInstrument) -> Void) {
        guard state.song.instruments.indices.contains(index),
              case let .sid(previous) = state.song.instruments[index]
        else { return }
        var instrument = previous
        mutate(&instrument)
        instrument = instrument.normalized()
        guard instrument != previous else { return }
        if continuous {
            // Grouping is keyed by instrument id and knows nothing about
            // wavetables beyond its name.
            captureContinuousWavetableParameterUndoSnapshot(at: index)
        } else {
            captureManualUndoSnapshot()
        }
        state.song.instruments[index] = .sid(instrument)
        refreshRealtimeSongIfPlaying()
        // A held audition note follows the edit.
        sidAuditionEngine.updateSong(state.song)
        noteProjectionChanged()
    }

    func renameInstrument(at index: Int, to name: String) {
        guard state.song.instruments.indices.contains(index) else { return }
        let cleanedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let finalName = cleanedName.isEmpty ? "Instrument \(index + 1)" : cleanedName
        switch state.song.instruments[index] {
            case var .sample(sample):
                sample.name = finalName
                state.song.instruments[index] = .sample(sample)
            case var .wavetable(wavetable):
                wavetable.name = finalName
                state.song.instruments[index] = .wavetable(wavetable)
            case var .sid(sid):
                sid.name = finalName
                state.song.instruments[index] = .sid(sid)
        }
        refreshRealtimeSongIfPlaying()
        noteProjectionChanged()
    }

    func setInstrumentColor(at index: Int, to color: InstrumentColor?) {
        execute(
            .setInstrumentColor,
            payload: .instrumentColor(InstrumentColorAssignment(
                instrumentIndex: index,
                color: color
            ))
        )
    }

    func updateSynthWaveform(at index: Int, to waveform: ChipWaveform) {
        guard state.song.instruments.indices.contains(index),
              case var .wavetable(wavetable) = state.song.instruments[index],
              wavetable.waveform != waveform
        else { return }
        captureManualUndoSnapshot()
        wavetable.waveform = waveform
        // Custom is an editing mode for the bank that already sounds: every
        // frame is kept, and the timbre flags stay untouched (dormant — the
        // generator ignores timbre for custom). Switching back to a generated
        // waveform therefore regenerates the exact pre-custom bank; disabling
        // the flags here made saw and triangle regenerate identically after a
        // custom round-trip (bench 2026-07-21) because without timbre the
        // multi-frame bank is the shared duty-asymmetry sweep.
        if waveform != .custom {
            wavetable.frames = WavetableEditor.regeneratedFrames(for: wavetable)
        }
        state.song.instruments[index] = .wavetable(wavetable)
        refreshRealtimeSongIfPlaying()
        refreshProjection()
        restartInstrumentPreviewIfActive(at: index)
    }

    /// Replaces the wavetable body (waveform, frame bank, timbre, modulation)
    /// with the preset's while preserving an optional PCM attack. This makes
    /// body-preset browsing useful during hybrid sound design instead of
    /// silently throwing away the imported transient.
    func applyWavetableSynthPreset(at index: Int, preset: WavetableSynthPreset) {
        guard state.song.instruments.indices.contains(index),
              case let .wavetable(existing) = state.song.instruments[index]
        else { return }
        var replacement = preset.instrument(name: preset.title)
        replacement.id = existing.id
        replacement.attack = existing.attack
        state.song.instruments[index] = .wavetable(replacement)
        refreshRealtimeSongIfPlaying()
        noteProjectionChanged()
        restartInstrumentPreviewIfActive(at: index)
        statusMessage = "Loaded preset \(preset.title)"
    }

    func copySynthProgram(at index: Int) {
        guard state.song.instruments.indices.contains(index),
              case let .wavetable(wavetable) = state.song.instruments[index]
        else { return }
        copiedWavetableSynthProgram = wavetable.synthProgram
        statusMessage = "Copied synth program"
    }

    func pasteSynthProgram(at index: Int) {
        guard let copiedWavetableSynthProgram else { return }
        updateWavetableInstrument(at: index) { wavetable in
            wavetable.synthProgram = copiedWavetableSynthProgram
            wavetable.synthProgram.frameScan.depthFrames = min(
                Double(max(0, wavetable.frameCount - 1)),
                wavetable.synthProgram.frameScan.depthFrames
            )
        }
        statusMessage = "Pasted synth program"
    }

    func initializeSynthModulation(at index: Int, block: WavetableModulationBlock) {
        updateWavetableInstrument(at: index, regeneratesFrames: block.requiresFrameRegenerationOnInit) { wavetable in
            switch block {
                case .pwm:
                    if !ChipWaveform.pwmCapable.contains(wavetable.waveform) {
                        wavetable.waveform = .pulse
                    }
                    // The chip style plays PWM by scanning a duty-swept bank at the
                    // 50 Hz tick rate; 32 frames + the 0.625 Hz default (80
                    // ticks/cycle) keeps the sweep smooth instead of audibly
                    // stepping the way 8 frames/2 Hz (25 ticks/cycle) did.
                    wavetable.frameCount = max(wavetable.frameCount, 32)
                    wavetable.synthProgram.pwm = WavetablePWMModulation(
                        isEnabled: true,
                        shape: .triangle,
                        rate: 0.625,
                        depth: 0.20,
                        delayDuration: 0.1,
                        fadeInDuration: 0.2
                    )
                case .vibrato:
                    wavetable.synthProgram.vibrato = WavetablePitchModulation(
                        isEnabled: true,
                        shape: .sine,
                        rate: 5.0,
                        depthSemitones: 0.20,
                        delayDuration: 0.1,
                        fadeInDuration: 0.2
                    )
                case .frameScan:
                    wavetable.waveform = .pulse
                    wavetable.frameCount = max(wavetable.frameCount, 8)
                    wavetable.synthProgram.frameScan = WavetableFrameScanModulation(
                        isEnabled: true,
                        shape: .triangle,
                        rate: 1.0,
                        depthFrames: Double(max(1, wavetable.frameCount - 1)),
                        delayDuration: 0.1,
                        fadeInDuration: 0.2
                    )
                case .filterBank:
                    wavetable.frameCount = max(wavetable.frameCount, 16)
                    wavetable.timbre.filter = WavetableFilterBank(isEnabled: true, type: .lowpass, cutoffStart: 1.0, cutoffEnd: 0.08, resonance: 0.6)
                    if !wavetable.synthProgram.timbreSweep.isEnabled {
                        wavetable.synthProgram.timbreSweep = WavetableTimbreSweep(isEnabled: true, startPosition: 0, endPosition: 1, duration: 0.5)
                    }
                case .ringMod:
                    wavetable.frameCount = max(wavetable.frameCount, 16)
                    wavetable.timbre.ringMod = WavetableRingModulation(isEnabled: true, harmonic: 3, depth: 0.8, sweepsAcrossBank: true)
                    if !wavetable.synthProgram.timbreSweep.isEnabled {
                        wavetable.synthProgram.timbreSweep = WavetableTimbreSweep(isEnabled: true, startPosition: 0, endPosition: 1, duration: 0.4)
                    }
                case .timbreSweep:
                    wavetable.frameCount = max(wavetable.frameCount, 8)
                    wavetable.synthProgram.timbreSweep = WavetableTimbreSweep(isEnabled: true, startPosition: 1, endPosition: 0, duration: 0.5)
                case .tremolo:
                    wavetable.synthProgram.tremolo = WavetableTremoloModulation(
                        isEnabled: true,
                        shape: .sine,
                        rate: 4.0,
                        depth: 0.35,
                        delayDuration: 0.1,
                        fadeInDuration: 0.2
                    )
                case .amplitudeEnvelope:
                    wavetable.synthProgram.amplitudeEnvelope = WavetableAmplitudeEnvelope(
                        isEnabled: true,
                        attack: 0,
                        decay: 0.18,
                        sustain: 0,
                        release: 0.08
                    )
                case .pitchEnvelope:
                    wavetable.synthProgram.pitchEnvelope = WavetablePitchEnvelope(isEnabled: true, startSemitones: 12, endSemitones: 0, duration: 0.12)
            }
        }
        statusMessage = "Initialized \(block.title)"
    }

    func randomizeSynthModulation(at index: Int, block: WavetableModulationBlock) {
        updateWavetableInstrument(at: index, regeneratesFrames: block.requiresFrameRegenerationOnRandomize) { wavetable in
            switch block {
                case .pwm:
                    if !ChipWaveform.pwmCapable.contains(wavetable.waveform) {
                        wavetable.waveform = .pulse
                    }
                    wavetable.frameCount = max(wavetable.frameCount, 8)
                    wavetable.duty = Double.random(in: 0.28...0.72)
                    wavetable.synthProgram.pwm = WavetablePWMModulation(
                        isEnabled: true,
                        shape: WavetableLFOShape.allCases.randomElement() ?? .triangle,
                        rate: Double.random(in: 0.4...8.0),
                        depth: Double.random(in: 0.08...0.38),
                        delayDuration: Double.random(in: 0...0.5),
                        fadeInDuration: Double.random(in: 0...0.75)
                    )
                case .vibrato:
                    wavetable.synthProgram.vibrato = WavetablePitchModulation(
                        isEnabled: true,
                        shape: WavetableLFOShape.allCases.randomElement() ?? .sine,
                        rate: Double.random(in: 2.0...8.5),
                        depthSemitones: Double.random(in: 0.05...0.75),
                        delayDuration: Double.random(in: 0...0.5),
                        fadeInDuration: Double.random(in: 0...0.75)
                    )
                case .frameScan:
                    wavetable.waveform = .pulse
                    wavetable.frameCount = max(wavetable.frameCount, Int.random(in: 4...12))
                    let maximumDepth = Double(max(1, wavetable.frameCount - 1))
                    wavetable.synthProgram.frameScan = WavetableFrameScanModulation(
                        isEnabled: true,
                        shape: WavetableLFOShape.allCases.randomElement() ?? .triangle,
                        rate: Double.random(in: 0.3...6.0),
                        depthFrames: Double.random(in: 1...maximumDepth),
                        delayDuration: Double.random(in: 0...0.5),
                        fadeInDuration: Double.random(in: 0...0.75)
                    )
                case .filterBank:
                    wavetable.frameCount = max(wavetable.frameCount, Int.random(in: 12...24))
                    wavetable.timbre.filter = WavetableFilterBank(
                        isEnabled: true,
                        type: WavetableFilterBank.FilterType.allCases.randomElement() ?? .lowpass,
                        cutoffStart: Double.random(in: 0.6...1.0),
                        cutoffEnd: Double.random(in: 0.03...0.3),
                        poleCount: Int.random(in: 1...4),
                        resonance: Double.random(in: 0.25...0.9),
                        notchCount: Int.random(in: 2...6)
                    )
                    if !wavetable.synthProgram.timbreSweep.isEnabled {
                        wavetable.synthProgram.timbreSweep = WavetableTimbreSweep(
                            isEnabled: true,
                            startPosition: 0,
                            endPosition: 1,
                            duration: Double.random(in: 0.15...1.2)
                        )
                    }
                case .ringMod:
                    wavetable.frameCount = max(wavetable.frameCount, Int.random(in: 12...24))
                    wavetable.timbre.ringMod = WavetableRingModulation(
                        isEnabled: true,
                        harmonic: Int.random(in: 2...9),
                        depth: Double.random(in: 0.4...1.0),
                        sweepsAcrossBank: Bool.random()
                    )
                    if !wavetable.synthProgram.timbreSweep.isEnabled {
                        wavetable.synthProgram.timbreSweep = WavetableTimbreSweep(
                            isEnabled: true,
                            startPosition: 0,
                            endPosition: 1,
                            duration: Double.random(in: 0.1...0.9)
                        )
                    }
                case .timbreSweep:
                    wavetable.frameCount = max(wavetable.frameCount, 8)
                    let downward = Bool.random()
                    wavetable.synthProgram.timbreSweep = WavetableTimbreSweep(
                        isEnabled: true,
                        startPosition: downward ? 1 : 0,
                        endPosition: downward ? 0 : 1,
                        duration: Double.random(in: 0.08...1.5)
                    )
                case .tremolo:
                    wavetable.synthProgram.tremolo = WavetableTremoloModulation(
                        isEnabled: true,
                        shape: WavetableLFOShape.allCases.randomElement() ?? .sine,
                        rate: Double.random(in: 0.8...12.0),
                        depth: Double.random(in: 0.12...0.85),
                        delayDuration: Double.random(in: 0...0.5),
                        fadeInDuration: Double.random(in: 0...0.75)
                    )
                case .amplitudeEnvelope:
                    wavetable.synthProgram.amplitudeEnvelope = WavetableAmplitudeEnvelope(
                        isEnabled: true,
                        attack: Double.random(in: 0...0.03),
                        decay: Double.random(in: 0.035...0.45),
                        sustain: Double.random(in: 0...0.35),
                        release: Double.random(in: 0.035...0.55)
                    )
                case .pitchEnvelope:
                    wavetable.synthProgram.pitchEnvelope = WavetablePitchEnvelope(
                        isEnabled: true,
                        startSemitones: Double.random(in: -18...24),
                        endSemitones: Double.random(in: -4...4),
                        duration: Double.random(in: 0.025...0.35)
                    )
            }
        }
        statusMessage = "Randomized \(block.title)"
    }

    func updateSynthDuty(at index: Int, to duty: Double) {
        updateWavetableInstrument(at: index, regeneratesFrames: true) { wavetable in
            wavetable.duty = min(0.95, max(0.05, duty))
        }
    }

    func updateSynthOutputLevel(at index: Int, to outputLevel: Double) {
        updateWavetableInstrument(at: index) { wavetable in
            wavetable.outputLevel = min(1, max(0, outputLevel))
        }
    }

    @discardableResult
    func updateSynthOctaveOffset(at index: Int, to octaveOffset: Int) -> Bool {
        guard state.song.instruments.indices.contains(index),
              case var .wavetable(wavetable) = state.song.instruments[index]
        else { return false }
        let clampedOffset = min(2, max(-2, octaveOffset))
        guard wavetable.octaveOffset != clampedOffset else { return false }
        captureManualUndoSnapshot()
        wavetable.octaveOffset = clampedOffset
        state.song.instruments[index] = .wavetable(wavetable)
        refreshRealtimeSongIfPlaying()
        refreshProjection()
        restartInstrumentPreviewIfActive(at: index)
        return true
    }

    @discardableResult
    func updateSynthFineTuneCents(at index: Int, cents: Int) -> Bool {
        guard state.song.instruments.indices.contains(index),
              case var .wavetable(wavetable) = state.song.instruments[index]
        else { return false }
        let clampedCents = min(100, max(-100, cents))
        guard wavetable.fineTuneCents != clampedCents else { return false }
        captureManualUndoSnapshot()
        wavetable.fineTuneCents = clampedCents
        state.song.instruments[index] = .wavetable(wavetable)
        refreshRealtimeSongIfPlaying()
        refreshProjection()
        restartInstrumentPreviewIfActive(at: index)
        return true
    }

    func updateSynthFrameCount(at index: Int, to frameCount: Int) {
        guard state.song.instruments.indices.contains(index),
              case var .wavetable(wavetable) = state.song.instruments[index],
              wavetable.windowBank == nil
        else { return }
        let clampedCount = min(WavetableInstrument.maxFrameCount, max(1, frameCount))
        guard wavetable.frameCount != clampedCount else { return }
        captureManualUndoSnapshot()
        if wavetable.waveform == .custom {
            wavetable.frames = WavetableEditor.resizedFrames(
                for: wavetable,
                frameCount: clampedCount,
                frameSize: wavetable.frameSize
            )
        }
        wavetable.frameCount = clampedCount
        if wavetable.waveform != .custom {
            wavetable.frames = WavetableEditor.regeneratedFrames(for: wavetable)
        }
        wavetable.synthProgram.frameScan.depthFrames = min(
            Double(max(0, wavetable.frameCount - 1)),
            wavetable.synthProgram.frameScan.depthFrames
        )
        wavetable.variance.bankStartFrames = min(
            wavetable.variance.bankStartFrames,
            max(0, wavetable.frameCount - 1)
        )
        state.song.instruments[index] = .wavetable(wavetable)
        refreshRealtimeSongIfPlaying()
        refreshProjection()
        restartInstrumentPreviewIfActive(at: index)
    }

    func updateSynthFrameSize(at index: Int, to frameSize: Int) {
        guard state.song.instruments.indices.contains(index),
              case var .wavetable(wavetable) = state.song.instruments[index],
              wavetable.windowBank == nil
        else { return }
        let clampedSize = min(256, max(16, frameSize)) & ~1
        guard wavetable.frameSize != clampedSize else { return }
        captureManualUndoSnapshot()
        if wavetable.waveform == .custom {
            wavetable.frames = WavetableEditor.resizedFrames(
                for: wavetable,
                frameCount: wavetable.frameCount,
                frameSize: clampedSize
            )
        }
        wavetable.frameSize = clampedSize
        if wavetable.waveform != .custom {
            wavetable.frames = WavetableEditor.regeneratedFrames(for: wavetable)
        }
        wavetable.variance.startOffsetFrames = min(wavetable.variance.startOffsetFrames, max(0, wavetable.frameSize - 1))
        state.song.instruments[index] = .wavetable(wavetable)
        refreshRealtimeSongIfPlaying()
        refreshProjection()
        restartInstrumentPreviewIfActive(at: index)
    }

    // MARK: Wavetable frame editing

    func beginWavetableFrameDrawing(at index: Int) {
        guard state.song.instruments.indices.contains(index),
              case let .wavetable(wavetable) = state.song.instruments[index]
        else { return }
        if continuousWavetableEditInstrumentID != wavetable.id {
            endContinuousSampleEdit()
            endContinuousWavetableEdit()
            continuousWavetableEditInstrumentID = wavetable.id
        }
    }

    func updateWavetableFrameDrawing(at index: Int, frameIndex: Int, samples: [Float]) {
        guard state.song.instruments.indices.contains(index),
              case var .wavetable(wavetable) = state.song.instruments[index],
              (0..<wavetable.frameCount).contains(frameIndex)
        else { return }
        if continuousWavetableEditInstrumentID != wavetable.id {
            beginWavetableFrameDrawing(at: index)
        }
        let previous = wavetable
        wavetable.waveform = .custom
        WavetableEditor.setFrame(samples, at: frameIndex, in: &wavetable)
        guard wavetable != previous else { return }
        if !continuousWavetableEditHasSnapshot {
            appendUndoSnapshot()
            continuousWavetableEditHasSnapshot = true
        }
        state.song.instruments[index] = .wavetable(wavetable)
        refreshRealtimeSongIfPlaying()
        scheduleDeferredProjectionRefresh()
        restartInstrumentPreviewIfActive(at: index)
    }

    func endWavetableFrameDrawing() {
        if continuousWavetableEditHasSnapshot {
            refreshProjection()
        }
        endContinuousWavetableEdit()
    }

    @discardableResult
    func replaceWavetableFrame(at index: Int, frameIndex: Int, samples: [Float], status: String? = nil) -> Int? {
        editWavetableBank(at: index, status: status) { wavetable in
            guard (0..<wavetable.frameCount).contains(frameIndex) else { return nil }
            WavetableEditor.setFrame(samples, at: frameIndex, in: &wavetable)
            return frameIndex
        }
    }

    @discardableResult
    func insertBlankWavetableFrame(at index: Int, after frameIndex: Int) -> Int? {
        editWavetableBank(at: index, status: "Inserted wavetable frame") { wavetable in
            WavetableEditor.insertFrame(
                Array(repeating: 0, count: wavetable.frameSize),
                at: frameIndex + 1,
                in: &wavetable
            )
        }
    }

    @discardableResult
    func duplicateWavetableFrame(at index: Int, frameIndex: Int) -> Int? {
        editWavetableBank(at: index, status: "Duplicated wavetable frame") { wavetable in
            WavetableEditor.duplicateFrame(at: frameIndex, in: &wavetable)
        }
    }

    @discardableResult
    func deleteWavetableFrame(at index: Int, frameIndex: Int) -> Int? {
        editWavetableBank(at: index, status: "Deleted wavetable frame") { wavetable in
            WavetableEditor.removeFrame(at: frameIndex, in: &wavetable)
        }
    }

    @discardableResult
    func moveWavetableFrame(at index: Int, from sourceIndex: Int, to destinationIndex: Int) -> Int? {
        editWavetableBank(at: index, status: "Moved wavetable frame") { wavetable in
            WavetableEditor.moveFrame(from: sourceIndex, to: destinationIndex, in: &wavetable)
        }
    }

    @discardableResult
    func interpolateWavetableFrames(at index: Int, after frameIndex: Int, count: Int) -> Range<Int>? {
        var insertedRange: Range<Int>?
        let selected = editWavetableBank(at: index, status: "Created wavetable transition") { wavetable in
            insertedRange = WavetableEditor.insertInterpolatedFrames(
                after: frameIndex,
                count: count,
                in: &wavetable
            )
            return insertedRange?.lowerBound
        }
        return selected == nil ? nil : insertedRange
    }

    @discardableResult
    func generateWavetableFrame(
        at index: Int,
        frameIndex: Int,
        shape: WavetableFrameShape
    ) -> Int? {
        editWavetableBank(at: index, status: "Generated frame: \(shape.editorStatusName)") { wavetable in
            guard (0..<wavetable.frameCount).contains(frameIndex) else { return nil }
            let seed = WavetableNoise.seed(for: wavetable.id) &+ UInt64(frameIndex)
            let frame = WavetableEditor.shapedFrame(
                shape,
                size: wavetable.frameSize,
                noiseSeed: seed
            )
            WavetableEditor.setFrame(frame, at: frameIndex, in: &wavetable)
            return frameIndex
        }
    }

    @discardableResult
    func transformWavetableFrame(
        at index: Int,
        frameIndex: Int,
        transform: WavetableFrameTransform
    ) -> Int? {
        editWavetableBank(at: index, status: "Applied \(transform.editorStatusName)") { wavetable in
            guard let frame = WavetableEditor.frame(at: frameIndex, in: wavetable) else { return nil }
            WavetableEditor.setFrame(
                WavetableEditor.transformedFrame(frame, using: transform),
                at: frameIndex,
                in: &wavetable
            )
            return frameIndex
        }
    }

    @discardableResult
    private func editWavetableBank(
        at index: Int,
        status: String?,
        mutate: (inout WavetableInstrument) -> Int?
    ) -> Int? {
        guard state.song.instruments.indices.contains(index),
              case var .wavetable(wavetable) = state.song.instruments[index]
        else { return nil }
        let previous = wavetable
        guard let selectedFrame = mutate(&wavetable), wavetable != previous else { return nil }
        captureManualUndoSnapshot()
        wavetable.waveform = .custom
        wavetable.synthProgram.frameScan.depthFrames = min(
            Double(max(0, wavetable.frameCount - 1)),
            wavetable.synthProgram.frameScan.depthFrames
        )
        state.song.instruments[index] = .wavetable(wavetable)
        refreshRealtimeSongIfPlaying()
        refreshProjection()
        restartInstrumentPreviewIfActive(at: index)
        if let status {
            statusMessage = status
        }
        return selectedFrame
    }

    func updateSynthPWMEnabled(at index: Int, to isEnabled: Bool) {
        updateWavetableInstrument(at: index) { wavetable in
            wavetable.synthProgram.pwm.isEnabled = isEnabled
            guard isEnabled, ChipWaveform.pwmCapable.contains(wavetable.waveform) else { return }
            // The chip style plays PWM by scanning a duty-swept bank, so it
            // needs more than one frame — otherwise the toggle silently does
            // nothing (or looks "stuck" on chip playback). Mirrors the
            // Initialize/Randomize path's frameCount bump for this block.
            wavetable.frameCount = max(wavetable.frameCount, 8)
            wavetable.frames = WavetableEditor.regeneratedFrames(for: wavetable)
        }
    }

    func updateInstrumentStepSequence(at index: Int, to sequence: InstrumentStepSequence) {
        let sequence = sequence.normalized()
        guard let wave = wavetableInstrument(at: index), wave.synthProgram.stepSequence != sequence else { return }
        execute(.setInstrumentStepSequence, payload: .instrumentStepSequence(
            .init(instrumentID: wave.id, sequence: sequence)
        ))
        restartInstrumentPreviewIfActive(at: index)
    }

    func removeWavetableTickTable(at index: Int) {
        guard wavetableInstrument(at: index)?.synthProgram.tickTable != nil else { return }
        updateWavetableInstrument(at: index) { $0.synthProgram.tickTable = nil }
        restartInstrumentPreviewIfActive(at: index)
    }

    func updateSongBankModulation(_ track: SongBankModulation) {
        execute(.setSongBankModulation, payload: .songBankModulation(track))
    }

    func updateSynthTimbreClock(at index: Int, to clock: WavetableTimbreClock) {
        execute(.setWavetableTimbreClock, payload: .wavetableTimbreClock(
            WavetableTimbreClockAssignment(instrumentIndex: index, clock: clock)
        ))
        restartInstrumentPreviewIfActive(at: index)
    }

    func updateSynthPWMShape(at index: Int, to shape: WavetableLFOShape) {
        updateWavetableInstrument(at: index) { $0.synthProgram.pwm.shape = shape }
    }

    func updateSynthPWMBeatSync(at index: Int, to beats: Double?) {
        updateWavetableInstrument(at: index) { $0.synthProgram.pwm.beatSyncPeriod = beats }
    }

    func updateSynthVibratoBeatSync(at index: Int, to beats: Double?) {
        updateWavetableInstrument(at: index) { $0.synthProgram.vibrato.beatSyncPeriod = beats }
    }

    func updateSynthTremoloBeatSync(at index: Int, to beats: Double?) {
        updateWavetableInstrument(at: index) { $0.synthProgram.tremolo.beatSyncPeriod = beats }
    }

    func updateSynthFrameScanBeatSync(at index: Int, to beats: Double?) {
        updateWavetableInstrument(at: index) { $0.synthProgram.frameScan.beatSyncPeriod = beats }
    }

    func updateSynthPWMRate(at index: Int, to rate: Double) {
        updateWavetableInstrument(at: index) { $0.synthProgram.pwm.rate = max(0, rate) }
    }

    func updateSynthPWMDepth(at index: Int, to depth: Double) {
        updateWavetableInstrument(at: index) { $0.synthProgram.pwm.depth = min(0.45, max(0, depth)) }
    }

    func updateSynthPWMDelay(at index: Int, to duration: Double) {
        updateWavetableInstrument(at: index) {
            $0.synthProgram.pwm.delayDuration = WavetableModulationOnset.clampedDelayDuration(duration)
        }
    }

    func updateSynthPWMFadeIn(at index: Int, to duration: Double) {
        updateWavetableInstrument(at: index) {
            $0.synthProgram.pwm.fadeInDuration = WavetableModulationOnset.clampedFadeInDuration(duration)
        }
    }

    func updateSynthVibratoEnabled(at index: Int, to isEnabled: Bool) {
        updateWavetableInstrument(at: index) { $0.synthProgram.vibrato.isEnabled = isEnabled }
    }

    func updateSynthVibratoShape(at index: Int, to shape: WavetableLFOShape) {
        updateWavetableInstrument(at: index) { $0.synthProgram.vibrato.shape = shape }
    }

    func updateSynthVibratoRate(at index: Int, to rate: Double) {
        updateWavetableInstrument(at: index) { $0.synthProgram.vibrato.rate = max(0, rate) }
    }

    func updateSynthVibratoDepth(at index: Int, to depthSemitones: Double) {
        updateWavetableInstrument(at: index) { $0.synthProgram.vibrato.depthSemitones = min(24, max(0, depthSemitones)) }
    }

    func updateSynthVibratoDelay(at index: Int, to duration: Double) {
        updateWavetableInstrument(at: index) {
            $0.synthProgram.vibrato.delayDuration = WavetableModulationOnset.clampedDelayDuration(duration)
        }
    }

    func updateSynthVibratoFadeIn(at index: Int, to duration: Double) {
        updateWavetableInstrument(at: index) {
            $0.synthProgram.vibrato.fadeInDuration = WavetableModulationOnset.clampedFadeInDuration(duration)
        }
    }

    func updateSynthFrameScanEnabled(at index: Int, to isEnabled: Bool) {
        updateWavetableInstrument(at: index) { wavetable in
            wavetable.synthProgram.frameScan.isEnabled = isEnabled
            guard isEnabled, wavetable.frameCount < 2 else { return }
            // Frame scan needs more than one frame to scan across, same
            // reasoning as the PWM toggle above — and a zero-depth scan on a
            // single frame is another way for the toggle to look "stuck".
            wavetable.frameCount = max(wavetable.frameCount, 8)
            wavetable.synthProgram.frameScan.depthFrames = Double(wavetable.frameCount - 1)
            wavetable.frames = WavetableEditor.regeneratedFrames(for: wavetable)
        }
    }

    func updateSynthFrameScanShape(at index: Int, to shape: WavetableLFOShape) {
        updateWavetableInstrument(at: index) { $0.synthProgram.frameScan.shape = shape }
    }

    func updateSynthFrameScanRate(at index: Int, to rate: Double) {
        updateWavetableInstrument(at: index) { $0.synthProgram.frameScan.rate = max(0, rate) }
    }

    func updateSynthFrameScanDepth(at index: Int, to depthFrames: Double) {
        updateWavetableInstrument(at: index) {
            $0.synthProgram.frameScan.depthFrames = min(Double(max(0, $0.frameCount - 1)), max(0, depthFrames))
        }
    }

    func updateSynthFrameScanDelay(at index: Int, to duration: Double) {
        updateWavetableInstrument(at: index) {
            $0.synthProgram.frameScan.delayDuration = WavetableModulationOnset.clampedDelayDuration(duration)
        }
    }

    func updateSynthFrameScanFadeIn(at index: Int, to duration: Double) {
        updateWavetableInstrument(at: index) {
            $0.synthProgram.frameScan.fadeInDuration = WavetableModulationOnset.clampedFadeInDuration(duration)
        }
    }

    func updateSynthFilterEnabled(at index: Int, to isEnabled: Bool) {
        updateWavetableInstrument(at: index, regeneratesFrames: true) { $0.timbre.filter.isEnabled = isEnabled }
    }

    func updateSynthFilterType(at index: Int, to type: WavetableFilterBank.FilterType) {
        updateWavetableInstrument(at: index, regeneratesFrames: true) { $0.timbre.filter.type = type }
    }

    func updateSynthFilterPoleCount(at index: Int, to poleCount: Int) {
        updateWavetableInstrument(at: index, regeneratesFrames: true) {
            $0.timbre.filter.poleCount = min(4, max(1, poleCount))
        }
    }

    func updateSynthFilterCutoffStart(at index: Int, to cutoff: Double) {
        updateWavetableInstrument(at: index, regeneratesFrames: true) { $0.timbre.filter.cutoffStart = min(1, max(0.01, cutoff)) }
    }

    func updateSynthFilterCutoffEnd(at index: Int, to cutoff: Double) {
        updateWavetableInstrument(at: index, regeneratesFrames: true) { $0.timbre.filter.cutoffEnd = min(1, max(0.01, cutoff)) }
    }

    func updateSynthFilterResonance(at index: Int, to resonance: Double) {
        updateWavetableInstrument(at: index, regeneratesFrames: true) { $0.timbre.filter.resonance = min(1, max(0, resonance)) }
    }

    func updateSynthFilterNotchCount(at index: Int, to notchCount: Int) {
        updateWavetableInstrument(at: index, regeneratesFrames: true) {
            $0.timbre.filter.notchCount = min(WavetableFilterBank.maxNotchCount, max(1, notchCount))
        }
    }

    func updateSynthRingModEnabled(at index: Int, to isEnabled: Bool) {
        updateWavetableInstrument(at: index, regeneratesFrames: true) { $0.timbre.ringMod.isEnabled = isEnabled }
    }

    func updateSynthRingModHarmonic(at index: Int, to harmonic: Int) {
        updateWavetableInstrument(at: index, regeneratesFrames: true) { $0.timbre.ringMod.harmonic = min(16, max(1, harmonic)) }
    }

    func updateSynthRingModDepth(at index: Int, to depth: Double) {
        updateWavetableInstrument(at: index, regeneratesFrames: true) { $0.timbre.ringMod.depth = min(1, max(0, depth)) }
    }

    func updateSynthRingModSweeps(at index: Int, to sweepsAcrossBank: Bool) {
        updateWavetableInstrument(at: index, regeneratesFrames: true) { $0.timbre.ringMod.sweepsAcrossBank = sweepsAcrossBank }
    }

    func updateSynthTimbreSweepEnabled(at index: Int, to isEnabled: Bool) {
        updateWavetableInstrument(at: index) { $0.synthProgram.timbreSweep.isEnabled = isEnabled }
    }

    func updateSynthTimbreSweepStart(at index: Int, to startPosition: Double) {
        updateWavetableInstrument(at: index) { $0.synthProgram.timbreSweep.startPosition = min(1, max(0, startPosition)) }
    }

    func updateSynthTimbreSweepEnd(at index: Int, to endPosition: Double) {
        updateWavetableInstrument(at: index) { $0.synthProgram.timbreSweep.endPosition = min(1, max(0, endPosition)) }
    }

    func updateSynthTimbreSweepDuration(at index: Int, to duration: Double) {
        updateWavetableInstrument(at: index) {
            $0.synthProgram.timbreSweep.duration = min(WavetableTimbreSweep.maximumFreeDuration, max(0.02, duration))
        }
    }

    func updateSynthTimbreSweepBeatSync(at index: Int, to beats: Double?) {
        updateWavetableInstrument(at: index) { $0.synthProgram.timbreSweep.beatSyncDuration = beats }
    }

    func updateSynthTimbreSweepLoopMode(at index: Int, to loopMode: WavetableTimbreSweep.LoopMode) {
        updateWavetableInstrument(at: index) { $0.synthProgram.timbreSweep.loopMode = loopMode }
    }

    func updateSynthTremoloEnabled(at index: Int, to isEnabled: Bool) {
        updateWavetableInstrument(at: index) { $0.synthProgram.tremolo.isEnabled = isEnabled }
    }

    func updateSynthTremoloShape(at index: Int, to shape: WavetableLFOShape) {
        updateWavetableInstrument(at: index) { $0.synthProgram.tremolo.shape = shape }
    }

    func updateSynthTremoloRate(at index: Int, to rate: Double) {
        updateWavetableInstrument(at: index) { $0.synthProgram.tremolo.rate = max(0, rate) }
    }

    func updateSynthTremoloDepth(at index: Int, to depth: Double) {
        updateWavetableInstrument(at: index) { $0.synthProgram.tremolo.depth = min(1, max(0, depth)) }
    }

    func updateSynthTremoloDelay(at index: Int, to duration: Double) {
        updateWavetableInstrument(at: index) {
            $0.synthProgram.tremolo.delayDuration = WavetableModulationOnset.clampedDelayDuration(duration)
        }
    }

    func updateSynthTremoloFadeIn(at index: Int, to duration: Double) {
        updateWavetableInstrument(at: index) {
            $0.synthProgram.tremolo.fadeInDuration = WavetableModulationOnset.clampedFadeInDuration(duration)
        }
    }

    func updateSynthAmplitudeEnvelopeEnabled(at index: Int, to isEnabled: Bool) {
        updateWavetableInstrument(at: index) { $0.synthProgram.amplitudeEnvelope.isEnabled = isEnabled }
    }

    func updateSynthAmplitudeEnvelopeAttack(at index: Int, to attack: Double) {
        updateWavetableInstrument(at: index) { $0.synthProgram.amplitudeEnvelope.attack = min(5, max(0, attack)) }
    }

    func updateSynthAmplitudeEnvelopeDecay(at index: Int, to decay: Double) {
        updateWavetableInstrument(at: index) { $0.synthProgram.amplitudeEnvelope.decay = min(5, max(0, decay)) }
    }

    func updateSynthAmplitudeEnvelopeSustain(at index: Int, to sustain: Double) {
        updateWavetableInstrument(at: index) { $0.synthProgram.amplitudeEnvelope.sustain = min(1, max(0, sustain)) }
    }

    func updateSynthAmplitudeEnvelopeRelease(at index: Int, to release: Double) {
        updateWavetableInstrument(at: index) { $0.synthProgram.amplitudeEnvelope.release = min(5, max(0, release)) }
    }

    func updateSynthPitchEnvelopeEnabled(at index: Int, to isEnabled: Bool) {
        updateWavetableInstrument(at: index) { $0.synthProgram.pitchEnvelope.isEnabled = isEnabled }
    }

    func updateSynthPitchEnvelopeStart(at index: Int, to startSemitones: Double) {
        updateWavetableInstrument(at: index) { $0.synthProgram.pitchEnvelope.startSemitones = min(48, max(-48, startSemitones)) }
    }

    func updateSynthPitchEnvelopeEnd(at index: Int, to endSemitones: Double) {
        updateWavetableInstrument(at: index) { $0.synthProgram.pitchEnvelope.endSemitones = min(48, max(-48, endSemitones)) }
    }

    func updateSynthPitchEnvelopeDuration(at index: Int, to duration: Double) {
        updateWavetableInstrument(at: index) { $0.synthProgram.pitchEnvelope.duration = min(5, max(0.001, duration)) }
    }

    func updateSynthVariancePitchCents(at index: Int, to pitchCents: Int) {
        updateWavetableInstrument(at: index) { $0.variance.pitchCents = min(1_200, max(0, pitchCents)) }
    }

    func updateSynthVarianceStartOffset(at index: Int, to startOffsetFrames: Int) {
        updateWavetableInstrument(at: index) {
            $0.variance.startOffsetFrames = min(max(0, $0.frameSize - 1), max(0, startOffsetFrames))
        }
    }

    func updateSynthVarianceBankStart(at index: Int, to bankStartFrames: Int) {
        updateWavetableInstrument(at: index) {
            $0.variance.bankStartFrames = min(max(0, $0.frameCount - 1), max(0, bankStartFrames))
        }
    }

    func updateSynthVarianceScanPhase(at index: Int, to scanPhasePercent: Int) {
        updateWavetableInstrument(at: index) {
            $0.variance.scanPhasePercent = min(100, max(0, scanPhasePercent))
        }
    }

    func updateSynthVarianceVolumePercent(at index: Int, to volumePercent: Int) {
        updateWavetableInstrument(at: index) { $0.variance.volumePercent = min(100, max(0, volumePercent)) }
    }

    func setWavetableAttack(at index: Int, fromSampleAt sampleIndex: Int) {
        guard state.song.instruments.indices.contains(sampleIndex),
              case let .sample(sample) = state.song.instruments[sampleIndex],
              !sample.frames.isEmpty
        else { return }
        updateWavetableInstrument(at: index) {
            $0.attack = WavetableAttack(sample: sample)
        }
        statusMessage = "Attack copied from \(sample.name)"
    }

    /// Drop-target entry point: the dragged payload carries the instrument's
    /// id, not its list position, because the list may have changed underneath
    /// the drag.
    func setWavetableAttack(at index: Int, fromInstrumentID id: UUID) {
        guard let sampleIndex = state.song.instruments.firstIndex(where: { $0.id == id }) else {
            statusMessage = "That instrument is gone"
            return
        }
        guard case .sample = state.song.instruments[sampleIndex] else {
            statusMessage = "Only sample instruments can become a PCM attack"
            return
        }
        setWavetableAttack(at: index, fromSampleAt: sampleIndex)
    }

    func loadWavetableAttackFile(_ url: URL, intoInstrumentAt index: Int) {
        do {
            let sample = try SampleImporter.importSampleInstrument(from: url)
            guard !sample.frames.isEmpty else { return }
            updateWavetableInstrument(at: index) {
                $0.attack = WavetableAttack(sample: sample)
            }
            statusMessage = "Loaded hybrid attack \(url.lastPathComponent)"
        } catch {
            statusMessage = "Attack load failed: \(error)"
        }
    }

    func clearWavetableAttack(at index: Int) {
        updateWavetableInstrument(at: index) { $0.attack = nil }
        statusMessage = "Removed hybrid attack"
    }

    func updateWavetableAttackLevel(at index: Int, to level: Double) {
        updateWavetableAttack(at: index) { $0.level = min(1, max(0, level)) }
    }

    func updateWavetableAttackRootNote(at index: Int, midiNote: Int) {
        guard let note = Note(midiNote: midiNote) else { return }
        updateWavetableAttack(at: index) { $0.rootNote = note }
    }

    func updateWavetableAttackFineTune(at index: Int, cents: Int) {
        updateWavetableAttack(at: index) { $0.fineTuneCents = min(100, max(-100, cents)) }
    }

    func updateWavetableAttackStart(at index: Int, frame: Int) {
        updateWavetableAttack(at: index) { attack in
            attack.startOffsetFrame = min(max(0, frame), max(0, attack.frames.count - 1))
            attack.setRegionEnd(attack.endFrame)
        }
    }

    func updateWavetableAttackEnd(at index: Int, frame: Int?) {
        updateWavetableAttack(at: index) { $0.setRegionEnd(frame) }
    }

    func updateWavetableAttackCrossfadeCycles(at index: Int, cycles: Int) {
        updateWavetableAttack(at: index) {
            $0.crossfadeCycles = min(WavetableAttack.maximumCrossfadeCycles, max(0, cycles))
        }
    }

    private func updateWavetableAttack(
        at index: Int,
        mutate: (inout WavetableAttack) -> Void
    ) {
        updateWavetableInstrument(at: index) { wavetable in
            guard var attack = wavetable.attack else { return }
            mutate(&attack)
            wavetable.attack = attack
        }
    }

    private func updateWavetableInstrument(
        at index: Int,
        regeneratesFrames: Bool = false,
        mutate: (inout WavetableInstrument) -> Void
    ) {
        guard state.song.instruments.indices.contains(index),
              case var .wavetable(wavetable) = state.song.instruments[index]
        else { return }
        let originalWaveform = wavetable.waveform
        mutate(&wavetable)
        if regeneratesFrames, originalWaveform == .custom, wavetable.waveform == .custom {
            return
        }
        if regeneratesFrames {
            wavetable.frames = WavetableEditor.regeneratedFrames(for: wavetable)
        }
        state.song.instruments[index] = .wavetable(wavetable)
        refreshRealtimeSongIfPlaying()
        refreshProjection()
        restartInstrumentPreviewIfActive(at: index)
    }

    func loadSampleFile(_ url: URL, intoInstrumentAt index: Int) {
        guard state.song.instruments.indices.contains(index),
              case .sample = state.song.instruments[index]
        else { return }
        let previousInstrumentID = state.song.instruments[index].id
        do {
            let sample = try SampleImporter.importSampleInstrument(from: url)
            state.song.instruments[index] = .sample(sample)
            state.selectedInstrument = index
            scheduleProjectWorkspaceStateSave()
            statusMessage = "Loaded sample \(url.lastPathComponent)"
            refreshRealtimeSongIfPlaying()
            noteProjectionChanged()
            restartInstrumentPreviewIfActive(at: index, previousInstrumentID: previousInstrumentID)
        } catch {
            statusMessage = "Sample load failed: \(error)"
        }
    }

    @discardableResult
    func updateSampleRootNote(at index: Int, midiNote: Int) -> Bool {
        guard state.song.instruments.indices.contains(index),
              case var .sample(sample) = state.song.instruments[index],
              let note = Note(midiNote: midiNote),
              sample.rootNote != note
        else { return false }
        captureManualUndoSnapshot()
        sample.rootNote = note
        state.song.instruments[index] = .sample(sample)
        refreshRealtimeSongIfPlaying()
        refreshProjection()
        restartInstrumentPreviewIfActive(at: index)
        return true
    }

    func autoDetectSampleRootNote(at index: Int) {
        guard state.song.instruments.indices.contains(index),
              case var .sample(sample) = state.song.instruments[index]
        else { return }
        guard let note = SampleImporter.detectedRootNote(for: sample) else {
            statusMessage = "Could not auto-detect tuning key"
            return
        }
        guard sample.rootNote != note else { return }
        captureManualUndoSnapshot()
        sample.rootNote = note
        state.song.instruments[index] = .sample(sample)
        statusMessage = "Auto-detected tuning key \(note.trackerName)"
        refreshRealtimeSongIfPlaying()
        noteProjectionChanged()
        restartInstrumentPreviewIfActive(at: index)
    }

    @discardableResult
    func updateSampleFineTuneCents(at index: Int, cents: Int) -> Bool {
        guard state.song.instruments.indices.contains(index),
              case var .sample(sample) = state.song.instruments[index]
        else { return false }
        let clampedCents = min(100, max(-100, cents))
        guard sample.fineTuneCents != clampedCents else { return false }
        captureManualUndoSnapshot()
        sample.fineTuneCents = clampedCents
        state.song.instruments[index] = .sample(sample)
        refreshRealtimeSongIfPlaying()
        refreshProjection()
        restartInstrumentPreviewIfActive(at: index)
        return true
    }

    @discardableResult
    func updateSampleOutputLevel(at index: Int, to outputLevel: Double) -> Bool {
        guard state.song.instruments.indices.contains(index),
              case var .sample(sample) = state.song.instruments[index]
        else { return false }
        let clampedOutputLevel = min(1, max(0, outputLevel))
        guard sample.outputLevel != clampedOutputLevel else { return false }
        captureManualUndoSnapshot()
        sample.outputLevel = clampedOutputLevel
        state.song.instruments[index] = .sample(sample)
        refreshRealtimeSongIfPlaying()
        refreshProjection()
        restartInstrumentPreviewIfActive(at: index)
        return true
    }

    @discardableResult
    func updateSampleStartOffset(
        at index: Int,
        frame: Int,
        coalescingHardwareEdit: Bool = false
    ) -> Bool {
        guard state.song.instruments.indices.contains(index),
              case var .sample(sample) = state.song.instruments[index],
              sample.metadata.frameCount > 0
        else { return false }
        let clampedFrame = min(max(0, frame), max(0, sample.metadata.frameCount - 1))
        guard sample.startOffsetFrame != clampedFrame else { return false }
        if coalescingHardwareEdit {
            captureContinuousSampleEditUndoSnapshot(at: index)
        } else {
            captureManualUndoSnapshot()
        }
        sample.startOffsetFrame = clampedFrame
        sample.setRegionEnd(sample.endFrame)
        sample.variance.startOffsetFrames = min(sample.variance.startOffsetFrames, max(0, sample.metadata.frameCount - sample.startOffsetFrame - 1))
        state.song.instruments[index] = .sample(sample)
        refreshRealtimeSongIfPlaying()
        if coalescingHardwareEdit {
            scheduleDeferredProjectionRefresh()
        } else {
            refreshProjection()
        }
        restartInstrumentPreviewIfActive(at: index)
        return true
    }

    /// nil (or any frame at/past the natural end) clears the region end. A loop
    /// reaching past the new end clamps into the region — modeless, never rejected.
    @discardableResult
    func updateSampleEndFrame(
        at index: Int,
        frame: Int?,
        coalescingHardwareEdit: Bool = false
    ) -> Bool {
        guard state.song.instruments.indices.contains(index),
              case var .sample(sample) = state.song.instruments[index],
              sample.metadata.frameCount > 0
        else { return false }
        let previousEnd = sample.endFrame
        sample.setRegionEnd(frame)
        guard sample.endFrame != previousEnd else { return false }
        if coalescingHardwareEdit {
            captureContinuousSampleEditUndoSnapshot(at: index)
        } else {
            captureManualUndoSnapshot()
        }
        if let loop = sample.loop, let end = sample.endFrame, loop.endFrame > end {
            let loopStart = min(loop.startFrame, end - 1)
            sample.loop = loopStart >= 0 && end > loopStart ? SampleLoop(startFrame: loopStart, endFrame: end) : nil
        }
        state.song.instruments[index] = .sample(sample)
        refreshRealtimeSongIfPlaying()
        if coalescingHardwareEdit {
            scheduleDeferredProjectionRefresh()
        } else {
            refreshProjection()
        }
        restartInstrumentPreviewIfActive(at: index)
        return true
    }

    func updateSampleVariancePitchCents(at index: Int, to pitchCents: Int) {
        guard state.song.instruments.indices.contains(index),
              case var .sample(sample) = state.song.instruments[index]
        else { return }
        let clampedPitchCents = min(1_200, max(0, pitchCents))
        guard sample.variance.pitchCents != clampedPitchCents else { return }
        captureManualUndoSnapshot()
        sample.variance.pitchCents = clampedPitchCents
        state.song.instruments[index] = .sample(sample)
        refreshRealtimeSongIfPlaying()
        refreshProjection()
        restartInstrumentPreviewIfActive(at: index)
    }

    func updateSampleVarianceStartOffset(at index: Int, to startOffsetFrames: Int) {
        guard state.song.instruments.indices.contains(index),
              case var .sample(sample) = state.song.instruments[index]
        else { return }
        let clampedStartOffset = min(max(0, sample.metadata.frameCount - sample.startOffsetFrame - 1), max(0, startOffsetFrames))
        guard sample.variance.startOffsetFrames != clampedStartOffset else { return }
        captureManualUndoSnapshot()
        sample.variance.startOffsetFrames = clampedStartOffset
        state.song.instruments[index] = .sample(sample)
        refreshRealtimeSongIfPlaying()
        refreshProjection()
        restartInstrumentPreviewIfActive(at: index)
    }

    func updateSampleVarianceVolumePercent(at index: Int, to volumePercent: Int) {
        guard state.song.instruments.indices.contains(index),
              case var .sample(sample) = state.song.instruments[index]
        else { return }
        let clampedVolumePercent = min(100, max(0, volumePercent))
        guard sample.variance.volumePercent != clampedVolumePercent else { return }
        captureManualUndoSnapshot()
        sample.variance.volumePercent = clampedVolumePercent
        state.song.instruments[index] = .sample(sample)
        refreshRealtimeSongIfPlaying()
        refreshProjection()
        restartInstrumentPreviewIfActive(at: index)
    }

    @discardableResult
    func updateSampleLoop(
        at index: Int,
        startFrame: Int,
        endFrame: Int,
        coalescingHardwareEdit: Bool = false
    ) -> Bool {
        guard state.song.instruments.indices.contains(index),
              case var .sample(sample) = state.song.instruments[index],
              sample.metadata.frameCount > 1
        else { return false }
        let start = min(max(0, startFrame), sample.metadata.frameCount - 1)
        let end = min(max(start + 1, endFrame), sample.metadata.frameCount)
        let updatedLoop = SampleLoop(startFrame: start, endFrame: end)
        guard sample.loop != updatedLoop else { return false }
        if coalescingHardwareEdit {
            captureContinuousSampleEditUndoSnapshot(at: index)
        } else {
            captureManualUndoSnapshot()
        }
        sample.loop = updatedLoop
        state.song.instruments[index] = .sample(sample)
        refreshRealtimeSongIfPlaying()
        if coalescingHardwareEdit {
            scheduleDeferredProjectionRefresh()
        } else {
            refreshProjection()
        }
        restartInstrumentPreviewIfActive(at: index)
        return true
    }

    func clearSampleLoop(at index: Int) {
        guard state.song.instruments.indices.contains(index),
              case var .sample(sample) = state.song.instruments[index],
              sample.loop != nil
        else { return }
        captureManualUndoSnapshot()
        sample.loop = nil
        state.song.instruments[index] = .sample(sample)
        refreshRealtimeSongIfPlaying()
        refreshProjection()
        restartInstrumentPreviewIfActive(at: index)
    }

    /// Destructive high-quality sample-rate conversion; region/loop markers
    /// scale along. Lower rates save Chip RAM on OCS export.
    func resampleSampleInstrument(at index: Int, toRate targetRate: Double) {
        guard state.song.instruments.indices.contains(index),
              case var .sample(sample) = state.song.instruments[index],
              !sample.frames.isEmpty,
              targetRate > 0,
              abs(sample.metadata.sampleRate - targetRate) > 0.5
        else { return }
        captureManualUndoSnapshot()
        let resampled = SampleResampler.resample(
            sample.frames,
            from: sample.metadata.sampleRate,
            to: targetRate
        )
        sample.applyResampledFrames(resampled, sampleRate: targetRate)
        state.song.instruments[index] = .sample(sample)
        refreshRealtimeSongIfPlaying()
        noteProjectionChanged()
        restartInstrumentPreviewIfActive(at: index)
        statusMessage = "Resampled \(sample.name) to \(AppUnitFormatter.integer(Int(targetRate.rounded()), unit: "Hz"))"
    }

    func trimSample(at index: Int, startFrame: Int, endFrame: Int) {
        guard state.song.instruments.indices.contains(index),
              case var .sample(sample) = state.song.instruments[index],
              sample.metadata.frameCount > 1
        else { return }
        let start = min(max(0, startFrame), sample.metadata.frameCount - 1)
        let end = min(max(start + 1, endFrame), sample.metadata.frameCount)
        guard start > 0 || end < sample.metadata.frameCount else { return }
        captureManualUndoSnapshot()
        sample.replaceFrames(Array(sample.frames[start..<end]))
        sample.metadata = SampleMetadata(
            frameCount: sample.frames.count,
            sampleRate: sample.metadata.sampleRate,
            channelCount: sample.metadata.channelCount
        )
        if let loop = sample.loop {
            let loopStart = min(max(0, loop.startFrame - start), max(0, sample.frames.count - 1))
            let loopEnd = min(max(loopStart + 1, loop.endFrame - start), sample.frames.count)
            sample.loop = loopEnd > loopStart ? SampleLoop(startFrame: loopStart, endFrame: loopEnd) : nil
        }
        sample.startOffsetFrame = min(max(0, sample.startOffsetFrame - start), max(0, sample.frames.count - 1))
        sample.endFrame = nil
        sample.variance.startOffsetFrames = min(sample.variance.startOffsetFrames, max(0, sample.frames.count - sample.startOffsetFrame - 1))
        state.song.instruments[index] = .sample(sample)
        statusMessage = "Trimmed sample"
        refreshRealtimeSongIfPlaying()
        refreshProjection()
        restartInstrumentPreviewIfActive(at: index)
    }

    /// Normalization and reversal always operate on the full frame buffer;
    /// fade uses the active region as its untouched center, and cross-fade
    /// works at the existing loop seam. All share trim's destructive,
    /// undoable, live-audible update path.
    func normalizeSample(at index: Int) {
        applyDestructiveSampleEdit(at: index, statusMessage: "Normalized sample") {
            $0.normalizeFramePeak()
        }
    }

    func reverseSample(at index: Int) {
        applyDestructiveSampleEdit(at: index, statusMessage: "Reversed sample") {
            $0.reverseFrameOrder()
        }
    }

    func fadeSampleOutsideActiveRegion(at index: Int) {
        applyDestructiveSampleEdit(at: index, statusMessage: "Faded outside active region") {
            $0.fadeOutsideActiveRegion()
        }
    }

    func crossFadeSampleLoop(at index: Int, durationMilliseconds: Int, strengthPercent: Int) {
        applyDestructiveSampleEdit(
            at: index,
            statusMessage: "Cross-faded loop seam: \(AppUnitFormatter.integer(durationMilliseconds, unit: "ms")), \(AppUnitFormatter.integer(strengthPercent, unit: "%"))"
        ) {
            $0.crossFadeLoopSeam(
                durationMilliseconds: durationMilliseconds,
                strengthPercent: strengthPercent
            )
        }
    }

    func bakeReverseSampleLoop(at index: Int) {
        applyDestructiveSampleEdit(at: index, statusMessage: "Baked reverse loop") {
            $0.bakeReverseLoop()
        }
    }

    func canFadeSampleOutsideActiveRegion(at index: Int) -> Bool {
        guard state.song.instruments.indices.contains(index),
              case let .sample(sample) = state.song.instruments[index]
        else { return false }
        return sample.clampedStartOffsetFrame > 0 || sample.endFrame != nil
    }

    func canCrossFadeSampleLoop(at index: Int) -> Bool {
        guard state.song.instruments.indices.contains(index),
              case let .sample(sample) = state.song.instruments[index]
        else { return false }
        return sample.maximumLoopCrossFadeFrameCount != nil
    }

    private func applyDestructiveSampleEdit(
        at index: Int,
        statusMessage: String,
        mutate: (inout SampleInstrument) -> Bool
    ) {
        guard state.song.instruments.indices.contains(index),
              case var .sample(sample) = state.song.instruments[index],
              mutate(&sample)
        else { return }
        captureManualUndoSnapshot()
        state.song.instruments[index] = .sample(sample)
        self.statusMessage = statusMessage
        refreshRealtimeSongIfPlaying()
        refreshProjection()
        restartInstrumentPreviewIfActive(at: index)
    }

    func confirmPendingSongOpen() {
        guard let pendingSongOpen else { return }
        self.pendingSongOpen = nil
        isShowingReplaceSongConfirmation = false
        performSongOpen(pendingSongOpen)
    }

    func cancelPendingSongOpen() {
        pendingSongOpen = nil
        isShowingReplaceSongConfirmation = false
        statusMessage = "Open cancelled"
    }

    private func importMODImmediately(from url: URL) {
        do {
            let song = try PaulinchePerformanceDiagnostics.measure("ImportMOD") {
                try MODImporter.importSong(from: url)
            }
            load(song: song, formatLabel: SupportedSongFile.module(.mod).windowFormatLabel, projectURL: nil)
            statusMessage = "Imported \(url.lastPathComponent): \(AppUnitFormatter.integer(song.patterns.count, unit: "patterns")), \(AppUnitFormatter.integer(song.playableInstrumentCount, unit: "samples"))"
            addRecentSong(url: url, kind: .mod)
        } catch {
            statusMessage = "Import failed: \(error)"
        }
    }

    private func importXMImmediately(from url: URL) {
        do {
            let song = try PaulinchePerformanceDiagnostics.measure("ImportXM") {
                try XMImporter.importSong(from: url)
            }
            load(song: song, formatLabel: SupportedSongFile.module(.xm).windowFormatLabel, projectURL: nil)
            statusMessage = "Imported \(url.lastPathComponent): \(AppUnitFormatter.integer(song.patterns.count, unit: "patterns")), \(AppUnitFormatter.integer(song.playableInstrumentCount, unit: "samples"))"
            addRecentSong(url: url, kind: .xm)
        } catch {
            statusMessage = "Import failed: \(error)"
        }
    }

    private func importS3MImmediately(from url: URL) {
        do {
            let song = try PaulinchePerformanceDiagnostics.measure("ImportS3M") {
                try LibXMPModuleImporter.importSong(from: url)
            }
            load(song: song, formatLabel: SupportedSongFile.module(.s3m).windowFormatLabel, projectURL: nil)
            statusMessage = "Imported \(url.lastPathComponent): \(AppUnitFormatter.integer(song.patterns.count, unit: "patterns")), \(AppUnitFormatter.integer(song.playableInstrumentCount, unit: "samples"))"
            addRecentSong(url: url, kind: .s3m)
        } catch {
            statusMessage = "Import failed: \(error)"
        }
    }

    private func importHippelImmediately(from url: URL) {
        importChipModuleImmediately(from: url, format: .hippel, loader: hippelSongLoader)
    }

    private func importTFMXImmediately(from url: URL) {
        importChipModuleImmediately(from: url, format: .tfmx, loader: tfmxSongLoader)
    }

    private func importChipModuleImmediately(
        from url: URL,
        format: SupportedSongFile.ModuleFormat,
        loader: @escaping @Sendable (URL) async throws -> PaulincheSong
    ) {
        stopForSongReplacement()
        endContinuousSampleEdit()
        endContinuousWavetableEdit()
        endContinuousWavetableParameterEdit()
        let request = UUID()
        let revisionBeforeImport = songRevision
        moduleImportRequest = request
        importingModuleFileName = url.lastPathComponent
        statusMessage = String(localized: "Importing module...", table: "Import", bundle: .module)
        moduleImportTask = Task { @MainActor [weak self] in
            let result: Result<PaulincheSong, Error>
            do {
                result = .success(try await loader(url))
            } catch {
                result = .failure(error)
            }
            guard let self, !Task.isCancelled, moduleImportRequest == request else { return }
            moduleImportRequest = nil
            moduleImportTask = nil
            importingModuleFileName = nil
            guard songRevision == revisionBeforeImport else {
                statusMessage = String(localized: "Module import cancelled because the current song changed.", table: "Import", bundle: .module)
                return
            }
            switch result {
                case let .success(song):
                    let kind = SupportedSongFile.module(format)
                    load(song: song, formatLabel: kind.windowFormatLabel, projectURL: nil)
                    statusMessage = "Imported \(url.lastPathComponent): \(AppUnitFormatter.integer(song.patterns.count, unit: "patterns")), \(AppUnitFormatter.integer(song.playableInstrumentCount, unit: "instruments"))"
                    addRecentSong(url: url, kind: kind.recentKind)
                case let .failure(error):
                    statusMessage = String(localized: "Module import failed: \(String(describing: error))", table: "Import", bundle: .module)
            }
        }
    }

    func cancelModuleImport() {
        guard isImportingModule else { return }
        invalidateModuleImport()
        statusMessage = String(localized: "Module import cancelled.", table: "Import", bundle: .module)
    }

    func openProject(from url: URL) {
        requestSongOpen(PendingSongOpen(url: url, kind: .project))
    }

    private func openProjectImmediately(from url: URL) {
        persistCurrentProjectWorkspaceState()
        Task { @MainActor in
            do {
                // NSFileCoordinator's read blocks synchronously until any sandbox
                // access prompt (e.g. first-launch Documents-folder permission) is
                // resolved. Running that on the main actor would freeze the very
                // window that needs to receive the prompt's click, so the actual
                // read happens off the main actor and only the result comes back.
                let loaded = try await Task.detached(priority: .userInitiated) {
                    let song = try PaulinchePerformanceDiagnostics.measure("OpenProject") {
                        try ProjectStore.load(from: url)
                    }
                    do {
                        return (song, try ProjectWorkspaceStateStore.load(for: url), nil as String?)
                    } catch {
                        return (song, nil, String(describing: error))
                    }
                }.value
                if let workspaceError = loaded.2 {
                    logger.warning("project workspace state load failed: \(workspaceError)")
                }
                load(
                    song: loaded.0,
                    workspaceState: loaded.1,
                    formatLabel: SupportedSongFile.project.windowFormatLabel,
                    projectURL: url
                )
                statusMessage = "Opened \(url.lastPathComponent)"
                addRecentSong(url: url, kind: .project)
                storeLastAutoloadProjectURL(url)
                offerICloudConflictResolutionIfNeeded(for: url)
            } catch {
                statusMessage = "Open failed: \(error)"
            }
        }
    }

    func openProjectWithPanel() {
        let panel = NSOpenPanel()
        panel.title = "Open \(visibleProjectTypeName)"
        panel.allowedContentTypes = [.paulincheProject, .data]
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        guard panel.runModal() == .OK, let url = panel.url else { return }
        openProject(from: url)
    }

    func saveProject(to url: URL) {
        do {
            adoptProjectFilenameAsTitleIfNeeded(url)
            try ProjectStore.save(state.song, to: url)
            if currentProjectURL?.standardizedFileURL != url.standardizedFileURL {
                lastWorkspaceProjectURL = nil
                lastPersistedProjectWorkspaceState = nil
            }
            currentProjectURL = url
            persistCurrentProjectWorkspaceState()
            cleanSongBaseline = state.song
            loadedSongFormatLabel = SupportedSongFile.project.windowFormatLabel
            statusMessage = "Saved \(url.lastPathComponent)"
            addRecentSong(url: url, kind: .project)
            storeLastAutoloadProjectURL(url)
            offerICloudConflictResolutionIfNeeded(for: url)
        } catch {
            statusMessage = "Save failed: \(error)"
        }
    }

    /// Concurrent edits on another machine leave unresolved iCloud conflict
    /// versions behind. Offer to settle them on the version that is currently
    /// on screen; declining keeps the versions in iCloud for later.
    private func offerICloudConflictResolutionIfNeeded(for url: URL) {
        guard UbiquitousFile.hasUnresolvedConflicts(at: url) else { return }
        let alert = NSAlert()
        alert.messageText = "iCloud has conflicting versions of \(url.lastPathComponent)"
        alert.informativeText = "This project was also modified on another device. You can keep the version you are looking at now, or decide later — the competing versions stay in iCloud until the conflict is resolved."
        alert.alertStyle = .warning
        alert.addButton(withTitle: "Keep This Version")
        alert.addButton(withTitle: "Decide Later")
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        do {
            try UbiquitousFile.resolveConflictsKeepingCurrent(at: url)
            statusMessage = "iCloud conflict resolved for \(url.lastPathComponent)"
        } catch {
            statusMessage = "Conflict resolution failed: \(error)"
        }
    }

    func saveCurrentProject() {
        if let currentProjectURL {
            saveProject(to: currentProjectURL)
        } else {
            saveProjectWithPanel()
        }
    }

    func saveProjectWithPanel() {
        let panel = NSSavePanel()
        panel.title = "Save \(visibleProjectTypeName)"
        panel.allowedContentTypes = [.paulincheProject]
        panel.nameFieldStringValue = "\(state.song.title).paulinche"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        saveProject(to: url)
    }

    @discardableResult
    func closeProject() -> Bool {
        resetProject(intent: .close)
    }

    /// Closes the current song through the ordinary unsaved-changes decision
    /// and leaves an empty C64 song for a SID sound import.
    @discardableResult
    func closeProjectForSIDSoundImport() -> Bool {
        resetProject(intent: .closeForSIDSoundImport)
    }

    func newProject() {
        resetProject(intent: .newProject)
    }

    func newSIDProject() {
        resetProject(intent: .newSIDProject)
    }

    func generateSynthDemoSong() {
        resetProject(intent: .synthDemoSong)
    }

    func openDemoProject(_ demo: BundledDemoProject) {
        do {
            let song = try demo.loadSong()
            resetProject(intent: .demoProject(demo), payload: .demoSong(song))
        } catch {
            statusMessage = String(localized: "Demo project could not be opened: \(error.localizedDescription)", table: "DemoProjects", bundle: .module)
        }
    }

    /// Makes `song`, the instruments imported from a SID tune, the open
    /// song. false when the user kept the song that was open.
    @discardableResult
    func openImportedSIDSounds(_ song: PaulincheSong, tune: String, arrangement: Bool = false) -> Bool {
        resetProject(intent: .importedSIDSounds(tune: tune, arrangement: arrangement), payload: .demoSong(song))
    }

    func generatePercussiveChipDemoSong() {
        resetProject(intent: .percussiveChipDemoSong)
    }

    func generateHybridWavetableDemoSong() {
        hybridDemoGenerationTask?.cancel()
        statusMessage = "Loading hybrid attack samples from the instrument library"

        var searchRoots = instrumentLibraryRootURLs
        let home = FileManager.default.homeDirectoryForCurrentUser
        for folder in ["music", "Music"] {
            let url = home.appendingPathComponent(folder, isDirectory: true)
            if FileManager.default.fileExists(atPath: url.path) {
                searchRoots.append(url)
            }
        }
        let resolvedSearchRoots = Array(Set(searchRoots.map(\.standardizedFileURL)))
        let resolvedKnownSampleURLs = instrumentLibraryEntries
            .filter { $0.kind == .audioSample }
            .map(\.url)

        hybridDemoGenerationTask = Task { @MainActor [
            weak self,
            resolvedSearchRoots,
            resolvedKnownSampleURLs,
        ] in
            do {
                let bank = try await Task.detached(priority: .userInitiated) { [
                    resolvedSearchRoots,
                    resolvedKnownSampleURLs,
                ] in
                    try HybridDemoAttackLibrary.load(
                        searchRoots: resolvedSearchRoots,
                        knownSampleURLs: resolvedKnownSampleURLs
                    )
                }.value
                guard !Task.isCancelled, let self else { return }
                self.resetProject(
                    intent: .hybridWavetableDemoSong,
                    payload: .hybridDemoAttackBank(bank)
                )
            } catch is CancellationError {
                return
            } catch {
                guard !Task.isCancelled else { return }
                self?.statusMessage = "Hybrid demo generation failed: \(error.localizedDescription)"
            }
        }
    }

    @discardableResult
    private func resetProject(
        intent: ProjectResetIntent,
        payload: PaulincheCommandPayload = .none
    ) -> Bool {
        switch unsavedCloseDecision(for: intent) {
            case .save:
                saveCurrentProject()
                guard !isDocumentEdited else {
                    statusMessage = intent.cancelledStatus
                    return false
                }
                resetProjectImmediately(intent: intent, payload: payload)
                return true
            case .discard:
                resetProjectImmediately(intent: intent, payload: payload)
                return true
            case .cancel:
                statusMessage = intent.cancelledStatus
                return false
        }
    }

    private func unsavedCloseDecision(for intent: ProjectResetIntent) -> UnsavedCloseDecision {
        guard isDocumentEdited else { return .discard }
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = intent.alertMessageText
        alert.informativeText = intent.alertInformativeText
        alert.addButton(withTitle: intent.saveButtonTitle)
        alert.addButton(withTitle: intent.discardButtonTitle)
        alert.addButton(withTitle: intent.cancelButtonTitle)

        switch alert.runModal() {
            case .alertFirstButtonReturn:
                return .save
            case .alertSecondButtonReturn:
                return .discard
            default:
                return .cancel
        }
    }

    private func resetProjectImmediately(
        intent: ProjectResetIntent,
        payload: PaulincheCommandPayload = .none
    ) {
        persistCurrentProjectWorkspaceState()
        if intent == .synthDemoSong
            || intent == .percussiveChipDemoSong
            || intent == .hybridWavetableDemoSong
            || { if case .demoProject = intent { true } else { false } }()
            || { if case .importedSIDSounds = intent { true } else { false } }() {
            stopForSongReplacement()
            referenceVideo.remove()
            switch intent {
                case .synthDemoSong:
                    execute(.generateSynthDemoSong)
                case .percussiveChipDemoSong:
                    execute(.generatePercussiveChipDemoSong)
                case .hybridWavetableDemoSong:
                    execute(.generateHybridWavetableDemoSong, payload: payload)
                case .demoProject, .importedSIDSounds:
                    execute(.openDemoProject, payload: payload)
                case .close, .closeForSIDSoundImport, .newProject, .newSIDProject:
                    break
            }
            focusedTrackerArea = .pattern
            undoStack.removeAll()
            redoStack.removeAll()
            loadedSongFormatLabel = SupportedSongFile.project.windowFormatLabel
            currentProjectURL = nil
            lastWorkspaceProjectURL = nil
            lastPersistedProjectWorkspaceState = nil
            trackedProjectWorkspaceState = currentProjectWorkspaceState
            cleanSongBaseline = state.song
            resetMeters()
            refreshProjection()
        } else {
            let song = switch intent {
                case .newSIDProject:
                    SIDProjectTemplate.song()
                case .closeForSIDSoundImport:
                    PaulincheSong(soundTarget: .commodoreSID)
                default:
                    PaulincheSong()
            }
            load(song: song, formatLabel: SupportedSongFile.project.windowFormatLabel, projectURL: nil)
        }
        statusMessage = intent.completedStatus
    }

    func autoloadLastSongIfEnabled() {
        guard autoloadEnabled else { return }
        guard currentProjectURL == nil else { return }
        guard let url = lastAutoloadProjectURL else { return }
        guard FileManager.default.fileExists(atPath: url.path) else {
            UserDefaults.standard.removeObject(forKey: lastAutoloadProjectURLKey)
            return
        }
        // Route through performSongOpen so a dataless iCloud placeholder is
        // downloaded before decoding instead of stalling the launch.
        performSongOpen(PendingSongOpen(url: url, kind: .project))
    }

    func resolveUnsavedChangesBeforeQuit() -> Bool {
        persistCurrentProjectWorkspaceState()
        guard isDocumentEdited else { return true }
        if autosaveEnabled, let currentProjectURL {
            saveProject(to: currentProjectURL)
            return cleanSongBaseline == state.song
        }
        switch quitDecisionForUnsavedChanges() {
            case .save:
                break
            case .discard:
                statusMessage = "Unsaved project discarded"
                return true
            case .cancel:
                statusMessage = "Quit cancelled"
                return false
        }
        guard let url = currentProjectURL ?? saveAsURLForQuit() else {
            statusMessage = "Quit cancelled"
            return false
        }
        saveProject(to: url)
        return cleanSongBaseline == state.song
    }

    func openRecentSong(_ item: RecentSongItem) {
        switch item.kind {
            case .mod:
                importMOD(from: item.url)
            case .xm:
                importXM(from: item.url)
            case .s3m:
                importS3M(from: item.url)
            case .hippel:
                importHippel(from: item.url)
            case .tfmx:
                importTFMX(from: item.url)
            case .project:
                openProject(from: item.url)
        }
    }

    private var lastAutoloadProjectURL: URL? {
        guard let stored = UserDefaults.standard.string(forKey: lastAutoloadProjectURLKey), !stored.isEmpty else { return nil }
        return URL(fileURLWithPath: stored)
    }

    private func storeLastAutoloadProjectURL(_ url: URL) {
        UserDefaults.standard.set(url.path, forKey: lastAutoloadProjectURLKey)
    }

    private func quitDecisionForUnsavedChanges() -> UnsavedCloseDecision {
        let alert = NSAlert()
        alert.messageText = "Save changes before quitting?"
        alert.informativeText = currentProjectURL == nil
            ? "The current song has not been saved yet."
            : "The current song has unsaved edits."
        alert.alertStyle = .warning
        alert.addButton(withTitle: "Save")
        alert.addButton(withTitle: "Don't Save")
        alert.addButton(withTitle: "Cancel")
        switch alert.runModal() {
            case .alertFirstButtonReturn:
                return .save
            case .alertSecondButtonReturn:
                return .discard
            default:
                return .cancel
        }
    }

    private func saveAsURLForQuit() -> URL? {
        let panel = NSSavePanel()
        panel.title = "Save \(visibleProjectTypeName)"
        panel.allowedContentTypes = [.paulincheProject]
        let trimmedTitle = state.song.title.trimmingCharacters(in: .whitespacesAndNewlines)
        let baseName = trimmedTitle.isEmpty ? "Untitled" : trimmedTitle
        panel.nameFieldStringValue = "\(baseName).paulinche"
        return panel.runModal() == .OK ? panel.url : nil
    }

    private func adoptProjectFilenameAsTitleIfNeeded(_ url: URL) {
        let trimmedTitle = state.song.title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmedTitle.isEmpty || trimmedTitle == "Untitled" else { return }
        let filenameTitle = url.deletingPathExtension().lastPathComponent.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !filenameTitle.isEmpty else { return }
        state.song.title = filenameTitle
    }

    func clearRecentSongs() {
        recentSongs = []
        NSDocumentController.shared.clearRecentDocuments(nil)
        saveRecentSongs()
    }

    /// Beat-synced modulator periods resolve against the document's current
    /// tick grid; renderers do the same at voice-trigger time, so audition and
    /// playback agree. Library previews use the open document's grid as well.
    var beatSyncTicksPerBeat: Double {
        PlaybackTiming.ticksPerBeat(baseSpeed: song.speed, groove: song.groove)
    }

    private func beatSyncResolved(_ instrument: Instrument?) -> Instrument? {
        instrument?.resolvingBeatSyncedRates(ticksPerBeat: beatSyncTicksPerBeat)
    }

    func handle(_ event: ControlSurfaceEvent, from surface: SurfaceID = .kontrol) {
        guard !isImportingModule else { return }
        var event = event
        if isFixedVelocityEnabled {
            switch event {
                case let .noteOn(note, _):
                    event = .noteOn(note: note, velocity: 127)
                case let .performancePad(index, .down):
                    event = .performancePad(index: index, phase: .down(velocity: 127))
                default:
                    break
            }
        }
        lastControlSurfaceEventSource = surface
        ControlSurfaceTrace.log("app event received [\(surface)] \(String(describing: event))")
        logger.trace("control event received [\(surface)]: \(String(describing: event))")
        updateLastControlInputSummary(for: event)
        updateMIDIActivityIndicator(for: event)
        if captureMIDIInputIfNeeded(event) {
            return
        }
        if handleNoteInputOctaveControlEvent(event) {
            ControlSurfaceTrace.log("app event selected note-input octave \(editOctave)")
            return
        }
        if handleAUStudioControlEvent(event) {
            ControlSurfaceTrace.log("app event handled by AU studio \(String(describing: event))")
            return
        }
        if handlePerformancePadControlEvent(event) {
            return
        }
        switch activeControlSurfaceSceneID() {
            case .instrumentEditor:
                if let needsProjectionRefresh = handleInstrumentEditorControlEvent(event) {
                    ControlSurfaceTrace.log("app event handled by instrument editor \(String(describing: event))")
                    if needsProjectionRefresh {
                        refreshProjection()
                    }
                    return
                }
            case .tracker:
                break
        }
        pausePlaybackForArrangementNavigationIfNeeded(event)
        if handleControlButtonWithAppSideEffects(event) {
            ControlSurfaceTrace.log("app event handled by side effects \(String(describing: event))")
            logger.trace("control event handled by app side effects cursor=O\(state.cursor.order) R\(state.cursor.row) C\(state.cursor.channel + 1) field=\(state.cursor.field.shortLabel) playback=\(state.playback)")
            return
        }
        if recordMIDIEventIfNeeded(event) {
            logger.trace("control event recorded cursor=O\(state.cursor.order) R\(state.cursor.row) C\(state.cursor.channel + 1) field=\(state.cursor.field.shortLabel) cell=\(String(describing: state.cell()))")
            refreshProjection()
            return
        }
        auditionMIDIEventIfNeeded(event)
        let shouldRefreshPlaybackSong = event.isRecordingMutationCandidate && state.playback.isRecording
        // The router executes commands directly, bypassing execute() and its
        // undo capture — so hardware edits were not undoable. Snapshotting the
        // pre-state costs only COW references; it is pushed only on mutation.
        endContinuousSampleEdit()
        let preRoutingSnapshot = currentUndoSnapshot()
        router.handle(
            event,
            state: &state,
            surfaceScene: activeControlSurfaceScene(),
            recordingOptions: stepEditRecordingOptions
        )
        auditionInstrumentShortcutIfNeeded(event)
        if preRoutingSnapshot.song != state.song {
            undoStack.append(preRoutingSnapshot)
            if undoStack.count > maxUndoLevels {
                undoStack.removeFirst(undoStack.count - maxUndoLevels)
            }
            redoStack.removeAll()
        }
        if shouldRefreshPlaybackSong {
            playbackEngine.updateSong(state.song)
        }
        logger.trace("control event routed cursor=O\(state.cursor.order) R\(state.cursor.row) C\(state.cursor.channel + 1) field=\(state.cursor.field.shortLabel) cell=\(String(describing: state.cell()))")
        refreshProjection()
    }

    /// Group buttons remain selectors: the command changes product state first,
    /// then this app-owned side effect gives short acoustic confirmation without
    /// entering the MIDI recording path.
    private func auditionInstrumentShortcutIfNeeded(_ event: ControlSurfaceEvent) {
        guard case let .button(.selectInstrument(index), pressed) = event,
              pressed,
              selectedInstrument == index,
              song.instruments.indices.contains(index)
        else { return }

        auditionInstrumentShortcut(song.instruments[index])
    }

    private func auditionInstrumentShortcut(_ instrument: Instrument) {
        let note = instrument.auditionRootNote
        let timing = InstrumentPreviewTiming(
            instrument: instrument,
            note: note,
            looped: instrument.usesLoopForAudition
        )

        stopInstrumentShortcutAudition()
        sidAuditionNoteOn(note, instrument: instrument, voiceID: .instrumentShortcut)
        do {
            try auditionEngine.noteOn(
                note,
                velocity: 112,
                instrument: beatSyncResolved(instrument),
                mode: timing.auditionPlaybackMode,
                voiceID: .instrumentShortcut
            )
        } catch {
            logger.error("instrument shortcut audition failed: \(String(describing: error))")
            return
        }

        instrumentShortcutAuditionNote = note
        instrumentShortcutAuditionTask = Task { @MainActor [weak self] in
            do {
                try await Task.sleep(for: .milliseconds(timing.auditionDurationMilliseconds))
            } catch {
                return
            }
            guard let self,
                  self.instrumentShortcutAuditionNote == note
            else { return }
            self.auditionEngine.noteOff(note, voiceID: .instrumentShortcut)
            self.sidAuditionNoteOff(note, voiceID: .instrumentShortcut)
            self.instrumentShortcutAuditionNote = nil
            self.instrumentShortcutAuditionTask = nil
        }
    }

    private func stopInstrumentShortcutAudition() {
        instrumentShortcutAuditionTask?.cancel()
        instrumentShortcutAuditionTask = nil
        if let note = instrumentShortcutAuditionNote {
            auditionEngine.noteOff(note, voiceID: .instrumentShortcut)
            sidAuditionNoteOff(note, voiceID: .instrumentShortcut)
        }
        instrumentShortcutAuditionNote = nil
    }

    /// The arrangement cursor is also the projected playback position. Letting
    /// both the telemetry loop and a human move it causes the selection to snap
    /// between two owners. Pause first, then route the original input so the
    /// user's first detent/directional press becomes the stable new selection.
    private func pausePlaybackForArrangementNavigationIfNeeded(_ event: ControlSurfaceEvent) {
        let scene = activeControlSurfaceScene()
        guard router.isArrangementPositionNavigation(event, surfaceScene: scene) else { return }

        if isStartingPlayback || isCountingIn {
            let wasCountingIn = isCountingIn
            stop()
            statusMessage = wasCountingIn
                ? "Stopped count-in for arrangement navigation"
                : "Stopped for arrangement navigation"
            return
        }
        guard playbackEngine.isPlaying || state.playback.isPlaying else { return }
        pausePlayback()
        if state.playback.isPaused {
            statusMessage = "Paused for arrangement navigation"
        }
    }

    private var stepEditRecordingOptions: RecordingOptions {
        RecordingOptions(
            replaceExistingCells: stepEditOverwritesExistingCells,
            chordsBecomeArpeggios: auditionVoiceMode.recordsChordsAsArpeggios
        )
    }

    @discardableResult
    func beginMIDIInputCapture(
        title: String,
        prompt: String,
        maximumAcceptedEventCount: Int = 1,
        surfaceSceneID: ControlSurfaceSceneID,
        handler: @escaping (ControlSurfaceEvent) -> String?
    ) -> UUID {
        let id = UUID()
        midiInputCapture = MIDIInputCaptureState(
            id: id,
            title: title,
            prompt: prompt,
            maximumAcceptedEventCount: max(1, maximumAcceptedEventCount),
            surfaceSceneID: surfaceSceneID
        )
        midiInputCaptureHandler = handler
        refreshProjection()
        return id
    }

    func endMIDIInputCapture(id: UUID) {
        guard midiInputCapture?.id == id else { return }
        midiInputCapture = nil
        midiInputCaptureHandler = nil
        refreshProjection()
    }

    /// Capture owns MIDI-sourced events while the momentary button is held, so
    /// accepted controls cannot simultaneously audition, record, or edit.
    private func captureMIDIInputIfNeeded(_ event: ControlSurfaceEvent) -> Bool {
        guard event.isMIDIActivity, var capture = midiInputCapture else { return false }
        guard !capture.isComplete else { return true }
        if let value = midiInputCaptureHandler?(event) {
            capture.acceptedEventCount += 1
            capture.capturedValue = value
            midiInputCapture = capture
            refreshProjection()
        }
        return true
    }

    private func updateMIDIActivityIndicator(for event: ControlSurfaceEvent) {
        guard event.isMIDIActivity else { return }
        midiActivityTick += 1
        midiActivityFocus = activeControlSurfaceSceneID()
    }

    private func updateLastControlInputSummary(for event: ControlSurfaceEvent) {
        let timestamp = Self.inputTimestampFormatter.string(from: Date())
        switch event {
            case let .noteOn(note, velocity):
                lastMIDIInputSummary = "\(timestamp) Note On \(note.trackerName) vel \(velocity)"
            case let .noteOff(note):
                lastMIDIInputSummary = "\(timestamp) Note Off \(note.trackerName)"
            case let .button(action, pressed):
                lastSurfaceInputSummary = "\(timestamp) Button \(action.diagnosticName) \(pressed ? "down" : "up")"
            case let .performancePad(index, phase):
                let phaseSummary = switch phase {
                    case let .down(velocity): "down vel \(velocity)"
                    case .up: "up"
                }
                lastMIDIInputSummary = "\(timestamp) Pad \(index + 1) \(phaseSummary)"
            case let .mainEncoder(delta):
                lastSurfaceInputSummary = "\(timestamp) Main encoder \(delta.signedSummary)"
            case let .encoder(index, delta):
                lastSurfaceInputSummary = "\(timestamp) Encoder \(index) \(delta.signedSummary)"
            case let .encoderTouch(index, touching):
                lastSurfaceInputSummary = "\(timestamp) Encoder \(index) touch \(touching ? "on" : "off")"
            case let .encoderDoubleTouch(index):
                lastSurfaceInputSummary = "\(timestamp) Encoder \(index) double touch"
            case let .strip(value):
                lastSurfaceInputSummary = "\(timestamp) Strip ribbon \(Self.percentFormatter.string(from: NSNumber(value: value)) ?? "\(value)")"
            case let .midiExpression(kind, value):
                lastMIDIInputSummary = "\(timestamp) \(Self.midiExpressionSummary(kind: kind, value: value))"
        }
    }

    private func recordMIDIEventIfNeeded(_ event: ControlSurfaceEvent) -> Bool {
        guard state.playback.isRecording else { return false }
        // The audio callback may have crossed the sample-exact count-in boundary
        // just before the 16-millisecond telemetry poll updates app state. Let the first
        // incoming MIDI event close that small control-plane gap immediately so
        // a downbeat note is recorded instead of being treated as preparation.
        if isCountingIn, !playbackEngine.isCountingIn {
            completeCountInTransitionIfNeeded()
        }
        // Notes played during the lead-in are audible for preparation but must
        // not become step edits at the stationary start row.
        if isCountingIn {
            switch event {
                case let .noteOn(note, velocity):
                    auditionRecordingMIDIEvent(note: note, velocity: velocity)
                    return true
                case let .noteOff(note):
                    auditionEngine.noteOff(note)
                    sidAuditionNoteOff(note)
                    return true
                case .button, .performancePad, .mainEncoder, .encoder, .encoderTouch, .encoderDoubleTouch, .strip, .midiExpression:
                    return false
            }
        }
        alignRecordingCursorWithPlayback()
        switch event {
            case let .noteOn(note, velocity):
                auditionRecordingMIDIEvent(note: note, velocity: velocity)
                let outcome = MIDIRecordingBridge.handle(
                    .noteOn(channel: 0, note: note, velocity: velocity),
                    state: &state,
                    options: stepEditRecordingOptions,
                    eventTime: ProcessInfo.processInfo.systemUptime,
                    context: &chordRecordingContext
                )
                reportChordRecordingOutcome(outcome)
                if state.playback.isTransportActive || playbackEngine.isTransportActive {
                    playbackEngine.updateSong(state.song)
                } else {
                    scheduleProjectWorkspaceStateSave()
                }
                return true
            case let .noteOff(note):
                auditionEngine.noteOff(note)
                sidAuditionNoteOff(note)
                MIDIRecordingBridge.handle(
                    .noteOff(channel: 0, note: note, velocity: 0),
                    state: &state,
                    options: stepEditRecordingOptions,
                    eventTime: ProcessInfo.processInfo.systemUptime,
                    context: &chordRecordingContext
                )
                if state.playback.isTransportActive || playbackEngine.isTransportActive {
                    playbackEngine.updateSong(state.song)
                } else {
                    scheduleProjectWorkspaceStateSave()
                }
                return true
            case .button, .performancePad, .mainEncoder, .encoder, .encoderTouch, .encoderDoubleTouch, .strip, .midiExpression:
                return false
        }
    }

    /// Live recording writes against the audio engine's current arrangement
    /// position, not the most recent UI telemetry poll. This keeps notes on the
    /// correct pattern when an input lands directly on an order boundary.
    private func alignRecordingCursorWithPlayback() {
        // A paused renderer deliberately retains its previous position. Step
        // edit advances the cursor on note-on, so re-aligning on note-off would
        // pull that cursor straight back by one row.
        guard state.playback.isPlaying, playbackEngine.isPlaying else { return }
        let snapshot = playbackEngine.currentSnapshot()
        guard !snapshot.isFinished,
              !snapshot.isCountingIn,
              let position = normalizedPlaybackPosition(snapshot.position)
        else { return }
        guard stateCursor.order != position.order || stateCursor.row != position.row else { return }
        stateCursor = TrackerCursor(
            order: position.order,
            row: position.row,
            channel: stateCursor.channel,
            field: stateCursor.field
        )
        if cursorOrder != position.order {
            cursorOrder = position.order
        }
    }

    private func auditionRecordingMIDIEvent(note: Note, velocity: UInt8) {
        syncAuditionArpeggioClock()
        sidAuditionNoteOn(note, instrument: recordingContextInstrument())
        do {
            try auditionEngine.noteOn(note, velocity: velocity, instrument: beatSyncResolved(recordingContextInstrument()))
        } catch {
            logger.error("recording MIDI audition failed: \(String(describing: error))")
        }
    }

    /// Keeps the audition arpeggio's step clock on the song's effect tick.
    /// Cheap enough to call per note-on; pushes only on actual changes.
    private func syncAuditionArpeggioClock() {
        let seconds = PlaybackTiming.tickSeconds(of: state.song)
        guard seconds != lastPushedArpeggioTickSeconds else { return }
        lastPushedArpeggioTickSeconds = seconds
        auditionEngine.setArpeggioTickSeconds(seconds)
    }

    /// Keeps a chord held across rows arpeggiating while recording: `0xy`
    /// only lives for its own row, so every row the play head enters needs
    /// the effect restated.
    private func continueChordArpeggioIfHeld(atRow row: Int) {
        guard state.playback.isRecording, chordRecordingContext.soundsArpeggio else { return }
        let outcome = PatternRecorder.continueChordArpeggio(
            row: row,
            state: &state,
            options: stepEditRecordingOptions,
            eventTime: ProcessInfo.processInfo.systemUptime,
            context: &chordRecordingContext
        )
        guard case .arpeggio = outcome else { return }
        if state.playback.isTransportActive || playbackEngine.isTransportActive {
            playbackEngine.updateSong(state.song)
        }
    }

    private func reportChordRecordingOutcome(_ outcome: ChordRecordingOutcome) {
        switch outcome {
            case .none, .note:
                break
            case let .arpeggio(root, argument):
                statusMessage = "Recorded arpeggio 0\(String(format: "%02X", argument)) on \(root.trackerName)"
            case .arpeggioSpanTooWide:
                statusMessage = "Chord spans more than 15 semitones — kept the single note"
        }
    }

    private func auditionMIDIEventIfNeeded(_ event: ControlSurfaceEvent) {
        switch event {
            case let .noteOn(note, velocity):
                syncAuditionArpeggioClock()
                sidAuditionNoteOn(note, instrument: selectedSongInstrument())
                do {
                    try auditionEngine.noteOn(note, velocity: velocity, instrument: beatSyncResolved(selectedSongInstrument()))
                } catch {
                    logger.error("instrument audition failed: \(String(describing: error))")
                }
            case let .noteOff(note):
                auditionEngine.noteOff(note)
                sidAuditionNoteOff(note)
            case .button, .performancePad, .mainEncoder, .encoder, .encoderTouch, .encoderDoubleTouch, .strip, .midiExpression:
                break
        }
    }

    /// Returns nil when the event was not handled. A non-nil return means the
    /// editor handled it; the bool says whether the caller still needs to push a
    /// projection. Continuous encoder mutations refresh through their update
    /// method, so doing it again here doubles the MainActor work per tick.
    private func handleInstrumentEditorControlEvent(_ event: ControlSurfaceEvent) -> Bool? {
        guard let index = editingInstrumentIndex,
              state.song.instruments.indices.contains(index)
        else { return nil }

        switch event {
            case let .noteOn(note, velocity):
                auditionInstrumentEditorNoteOn(note, velocity: velocity, at: index)
                return true
            case let .noteOff(note):
                instrumentPreviewEngine.noteOff(note)
                // A note held from before the editor opened lives in the main
                // audition engine; without forwarding, its release never
                // arrives there and the voice rings forever.
                auditionEngine.noteOff(note)
                sidAuditionNoteOff(note)
                return true
            case let .encoder(index: encoderIndex, delta):
                return !handleInstrumentEditorEncoder(index: encoderIndex, delta: delta, instrumentIndex: index)
            case let .mainEncoder(delta):
                if case .wavetable = state.song.instruments[index] {
                    return true
                }
                return !adjustInstrumentEditorLoopWindow(delta: scaledSampleFrameDelta(encoder: 0, delta: delta, at: index), at: index)
            case let .button(action, pressed):
                guard pressed else { return true }
                if case .scene = action {
                    // Scene navigation is global. Let the shared handler own
                    // every registered scene button instead of duplicating a
                    // growing subset inside the instrument editor.
                    return nil
                }
                if case .selectInstrument = action {
                    // Instrument selection is shared with the tracker and must
                    // execute through the same command-first routing path.
                    return nil
                }
                if action.commandID == .toggleAuditionVoiceMode {
                    return nil
                }
                if action == .togglePerformancePadLayout || action == .togglePerformancePadPolyphony {
                    return nil
                }
                if case let .page(direction) = action,
                   case .wavetable = state.song.instruments[index] {
                    let delta = direction == .previous ? -1 : 1
                    let next = wavetableHardwarePage.advanced(by: delta)
                    guard next != wavetableHardwarePage else { return true }
                    wavetableHardwarePage = next
                    endContinuousWavetableParameterEdit()
                    return true
                }
                handleInstrumentEditorAction(action, instrumentIndex: index)
                return true
            case let .encoderTouch(encoderIndex, touching):
                if !touching, (1...8).contains(encoderIndex) {
                    endContinuousSampleEdit()
                    endContinuousWavetableParameterEdit()
                }
                return true
            case let .encoderDoubleTouch(encoderIndex):
                return handleInstrumentEditorEncoderReset(encoder: encoderIndex, at: index)
            case .performancePad, .strip, .midiExpression:
                return true
        }
    }

    /// Where the audition playhead starts visually: a sample's start offset
    /// as a fraction, a hybrid wavetable's PCM attack — so the first rendered
    /// frame matches the first audible one.
    private func initialPreviewPlayhead(for instrument: Instrument) -> AuditionPlayhead {
        switch instrument {
            case let .sample(sample):
                guard !sample.frames.isEmpty else { return AuditionPlayhead(segment: .body, progress: 0) }
                return AuditionPlayhead(
                    segment: .body,
                    progress: Double(sample.clampedStartOffsetFrame) / Double(sample.frames.count)
                )
            case let .wavetable(wavetable):
                return AuditionPlayhead(segment: wavetable.attack != nil ? .attack : .body, progress: 0)
            case .sid:
                return AuditionPlayhead(segment: .body, progress: 0)
        }
    }

    private func auditionInstrumentEditorNoteOn(_ note: Note, velocity: UInt8, at index: Int) {
        guard state.song.instruments.indices.contains(index) else { return }
        let instrument = state.song.instruments[index]
        // A whole tune can be playing in the lab, with its stop button in
        // another window.
        stopSIDSoundLabAudition()
        // The preview engine and its playhead belong to the sample and
        // wavetable editors; a SID instrument plays on the chip audition.
        if case .sid = instrument {
            sidAuditionNoteOn(note, instrument: instrument)
            return
        }
        do {
            instrumentPreviewStopTask?.cancel()
            instrumentPreviewStopTask = nil
            try instrumentPreviewEngine.noteOn(note, velocity: velocity, instrument: beatSyncResolved(instrument), mode: .sustained)
            instrumentPreviewState.start(instrumentID: instrument.id, looped: false, initialPlayhead: initialPreviewPlayhead(for: instrument))
            startInstrumentPreviewPlayhead(for: instrument.id, stopStateWhenFinished: true)
        } catch {
            stopInstrumentPreview()
            statusMessage = "Instrument MIDI preview failed: \(error)"
        }
    }

    // Auditioning in the editor happens through the MIDI keybed, so the
    // transport buttons stay free: LOOP toggles the sample loop itself.
    private func handleInstrumentEditorAction(_ action: ControlSurfaceAction, instrumentIndex index: Int) {
        if state.song.instruments.indices.contains(index),
           case .wavetable = state.song.instruments[index] {
            handleWavetableHardwareAction(action, instrumentIndex: index)
            return
        }
        switch action {
            case .command(.transportToggleLoop):
                toggleInstrumentEditorSampleLoop(at: index)
            case .toggleFixedVelocity:
                isFixedVelocityEnabled.toggle()
            case .softKey(index: 4, layer: .base):
                normalizeSample(at: index)
            case .softKey(index: 5, layer: .base):
                reverseSample(at: index)
            case .softKey(index: 6, layer: .base):
                fadeSampleOutsideActiveRegion(at: index)
            case .softKey(index: 7, layer: .base):
                guard canTrimSample(at: index) else { return }
                applyInstrumentEditorTrim(at: index)
            // Shift layer, slots aligned with their base relatives (BAKE REV
            // above REV, XFADE LP above FADE).
            case .softKey(index: 5, layer: .shift):
                guard canCrossFadeSampleLoop(at: index) else { return }
                bakeReverseSampleLoop(at: index)
            case .softKey(index: 6, layer: .shift):
                guard canCrossFadeSampleLoop(at: index) else { return }
                crossFadeSampleLoop(at: index, durationMilliseconds: 5, strengthPercent: 100)
            case .undo:
                undo()
            case .redo:
                redo()
            // Consistent with the tracker: preset up walks to the previous
            // instrument and preset down to the next one.
            case .command(.selectPreviousInstrument):
                stepInstrumentEditorInstrument(delta: -1, at: index)
            case .command(.selectNextInstrument):
                stepInstrumentEditorInstrument(delta: 1, at: index)
            default:
                break
        }
    }

    private func handleWavetableHardwareAction(_ action: ControlSurfaceAction, instrumentIndex index: Int) {
        switch action {
            case let .softKey(softKey, layer: .base):
                handleWavetableHardwareSoftKey(softKey, at: index)
            case .toggleFixedVelocity:
                isFixedVelocityEnabled.toggle()
            case .undo:
                undo()
            case .redo:
                redo()
            case .command(.selectPreviousInstrument):
                stepInstrumentEditorInstrument(delta: -1, at: index)
            case .command(.selectNextInstrument):
                stepInstrumentEditorInstrument(delta: 1, at: index)
            default:
                break
        }
    }

    private func toggleInstrumentEditorSampleLoop(at index: Int) {
        guard state.song.instruments.indices.contains(index),
              case var .sample(sample) = state.song.instruments[index],
              sample.metadata.frameCount > 1
        else { return }
        captureManualUndoSnapshot()
        sample.loop = sample.loop == nil ? SampleLoop(startFrame: 0, endFrame: sample.metadata.frameCount) : nil
        state.song.instruments[index] = .sample(sample)
        refreshRealtimeSongIfPlaying()
        refreshProjection()
        restartInstrumentPreviewIfActive(at: index)
    }

    // The encoder indexes mirror the MK2 slot layout (see MK2_INSTRUMENT_REMOTE_PLAN.md):
    // E1/E2 sit under the waveform and move the loop, E5…E7 carry level, finetune and
    // root note. Continuous parameters run through the velocity-sensitive scaler so a
    // slow full sweep takes ~900 encoder counts regardless of sample length; the root
    // note stays one semitone per count on purpose, matching discrete note editing.
    private func handleInstrumentEditorEncoder(index encoderIndex: Int, delta: Int, instrumentIndex: Int) -> Bool {
        guard delta != 0 else { return false }
        if state.song.instruments.indices.contains(instrumentIndex),
           case .wavetable = state.song.instruments[instrumentIndex] {
            return handleWavetableHardwareEncoder(
                page: wavetableHardwarePage,
                encoder: encoderIndex,
                delta: delta,
                instrumentIndex: instrumentIndex
            )
        }
        switch encoderIndex {
            case 1:
                return adjustInstrumentEditorSampleLoopStart(delta: scaledSampleFrameDelta(encoder: 1, delta: delta, at: instrumentIndex), at: instrumentIndex)
            case 2:
                return adjustInstrumentEditorSampleLoopEnd(delta: scaledSampleFrameDelta(encoder: 2, delta: delta, at: instrumentIndex), at: instrumentIndex)
            case 3:
                return adjustInstrumentEditorSampleStartOffset(delta: scaledSampleFrameDelta(encoder: 3, delta: delta, at: instrumentIndex), at: instrumentIndex)
            case 4:
                return adjustInstrumentEditorSampleEnd(delta: scaledSampleFrameDelta(encoder: 4, delta: delta, at: instrumentIndex), at: instrumentIndex)
            case 5:
                return adjustInstrumentOutputLevel(step: instrumentEncoderScaler.step(encoder: 5, delta: delta, span: 1.0), at: instrumentIndex)
            case 6:
                return adjustInstrumentFineTune(delta: instrumentEncoderScaler.integerStep(encoder: 6, delta: delta, span: 200), at: instrumentIndex)
            case 7:
                return adjustInstrumentRootNote(delta: delta, at: instrumentIndex)
            default:
                return false
        }
    }

    /// Double-touch is the "back to default" gesture: the markers reset to
    /// their natural extremes (loop start → 0, loop end → last frame,
    /// start → 0, end → unset), the mix values to their neutral defaults
    /// (level 100 %, fine tune 0 ct). Loop resets require an existing loop —
    /// the gesture never creates one.
    private func handleInstrumentEditorEncoderReset(encoder: Int, at index: Int) -> Bool {
        guard state.song.instruments.indices.contains(index) else { return false }
        if case .wavetable = state.song.instruments[index] {
            return resetWavetableHardwareEncoder(page: wavetableHardwarePage, encoder: encoder, at: index)
        }
        switch encoder {
            case 1:
                guard case let .sample(sample) = state.song.instruments[index],
                      let loop = sample.loop else { return false }
                return updateSampleLoop(at: index, startFrame: 0, endFrame: loop.endFrame)
            case 2:
                guard case let .sample(sample) = state.song.instruments[index],
                      let loop = sample.loop else { return false }
                return updateSampleLoop(at: index, startFrame: loop.startFrame, endFrame: sample.metadata.frameCount)
            case 3:
                return updateSampleStartOffset(at: index, frame: 0)
            case 4:
                return updateSampleEndFrame(at: index, frame: nil)
            case 5:
                switch state.song.instruments[index] {
                    case .sample:
                        return updateSampleOutputLevel(at: index, to: 1.0)
                    case .wavetable:
                        updateSynthOutputLevel(at: index, to: 1.0)
                        return true
                    case .sid:
                        return false
                }
            case 6:
                return updateSampleFineTuneCents(at: index, cents: 0)
            default:
                return false
        }
    }

    private func handleWavetableHardwareEncoder(
        page: SurfaceWavetableEditorPage,
        encoder: Int,
        delta: Int,
        instrumentIndex index: Int
    ) -> Bool {
        guard let wavetable = wavetableInstrument(at: index) else { return false }
        switch page {
            case .stepSequence:
                if encoder == 1 {
                    instrumentSequenceStep = min(wavetable.synthProgram.stepSequence.steps.count - 1, max(0, instrumentSequenceStep + delta))
                    refreshProjection()
                    return true
                }
                var sequence = wavetable.synthProgram.stepSequence
                let step = min(sequence.steps.count - 1, max(0, instrumentSequenceStep))
                switch encoder {
                    case 2: sequence.steps[step].pitch += delta
                    case 3: sequence.steps[step].volume += delta
                    case 4: sequence.ticksPerStep += delta
                    case 5: sequence.loopStart = delta > 0 ? (sequence.loopStart ?? 0) : nil
                    case 6: if let start = sequence.loopStart { sequence.loopStart = start + delta }
                    case 7:
                        let count = min(32, max(1, sequence.steps.count + delta))
                        while sequence.steps.count < count { sequence.appendStep() }
                        while sequence.steps.count > count { sequence.removeStep(id: sequence.steps.last!.id) }
                    case 8: sequence.isEnabled = delta > 0
                    default: return false
                }
                updateInstrumentStepSequence(at: index, to: sequence)
                return true
            case .source:
                switch encoder {
                    case 1:
                        let choices: [ChipWaveform] = [.pulse, .saw, .triangle]
                        let current = choices.firstIndex(of: wavetable.waveform) ?? (delta > 0 ? -1 : choices.count)
                        let destination = min(choices.count - 1, max(0, current + delta))
                        return mutateWavetableFromHardware(at: index, regeneratesFrames: true) {
                            $0.waveform = choices[destination]
                        }
                    case 2:
                        let step = instrumentEncoderScaler.step(encoder: encoder, delta: delta, span: 1)
                        return mutateWavetableFromHardware(at: index) { $0.outputLevel = min(1, max(0, $0.outputLevel + step)) }
                    case 3:
                        guard ChipWaveform.pwmCapable.contains(wavetable.waveform) else { return false }
                        let step = instrumentEncoderScaler.step(encoder: encoder, delta: delta, span: 0.9)
                        return mutateWavetableFromHardware(at: index, regeneratesFrames: true) { $0.duty = min(0.95, max(0.05, $0.duty + step)) }
                    case 4:
                        let next = min(WavetableInstrument.maxFrameCount, max(1, wavetable.frameCount + delta))
                        return resizeWavetableFromHardware(at: index, frameCount: next, frameSize: wavetable.frameSize)
                    case 5:
                        let next = min(256, max(16, wavetable.frameSize + delta * 16))
                        return resizeWavetableFromHardware(at: index, frameCount: wavetable.frameCount, frameSize: next)
                    case 6:
                        return mutateWavetableFromHardware(at: index) { $0.octaveOffset = min(2, max(-2, $0.octaveOffset + delta)) }
                    case 7:
                        let step = instrumentEncoderScaler.integerStep(encoder: encoder, delta: delta, span: 200)
                        return mutateWavetableFromHardware(at: index) { $0.fineTuneCents = min(100, max(-100, $0.fineTuneCents + step)) }
                    default:
                        return false
                }
            case .attack:
                switch encoder {
                    case 1:
                        return cycleWavetableAttackSample(at: index, delta: delta)
                    case 2:
                        let step = instrumentEncoderScaler.step(encoder: encoder, delta: delta, span: 1)
                        return mutateWavetableFromHardware(at: index) {
                            guard var attack = $0.attack else { return }
                            attack.level = min(1, max(0, attack.level + step))
                            $0.attack = attack
                        }
                    case 3:
                        return mutateWavetableFromHardware(at: index) {
                            guard var attack = $0.attack,
                                  let note = Note(midiNote: min(127, max(0, attack.rootNote.midiNote + delta)))
                            else { return }
                            attack.rootNote = note
                            $0.attack = attack
                        }
                    case 4:
                        let step = instrumentEncoderScaler.integerStep(encoder: encoder, delta: delta, span: 200)
                        return mutateWavetableFromHardware(at: index) {
                            guard var attack = $0.attack else { return }
                            attack.fineTuneCents = min(100, max(-100, attack.fineTuneCents + step))
                            $0.attack = attack
                        }
                    case 5:
                        guard let attack = wavetable.attack else { return false }
                        let span = Double(max(1, attack.frames.count - 1))
                        let step = instrumentEncoderScaler.integerStep(encoder: encoder, delta: delta, span: span)
                        return mutateWavetableFromHardware(at: index) {
                            guard var attack = $0.attack else { return }
                            attack.startOffsetFrame = min(max(0, attack.startOffsetFrame + step), max(0, attack.frames.count - 1))
                            attack.setRegionEnd(attack.endFrame)
                            $0.attack = attack
                        }
                    case 6:
                        guard let attack = wavetable.attack else { return false }
                        let span = Double(max(1, attack.frames.count))
                        let step = instrumentEncoderScaler.integerStep(encoder: encoder, delta: delta, span: span)
                        return mutateWavetableFromHardware(at: index) {
                            guard var attack = $0.attack else { return }
                            attack.setRegionEnd(attack.effectiveEndFrame + step)
                            $0.attack = attack
                        }
                    case 7:
                        return mutateWavetableFromHardware(at: index) {
                            guard var attack = $0.attack else { return }
                            attack.crossfadeCycles = min(
                                WavetableAttack.maximumCrossfadeCycles,
                                max(0, attack.crossfadeCycles + delta)
                            )
                            $0.attack = attack
                        }
                    default:
                        return false
                }
            case .performance:
                switch encoder {
                    case 1:
                        let step = instrumentEncoderScaler.integerStep(encoder: encoder, delta: delta, span: 1_200)
                        return mutateWavetableFromHardware(at: index) { $0.variance.pitchCents = min(1_200, max(0, $0.variance.pitchCents + step)) }
                    case 2:
                        let step = instrumentEncoderScaler.integerStep(encoder: encoder, delta: delta, span: 100)
                        return mutateWavetableFromHardware(at: index) { $0.variance.volumePercent = min(100, max(0, $0.variance.volumePercent + step)) }
                    case 3:
                        let maximum = max(0, wavetable.frameSize - 1)
                        let step = instrumentEncoderScaler.integerStep(encoder: encoder, delta: delta, span: Double(max(1, maximum)))
                        return mutateWavetableFromHardware(at: index) { $0.variance.startOffsetFrames = min(maximum, max(0, $0.variance.startOffsetFrames + step)) }
                    case 4:
                        let maximum = max(0, wavetable.frameCount - 1)
                        let step = instrumentEncoderScaler.integerStep(encoder: encoder, delta: delta, span: Double(max(1, maximum)))
                        return mutateWavetableFromHardware(at: index) { $0.variance.bankStartFrames = min(maximum, max(0, $0.variance.bankStartFrames + step)) }
                    case 5:
                        let step = instrumentEncoderScaler.integerStep(encoder: encoder, delta: delta, span: 100)
                        return mutateWavetableFromHardware(at: index) { $0.variance.scanPhasePercent = min(100, max(0, $0.variance.scanPhasePercent + step)) }
                    default:
                        return false
                }
            case .filterBank:
                guard wavetable.waveform != .custom, wavetable.frameCount > 1 else { return false }
                switch encoder {
                    case 1:
                        let next = steppedCase(wavetable.timbre.filter.type, by: delta, in: WavetableFilterBank.FilterType.allCases)
                        return mutateWavetableFromHardware(at: index, regeneratesFrames: true) { $0.timbre.filter.type = next }
                    case 2:
                        return mutateWavetableFromHardware(at: index, regeneratesFrames: true) { $0.timbre.filter.poleCount = min(4, max(1, $0.timbre.filter.poleCount + delta)) }
                    case 3:
                        let step = instrumentEncoderScaler.step(encoder: encoder, delta: delta, span: 0.99)
                        return mutateWavetableFromHardware(at: index, regeneratesFrames: true) { $0.timbre.filter.cutoffStart = min(1, max(0.01, $0.timbre.filter.cutoffStart + step)) }
                    case 4:
                        let step = instrumentEncoderScaler.step(encoder: encoder, delta: delta, span: 0.99)
                        return mutateWavetableFromHardware(at: index, regeneratesFrames: true) { $0.timbre.filter.cutoffEnd = min(1, max(0.01, $0.timbre.filter.cutoffEnd + step)) }
                    case 5:
                        let step = instrumentEncoderScaler.step(encoder: encoder, delta: delta, span: 1)
                        return mutateWavetableFromHardware(at: index, regeneratesFrames: true) { $0.timbre.filter.resonance = min(1, max(0, $0.timbre.filter.resonance + step)) }
                    default:
                        return false
                }
            case .ringAndSweep:
                switch encoder {
                    case 1:
                        guard wavetable.waveform != .custom, wavetable.frameCount > 1 else { return false }
                        return mutateWavetableFromHardware(at: index, regeneratesFrames: true) { $0.timbre.ringMod.harmonic = min(16, max(1, $0.timbre.ringMod.harmonic + delta)) }
                    case 2:
                        guard wavetable.waveform != .custom, wavetable.frameCount > 1 else { return false }
                        let step = instrumentEncoderScaler.step(encoder: encoder, delta: delta, span: 1)
                        return mutateWavetableFromHardware(at: index, regeneratesFrames: true) { $0.timbre.ringMod.depth = min(1, max(0, $0.timbre.ringMod.depth + step)) }
                    case 3:
                        guard wavetable.waveform != .custom, wavetable.frameCount > 1 else { return false }
                        return mutateWavetableFromHardware(at: index, regeneratesFrames: true) { $0.timbre.ringMod.sweepsAcrossBank = delta > 0 }
                    case 5:
                        guard wavetable.frameCount > 1 else { return false }
                        let step = instrumentEncoderScaler.step(encoder: encoder, delta: delta, span: 1)
                        return mutateWavetableFromHardware(at: index) { $0.synthProgram.timbreSweep.startPosition = min(1, max(0, $0.synthProgram.timbreSweep.startPosition + step)) }
                    case 6:
                        guard wavetable.frameCount > 1 else { return false }
                        let step = instrumentEncoderScaler.step(encoder: encoder, delta: delta, span: 1)
                        return mutateWavetableFromHardware(at: index) { $0.synthProgram.timbreSweep.endPosition = min(1, max(0, $0.synthProgram.timbreSweep.endPosition + step)) }
                    case 7:
                        guard wavetable.frameCount > 1 else { return false }
                        // While beat-locked the seconds value is derived, so
                        // the encoder must not silently edit a dead parameter.
                        guard wavetable.synthProgram.timbreSweep.beatSyncDuration == nil else { return false }
                        let step = instrumentEncoderScaler.step(encoder: encoder, delta: delta, span: 4.98)
                        return mutateWavetableFromHardware(at: index) {
                            $0.synthProgram.timbreSweep.duration = min(
                                WavetableTimbreSweep.maximumFreeDuration,
                                max(0.02, $0.synthProgram.timbreSweep.duration + step)
                            )
                        }
                    case 8:
                        guard wavetable.frameCount > 1 else { return false }
                        let next = steppedCase(wavetable.synthProgram.timbreSweep.loopMode, by: delta, in: WavetableTimbreSweep.LoopMode.allCases)
                        return mutateWavetableFromHardware(at: index) { $0.synthProgram.timbreSweep.loopMode = next }
                    default:
                        return false
                }
            case .pwm:
                guard ChipWaveform.pwmCapable.contains(wavetable.waveform) else { return false }
                return editPeriodicWavetableFromHardware(page: page, encoder: encoder, delta: delta, instrumentIndex: index, wavetable: wavetable)
            case .vibrato, .tremolo:
                return editPeriodicWavetableFromHardware(page: page, encoder: encoder, delta: delta, instrumentIndex: index, wavetable: wavetable)
            case .frameScan:
                guard wavetable.frameCount > 1 else { return false }
                return editPeriodicWavetableFromHardware(page: page, encoder: encoder, delta: delta, instrumentIndex: index, wavetable: wavetable)
            case .envelopes:
                switch encoder {
                    case 1:
                        let step = instrumentEncoderScaler.step(encoder: encoder, delta: delta, span: 0.5)
                        return mutateWavetableFromHardware(at: index) { $0.synthProgram.amplitudeEnvelope.attack = min(0.5, max(0, $0.synthProgram.amplitudeEnvelope.attack + step)) }
                    case 2:
                        let step = instrumentEncoderScaler.step(encoder: encoder, delta: delta, span: 1.199)
                        return mutateWavetableFromHardware(at: index) { $0.synthProgram.amplitudeEnvelope.decay = min(1.2, max(0.001, $0.synthProgram.amplitudeEnvelope.decay + step)) }
                    case 3:
                        let step = instrumentEncoderScaler.step(encoder: encoder, delta: delta, span: 1)
                        return mutateWavetableFromHardware(at: index) { $0.synthProgram.amplitudeEnvelope.sustain = min(1, max(0, $0.synthProgram.amplitudeEnvelope.sustain + step)) }
                    case 4:
                        let step = instrumentEncoderScaler.step(encoder: encoder, delta: delta, span: 2)
                        return mutateWavetableFromHardware(at: index) { $0.synthProgram.amplitudeEnvelope.release = min(2, max(0, $0.synthProgram.amplitudeEnvelope.release + step)) }
                    case 5:
                        let step = instrumentEncoderScaler.step(encoder: encoder, delta: delta, span: 48)
                        return mutateWavetableFromHardware(at: index) { $0.synthProgram.pitchEnvelope.startSemitones = min(24, max(-24, $0.synthProgram.pitchEnvelope.startSemitones + step)) }
                    case 6:
                        let step = instrumentEncoderScaler.step(encoder: encoder, delta: delta, span: 48)
                        return mutateWavetableFromHardware(at: index) { $0.synthProgram.pitchEnvelope.endSemitones = min(24, max(-24, $0.synthProgram.pitchEnvelope.endSemitones + step)) }
                    case 7:
                        let step = instrumentEncoderScaler.step(encoder: encoder, delta: delta, span: 1.195)
                        return mutateWavetableFromHardware(at: index) { $0.synthProgram.pitchEnvelope.duration = min(1.2, max(0.005, $0.synthProgram.pitchEnvelope.duration + step)) }
                    default:
                        return false
                }
        }
    }

    private func editPeriodicWavetableFromHardware(
        page: SurfaceWavetableEditorPage,
        encoder: Int,
        delta: Int,
        instrumentIndex index: Int,
        wavetable: WavetableInstrument
    ) -> Bool {
        switch encoder {
            case 1:
                let current: WavetableLFOShape = switch page {
                    case .pwm: wavetable.synthProgram.pwm.shape
                    case .vibrato: wavetable.synthProgram.vibrato.shape
                    case .frameScan: wavetable.synthProgram.frameScan.shape
                    case .tremolo: wavetable.synthProgram.tremolo.shape
                    default: .sine
                }
                let next = steppedCase(current, by: delta, in: WavetableLFOShape.allCases)
                return mutateWavetableFromHardware(at: index) {
                    switch page {
                        case .pwm: $0.synthProgram.pwm.shape = next
                        case .vibrato: $0.synthProgram.vibrato.shape = next
                        case .frameScan: $0.synthProgram.frameScan.shape = next
                        case .tremolo: $0.synthProgram.tremolo.shape = next
                        default: break
                    }
                }
            case 2:
                let sync: Double? = switch page {
                    case .pwm: wavetable.synthProgram.pwm.beatSyncPeriod
                    case .vibrato: wavetable.synthProgram.vibrato.beatSyncPeriod
                    case .frameScan: wavetable.synthProgram.frameScan.beatSyncPeriod
                    case .tremolo: wavetable.synthProgram.tremolo.beatSyncPeriod
                    default: nil
                }
                guard sync == nil else { return false }
                let step = instrumentEncoderScaler.step(encoder: encoder, delta: delta, span: 20)
                return mutateWavetableFromHardware(at: index) {
                    switch page {
                        case .pwm: $0.synthProgram.pwm.rate = min(20, max(0, $0.synthProgram.pwm.rate + step))
                        case .vibrato: $0.synthProgram.vibrato.rate = min(20, max(0, $0.synthProgram.vibrato.rate + step))
                        case .frameScan: $0.synthProgram.frameScan.rate = min(20, max(0, $0.synthProgram.frameScan.rate + step))
                        case .tremolo: $0.synthProgram.tremolo.rate = min(20, max(0, $0.synthProgram.tremolo.rate + step))
                        default: break
                    }
                }
            case 3:
                let current: Double? = switch page {
                    case .pwm: wavetable.synthProgram.pwm.beatSyncPeriod
                    case .vibrato: wavetable.synthProgram.vibrato.beatSyncPeriod
                    case .frameScan: wavetable.synthProgram.frameScan.beatSyncPeriod
                    case .tremolo: wavetable.synthProgram.tremolo.beatSyncPeriod
                    default: nil
                }
                let next = steppedOptionalDouble(current, by: delta, choices: Self.hardwareBeatSyncChoices)
                return mutateWavetableFromHardware(at: index) {
                    switch page {
                        case .pwm: $0.synthProgram.pwm.beatSyncPeriod = next
                        case .vibrato: $0.synthProgram.vibrato.beatSyncPeriod = next
                        case .frameScan: $0.synthProgram.frameScan.beatSyncPeriod = next
                        case .tremolo: $0.synthProgram.tremolo.beatSyncPeriod = next
                        default: break
                    }
                }
            case 4:
                let span: Double = switch page {
                    case .pwm: 0.45
                    case .vibrato: 2
                    case .frameScan: Double(max(1, wavetable.frameCount - 1))
                    case .tremolo: 1
                    default: 1
                }
                let step = instrumentEncoderScaler.step(encoder: encoder, delta: delta, span: span)
                return mutateWavetableFromHardware(at: index) {
                    switch page {
                        case .pwm: $0.synthProgram.pwm.depth = min(0.45, max(0, $0.synthProgram.pwm.depth + step))
                        case .vibrato: $0.synthProgram.vibrato.depthSemitones = min(2, max(0, $0.synthProgram.vibrato.depthSemitones + step))
                        case .frameScan:
                            let maximum = Double(max(1, $0.frameCount - 1))
                            $0.synthProgram.frameScan.depthFrames = min(maximum, max(0, $0.synthProgram.frameScan.depthFrames + step))
                        case .tremolo: $0.synthProgram.tremolo.depth = min(1, max(0, $0.synthProgram.tremolo.depth + step))
                        default: break
                    }
                }
            case 5, 6:
                let maximum = encoder == 5 ? WavetableModulationOnset.maximumDelayDuration : WavetableModulationOnset.maximumFadeInDuration
                let step = instrumentEncoderScaler.step(encoder: encoder, delta: delta, span: maximum)
                return mutateWavetableFromHardware(at: index) {
                    func value(_ current: Double) -> Double { min(maximum, max(0, current + step)) }
                    switch (page, encoder) {
                        case (.pwm, 5): $0.synthProgram.pwm.delayDuration = value($0.synthProgram.pwm.delayDuration)
                        case (.pwm, 6): $0.synthProgram.pwm.fadeInDuration = value($0.synthProgram.pwm.fadeInDuration)
                        case (.vibrato, 5): $0.synthProgram.vibrato.delayDuration = value($0.synthProgram.vibrato.delayDuration)
                        case (.vibrato, 6): $0.synthProgram.vibrato.fadeInDuration = value($0.synthProgram.vibrato.fadeInDuration)
                        case (.frameScan, 5): $0.synthProgram.frameScan.delayDuration = value($0.synthProgram.frameScan.delayDuration)
                        case (.frameScan, 6): $0.synthProgram.frameScan.fadeInDuration = value($0.synthProgram.frameScan.fadeInDuration)
                        case (.tremolo, 5): $0.synthProgram.tremolo.delayDuration = value($0.synthProgram.tremolo.delayDuration)
                        case (.tremolo, 6): $0.synthProgram.tremolo.fadeInDuration = value($0.synthProgram.tremolo.fadeInDuration)
                        default: break
                    }
                }
            default:
                return false
        }
    }

    private func resetWavetableHardwareEncoder(
        page: SurfaceWavetableEditorPage,
        encoder: Int,
        at index: Int
    ) -> Bool {
        guard let wavetable = wavetableInstrument(at: index) else { return false }
        switch page {
            case .stepSequence:
                var sequence = wavetable.synthProgram.stepSequence
                let step = min(sequence.steps.count - 1, max(0, instrumentSequenceStep))
                switch encoder {
                    case 1: instrumentSequenceStep = 0; refreshProjection(); return true
                    case 2: sequence.steps[step].pitch = 0
                    case 3: sequence.steps[step].volume = 64
                    case 4: sequence.ticksPerStep = 1
                    case 5: sequence.loopStart = nil
                    case 6: sequence.loopStart = 0
                    case 7: sequence.steps = [sequence.steps[0]]; sequence.loopStart = sequence.loopStart.map { _ in 0 }
                    case 8: sequence.isEnabled = false
                    default: return false
                }
                updateInstrumentStepSequence(at: index, to: sequence)
                return true
            case .source:
                switch encoder {
                    case 1: return mutateWavetableFromHardware(at: index, regeneratesFrames: true, continuous: false) { $0.waveform = .pulse }
                    case 2: return mutateWavetableFromHardware(at: index, continuous: false) { $0.outputLevel = 1 }
                    case 3: return mutateWavetableFromHardware(at: index, regeneratesFrames: true, continuous: false) { $0.duty = 0.5 }
                    case 4: return resizeWavetableFromHardware(at: index, frameCount: 1, frameSize: wavetable.frameSize, continuous: false)
                    case 5: return resizeWavetableFromHardware(at: index, frameCount: wavetable.frameCount, frameSize: 64, continuous: false)
                    case 6: return mutateWavetableFromHardware(at: index, continuous: false) { $0.octaveOffset = 0 }
                    case 7: return mutateWavetableFromHardware(at: index, continuous: false) { $0.fineTuneCents = 0 }
                    default: return false
                }
            case .attack:
                switch encoder {
                    case 1:
                        return mutateWavetableFromHardware(at: index, continuous: false) { $0.attack = nil }
                    case 2:
                        return mutateWavetableFromHardware(at: index, continuous: false) {
                            guard var attack = $0.attack else { return }
                            attack.level = 1
                            $0.attack = attack
                        }
                    case 3:
                        return mutateWavetableFromHardware(at: index, continuous: false) {
                            guard var attack = $0.attack else { return }
                            attack.rootNote = Note(.c, octave: 4)
                            $0.attack = attack
                        }
                    case 4:
                        return mutateWavetableFromHardware(at: index, continuous: false) {
                            guard var attack = $0.attack else { return }
                            attack.fineTuneCents = 0
                            $0.attack = attack
                        }
                    case 5:
                        return mutateWavetableFromHardware(at: index, continuous: false) {
                            guard var attack = $0.attack else { return }
                            attack.startOffsetFrame = 0
                            attack.setRegionEnd(attack.endFrame)
                            $0.attack = attack
                        }
                    case 6:
                        return mutateWavetableFromHardware(at: index, continuous: false) {
                            guard var attack = $0.attack else { return }
                            attack.setRegionEnd(nil)
                            $0.attack = attack
                        }
                    case 7:
                        return mutateWavetableFromHardware(at: index, continuous: false) {
                            guard var attack = $0.attack else { return }
                            attack.crossfadeCycles = 1
                            $0.attack = attack
                        }
                    default:
                        return false
                }
            case .performance:
                return mutateWavetableFromHardware(at: index, continuous: false) {
                    switch encoder {
                        case 1: $0.variance.pitchCents = 0
                        case 2: $0.variance.volumePercent = 0
                        case 3: $0.variance.startOffsetFrames = 0
                        case 4: $0.variance.bankStartFrames = 0
                        case 5: $0.variance.scanPhasePercent = 0
                        default: break
                    }
                }
            case .filterBank:
                guard wavetable.waveform != .custom, wavetable.frameCount > 1 else { return false }
                return mutateWavetableFromHardware(at: index, regeneratesFrames: true, continuous: false) {
                    switch encoder {
                        case 1: $0.timbre.filter.type = .lowpass
                        case 2: $0.timbre.filter.poleCount = 1
                        case 3: $0.timbre.filter.cutoffStart = 1
                        case 4: $0.timbre.filter.cutoffEnd = 0.08
                        case 5: $0.timbre.filter.resonance = 0.6
                        default: break
                    }
                }
            case .ringAndSweep:
                if encoder <= 3 {
                    guard wavetable.waveform != .custom, wavetable.frameCount > 1 else { return false }
                    return mutateWavetableFromHardware(at: index, regeneratesFrames: true, continuous: false) {
                        switch encoder {
                            case 1: $0.timbre.ringMod.harmonic = 3
                            case 2: $0.timbre.ringMod.depth = 0.8
                            case 3: $0.timbre.ringMod.sweepsAcrossBank = true
                            default: break
                        }
                    }
                }
                guard wavetable.frameCount > 1 else { return false }
                return mutateWavetableFromHardware(at: index, continuous: false) {
                    switch encoder {
                        case 5: $0.synthProgram.timbreSweep.startPosition = 1
                        case 6: $0.synthProgram.timbreSweep.endPosition = 0
                        case 7: $0.synthProgram.timbreSweep.duration = 0.5
                        case 8: $0.synthProgram.timbreSweep.loopMode = .holdEnd
                        default: break
                    }
                }
            case .pwm, .vibrato, .frameScan, .tremolo:
                return resetPeriodicWavetableHardwareEncoder(page: page, encoder: encoder, at: index)
            case .envelopes:
                return mutateWavetableFromHardware(at: index, continuous: false) {
                    switch encoder {
                        case 1: $0.synthProgram.amplitudeEnvelope.attack = 0
                        case 2: $0.synthProgram.amplitudeEnvelope.decay = 0.18
                        case 3: $0.synthProgram.amplitudeEnvelope.sustain = 0
                        case 4: $0.synthProgram.amplitudeEnvelope.release = 0.08
                        case 5: $0.synthProgram.pitchEnvelope.startSemitones = 12
                        case 6: $0.synthProgram.pitchEnvelope.endSemitones = 0
                        case 7: $0.synthProgram.pitchEnvelope.duration = 0.12
                        default: break
                    }
                }
        }
    }

    private func resetPeriodicWavetableHardwareEncoder(
        page: SurfaceWavetableEditorPage,
        encoder: Int,
        at index: Int
    ) -> Bool {
        mutateWavetableFromHardware(at: index, continuous: false) {
            switch (page, encoder) {
                case (.pwm, 1): $0.synthProgram.pwm.shape = .triangle
                case (.pwm, 2): $0.synthProgram.pwm.rate = 0.625
                case (.pwm, 3): $0.synthProgram.pwm.beatSyncPeriod = nil
                case (.pwm, 4): $0.synthProgram.pwm.depth = 0.20
                case (.pwm, 5): $0.synthProgram.pwm.delayDuration = 0.1
                case (.pwm, 6): $0.synthProgram.pwm.fadeInDuration = 0.2
                case (.vibrato, 1): $0.synthProgram.vibrato.shape = .sine
                case (.vibrato, 2): $0.synthProgram.vibrato.rate = 5
                case (.vibrato, 3): $0.synthProgram.vibrato.beatSyncPeriod = nil
                case (.vibrato, 4): $0.synthProgram.vibrato.depthSemitones = 0.20
                case (.vibrato, 5): $0.synthProgram.vibrato.delayDuration = 0.1
                case (.vibrato, 6): $0.synthProgram.vibrato.fadeInDuration = 0.2
                case (.frameScan, 1): $0.synthProgram.frameScan.shape = .triangle
                case (.frameScan, 2): $0.synthProgram.frameScan.rate = 1
                case (.frameScan, 3): $0.synthProgram.frameScan.beatSyncPeriod = nil
                case (.frameScan, 4): $0.synthProgram.frameScan.depthFrames = Double(max(1, $0.frameCount - 1))
                case (.frameScan, 5): $0.synthProgram.frameScan.delayDuration = 0.1
                case (.frameScan, 6): $0.synthProgram.frameScan.fadeInDuration = 0.2
                case (.tremolo, 1): $0.synthProgram.tremolo.shape = .sine
                case (.tremolo, 2): $0.synthProgram.tremolo.rate = 4
                case (.tremolo, 3): $0.synthProgram.tremolo.beatSyncPeriod = nil
                case (.tremolo, 4): $0.synthProgram.tremolo.depth = 0.35
                case (.tremolo, 5): $0.synthProgram.tremolo.delayDuration = 0.1
                case (.tremolo, 6): $0.synthProgram.tremolo.fadeInDuration = 0.2
                default: break
            }
        }
    }

    private func handleWavetableHardwareSoftKey(_ softKey: Int, at index: Int) {
        guard let wavetable = wavetableInstrument(at: index) else { return }
        switch wavetableHardwarePage {
            case .stepSequence:
                var sequence = wavetable.synthProgram.stepSequence
                switch softKey {
                    case 0: sequence.isEnabled.toggle()
                    case 1: sequence.appendStep()
                    case 2:
                        let step = min(sequence.steps.count - 1, max(0, instrumentSequenceStep))
                        sequence.removeStep(id: sequence.steps[step].id)
                    default: return
                }
                updateInstrumentStepSequence(at: index, to: sequence)
            case .source:
                if (0...2).contains(softKey) {
                    let waveforms: [ChipWaveform] = [.pulse, .saw, .triangle]
                    _ = mutateWavetableFromHardware(at: index, regeneratesFrames: true, continuous: false) { $0.waveform = waveforms[softKey] }
                } else if softKey == 6 {
                    _ = mutateWavetableFromHardware(at: index, regeneratesFrames: true, continuous: false) {
                        $0.waveform = .pulse
                        $0.outputLevel = 1
                        $0.duty = 0.5
                        $0.frameCount = 1
                        $0.frameSize = 64
                        $0.octaveOffset = 0
                        $0.fineTuneCents = 0
                    }
                } else if softKey == 7 {
                    let sizes = [32, 64, 128, 256]
                    _ = mutateWavetableFromHardware(at: index, regeneratesFrames: true, continuous: false) {
                        $0.waveform = [ChipWaveform.pulse, .saw, .triangle].randomElement() ?? .pulse
                        $0.outputLevel = Double.random(in: 0.65...1)
                        $0.duty = Double.random(in: 0.15...0.85)
                        $0.frameCount = Int.random(in: 1...WavetableInstrument.maxFrameCount)
                        $0.frameSize = sizes.randomElement() ?? 64
                        $0.octaveOffset = Int.random(in: -1...1)
                        $0.fineTuneCents = Int.random(in: -12...12)
                    }
                }
            case .attack:
                switch softKey {
                    case 0:
                        _ = cycleWavetableAttackSample(at: index, delta: -1)
                    case 1:
                        _ = cycleWavetableAttackSample(at: index, delta: 1)
                    case 2:
                        _ = mutateWavetableFromHardware(at: index, continuous: false) { $0.attack = nil }
                    default:
                        break
                }
            case .performance:
                let frameMaximum = max(0, wavetable.frameSize - 1)
                let bankMaximum = max(0, wavetable.frameCount - 1)
                _ = mutateWavetableFromHardware(at: index, continuous: false) {
                    switch softKey {
                        case 0:
                            $0.variance = InstrumentVariance()
                        case 1:
                            $0.variance = InstrumentVariance(
                                pitchCents: 7,
                                startOffsetFrames: min(frameMaximum, 2),
                                volumePercent: 3,
                                bankStartFrames: min(bankMaximum, 1),
                                scanPhasePercent: 4
                            )
                        case 2:
                            $0.variance = InstrumentVariance(
                                pitchCents: 30,
                                startOffsetFrames: min(frameMaximum, max(4, frameMaximum / 8)),
                                volumePercent: 14,
                                bankStartFrames: min(bankMaximum, max(2, bankMaximum / 4)),
                                scanPhasePercent: 25
                            )
                        case 3:
                            $0.variance = InstrumentVariance(
                                pitchCents: Int.random(in: 0...80),
                                startOffsetFrames: Int.random(in: 0...max(0, min(frameMaximum, 16))),
                                volumePercent: Int.random(in: 0...25),
                                bankStartFrames: Int.random(in: 0...max(0, min(bankMaximum, 8))),
                                scanPhasePercent: Int.random(in: 0...40)
                            )
                        default:
                            break
                    }
                }
            case .filterBank:
                handleWavetableBlockSoftKey(softKey, block: .filterBank, toggle: { $0.timbre.filter.isEnabled.toggle() }, at: index)
            case .ringAndSweep:
                if softKey <= 2 {
                    handleWavetableBlockSoftKey(softKey, block: .ringMod, toggle: { $0.timbre.ringMod.isEnabled.toggle() }, at: index)
                } else if (4...6).contains(softKey) {
                    handleWavetableBlockSoftKey(softKey - 4, block: .timbreSweep, toggle: { $0.synthProgram.timbreSweep.isEnabled.toggle() }, at: index)
                }
            case .pwm:
                handleWavetableBlockSoftKey(softKey, block: .pwm, toggle: { $0.synthProgram.pwm.isEnabled.toggle() }, at: index)
            case .vibrato:
                handleWavetableBlockSoftKey(softKey, block: .vibrato, toggle: { $0.synthProgram.vibrato.isEnabled.toggle() }, at: index)
            case .frameScan:
                handleWavetableBlockSoftKey(softKey, block: .frameScan, toggle: { $0.synthProgram.frameScan.isEnabled.toggle() }, at: index)
            case .tremolo:
                handleWavetableBlockSoftKey(softKey, block: .tremolo, toggle: { $0.synthProgram.tremolo.isEnabled.toggle() }, at: index)
            case .envelopes:
                if softKey <= 2 {
                    handleWavetableBlockSoftKey(softKey, block: .amplitudeEnvelope, toggle: { $0.synthProgram.amplitudeEnvelope.isEnabled.toggle() }, at: index)
                } else if (4...6).contains(softKey) {
                    handleWavetableBlockSoftKey(softKey - 4, block: .pitchEnvelope, toggle: { $0.synthProgram.pitchEnvelope.isEnabled.toggle() }, at: index)
                }
        }
    }

    private func cycleWavetableAttackSample(at index: Int, delta: Int) -> Bool {
        guard delta != 0, let wavetable = wavetableInstrument(at: index) else { return false }
        let samples = state.song.instruments.compactMap { instrument -> SampleInstrument? in
            guard case let .sample(sample) = instrument, !sample.frames.isEmpty else { return nil }
            return sample
        }
        guard !samples.isEmpty else { return false }

        let destination: Int
        if let sourceID = wavetable.attack?.sourceInstrumentID,
           let current = samples.firstIndex(where: { $0.id == sourceID }) {
            destination = (current + (delta % samples.count) + samples.count) % samples.count
        } else {
            destination = delta > 0 ? 0 : samples.count - 1
        }
        let sample = samples[destination]
        return mutateWavetableFromHardware(at: index, continuous: false) {
            $0.attack = WavetableAttack(sample: sample)
        }
    }

    private func handleWavetableBlockSoftKey(
        _ softKey: Int,
        block: WavetableModulationBlock,
        toggle: (inout WavetableInstrument) -> Void,
        at index: Int
    ) {
        switch softKey {
            case 0:
                _ = mutateWavetableFromHardware(
                    at: index,
                    regeneratesFrames: block.requiresFrameRegenerationOnInit && block != .timbreSweep,
                    continuous: false,
                    mutate: toggle
                )
            case 1:
                if block == .timbreSweep, wavetableInstrument(at: index)?.waveform == .custom {
                    _ = mutateWavetableFromHardware(at: index, continuous: false) {
                        $0.synthProgram.timbreSweep = WavetableTimbreSweep(
                            isEnabled: true,
                            startPosition: 1,
                            endPosition: 0,
                            duration: 0.5
                        )
                    }
                    return
                }
                captureManualUndoSnapshot()
                initializeSynthModulation(at: index, block: block)
            case 2:
                if block == .timbreSweep, wavetableInstrument(at: index)?.waveform == .custom {
                    _ = mutateWavetableFromHardware(at: index, continuous: false) {
                        $0.synthProgram.timbreSweep = WavetableTimbreSweep(
                            isEnabled: true,
                            startPosition: Double.random(in: 0...1),
                            endPosition: Double.random(in: 0...1),
                            duration: Double.random(in: 0.08...1.5),
                            loopMode: WavetableTimbreSweep.LoopMode.allCases.randomElement() ?? .holdEnd
                        )
                    }
                    return
                }
                captureManualUndoSnapshot()
                randomizeSynthModulation(at: index, block: block)
            default:
                break
        }
    }

    private func wavetableInstrument(at index: Int) -> WavetableInstrument? {
        guard state.song.instruments.indices.contains(index),
              case let .wavetable(wavetable) = state.song.instruments[index]
        else { return nil }
        return wavetable
    }

    @discardableResult
    private func mutateWavetableFromHardware(
        at index: Int,
        regeneratesFrames: Bool = false,
        continuous: Bool = true,
        mutate: (inout WavetableInstrument) -> Void
    ) -> Bool {
        guard var wavetable = wavetableInstrument(at: index) else { return false }
        let previous = wavetable
        mutate(&wavetable)
        wavetable.synthProgram.frameScan.depthFrames = min(
            Double(max(0, wavetable.frameCount - 1)),
            wavetable.synthProgram.frameScan.depthFrames
        )
        wavetable.variance.startOffsetFrames = min(
            wavetable.variance.startOffsetFrames,
            max(0, wavetable.frameSize - 1)
        )
        wavetable.variance.bankStartFrames = min(
            wavetable.variance.bankStartFrames,
            max(0, wavetable.frameCount - 1)
        )
        if regeneratesFrames {
            guard wavetable.waveform != .custom else { return false }
            wavetable.frames = WavetableEditor.regeneratedFrames(for: wavetable)
        }
        guard wavetable != previous else { return false }
        if continuous {
            captureContinuousWavetableParameterUndoSnapshot(at: index)
        } else {
            captureManualUndoSnapshot()
        }
        state.song.instruments[index] = .wavetable(wavetable)
        refreshRealtimeSongIfPlaying()
        refreshProjection()
        restartInstrumentPreviewIfActive(at: index)
        return true
    }

    private func resizeWavetableFromHardware(
        at index: Int,
        frameCount: Int,
        frameSize: Int,
        continuous: Bool = true
    ) -> Bool {
        // A window bank's geometry is its scan; resizing would discard it.
        guard let current = wavetableInstrument(at: index), current.windowBank == nil else { return false }
        let count = min(WavetableInstrument.maxFrameCount, max(1, frameCount))
        let size = min(256, max(16, frameSize)) & ~1
        return mutateWavetableFromHardware(
            at: index,
            regeneratesFrames: current.waveform != .custom,
            continuous: continuous
        ) {
            if $0.waveform == .custom {
                $0.frames = WavetableEditor.resizedFrames(for: $0, frameCount: count, frameSize: size)
            }
            $0.frameCount = count
            $0.frameSize = size
            $0.synthProgram.frameScan.depthFrames = min(Double(max(0, count - 1)), $0.synthProgram.frameScan.depthFrames)
            $0.variance.startOffsetFrames = min($0.variance.startOffsetFrames, max(0, size - 1))
            $0.variance.bankStartFrames = min($0.variance.bankStartFrames, max(0, count - 1))
        }
    }

    private func steppedCase<Value: Equatable>(
        _ value: Value,
        by delta: Int,
        in choices: [Value]
    ) -> Value {
        guard !choices.isEmpty else { return value }
        let current = choices.firstIndex(of: value) ?? 0
        return choices[min(choices.count - 1, max(0, current + delta))]
    }

    private static let hardwareBeatSyncChoices: [Double] = [
        0.125, 1.0 / 6.0, 0.25, 1.0 / 3.0, 0.375, 0.5, 2.0 / 3.0,
        0.75, 1, 1.5, 2, 3, 4, 6, 8, 16,
    ]

    private func steppedOptionalDouble(_ value: Double?, by delta: Int, choices: [Double]) -> Double? {
        let values: [Double?] = [nil] + choices.map(Optional.some)
        let current = values.firstIndex(of: value) ?? 0
        return values[min(values.count - 1, max(0, current + delta))]
    }

    private func scaledSampleFrameDelta(encoder: Int, delta: Int, at index: Int) -> Int {
        guard state.song.instruments.indices.contains(index),
              case let .sample(sample) = state.song.instruments[index]
        else { return delta }
        let span = Double(max(1, sample.metadata.frameCount))
        return instrumentEncoderScaler.integerStep(encoder: encoder, delta: delta, span: span)
    }

    private func adjustInstrumentEditorSampleStartOffset(delta: Int, at index: Int) -> Bool {
        guard state.song.instruments.indices.contains(index),
              case let .sample(sample) = state.song.instruments[index]
        else { return false }
        return updateSampleStartOffset(
            at: index,
            frame: sample.startOffsetFrame + delta,
            coalescingHardwareEdit: true
        )
    }

    /// Unset END anchors at the natural end, so the first left turn starts
    /// pulling the region in from there; turning back past the natural end
    /// clears it again (the model collapses that to nil).
    private func adjustInstrumentEditorSampleEnd(delta: Int, at index: Int) -> Bool {
        guard state.song.instruments.indices.contains(index),
              case let .sample(sample) = state.song.instruments[index]
        else { return false }
        guard delta != 0 else { return false }
        let current = sample.endFrame ?? sample.metadata.frameCount
        return updateSampleEndFrame(
            at: index,
            frame: current + delta,
            coalescingHardwareEdit: true
        )
    }

    private func adjustInstrumentEditorSampleLoopStart(delta: Int, at index: Int) -> Bool {
        guard state.song.instruments.indices.contains(index),
              case let .sample(sample) = state.song.instruments[index]
        else { return false }
        let frameCount = max(1, sample.metadata.frameCount)
        let currentLoop = sample.loop ?? SampleLoop(startFrame: 0, endFrame: frameCount)
        let start = min(max(0, currentLoop.startFrame + delta), max(0, currentLoop.endFrame - 1))
        return updateSampleLoop(
            at: index,
            startFrame: start,
            endFrame: currentLoop.endFrame,
            coalescingHardwareEdit: true
        )
    }

    private func adjustInstrumentEditorSampleLoopEnd(delta: Int, at index: Int) -> Bool {
        guard state.song.instruments.indices.contains(index),
              case let .sample(sample) = state.song.instruments[index]
        else { return false }
        let frameCount = max(1, sample.metadata.frameCount)
        let currentLoop = sample.loop ?? SampleLoop(startFrame: 0, endFrame: frameCount)
        let end = min(max(currentLoop.startFrame + 1, currentLoop.endFrame + delta), frameCount)
        return updateSampleLoop(
            at: index,
            startFrame: currentLoop.startFrame,
            endFrame: end,
            coalescingHardwareEdit: true
        )
    }

    /// The 4-D encoder slides the whole loop window, keeping its length.
    private func adjustInstrumentEditorLoopWindow(delta: Int, at index: Int) -> Bool {
        guard state.song.instruments.indices.contains(index),
              case let .sample(sample) = state.song.instruments[index],
              let loop = sample.loop
        else { return false }
        let frameCount = max(1, sample.metadata.frameCount)
        let length = loop.endFrame - loop.startFrame
        let start = min(max(0, loop.startFrame + delta), max(0, frameCount - length))
        return updateSampleLoop(
            at: index,
            startFrame: start,
            endFrame: start + length,
            coalescingHardwareEdit: true
        )
    }

    private func stepInstrumentEditorInstrument(delta: Int, at index: Int) {
        let target = index + delta
        guard state.song.instruments.indices.contains(target) else { return }
        execute(.selectInstrument, payload: .integer(target))
    }

    private func adjustInstrumentOutputLevel(step: Double, at index: Int) -> Bool {
        guard state.song.instruments.indices.contains(index) else { return false }
        switch state.song.instruments[index] {
            case let .sample(sample):
                return updateSampleOutputLevel(at: index, to: sample.outputLevel + step)
            case let .wavetable(wavetable):
                updateSynthOutputLevel(at: index, to: wavetable.outputLevel + step)
                return true
            case .sid:
                // A chip voice has no output level; see SID_TARGET_PLAN.md.
                return false
        }
    }

    private func adjustInstrumentFineTune(delta: Int, at index: Int) -> Bool {
        guard state.song.instruments.indices.contains(index),
              case let .sample(sample) = state.song.instruments[index]
        else { return false }
        return updateSampleFineTuneCents(at: index, cents: sample.fineTuneCents + delta)
    }

    private func adjustInstrumentRootNote(delta: Int, at index: Int) -> Bool {
        guard state.song.instruments.indices.contains(index),
              case let .sample(sample) = state.song.instruments[index]
        else { return false }
        return updateSampleRootNote(at: index, midiNote: sample.rootNote.midiNote + delta)
    }

    private func selectedSongInstrument() -> Instrument? {
        guard let selected = state.selectedInstrument,
              state.song.instruments.indices.contains(selected)
        else { return nil }
        return state.song.instruments[selected]
    }

    private func instrument(at index: Int?) -> Instrument? {
        guard let index, state.song.instruments.indices.contains(index) else { return nil }
        return state.song.instruments[index]
    }

    private func recordingContextInstrument() -> Instrument? {
        let instrumentIndex = state.selectedInstrument ?? state.cell()?.instrument
        guard let instrumentIndex,
              state.song.instruments.indices.contains(instrumentIndex)
        else { return nil }
        return state.song.instruments[instrumentIndex]
    }

    private func handleControlButtonWithAppSideEffects(_ event: ControlSurfaceEvent) -> Bool {
        guard case let .button(action, pressed) = event else {
            return false
        }
        if pressed, case let .scene(sceneButton) = action {
            switch sceneButton {
                case .scene:
                    showArrangementFromSurface()
                case .pattern:
                    showTrackerFromSurface()
                case .plugin:
                    showInstrumentEditorFromSurface()
                case .setup:
                    toggleAboutFromSurface()
                case .track, .browser, .mixer, .midi:
                    statusMessage = "\(sceneButton.rawValue.uppercased()) scene is not available yet"
                    refreshProjection()
            }
            return true
        }
        if pressed,
           case let .softKey(index, layer) = action,
           let command = SurfaceSoftKeyResolver.action(
               for: index,
               layer: layer,
               in: activeControlSurfaceScene()
           ) {
            if layer == .command, command.commandID == .clearCurrentPattern {
                confirmAndClearCurrentPatternOnControlSurface()
                return true
            }
            if command.commandID == .applyPatternContinuation {
                continuePattern()
                return true
            }
        }
        if pressed, action == .undo {
            undo()
            return true
        }
        if pressed, action == .redo {
            redo()
            return true
        }
        if pressed, action == .toggleFixedVelocity {
            isFixedVelocityEnabled.toggle()
            refreshProjection()
            return true
        }
        if pressed, action == .togglePerformancePadLayout {
            togglePerformancePadLayout()
            return true
        }
        if pressed, action == .togglePerformancePadPolyphony {
            togglePerformancePadPolyphony()
            return true
        }
        guard pressed, let command = action.commandID else { return false }

        switch command {
            case .toggleAuditionVoiceMode:
                execute(command)
            case .transportPlay:
                performTransportCommand(.transportPlay)
            case .transportRestartPosition:
                performTransportCommand(.transportRestartPosition)
            case .transportRecordCountIn:
                performTransportCommand(.transportRecordCountIn)
            case .transportStop:
                stop()
            case .transportToggleMetronome:
                toggleMetronome()
            case .transportToggleRecord, .transportToggleLoop, .transportRewind, .transportFastForward:
                execute(command)
            case .clearCurrentPattern:
                confirmAndClearCurrentPatternOnControlSurface()
            default:
                return false
        }
        return true
    }

    private func handleNoteInputOctaveControlEvent(_ event: ControlSurfaceEvent) -> Bool {
        guard case let .button(.setNoteInputOctave(octave), pressed) = event,
              pressed,
              SurfaceUIState.noteInputOctaveRange.contains(octave)
        else { return false }
        setEditOctave(octave)
        return true
    }

    private func handlePerformancePadControlEvent(_ event: ControlSurfaceEvent) -> Bool {
        guard case let .performancePad(index, phase) = event,
              (0..<16).contains(index),
              let voiceID = AuditionVoiceID.performancePad(index)
        else { return false }

        switch phase {
            case let .down(velocity):
                guard let target = performancePadTarget(for: index) else { return true }
                if let previous = heldPerformancePads[index] {
                    performancePadAuditionEngine.noteOff(previous.note, voiceID: voiceID)
                }
                heldPerformancePads[index] = target
                showPerformancePadActivity(index: index, velocity: velocity)
                do {
                    try performancePadAuditionEngine.noteOn(
                        target.note,
                        velocity: velocity,
                        instrument: beatSyncResolved(state.song.instruments[target.instrumentIndex]),
                        voiceID: voiceID
                    )
                } catch {
                    logger.error("performance pad audition failed: \(String(describing: error))")
                }

                if state.playback.isRecording {
                    if isCountingIn, !playbackEngine.isCountingIn {
                        completeCountInTransitionIfNeeded()
                    }
                    if !isCountingIn {
                        alignRecordingCursorWithPlayback()
                        PatternRecorder.recordNoteOn(
                            target.note,
                            velocity: velocity,
                            instrumentOverride: target.instrumentIndex,
                            state: &state,
                            options: stepEditRecordingOptions
                        )
                        if state.playback.isTransportActive || playbackEngine.isTransportActive {
                            playbackEngine.updateSong(state.song)
                        }
                    }
                }

            case .up:
                guard let target = heldPerformancePads.removeValue(forKey: index) else { return true }
                performancePadAuditionEngine.noteOff(target.note, voiceID: voiceID)
                schedulePerformancePadActivityClear(index: index)
                if state.playback.isRecording, !isCountingIn {
                    PatternRecorder.recordNoteOff(
                        target.note,
                        state: &state,
                        options: stepEditRecordingOptions
                    )
                }
        }

        refreshProjection()
        return true
    }

    /// While the AU Studio window is open with a loaded instrument, hardware
    /// notes belong to it: KONTROL keybed notes and MASCHINE pads audition
    /// the AU patch (polyphonically) instead of the tracker instrument —
    /// auditioning the plugin outranks recording for as long as the tool is
    /// open. Pads reuse the regular pad→note resolution and activity lights.
    private func handleAUStudioControlEvent(_ event: ControlSurfaceEvent) -> Bool {
        guard let auStudio, auStudio.hasInstrument else { return false }
        switch event {
            case let .noteOn(note, velocity):
                auStudio.playNote(note, velocity: velocity)
                return true
            case let .noteOff(note):
                auStudio.stopNote(note)
                return true
            case let .performancePad(index, phase):
                switch phase {
                    case let .down(velocity):
                        guard let target = performancePadTarget(for: index) else { return true }
                        auStudioHeldPads[index] = target.note
                        showPerformancePadActivity(index: index, velocity: velocity)
                        auStudio.playNote(target.note, velocity: velocity)
                    case .up:
                        guard let note = auStudioHeldPads.removeValue(forKey: index) else { return true }
                        auStudio.stopNote(note)
                        schedulePerformancePadActivityClear(index: index)
                }
                refreshProjection()
                return true
            case .button, .mainEncoder, .encoder, .encoderTouch, .encoderDoubleTouch, .strip, .midiExpression:
                return false
        }
    }

    private func performancePadTarget(for index: Int) -> PerformancePadTarget? {
        PerformancePadResolver.target(
            forPad: index,
            mode: performancePadModeStorage,
            state: state,
            noteInputOctave: editOctave
        )
    }

    private func showPerformancePadActivity(index: Int, velocity: UInt8) {
        performancePadActivityTasks[index]?.cancel()
        performancePadActivityTasks[index] = nil
        performancePadActivityGenerations[index, default: 0] &+= 1
        performancePadActivityVelocities[index] = max(1, velocity)
    }

    private func schedulePerformancePadActivityClear(index: Int) {
        let generation = performancePadActivityGenerations[index, default: 0]
        performancePadActivityTasks[index]?.cancel()
        performancePadActivityTasks[index] = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(120))
            guard !Task.isCancelled,
                  let self,
                  self.performancePadActivityGenerations[index] == generation,
                  self.heldPerformancePads[index] == nil
            else { return }
            self.performancePadActivityVelocities[index] = nil
            self.performancePadActivityTasks[index] = nil
            self.refreshProjection()
        }
    }

    private func setPerformancePadMode(_ mode: PerformancePadMode) {
        guard performancePadModeStorage != mode else { return }
        for (index, target) in heldPerformancePads {
            guard let voiceID = AuditionVoiceID.performancePad(index) else { continue }
            performancePadAuditionEngine.noteOff(target.note, voiceID: voiceID)
        }
        heldPerformancePads.removeAll(keepingCapacity: true)
        for task in performancePadActivityTasks.values {
            task.cancel()
        }
        performancePadActivityTasks.removeAll(keepingCapacity: true)
        performancePadActivityVelocities.removeAll(keepingCapacity: true)
        performancePadModeStorage = mode
        UserDefaults.standard.set(mode.rawValue, forKey: performancePadModeKey)
        performancePadAuditionEngine.setVoiceMode(mode.auditionVoiceMode)
        statusMessage = "PAD MODE - \(mode.title.uppercased())"
        performancePadModeAnnouncement = mode.title.uppercased()
        performancePadModeAnnouncementTask?.cancel()
        performancePadModeAnnouncementTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(1))
            guard !Task.isCancelled, let self else { return }
            self.performancePadModeAnnouncement = nil
            self.performancePadModeAnnouncementTask = nil
            self.refreshProjection()
        }
        refreshProjection()
    }

    private func togglePerformancePadLayout() {
        setPerformancePadMode(performancePadModeStorage.normalPressTarget)
    }

    private func togglePerformancePadPolyphony() {
        setPerformancePadMode(performancePadModeStorage.shiftedPressTarget)
    }

    private func toggleAuditionVoiceMode() {
        setAuditionVoiceMode(auditionVoiceModeStorage.next)
    }

    func setAuditionVoiceMode(_ mode: AuditionVoiceMode) {
        guard auditionVoiceModeStorage != mode else { return }
        auditionVoiceModeStorage = mode
        UserDefaults.standard.set(mode.rawValue, forKey: auditionVoiceModeKey)
        auditionEngine.setVoiceMode(mode)
        instrumentPreviewEngine.setVoiceMode(mode)
        instrumentLibraryPreviewEngine.setVoiceMode(mode)
        statusMessage = "KEY MODE: \(mode.title)"
        refreshProjection()
    }

    func toggleInstrumentPreview(at index: Int, looped: Bool) {
        guard state.song.instruments.indices.contains(index) else { return }
        let instrument = state.song.instruments[index]

        if instrumentPreviewState.instrumentID == instrument.id, instrumentPreviewState.isLooped == looped {
            stopInstrumentPreview()
            return
        }

        startInstrumentPreview(instrument, looped: looped)
    }

    private func restartInstrumentPreviewIfActive(at index: Int, previousInstrumentID: UUID? = nil) {
        guard state.song.instruments.indices.contains(index),
              let previewingInstrumentID = instrumentPreviewState.instrumentID,
              previewingInstrumentID == (previousInstrumentID ?? state.song.instruments[index].id)
        else { return }

        let instrument = state.song.instruments[index]
        if instrument.id == previewingInstrumentID {
            if let resolved = beatSyncResolved(instrument) {
                instrumentPreviewEngine.updateInstrument(resolved, matching: previewingInstrumentID)
            }
        } else {
            let looped = instrumentPreviewState.isLooped
            startInstrumentPreview(instrument, looped: looped)
        }
    }

    /// Auditions a sample at its tuning key so it sounds at its natural pitch
    /// (zero resampling shift). Wavetables have no tuning key, so a fixed note.
    private func auditionNote(for instrument: Instrument) -> Note {
        switch instrument {
            case let .sample(sample):
                sample.rootNote
            case .wavetable, .sid:
                Note(.c, octave: 4)
        }
    }

    private func startInstrumentPreview(_ instrument: Instrument, looped: Bool) {
        guard !isImportingModule else { return }
        guard !looped || instrument.supportsLoopedPreview else {
            stopInstrumentPreview()
            return
        }

        if case let .sid(sid) = instrument {
            startSIDInstrumentPreview(sid)
            return
        }

        do {
            stopInstrumentPreview()

            let previewNote = auditionNote(for: instrument)
            try instrumentPreviewEngine.noteOn(
                previewNote,
                velocity: 112,
                instrument: beatSyncResolved(instrument),
                mode: looped ? .sustained : .oneShot
            )
            instrumentPreviewState.start(instrumentID: instrument.id, looped: looped, initialPlayhead: initialPreviewPlayhead(for: instrument))

            let timing = InstrumentPreviewTiming(instrument: instrument, note: previewNote, looped: looped)
            startInstrumentPreviewPlayhead(for: instrument.id, timing: timing)

            if !looped {
                instrumentPreviewStopTask = Task { @MainActor [weak self] in
                    try? await Task.sleep(for: .milliseconds(Int(timing.oneShotDurationSeconds * 1_000)))
                    guard self?.instrumentPreviewState.instrumentID == instrument.id,
                          self?.instrumentPreviewState.isLooped == false
                    else { return }
                    self?.stopInstrumentPreview()
                }
            }
        } catch {
            stopInstrumentPreview()
            statusMessage = "Instrument preview failed: \(error)"
        }
    }

    /// Plays the note the row's picture shows, for as long as it shows it:
    /// the playhead runs on the clock because the chip audition reports no
    /// position, and a held note has none.
    private func startSIDInstrumentPreview(_ instrument: SIDInstrument) {
        stopInstrumentPreview()
        // A voice that never opens the gate has nothing to play.
        guard instrument.sequence.opensGate else { return }

        sidAuditionNoteOn(SIDInstrumentPreview.note, instrument: .sid(instrument), voiceID: .instrumentPreview)
        isSIDInstrumentPreviewHeld = true
        instrumentPreviewState.start(instrumentID: instrument.id, looped: false)

        let instrumentID = instrument.id
        let duration = SIDInstrumentPreview.seconds(ofCalls: SIDInstrumentPreview.calls)
        let start = ContinuousClock.now
        instrumentPreviewTask = WaveformPlayheadDriver.start(
            poll: {
                let elapsed = (ContinuousClock.now - start) / .seconds(1)
                guard elapsed < duration else { return .finished }
                return .active(AuditionPlayhead(segment: .body, progress: elapsed / duration))
            },
            publish: { [weak self] playhead in
                self?.instrumentPreviewState.updatePlayhead(playhead, for: instrumentID) ?? false
            },
            onFinish: { [weak self] in
                guard self?.instrumentPreviewState.instrumentID == instrumentID else { return }
                self?.stopInstrumentPreview()
            }
        )
        instrumentPreviewStopTask = Task { @MainActor [weak self] in
            let held = SIDInstrumentPreview.seconds(ofCalls: SIDInstrumentPreview.heldCalls)
            do {
                try await Task.sleep(for: .seconds(held))
            } catch {
                return
            }
            self?.releaseSIDInstrumentPreview()
        }
    }

    private func releaseSIDInstrumentPreview() {
        guard isSIDInstrumentPreviewHeld else { return }
        isSIDInstrumentPreviewHeld = false
        sidAuditionNoteOff(SIDInstrumentPreview.note, voiceID: .instrumentPreview)
    }

    /// Plays one side of a comparison in the sound lab, a render wrapped as
    /// a sample, with a playhead of the lab's own.
    func playSIDSoundLabAudition(_ sample: SampleInstrument) {
        stopInstrumentPreview()
        sidSoundLabFailure = nil
        do {
            try sidSoundLabEngine.noteOn(sample.rootNote, velocity: 127, instrument: .sample(sample), mode: .oneShot)
        } catch {
            logger.error("sound lab audition failed: \(String(describing: error))")
            sidSoundLabFailure = SIDStrings.text("The sound could not be played: \("\(error)")")
            return
        }
        sidSoundLabPreviewState.start(instrumentID: sample.id, looped: false)

        let instrumentID = sample.id
        let engine = sidSoundLabEngine
        sidSoundLabPlayheadTask = WaveformPlayheadDriver.start(
            poll: { engine.playhead(forInstrumentID: instrumentID) },
            publish: { [weak self] playhead in
                self?.sidSoundLabPreviewState.updatePlayhead(playhead, for: instrumentID) ?? false
            },
            onFinish: { [weak self] in
                guard self?.sidSoundLabPreviewState.instrumentID == instrumentID else { return }
                self?.stopSIDSoundLabAudition()
            }
        )
    }

    func stopSIDSoundLabAudition() {
        guard sidSoundLabPreviewState.instrumentID != nil else { return }
        sidSoundLabPlayheadTask?.cancel()
        sidSoundLabPlayheadTask = nil
        sidSoundLabPreviewState.stop()
        sidSoundLabEngine.reset()
    }

    /// Builds the sound lab's audio node before the first play asks for it.
    func prewarmSIDSoundLabAudition() {
        let engine = sidSoundLabEngine
        Task.detached(priority: .utility) {
            engine.prewarm()
        }
    }

    func stopInstrumentPreview() {
        resetInstrumentPreviewUIState()
        instrumentPreviewStopTask?.cancel()
        instrumentPreviewStopTask = nil
        releaseSIDInstrumentPreview()
        stopSIDSoundLabAudition()
        // reset(), not stop(): silences the voices but keeps the engine hot,
        // matching RealtimePlaybackEngine's always-render-silence strategy.
        instrumentPreviewEngine.reset()
    }

    /// Resets the on-screen preview/playhead state without tearing down the
    /// underlying `InstrumentAuditionEngine`. `playheadProgress` is tracked
    /// per instrument, not per voice, so a single keybed note finishing (its
    /// release envelope completing) looks identical to "nothing is playing
    /// anymore" even when a newer note on the same instrument started a
    /// moment before — routing that through the real `stopInstrumentPreview()`
    /// tore the engine down under an audibly still-playing note (bench-
    /// confirmed 2026-07-14, see BACKLOG.md). `stopInstrumentPreview()`
    /// remains the real lifecycle boundary: closing the editor, switching
    /// instruments, stopping transport.
    private func resetInstrumentPreviewUIState() {
        instrumentPreviewTask?.cancel()
        instrumentPreviewTask = nil
        instrumentPreviewState.stop()
        // Guarantees the final frame without a playhead reaches the surface —
        // the driver above may already be cancelled and publish nothing more.
        refreshProjection()
    }

    // MARK: Mix / resample instruments

    /// Both source (dragged) and target (dropped-onto) samples for the mix sheet.
    struct PendingInstrumentMix: Identifiable {
        let id = UUID()
        var source: SampleInstrument
        var target: SampleInstrument
    }

    /// Opens the mix sheet when a sample instrument is dropped onto another. No-op for
    /// wavetables or dropping an instrument onto itself.
    func beginInstrumentMix(sourceInstrumentID: UUID, ontoInstrumentAt targetIndex: Int) {
        guard state.song.instruments.indices.contains(targetIndex),
              case let .sample(target) = state.song.instruments[targetIndex],
              let dragged = state.song.instruments.first(where: { $0.id == sourceInstrumentID }),
              case let .sample(source) = dragged,
              source.id != target.id
        else { return }
        stopInstrumentPreview()
        focusTrackerArea(.instruments)
        pendingInstrumentMix = PendingInstrumentMix(source: source, target: target)
    }

    /// Auditions an ad-hoc instrument that is not (yet) in the song — used by the mix
    /// sheet to prelisten either source or the combined result. Routes through the full
    /// preview path so the playhead (`instrumentPreviewState`) tracks it like any audition.
    func prelistenInstrument(_ instrument: Instrument, looped: Bool) {
        startInstrumentPreview(instrument, looped: looped)
    }

    func commitMixedInstrument(_ instrument: Instrument) {
        execute(.importSampleInstruments, payload: .instruments([instrument]))
        statusMessage = "Created \(instrument.name)"
        cancelInstrumentMix()
    }

    func cancelInstrumentMix() {
        stopInstrumentPreview()
        pendingInstrumentMix = nil
    }

    // MARK: AU effect chain bake

    /// Snapshot of the instrument the effect chain sheet is baking onto —
    /// the sheet edits a live preview graph built from `sample`, never the
    /// song directly, until the user commits.
    struct PendingEffectChainBake: Identifiable {
        let id = UUID()
        var instrumentIndex: Int
        var sample: SampleInstrument
    }

    /// Opens the AU effect chain sheet for the sample instrument at `index`.
    func beginEffectChainBake(at index: Int) {
        guard state.song.instruments.indices.contains(index),
              case let .sample(sample) = state.song.instruments[index]
        else { return }
        stopInstrumentPreview()
        pendingEffectChainBake = PendingEffectChainBake(instrumentIndex: index, sample: sample)
    }

    /// Replaces the target instrument's frames with the baked result —
    /// destructive, in-place, same convention as `trimSample`. Old loop and
    /// start-offset points no longer line up with the processed audio (a
    /// reverb tail can change the sample's length entirely) so both reset;
    /// everything else (root note, tuning, level, variance) survives.
    func commitEffectChainBake(frames: [Float], sampleRate: Double, effectCount: Int) {
        guard let pending = pendingEffectChainBake,
              state.song.instruments.indices.contains(pending.instrumentIndex),
              case var .sample(sample) = state.song.instruments[pending.instrumentIndex]
        else {
            cancelEffectChainBake()
            return
        }

        captureManualUndoSnapshot()
        sample.replaceFrames(frames)
        sample.metadata = SampleMetadata(frameCount: frames.count, sampleRate: sampleRate, channelCount: 1)
        sample.loop = nil
        sample.startOffsetFrame = 0
        state.song.instruments[pending.instrumentIndex] = .sample(sample)
        refreshRealtimeSongIfPlaying()
        noteProjectionChanged()
        restartInstrumentPreviewIfActive(at: pending.instrumentIndex)

        let effectWord = effectCount == 1 ? "effect" : "effects"
        statusMessage = "Baked \(effectCount) \(effectWord) onto \(sample.name) — loop and start offset were reset"
        pendingEffectChainBake = nil
    }

    func cancelEffectChainBake() {
        stopInstrumentPreview()
        pendingEffectChainBake = nil
    }

    // MARK: AU instrument import

    func prepareAUStudio() {
        guard auStudio == nil else { return }
        auStudio = AUStudioModel()
    }

    func closeAUStudio() {
        auStudioHeldPads.removeAll()
        auStudio?.teardown()
        auStudio = nil
    }

    /// Commits a freshly AU-rendered sample as a new instrument — identical
    /// to `commitMixedInstrument`, routed through the undoable command path.
    func commitAUInstrumentRender(_ instrument: Instrument) {
        execute(.importSampleInstruments, payload: .instruments([instrument]))
        statusMessage = "Created \(instrument.name)"
    }

    func instrumentIsSample(at index: Int) -> Bool {
        guard song.instruments.indices.contains(index), case .sample = song.instruments[index] else { return false }
        return true
    }

    var selectedInstrumentIsSample: Bool {
        selectedInstrument.map(instrumentIsSample) ?? false
    }

    func selectAudioOutput(uid: String?) {
        audioOutput.select(uid: uid)
        statusMessage = "Audio output: \(audioOutput.activeDevice?.name ?? "none")" + (uid == nil ? " (system default)" : "")
    }

    func createScanWavetable(fromSampleAt index: Int) {
        execute(.createScanWavetableFromSample, payload: .integer(index))
    }

    func duplicateInstrument(at index: Int) {
        execute(.duplicateInstrument, payload: .integer(index))
        statusMessage = "Duplicated instrument"
    }

    private func startInstrumentPreviewPlayhead(
        for instrumentID: UUID,
        timing: InstrumentPreviewTiming? = nil,
        stopStateWhenFinished: Bool = false
    ) {
        instrumentPreviewTask?.cancel()
        let instrumentPreviewEngine = instrumentPreviewEngine
        instrumentPreviewTask = WaveformPlayheadDriver.start(
            poll: {
                instrumentPreviewEngine.playhead(forInstrumentID: instrumentID)
            },
            publish: { [weak self] playhead in
                guard let self, self.instrumentPreviewState.updatePlayhead(playhead, for: instrumentID) else {
                    return false
                }
                // No manual projection refresh here: the observation bridge
                // tracks the preview playhead and renders it at its own
                // throttle window. The former synchronous refresh drove the
                // full DSL surface render at display rate on the main actor
                // (tens of milliseconds each, bench-measured 2026-07-22) —
                // the direct cause of audible/visible stutter during previews.
                return true
            },
            onFinish: { [weak self] in
                guard self?.instrumentPreviewState.instrumentID == instrumentID else { return }
                if stopStateWhenFinished {
                    // A single keybed audition note finished — reset the UI only.
                    // Tearing down the engine here raced newer notes on the same
                    // instrument (bench-confirmed 2026-07-14); see
                    // resetInstrumentPreviewUIState().
                    self?.resetInstrumentPreviewUIState()
                } else if timing?.isLooped == false {
                    self?.stopInstrumentPreview()
                }
            }
        )
    }

    func appendPattern() {
        execute(.appendPattern)
    }

    // MARK: Arrangement context-menu actions
    //
    // Each targets the right-clicked order rather than the cursor, so it selects
    // that position first and then reuses the existing cursor-relative command.

    func duplicatePattern(atOrder index: Int) {
        selectOrderPosition(index, extendingRange: false)
        execute(.duplicateCurrentPattern)
    }

    func duplicatePattern(atOrder index: Int, transposing semitones: [Int]) {
        guard semitones.contains(where: { $0 != 0 }) else {
            duplicatePattern(atOrder: index)
            return
        }
        selectOrderPosition(index, extendingRange: false)
        execute(.duplicatePatternTransposed, payload: .channelTransposition(semitones))
    }

    func insertEmptyPattern(afterOrder index: Int) {
        selectOrderPosition(index, extendingRange: false)
        appendPattern()
    }

    func moveOrderUp(atOrder index: Int) {
        selectOrderPosition(index, extendingRange: false)
        execute(.moveOrderUp)
    }

    func moveOrderDown(atOrder index: Int) {
        selectOrderPosition(index, extendingRange: false)
        execute(.moveOrderDown)
    }

    func confirmAndDeleteOrder(atOrder index: Int) {
        selectOrderPosition(index, extendingRange: false)
        confirmAndDeleteCurrentOrder()
    }

    /// Starts realtime playback from the given order — the double-click gesture in
    /// the arrangement. play() reads its start position from the cursor, so we
    /// move the playhead there first.
    func startPlayback(atOrder index: Int) {
        selectOrderPosition(index, extendingRange: false)
        play()
    }

    /// The pattern id and 1-based channel count backing an order's transpose sheet.
    func patternID(forOrder index: Int) -> Int? {
        guard song.orders.indices.contains(index) else { return nil }
        return song.orders[index].patternID
    }

    func confirmAndClearArrangement() {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = "Clear Arrangement?"
        alert.informativeText = "This will replace the current arrangement with a single empty position."
        alert.addButton(withTitle: "Clear Arrangement")
        alert.addButton(withTitle: "Cancel")

        let checkbox = NSButton(checkboxWithTitle: "Also delete existing pattern data", target: nil, action: nil)
        checkbox.state = .off
        alert.accessoryView = checkbox

        guard alert.runModal() == .alertFirstButtonReturn else { return }

        let deletePatternData = checkbox.state == .on
        execute(.clearArrangement, payload: .boolean(deletePatternData))
        statusMessage = deletePatternData
            ? "Cleared arrangement and pattern data"
            : "Cleared arrangement"
    }

    func confirmAndClearCurrentPattern() {
        guard let patternName = currentPatternNameForConfirmation else { return }
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = "Clear \(patternName)?"
        alert.informativeText = "All events in this pattern will be removed. Its length and arrangement positions will stay unchanged."
        alert.addButton(withTitle: "Clear Pattern")
        alert.addButton(withTitle: "Cancel")

        guard alert.runModal() == .alertFirstButtonReturn else { return }

        clearCurrentPattern(named: patternName)
    }

    private func confirmAndClearCurrentPatternOnControlSurface() {
        guard let patternName = currentPatternNameForConfirmation else { return }
        guard let controlSurface else {
            confirmAndClearCurrentPattern()
            return
        }
        logger.trace("surface confirmation opened action=clearCurrentPattern pattern='\(patternName)'")
        controlSurface.presentConfirmation(
            ControlSurfaceConfirmation(
                title: "CLEAR PATTERN",
                message: [
                    "Do you really want to clear",
                    "\(patternName)?",
                ],
                confirmTitle: "Yes, clear",
                confirmDetail: "Length and arrangement stay unchanged"
            )
        ) { [weak self] result in
            guard let self else { return }
            self.logger.trace("surface confirmation resolved action=clearCurrentPattern result=\(String(describing: result))")
            switch result {
                case .confirmed:
                    self.clearCurrentPattern(named: patternName)
                case .dismissed:
                    self.refreshProjection()
            }
        }
    }

    private var currentPatternNameForConfirmation: String? {
        guard let patternIndex = state.currentPatternIndex,
              state.song.patterns.indices.contains(patternIndex)
        else { return nil }
        return state.song.patterns[patternIndex].name
    }

    private func clearCurrentPattern(named patternName: String) {
        execute(.clearCurrentPattern)
        statusMessage = "Cleared \(patternName)"
    }

    func renderPreview() {
        let frameCount = switch state.song.soundTarget {
            case .amigaOCS:
                OfflineRenderer.render(song: state.song, options: OfflineRenderOptions(sampleRate: 8_000, maxSeconds: 1)).count
            case .commodoreSID:
                // One second of player calls.
                (try? SIDOfflineRenderer.render(song: state.song, sampleRate: 44_100, callLimit: 50))?.count ?? 0
        }
        statusMessage = "Rendered \(frameCount) preview frames"
    }

    func toggleMetronome() {
        let expectedEnabledState = !state.playback.isMetronomeEnabled
        execute(.transportToggleMetronome)
        if state.playback.isMetronomeEnabled == expectedEnabledState {
            statusMessage = state.playback.isMetronomeEnabled ? "Metronome on" : "Metronome off"
        }
    }

    func play() {
        state.cursor.row = 0
        beginPlayback(countInBeats: 0)
    }

    private func playFromCursor() {
        beginPlayback(countInBeats: 0)
    }

    private func beginPlayback(countInBeats: Int) {
        guard !isImportingModule else { return }
        guard prepareReferenceVideoForPlayback() else { return }
        PaulinchePerformanceDiagnostics.measureAndReport("Play", thresholdMs: 20) {
            patternPreviewStopTask?.cancel()
            patternPreviewStopTask = nil
            playbackPositionTask?.cancel()
            playbackPositionTask = nil
            playbackStartTask?.cancel()
            playbackStartTask = nil
            stopAuditionsForTransport()

            freezeReferenceVideo()
            isStartingPlayback = true
            isCountingIn = false
            statusMessage = "Starting realtime playback..."

            // Pre-warm UI caches so the first cursor change doesn't hit cold
            // layout/draw paths. The waveform-lane and ghost-flag analyses
            // are cheap once cached but expensive on first evaluation, and the
            // control-surface render primes the hardware scene mapper.
            prewarmPlaybackUI()
            prewarmSoundTarget(of: stateSong)

            // Capture the start position before yielding — the user may move
            // the cursor during the warm-up delay, but playback should start
            // from where the playhead was when Play was pressed.
            let startOrder = stateCursor.order
            let startRow = stateCursor.row
            let loopMode = statePlayback.loopMode
            let song = stateSong
            let stereoSep = stereoSeparation
            let masterGainValue = masterGain
            let wavetableHeadroomValue = wavetableHeadroom
            let muted = statePlayback.mutedChannels
            let soloed = statePlayback.soloedChannels

            // Yield to the run loop so SwiftUI can process the
            // isStartingPlayback state change and complete the first full
            // layout/draw pass before the engine starts advancing the
            // playhead. This eliminates the row-2 stall caused by the first
            // cursor change competing with cold view rendering.
            playbackStartTask = Task { @MainActor [weak self] in
                try? await Task.sleep(for: .milliseconds(300))
                guard let self, self.isStartingPlayback else { return }
                self.startPlaybackEngine(
                    song: song,
                    startOrder: startOrder,
                    startRow: startRow,
                    loopMode: loopMode,
                    stereoSeparation: stereoSep,
                    masterGain: masterGainValue,
                    wavetableHeadroom: wavetableHeadroomValue,
                    mutedChannels: muted,
                    soloedChannels: soloed,
                    countInBeats: countInBeats
                )
            }
        }
    }

    private func playbackFailureMessage(for error: Error) -> String {
        guard case let SIDPlaybackError.compilationFailed(issues) = error else {
            return "Playback failed: \(error)"
        }
        let summary = SIDCompileIssueDescription.summary(of: issues)
        return String(localized: "Cannot play: \(summary)", table: "SID", bundle: .module)
    }

    /// Moves the one-time setup of a SID song's chip emulation off the main
    /// thread, ahead of the first Play.
    private func prewarmSoundTarget(of song: PaulincheSong) {
        guard song.soundTarget == .commodoreSID else { return }
        let playbackEngine = playbackEngine
        let sidAuditionEngine = sidAuditionEngine
        Task.detached(priority: .userInitiated) {
            playbackEngine.prewarm(for: song)
            sidAuditionEngine.updateSong(song)
        }
    }

    private func prewarmPlaybackUI() {
        _ = patternWaveformLanes()
        _ = patternGhostFlags()
        refreshProjection()
    }

    private func startPlaybackEngine(
        song: PaulincheSong,
        startOrder: Int,
        startRow: Int,
        loopMode: LoopMode,
        stereoSeparation: Double,
        masterGain: Double,
        wavetableHeadroom: Double,
        mutedChannels: Set<Int>,
        soloedChannels: Set<Int>,
        countInBeats: Int = 0
    ) {
        do {
            try playbackEngine.play(
                song: song,
                startOrder: startOrder,
                startRow: startRow,
                loopMode: loopMode,
                stereoSeparation: stereoSeparation,
                wavetableHeadroom: wavetableHeadroom,
                masterGain: masterGain,
                mutedChannels: mutedChannels,
                soloedChannels: soloedChannels,
                countInBeats: countInBeats
            )
            isStartingPlayback = false
            isCountingIn = countInBeats > 0
            state.playback.isPlaying = !isCountingIn
            state.playback.isPaused = false
            statusMessage = isCountingIn
                ? "Count-in — one bar"
                : "Playing realtime"
            updateMetronomePlayback()
            refreshProjection()
            startPlaybackPositionUpdates()
        } catch {
            isStartingPlayback = false
            isCountingIn = false
            state.playback.isPlaying = false
            state.playback.isPaused = false
            statusMessage = playbackFailureMessage(for: error)
            refreshProjection()
        }
    }

    func chooseReferenceVideo() {
        let panel = NSOpenPanel()
        panel.title = VideoStrings.text("Choose Reference Video…")
        panel.allowedContentTypes = [.movie]
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        guard panel.runModal() == .OK, let url = panel.url else { return }
        openReferenceVideo(url: url)
    }

    @discardableResult
    func acceptReferenceVideoDrop(_ urls: [URL]) -> Bool {
        guard let url = urls.first(where: { url in
            guard url.isFileURL,
                  (try? url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true else { return false }
            // Some installed type declarations classify MP4 as audio even when
            // it contains video. AVFoundation validates the actual tracks.
            return ["mp4", "m4v"].contains(url.pathExtension.lowercased())
                || UTType(filenameExtension: url.pathExtension)?.conforms(to: .movie) == true
        }) else { return false }
        openReferenceVideo(url: url)
        return true
    }

    func openReferenceVideo(url: URL) {
        referenceVideo.attach(url: url)
        synchronizeReferenceVideoPreview()
        if playbackEngine.isTransportActive { synchronizeReferenceVideo(playbackEngine.currentSnapshot()) }
        scheduleProjectWorkspaceStateSave()
    }

    func removeReferenceVideo() {
        referenceVideo.remove()
        scheduleProjectWorkspaceStateSave()
    }

    func setReferenceVideoOffset(_ seconds: Double) {
        referenceVideo.setOffset(seconds)
        scheduleProjectWorkspaceStateSave()
    }

    func chooseReferenceVideoStart() {
        guard referenceVideo.canChooseStart else { return }
        if isTransportActive { stop() }
        referenceVideo.beginStartSelection()
    }

    func seekReferenceVideoPreview(to seconds: Double, precise: Bool = true) {
        referenceVideo.seekPreview(to: seconds, precise: precise)
    }

    func stepReferenceVideoPreview(seconds: Double) {
        referenceVideo.stepPreview(seconds: seconds)
    }

    func toggleReferenceVideoPreview() { referenceVideo.togglePreviewPlayback() }
    func cancelReferenceVideoStart() { referenceVideo.cancelStartSelection() }

    func saveReferenceVideoStart() {
        if referenceVideo.savePreviewAsZero() { scheduleProjectWorkspaceStateSave() }
    }

    private func prepareReferenceVideoForPlayback() -> Bool {
        guard referenceVideo.startSelection.isActive else { return true }
        guard referenceVideo.savePreviewAsZero() else {
            if let error = referenceVideo.startSelection.errorMessage { statusMessage = error }
            return false
        }
        scheduleProjectWorkspaceStateSave()
        return true
    }

    func resetReferenceVideoStart() {
        if referenceVideo.resetZero() { scheduleProjectWorkspaceStateSave() }
    }

    private func synchronizeReferenceVideoPreview() {
        guard referenceVideo.attachment != nil else { return }
        let seconds = referenceVideo.songTime(song: song, position: PlaybackPosition(order: cursor.order, row: cursor.row))
        referenceVideo.synchronize(songSeconds: seconds, playing: false)
    }

    private func synchronizeReferenceVideo(_ snapshot: RealtimePlaybackSnapshot) {
        guard referenceVideo.attachment != nil else { return }
        let origin = referenceVideo.songTime(song: song, position: snapshot.referenceOrigin)
        referenceVideo.synchronize(
            songSeconds: origin + snapshot.referenceElapsedSeconds,
            playing: !snapshot.isCountingIn && !snapshot.isFinished && !playbackEngine.isPaused
        )
    }

    private func freezeReferenceVideo() {
        guard referenceVideo.attachment != nil else { return }
        let snapshot = playbackEngine.currentSnapshot()
        let cursorPosition = PlaybackPosition(order: cursor.order, row: cursor.row)
        if (!playbackEngine.isTransportActive && !statePlayback.isPlaying && !isCountingIn)
            || (playbackEngine.isPaused && cursorPosition != snapshot.position) {
            referenceVideo.pause()
            return
        }
        let origin = referenceVideo.songTime(song: song, position: snapshot.referenceOrigin)
        referenceVideo.synchronize(songSeconds: origin + snapshot.referenceElapsedSeconds, playing: false)
    }

    func togglePlayback() {
        performTransportCommand(.transportPlay)
    }

    func performTransportCommand(_ command: PaulincheCommandID) {
        guard !isImportingModule else { return }
        switch command {
            case .transportPlay:
                performPlayCommand(startAtCursor: false)
            case .transportRestartPosition:
                performPlayCommand(startAtCursor: true)
            case .transportRecordCountIn:
                startRecordingWithCountIn()
            case .transportStop:
                stop()
            case .transportRunFromStart:
                runFromStart()
            default:
                execute(command)
        }
    }

    /// The modifier only selects the next start anchor. While transport is
    /// running, both PLAY variants pause; while inactive, plain PLAY starts the
    /// pattern at row zero and modified PLAY starts at the cursor/playhead.
    private func performPlayCommand(startAtCursor: Bool) {
        if isStartingPlayback || isCountingIn {
            stop()
        } else if playbackEngine.isPlaying || state.playback.isPlaying {
            pausePlayback()
        } else {
            replaceTransportAndPlay(startAtCursor: startAtCursor)
        }
    }

    private func startRecordingWithCountIn() {
        if isTransportActive {
            stop()
        }
        execute(.transportRecordCountIn)
        beginPlayback(countInBeats: 4)
    }

    private func pausePlayback() {
        playbackPositionTask?.cancel()
        playbackPositionTask = nil
        guard playbackEngine.pause() else {
            state.playback.isPlaying = false
            state.playback.isPaused = false
            play()
            return
        }

        freezeReferenceVideo()
        stopAuditionsForTransport()
        resetMeters()
        state.playback.isPlaying = false
        state.playback.isPaused = true
        publishControlSurfaceMeters()
        publishControlSurfaceLightGuide(nil)
        statusMessage = "Paused"
        refreshProjection()
    }

    private func replaceTransportAndPlay(startAtCursor: Bool) {
        patternPreviewStopTask?.cancel()
        patternPreviewStopTask = nil
        playbackPositionTask?.cancel()
        playbackPositionTask = nil
        playbackStartTask?.cancel()
        playbackStartTask = nil
        freezeReferenceVideo()
        playbackEngine.stop()
        resetMeters()
        publishControlSurfaceLightGuide(nil)
        isStartingPlayback = false
        isCountingIn = false
        state.playback.isPlaying = false
        state.playback.isPaused = false
        if startAtCursor {
            playFromCursor()
        } else {
            play()
        }
    }

    private var isTransportActive: Bool {
        state.playback.isTransportActive || playbackEngine.isTransportActive || isStartingPlayback || isCountingIn
    }

    func runFromStart() {
        guard !isImportingModule else { return }
        guard prepareReferenceVideoForPlayback() else { return }
        patternPreviewStopTask?.cancel()
        patternPreviewStopTask = nil
        playbackPositionTask?.cancel()
        playbackPositionTask = nil
        playbackStartTask?.cancel()
        playbackStartTask = nil
        stopAuditionsForTransport()

        do {
            isStartingPlayback = true
            isCountingIn = false
            statusMessage = "Running from start..."
            execute(.transportRunFromStart)
            try playbackEngine.play(
                song: state.song,
                startOrder: 0,
                loopMode: state.playback.loopMode,
                stereoSeparation: stereoSeparation,
                wavetableHeadroom: wavetableHeadroom,
                masterGain: masterGain,
                mutedChannels: state.playback.mutedChannels,
                soloedChannels: state.playback.soloedChannels
            )
            isStartingPlayback = false
            state.playback.isPlaying = true
            state.playback.isPaused = false
            state.cursor.order = 0
            state.cursor.row = 0
            statusMessage = "Playing realtime"
            updateMetronomePlayback()
            refreshProjection()
            startPlaybackPositionUpdates()
        } catch {
            isStartingPlayback = false
            isCountingIn = false
            state.playback.isPlaying = false
            state.playback.isPaused = false
            statusMessage = playbackFailureMessage(for: error)
            refreshProjection()
        }
    }

    func playSelectedPattern(looped: Bool) {
        guard !isImportingModule else { return }
        guard state.song.orders.indices.contains(state.cursor.order) else { return }
        guard prepareReferenceVideoForPlayback() else { return }
        patternPreviewStopTask?.cancel()
        patternPreviewStopTask = nil
        playbackPositionTask?.cancel()
        playbackPositionTask = nil
        playbackStartTask?.cancel()
        playbackStartTask = nil
        stopAuditionsForTransport()

        let order = state.cursor.order
        let effectiveLooped = looped
        do {
            isStartingPlayback = true
            isCountingIn = false
            statusMessage = effectiveLooped ? "Looping position \(String(format: "%02d", order))" : "Playing position \(String(format: "%02d", order))"
            try playbackEngine.play(
                song: state.song,
                startOrder: order,
                endOrderExclusive: order + 1,
                loopMode: effectiveLooped ? .arrangement : .off,
                stereoSeparation: stereoSeparation,
                wavetableHeadroom: wavetableHeadroom,
                masterGain: masterGain,
                mutedChannels: state.playback.mutedChannels,
                soloedChannels: state.playback.soloedChannels
            )
            isStartingPlayback = false
            state.playback.isPlaying = true
            state.playback.isPaused = false
            updateMetronomePlayback()
            refreshProjection()
            startPlaybackPositionUpdates()

            if !effectiveLooped {
                let duration = selectedPatternDurationSeconds(order: order)
                patternPreviewStopTask = Task { @MainActor [weak self] in
                    try? await Task.sleep(for: .milliseconds(Int((duration + 0.05) * 1_000)))
                    self?.stopPatternPreviewIfStillPlaying()
                }
            }
        } catch {
            isStartingPlayback = false
            isCountingIn = false
            state.playback.isPlaying = false
            state.playback.isPaused = false
            statusMessage = if case SIDPlaybackError.compilationFailed = error {
                playbackFailureMessage(for: error)
            } else {
                "Pattern preview failed: \(error)"
            }
            refreshProjection()
        }
    }

    func stop() {
        let wasTransportActive = isTransportActive
        ControlSurfaceTrace.log(
            "app stop begin active=\(wasTransportActive) statePlaying=\(state.playback.isPlaying) statePaused=\(state.playback.isPaused) enginePlaying=\(playbackEngine.isPlaying) enginePaused=\(playbackEngine.isPaused) starting=\(isStartingPlayback) cursor=O\(state.cursor.order) R\(state.cursor.row)"
        )
        patternPreviewStopTask?.cancel()
        patternPreviewStopTask = nil
        playbackPositionTask?.cancel()
        playbackPositionTask = nil
        playbackStartTask?.cancel()
        playbackStartTask = nil
        freezeReferenceVideo()
        playbackEngine.stop()
        stopAuditionsForTransport()
        resetMeters()
        isStartingPlayback = false
        isCountingIn = false
        if wasTransportActive {
            state.playback.isPlaying = false
            state.playback.isPaused = false
        } else {
            PaulincheCommandExecutor.execute(.transportStop, state: &state)
        }
        publishControlSurfaceMeters()
        publishControlSurfaceLightGuide(nil)
        statusMessage = "Stopped"
        ControlSurfaceTrace.log("app stop end cursor=O\(state.cursor.order) R\(state.cursor.row) playing=\(state.playback.isPlaying)")
        refreshProjection()
    }

    /// The playback engine clicks on the song's beat rows itself, so the
    /// metronome can never drift from the music it counts.
    private func updateMetronomePlayback() {
        playbackEngine.setMetronomeEnabled(state.playback.isMetronomeEnabled)
    }

    private func stopPatternPreviewIfStillPlaying() {
        guard state.playback.isPlaying else { return }
        stop()
    }

    private func updateLoopModeDuringPlayback() {
        guard playbackEngine.isTransportActive else { return }
        playbackEngine.setLoopMode(state.playback.loopMode)
    }

    /// Returns the most recent stereo waveform samples for the oscilloscope.
    /// Interleaved `[left, right, ...]`, or empty when no audio is flowing.
    /// Sums song playback with live audition and preview output so the scope
    /// shows everything that reaches the shared engine's mixer — except the
    /// metronome, whose click would only clutter the trace during count-in.
    /// The per-engine windows come from the same IO cycle (one shared IOProc),
    /// so tail-aligning them keeps the sum phase-accurate within one quantum.
    func consumeWaveformSnapshot(frameCount: Int) -> [Float] {
        let sources = [
            playbackEngine.consumeWaveformSnapshot(frameCount: frameCount),
            auditionEngine.consumeWaveformSnapshot(frameCount: frameCount),
            sidAuditionEngine.consumeWaveformSnapshot(frameCount: frameCount),
            performancePadAuditionEngine.consumeWaveformSnapshot(frameCount: frameCount),
            instrumentPreviewEngine.consumeWaveformSnapshot(frameCount: frameCount),
            instrumentLibraryPreviewEngine.consumeWaveformSnapshot(frameCount: frameCount),
        ].filter { !$0.isEmpty }
        guard !sources.isEmpty else { return [] }
        if sources.count == 1 {
            return sources[0]
        }
        guard let longestCount = sources.map(\.count).max(), longestCount > 0 else { return [] }
        var summed = [Float](repeating: 0, count: longestCount)
        summed.withUnsafeMutableBufferPointer { dstBuffer in
            guard let dst = dstBuffer.baseAddress else { return }
            for source in sources {
                let offset = longestCount - source.count
                source.withUnsafeBufferPointer { srcBuffer in
                    guard let src = srcBuffer.baseAddress else { return }
                    for index in 0..<source.count {
                        dst[offset + index] += src[index]
                    }
                }
            }
        }
        return summed
    }

    private func selectedPatternDurationSeconds(order: Int) -> Double {
        guard state.song.orders.indices.contains(order) else { return 0.5 }
        // A copy keeps the sound target and the groove, which both set the
        // row length.
        var previewSong = state.song
        previewSong.orders = [state.song.orders[order]]
        return PlaybackTimelineBuilder.build(song: previewSong, maxSeconds: 30).last?.endTime ?? 0.5
    }

    private func load(song: PaulincheSong, formatLabel: String, projectURL: URL?) {
        load(song: song, workspaceState: nil, formatLabel: formatLabel, projectURL: projectURL)
    }

    private func load(
        song: PaulincheSong,
        workspaceState: ProjectWorkspaceState?,
        formatLabel: String,
        projectURL: URL?
    ) {
        persistCurrentProjectWorkspaceState()
        stopForSongReplacement()
        referenceVideo.restore(workspaceState?.referenceVideo)
        let restoredWorkspaceState = workspaceState?.normalized(for: song)
        if let restoredWorkspaceState {
            state = PaulincheAppState(
                song: song,
                cursor: restoredWorkspaceState.cursor,
                selectedInstrument: restoredWorkspaceState.selectedInstrument
            )
        } else {
            state = PaulincheAppState(song: song, selectedInstrument: song.firstPlayableInstrumentIndex)
        }
        prewarmSoundTarget(of: song)
        synchronizeReferenceVideoPreview()
        focusedTrackerArea = .pattern
        undoStack.removeAll()
        redoStack.removeAll()
        loadedSongFormatLabel = formatLabel
        currentProjectURL = projectURL
        lastWorkspaceProjectURL = projectURL?.standardizedFileURL
        lastPersistedProjectWorkspaceState = restoredWorkspaceState
        trackedProjectWorkspaceState = currentProjectWorkspaceState
        cleanSongBaseline = song
        resetMeters()
        refreshProjection()
    }

    private var currentProjectWorkspaceState: ProjectWorkspaceState {
        var workspace = Self.makeProjectWorkspaceState(
            song: song,
            cursor: cursor,
            selectedInstrument: selectedInstrument
        )
        workspace.referenceVideo = referenceVideo.attachment
        return workspace
    }

    private static func makeProjectWorkspaceState(
        song: PaulincheSong,
        cursor: TrackerCursor,
        selectedInstrument: Int?
    ) -> ProjectWorkspaceState {
        let selectedPatternID = song.orders.indices.contains(cursor.order)
            ? song.orders[cursor.order].patternID
            : nil
        let selectedInstrumentID = selectedInstrument.flatMap { index in
            song.instruments.indices.contains(index) ? song.instruments[index].id : nil
        }
        return ProjectWorkspaceState(
            selectedPatternID: selectedPatternID,
            cursor: cursor,
            selectedInstrument: selectedInstrument,
            selectedInstrumentID: selectedInstrumentID
        )
    }

    private func scheduleProjectWorkspaceStateSave() {
        let workspaceState = currentProjectWorkspaceState
        trackedProjectWorkspaceState = workspaceState
        guard let projectURL = currentProjectURL?.standardizedFileURL else { return }
        guard lastWorkspaceProjectURL != projectURL
                || lastPersistedProjectWorkspaceState != workspaceState
        else { return }

        projectWorkspaceStateSaveTask?.cancel()
        projectWorkspaceStateSaveTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(400))
            guard !Task.isCancelled, let self,
                  self.currentProjectURL?.standardizedFileURL == projectURL
            else { return }
            do {
                try ProjectWorkspaceStateStore.save(workspaceState, for: projectURL)
                guard self.currentProjectURL?.standardizedFileURL == projectURL else { return }
                self.lastWorkspaceProjectURL = projectURL
                self.lastPersistedProjectWorkspaceState = workspaceState
                self.projectWorkspaceStateSaveTask = nil
            } catch {
                self.logger.warning("project workspace state save failed: \(String(describing: error))")
            }
        }
    }

    private func persistCurrentProjectWorkspaceState() {
        projectWorkspaceStateSaveTask?.cancel()
        projectWorkspaceStateSaveTask = nil
        guard let projectURL = currentProjectURL?.standardizedFileURL else { return }
        let workspaceState = trackedProjectWorkspaceState ?? currentProjectWorkspaceState
        guard lastWorkspaceProjectURL != projectURL
                || lastPersistedProjectWorkspaceState != workspaceState
        else { return }
        do {
            try ProjectWorkspaceStateStore.save(workspaceState, for: projectURL)
            lastWorkspaceProjectURL = projectURL
            lastPersistedProjectWorkspaceState = workspaceState
        } catch {
            logger.warning("project workspace state save failed: \(String(describing: error))")
        }
    }

    private func requestSongOpen(_ pending: PendingSongOpen) {
        invalidateModuleImport()
        if isDocumentEdited {
            pendingSongOpen = pending
            isShowingReplaceSongConfirmation = true
        } else {
            performSongOpen(pending)
        }
    }

    private func performSongOpen(_ pending: PendingSongOpen) {
        invalidateModuleImport()
        // A TFMX song keeps its samples in a file of their own beside it.
        var urls = [pending.url]
        if pending.kind == .module(.tfmx), let samples = TFMXImporter.sampleURL(for: pending.url) { urls.append(samples) }
        let missing = urls.filter { UbiquitousFile.needsDownload($0) }
        guard !missing.isEmpty else {
            performDownloadedSongOpen(pending)
            return
        }
        statusMessage = "Downloading \(pending.url.lastPathComponent) from iCloud..."
        Task { @MainActor in
            do {
                for url in missing { try await UbiquitousFile.ensureDownloaded(url) }
                performDownloadedSongOpen(pending)
            } catch {
                statusMessage = "iCloud download failed: \(error.localizedDescription)"
            }
        }
    }

    private func performDownloadedSongOpen(_ pending: PendingSongOpen) {
        switch pending.kind {
            case .project:
                openProjectImmediately(from: pending.url)
            case .module(.mod):
                importMODImmediately(from: pending.url)
            case .module(.xm):
                importXMImmediately(from: pending.url)
            case .module(.s3m):
                importS3MImmediately(from: pending.url)
            case .module(.hippel):
                importHippelImmediately(from: pending.url)
            case .module(.tfmx):
                importTFMXImmediately(from: pending.url)
        }
    }

    private func stopForSongReplacement() {
        invalidateModuleImport()
        patternPreviewStopTask?.cancel()
        patternPreviewStopTask = nil
        playbackPositionTask?.cancel()
        playbackPositionTask = nil
        playbackStartTask?.cancel()
        playbackStartTask = nil
        freezeReferenceVideo()
        playbackEngine.stop()
        stopAuditionsForTransport()
        resetMeters()
        publishControlSurfaceLightGuide(nil)
        isStartingPlayback = false
        isCountingIn = false
        state.playback.isPlaying = false
        state.playback.isPaused = false
    }

    private func invalidateModuleImport() {
        moduleImportRequest = nil
        moduleImportTask?.cancel()
        moduleImportTask = nil
        importingModuleFileName = nil
    }

    private func startPlaybackPositionUpdates() {
        synchronizeReferenceVideo(playbackEngine.currentSnapshot())
        playbackPositionTask?.cancel()
        let playbackEngine = playbackEngine
        let meterSegmentCount = meterSegmentCount
        // Run on @MainActor directly so applyPlaybackTelemetry is a synchronous
        // call instead of an actor hop. Task.sleep yields the main actor between
        // iterations, so UI updates still run between polls. currentSnapshot()
        // is a brief NSLock copy, safe on the main actor.
        playbackPositionTask = Task { @MainActor [weak self, playbackEngine, meterSegmentCount] in
            let meterHoldSeconds = self?.meterHoldSeconds ?? 0
            let meterFallSeconds = self?.meterFallSeconds ?? AudioMeterBallistics.defaultLevelFallSeconds
            var meterState = AudioMeterBallistics(
                count: playbackEngine.currentSnapshot().levels.count,
                peakHoldSeconds: meterHoldSeconds,
                levelFallSeconds: meterFallSeconds
            )
            var lastPosition = PlaybackPosition(order: Int.min, row: Int.min)
            var lastMeterBins = AudioMeterBins(levels: [], peaks: [])
            var lastActiveTones: [RealtimePlaybackTone]?
            while !Task.isCancelled {
                guard playbackEngine.isTransportActive else {
                    self?.applyPlaybackStoppedFromTelemetry()
                    break
                }
                let snapshot = playbackEngine.consumeMeterSnapshot()
                self?.synchronizeReferenceVideo(snapshot)
                if snapshot.isCountingIn {
                    if lastActiveTones != [] {
                        lastActiveTones = []
                        self?.publishControlSurfaceLightGuide([])
                    }
                    try? await Task.sleep(for: .milliseconds(16))
                    continue
                }
                self?.completeCountInTransitionIfNeeded()
                let position = snapshot.position
                let meterBins = meterState.displayedBins(for: snapshot.levels, segmentCount: meterSegmentCount, at: Date())
                let activeTones = snapshot.activeTones
                let activeTonesChanged = activeTones != lastActiveTones
                if position != lastPosition || meterBins != lastMeterBins || activeTonesChanged {
                    lastPosition = position
                    lastMeterBins = meterBins
                    lastActiveTones = activeTones
                    let rowContext = "O\(position.order)R\(position.row)"
                    PaulinchePerformanceDiagnostics.measureAndReport("PlaybackTelemetryDispatch", thresholdMs: 50, context: rowContext) {
                        self?.applyPlaybackTelemetry(
                            position: position,
                            meterBins: meterBins,
                            changedActiveTones: activeTonesChanged ? activeTones : nil
                        )
                    }
                }
                try? await Task.sleep(for: .milliseconds(16))
            }
        }
    }

    private func completeCountInTransitionIfNeeded() {
        guard isCountingIn else { return }
        isCountingIn = false
        state.playback.isPlaying = true
        state.playback.isPaused = false
        statusMessage = "Recording realtime"
        updateMetronomePlayback()
        refreshProjection()
    }

    private func resetMeters() {
        let count = state.song.channelCount
        channelLevelBins = Array(repeating: 0, count: count)
        channelPeakBins = Array(repeating: 0, count: count)
    }

    private func publishControlSurfaceMeters() {
        guard controlSurfaceMeterStyle != .off, statePlayback.isPlaying else {
            controlSurface?.renderPlaybackMeters(nil)
            return
        }
        let wrappedRow = ((stateCursor.row % 16) + 16) % 16
        controlSurface?.renderPlaybackMeters(
            ControlSurfaceMeterFrame(
                style: controlSurfaceMeterStyle,
                levels: channelLevelBins.map { Double($0) / Double(meterSegmentCount) },
                peaks: channelPeakBins.map { Double($0) / Double(meterSegmentCount) },
                phase: Double(wrappedRow) / 16
            )
        )
    }

    private func publishControlSurfaceLightGuide(_ tones: [RealtimePlaybackTone]?) {
        controlSurfaceActiveTones = tones
        guard let tones else {
            controlSurface?.renderPlaybackLightGuide(nil)
            return
        }
        let frame = ControlSurfaceLightGuideProjector.frame(
            for: tones.map {
                ControlSurfaceTone(midiNote: $0.midiNote, instrumentIndex: $0.instrumentIndex)
            },
            instrumentColors: state.song.instruments.map(\.color),
            includeInstrumentButtonActivity: flashInstrumentButtonsDuringPlayback,
            padRootMIDINote: Note(.c, octave: editOctave).midiNote
        )
        controlSurface?.renderPlaybackLightGuide(frame)
    }

    private func applyPlaybackTelemetry(
        position: PlaybackPosition,
        meterBins: AudioMeterBins,
        changedActiveTones: [RealtimePlaybackTone]?
    ) {
        let rowContext = "O\(position.order)R\(position.row)"
        PaulinchePerformanceDiagnostics.measureAndReport("ApplyPlaybackTelemetry", thresholdMs: 8, context: rowContext) {
            guard let position = normalizedPlaybackPosition(position) else {
                applyPlaybackStoppedFromTelemetry()
                return
            }
            var cursorChanged = false
            // Batch order+row into a single state setter call instead of two
            // separate assignments (each would go through the full facade
            // setter + refreshMenuProjection).
            if stateCursor.order != position.order || stateCursor.row != position.row {
                stateCursor = TrackerCursor(
                    order: position.order,
                    row: position.row,
                    channel: stateCursor.channel,
                    field: stateCursor.field
                )
                if cursorOrder != position.order { cursorOrder = position.order }
                cursorChanged = true
                refreshMenuProjection()
            }
            // Outside the cursor-changed branch on purpose: recording a note
            // already advanced the cursor by a step, so the play head's next
            // row can arrive with the cursor apparently unchanged — and that
            // row would lose its arpeggio.
            continueChordArpeggioIfHeld(atRow: position.row)
            var meterLevelsChanged = false
            if channelLevelBins != meterBins.levels {
                channelLevelBins = meterBins.levels
                meterLevelsChanged = true
            }
            var meterPeaksChanged = false
            if channelPeakBins != meterBins.peaks {
                channelPeakBins = meterBins.peaks
                meterPeaksChanged = true
            }
            if cursorChanged {
                refreshProjection()
            }
            if meterLevelsChanged || meterPeaksChanged {
                publishControlSurfaceMeters()
            }
            if let changedActiveTones {
                publishControlSurfaceLightGuide(changedActiveTones)
            }
        }
    }

    private func applyPlaybackStoppedFromTelemetry() {
        guard state.playback.isPlaying || isCountingIn else { return }
        freezeReferenceVideo()
        playbackEngine.stop()
        resetMeters()
        isCountingIn = false
        state.playback.isPlaying = false
        state.playback.isPaused = false
        publishControlSurfaceMeters()
        publishControlSurfaceLightGuide(nil)
        refreshProjection()
    }

    private func normalizedPlaybackPosition(_ position: PlaybackPosition) -> PlaybackPosition? {
        guard state.song.orders.indices.contains(position.order) else { return nil }
        let patternID = state.song.orders[position.order].patternID
        guard let pattern = state.song.patterns.first(where: { $0.id == patternID }) else { return nil }
        guard !pattern.rows.isEmpty else { return nil }
        return PlaybackPosition(
            order: position.order,
            row: min(max(0, position.row), pattern.rows.count - 1)
        )
    }

    private func updatePlaybackChannelMix() {
        playbackEngine.setChannelMix(
            mutedChannels: state.playback.mutedChannels,
            soloedChannels: state.playback.soloedChannels
        )
    }

    /// Lets SwiftUI commit the current instrument edit before rebuilding the
    /// comparatively expensive hardware scene. At most one deferred render is
    /// outstanding, so a fast encoder turn always presents its newest value.
    private func scheduleDeferredProjectionRefresh() {
        PaulinchePerformanceDiagnostics.measure("ScheduleDeferredProjection") {
            guard deferredProjectionTask == nil else { return }
            deferredProjectionTask = Task { @MainActor [weak self] in
                try? await Task.sleep(for: .milliseconds(16))
                guard !Task.isCancelled, let self else { return }
                self.deferredProjectionTask = nil
                self.performProjectionRefresh()
            }
        }
    }

    private func refreshProjection() {
        deferredProjectionTask?.cancel()
        deferredProjectionTask = nil
        if let projectionScheduler {
            // Synchronous latency path and tracking re-arm in one: the flush
            // consumes the pending change, so sync-covered activity never
            // pays a second bridge scene build.
            projectionScheduler.flushNow()
        } else {
            performProjectionRefresh()
        }
    }

    private func performProjectionRefresh() {
        // ABOUT is presented once on entry and stays until dismissed; don't let a
        // state-change refresh overwrite it with the live scene. The screen now
        // shows something the scene cache does not describe, so the first
        // refresh after dismissal must render unconditionally.
        if isShowingSurfaceAbout {
            lastRenderedScene = nil
            return
        }
        PaulinchePerformanceDiagnostics.measureAndReport("RefreshProjection", thresholdMs: 8) {
            let scene = activeControlSurfaceScene()
            if scene == lastRenderedScene {
                PaulinchePerformanceDiagnostics.countViewEvent("ProjectionEqualitySkip")
                return
            }
            lastRenderedScene = scene
            let frame = ControlSurfaceProjector.frame(for: scene)
            // Write-only from the tracked pass: reading `surfaceFrame` back
            // here would register the pass's own output as a dependency and
            // echo one extra (equality-skipped) pass after every render.
            surfaceFrame = frame
            ControlSurfaceTrace.log("app projection \(ControlSurfaceTrace.signature(frame))")
            logger.trace("projection refreshed status='\(frame.status.top)'/'\(frame.status.bottom)'")
            PaulinchePerformanceDiagnostics.measureAndReport("ControlSurface.render", thresholdMs: 8) {
                controlSurface?.render(scene)
            }
        }
    }

    /// Starts the observation bridge (idempotent; called from the app root's
    /// onAppear, same pattern as instrument-editor focus tracking). From here
    /// on, every `@Observable` read inside the projection drives refreshes;
    /// the manual `refreshProjection()` sites remain as the synchronous
    /// hardware-funnel path and as transitional probes
    /// (`noteProjectionChanged`).
    func startSurfaceProjectionBridgeIfNeeded() {
        guard projectionScheduler == nil else { return }
        // Forty-millisecond window: an isolated change still renders at the
        // end of its turn (leading edge), but sustained sources — the preview
        // playhead above all — cap the surface at roughly twenty-five hertz.
        // The full DSL render costs tens of milliseconds on the main actor;
        // display-rate rendering is neither affordable nor visible on the
        // hardware OLEDs.
        let scheduler = SurfaceProjectionScheduler(
            window: .milliseconds(40),
            onScheduledLatency: { latency in
                let nanoseconds = UInt64(clamping: latency.components.seconds) * 1_000_000_000
                    + UInt64(clamping: latency.components.attoseconds / 1_000_000_000)
                PaulinchePerformanceDiagnostics.record("ProjectionBridgeLatency", nanoseconds: nanoseconds)
            },
            render: { [weak self] in
                PaulinchePerformanceDiagnostics.countViewEvent("ProjectionBridgePass")
                self?.performProjectionRefresh()
            }
        )
        projectionScheduler = scheduler
        scheduler.start()
    }

    /// Transitional probe replacing former manual `refreshProjection()` sites
    /// that are only reachable from the app UI: with the bridge running, the
    /// change that motivated the call must already be pending — or the scene
    /// unchanged. A divergence means the projection read something at
    /// tracking's back; it is logged loudly (trace, error log with ring-buffer
    /// autodump, perf counter) and rendered anyway, so the surface stays
    /// correct while the gap gets fixed. Hardware-reachable sites keep the
    /// synchronous `refreshProjection()` — that is the latency guarantee, not
    /// an oversight. See OBSERVATION_BRIDGE_PLAN.md.
    private func noteProjectionChanged(site: StaticString = #function) {
        guard let projectionScheduler else {
            refreshProjection()
            return
        }
        guard !isShowingSurfaceAbout else { return }
        // A pending deferred encoder refresh also counts as "on it".
        if projectionScheduler.hasPendingWork || deferredProjectionTask != nil { return }
        let scene = activeControlSurfaceScene()
        if scene == lastRenderedScene { return }
        PaulinchePerformanceDiagnostics.countViewEvent("ProjectionBridgeMiss")
        ControlSurfaceTrace.log("BRIDGE MISS at \(site) - manual fallback render")
        logger.error("projection bridge missed a dependency at \(site)")
        refreshProjection()
    }

    private func activeControlSurfaceSceneID() -> ControlSurfaceSceneID {
        activeControlSurfaceScene().id
    }

    private func activeControlSurfaceScene() -> SurfaceScene {
        PaulinchePerformanceDiagnostics.measureAndReport("ActiveControlSurfaceScene", thresholdMs: 8) {
            var scene = ControlSurfaceProjector.activeScene(in: controlSurfaceProjectionContext())
            if let performancePadModeAnnouncement {
                scene.chrome.subtitle = "PAD MODE - \(performancePadModeAnnouncement)"
            }
            return scene
        }
    }

    private func controlSurfaceProjectionContext() -> ControlSurfaceProjectionContext {
        PaulinchePerformanceDiagnostics.measure("ControlSurfaceProjectionContext") {
            ControlSurfaceProjectionContext(
                state: state,
                instrumentEditor: controlSurfaceInstrumentEditorContext(),
                uiState: SurfaceUIState(
                    mode: surfaceMode,
                    canUndo: canUndo,
                    canRedo: canRedo,
                    isFixedVelocityEnabled: isFixedVelocityEnabled,
                    auditionVoiceMode: auditionVoiceMode,
                    performancePadMode: performancePadMode,
                    performancePadVelocities: performancePadActivityVelocities,
                    noteInputOctave: editOctave,
                    isCountingIn: isCountingIn
                )
            )
        }
    }

    private func controlSurfaceInstrumentEditorContext() -> ControlSurfaceInstrumentEditorContext? {
        PaulinchePerformanceDiagnostics.measure("ControlSurfaceInstrumentEditorContext") {
            guard let index = editingInstrumentIndex,
                  state.song.instruments.indices.contains(index)
            else { return nil }

            let instrument = state.song.instruments[index]
            return ControlSurfaceInstrumentEditorContext(
                instrumentIndex: index,
                instrument: instrument,
                instrumentCount: state.song.instruments.count,
                instrumentColors: state.song.instruments.map(\.color),
                playheadProgress: instrumentPreviewState.playheadProgress(for: instrument.id),
                attackPlayheadProgress: instrumentPreviewState.attackPlayheadProgress(for: instrument.id),
                canUndo: canUndo,
                canRedo: canRedo,
                canTrim: canTrimSample(at: index),
                wavetablePage: wavetableHardwarePage,
                sequenceStep: instrumentSequenceStep,
                inputCaptureOverlay: midiInputCapture.flatMap {
                    $0.surfaceSceneID == .instrumentEditor ? $0.surfaceOverlay : nil
                }
            )
        }
    }

    private static let inputTimestampFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "HH:mm:ss.SSS"
        return formatter
    }()

    private static let percentFormatter: NumberFormatter = {
        let formatter = NumberFormatter()
        formatter.numberStyle = .percent
        formatter.maximumFractionDigits = 0
        return formatter
    }()

    private static func midiExpressionSummary(kind: MIDIExpressionKind, value: Int) -> String {
        switch kind {
            case .pressure:
                "Pressure \(value)"
            case .pitchBend:
                "Pitch Bend \(value)"
            case let .controlChange(controller):
                "CC\(controller) \(value)"
        }
    }

    private func addRecentSong(url: URL, kind: RecentSongItem.Kind) {
        let item = RecentSongItem(url: url, kind: kind)
        recentSongs.removeAll { $0.url == url }
        recentSongs.insert(item, at: 0)
        recentSongs = Array(recentSongs.prefix(8))
        NSDocumentController.shared.noteNewRecentDocumentURL(url)
        saveRecentSongs()
    }

    private func saveRecentSongs() {
        if let data = try? JSONEncoder().encode(recentSongs) {
            UserDefaults.standard.set(data, forKey: recentSongsKey)
        }
    }

    private static func loadRecentSongs() -> [RecentSongItem] {
        guard let data = UserDefaults.standard.data(forKey: "PaulincheRecentSongs") else { return [] }
        return (try? JSONDecoder().decode([RecentSongItem].self, from: data)) ?? []
    }

    private static func isExistingDirectory(_ url: URL) -> Bool {
        (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true
    }

    private static func clampedMeterHoldSeconds(_ value: Double) -> Double {
        min(2, max(0, value.isFinite ? value : 0.35))
    }

    private static func clampedPhosphorPersistenceSeconds(_ value: Double) -> Double {
        min(2, max(0, value.isFinite ? value : Design.Oscilloscope.defaultPersistenceSeconds))
    }

    private static func clampedStereoSeparation(_ value: Double) -> Double {
        min(1, max(0, value.isFinite ? value : 1.0))
    }

    private static func clampedPatternPageStep(_ value: Int) -> Int {
        min(64, max(1, value))
    }
}

private extension ControlSurfaceEvent {
    var isRecordingMutationCandidate: Bool {
        switch self {
            case .noteOn, .noteOff:
                true
            case .button, .performancePad, .mainEncoder, .encoder, .encoderTouch, .encoderDoubleTouch, .strip, .midiExpression:
                false
        }
    }
}

private extension Int {
    var signedSummary: String {
        self >= 0 ? "+\(self)" : "\(self)"
    }
}

private extension PaulincheCommandID {
    var isTransportCommand: Bool {
        switch self {
            case .transportPlay,
                 .transportRestartPosition,
                 .transportStop,
                 .transportToggleRecord,
                 .transportRecordCountIn,
                 .transportToggleLoop,
                 .transportToggleMetronome,
                 .transportRunFromStart,
                 .transportRewind,
                 .transportFastForward:
                true
            default:
                false
        }
    }

    var persistsWorkspaceStateChanges: Bool {
        guard !isTransportCommand else { return false }
        return switch self {
            case .generateSynthDemoSong,
                 .generatePercussiveChipDemoSong,
                 .generateHybridWavetableDemoSong,
                 .openDemoProject:
                false
            default:
                true
        }
    }

    var refreshesRealtimeSong: Bool {
        switch self {
            case .insertNote,
                 .clearFocusedField,
                 .clearCell,
                 .clearCellAndMoveUp,
                 .pasteCell,
                 .clearPatternEventRange,
                 .clearPatternChannelEvents,
                 .clearCurrentPattern,
                 .pastePatternEventBlock,
                 .nudgeCellRows,
                 .movePatternCell,
                 .nudgeNoteColumnRows,
                 .adjustFocusedField,
                 .transposeCellSemitones,
                 .transposeFocusedNotes,
                 .transposeCurrentPattern,
                 .rotateCurrentPatternRows,
                 .changeCellInstrument,
                 .changeCellVolume,
                 .changeCellEffectCommand,
                 .changeCellEffectArgument,
                 .setSampleOffsetEffect,
                 .applyPatternComposition,
                 .applyPatternContinuation,
                 .setFocusedFieldValue,
                 .replaceSelectedPatternInstrumentColumn,
                 .importSampleInstruments,
                 .duplicateInstrument,
                 .createScanWavetableFromSample,
                 .deleteSelectedInstrument,
                 .appendPattern,
                 .duplicateCurrentPattern,
                 .reuseCurrentPattern,
                 .deleteCurrentOrder,
                 .clearArrangement,
                 .moveOrder,
                 .moveOrderUp,
                 .moveOrderDown,
                 .changeOrderPattern,
                 .changeOrderRepeatCount,
                 .changePatternLength,
                 .setPatternLength,
                 .duplicatePatternTransposed,
                 .deleteOrderRange,
                 .pasteOrders,
                 .duplicateOrderRange,
                 .renamePattern,
                 .duplicatePatternByID,
                 .clearPatternByID,
                 .deletePatternByID,
                 .appendOrderForPattern,
                 .deletePatternsByIDs,
                 .duplicatePatternsByIDs,
                 .generateSynthDemoSong,
                 .generatePercussiveChipDemoSong,
                 .generateHybridWavetableDemoSong,
                 .openDemoProject,
                 .setWavetableTimbreClock, .setSongBankModulation, .setInstrumentStepSequence,
                 .changeTempo,
                 .changeSpeed:
                true
            case .transportPlay,
                 .transportRestartPosition,
                 .transportStop,
                 .transportToggleRecord,
                 .transportRecordCountIn,
                 .transportToggleLoop,
                 .transportToggleMetronome,
                 .transportRunFromStart,
                 .transportRewind,
                 .transportFastForward,
                 .toggleAuditionVoiceMode,
                 .previewPatternGate,
                 .stopPatternGatePreview,
                 .toggleChannelMute,
                 .toggleChannelSolo,
                 .cursorUp,
                 .cursorDown,
                 .cursorLeft,
                 .cursorRight,
                 .cursorFieldLeft,
                 .cursorFieldRight,
                 .moveCursorRows,
                 .selectOrder,
                 .selectChannel,
                 .selectField,
                 .togglePatternColumnSelection,
                 .setPatternEventSelection,
                 .selectPatternChannelEvents,
                 .selectPatternRowsToBoundary,
                 .clearPatternEventSelection,
                 .setOrderSelection,
                 .clearOrderSelection,
                 .selectInstrument,
                 .selectNextInstrument,
                 .selectPreviousInstrument,
                 .createSampleInstrument,
                 .createSynthInstrument,
                 .setInstrumentColor,
                 .increaseStepSize,
                 .decreaseStepSize:
                false
        }
    }
}

private struct InstrumentPreviewTiming: Sendable {
    private static let auditionLoopCount = 2.0

    var frameCount: Int
    var startOffsetFrame: Int
    var sourceFramesPerSecond: Double
    var loop: SampleLoop?
    var isLooped: Bool
    var isWavetable: Bool
    var wavetableFrequency: Double

    init(instrument: Instrument, note: Note, looped: Bool, effectOffsetFrames: Int? = nil) {
        switch instrument {
            case let .sample(sample):
                frameCount = sample.frames.count
                let requestedStart = effectOffsetFrames ?? sample.clampedStartOffsetFrame
                startOffsetFrame = if frameCount > 0 {
                    min(max(0, requestedStart), frameCount - 1)
                } else {
                    0
                }
                let sourceRate = sample.source?.kind == .importedXM ? 8_363.0 : sample.metadata.sampleRate
                let tunedSemitones = Double(note.midiNote - sample.rootNote.midiNote)
                    + (Double(sample.finetune) / 128.0)
                    + (Double(sample.fineTuneCents) / 100.0)
                sourceFramesPerSecond = sourceRate * pow(2.0, tunedSemitones / 12.0)
                loop = sample.loop
                isLooped = looped
                isWavetable = false
                wavetableFrequency = 0
            case let .wavetable(wavetable):
                frameCount = max(1, wavetable.frameSize)
                startOffsetFrame = 0
                sourceFramesPerSecond = 1
                loop = nil
                isLooped = looped
                isWavetable = true
                wavetableFrequency = 440.0 * pow(2.0, Double(note.midiNote - 69) / 12.0)
            case .sid:
                frameCount = 1
                startOffsetFrame = 0
                sourceFramesPerSecond = 1
                loop = nil
                isLooped = false
                isWavetable = false
                wavetableFrequency = 0
        }
    }

    func playheadProgress(at elapsedSeconds: TimeInterval) -> Double {
        guard frameCount > 1 else { return 0 }

        if isWavetable {
            let cycle = (elapsedSeconds * wavetableFrequency).truncatingRemainder(dividingBy: 1)
            return min(1, max(0, cycle))
        }

        let playbackFrame = Double(startOffsetFrame) + max(0, elapsedSeconds * max(1, sourceFramesPerSecond))
        let displayFrame: Double

        if isLooped, let loop {
            let start = Double(min(max(0, loop.startFrame), frameCount - 1))
            let end = Double(min(max(loop.endFrame, loop.startFrame + 1), frameCount))
            let length = max(1, end - start)
            if playbackFrame < start {
                displayFrame = playbackFrame
            } else {
                displayFrame = start + (playbackFrame - start).truncatingRemainder(dividingBy: length)
            }
        } else {
            displayFrame = min(Double(frameCount - 1), playbackFrame)
        }

        return min(1, max(0, displayFrame / Double(frameCount - 1)))
    }

    var auditionPlaybackMode: InstrumentAuditionEngine.PlaybackMode {
        isLooped && loop != nil ? .sustained : .oneShot
    }

    var auditionDurationMilliseconds: Int {
        Int(max(1, auditionDurationSeconds * 1_000).rounded(.up))
    }

    var auditionDurationSeconds: Double {
        if isWavetable {
            return oneShotDurationSeconds
        }

        guard isLooped, let loop else {
            return oneShotDurationSeconds
        }

        let start = min(max(0, loop.startFrame), max(0, frameCount - 1))
        let end = min(max(loop.endFrame, start + 1), frameCount)
        guard end > start else {
            return oneShotDurationSeconds
        }

        let loopLength = Double(end - start)
        let preLoopFrames = startOffsetFrame < start ? Double(start - startOffsetFrame) : 0
        return (preLoopFrames + (loopLength * Self.auditionLoopCount)) / max(1, sourceFramesPerSecond)
    }

    var oneShotDurationSeconds: Double {
        if isWavetable {
            return 0.85
        }
        return Double(max(1, frameCount - startOffsetFrame)) / max(1, sourceFramesPerSecond)
    }
}

struct PendingSongOpen: Equatable {
    var url: URL
    var kind: SupportedSongFile

    var actionName: String {
        kind.actionName
    }
}

struct PendingSliceEditorAudioLoad: Equatable {
    var id = UUID()
    var urls: [URL]
}

private extension PaulincheSong {
    func windowTitleSummary(formatLabel: String) -> String {
        let title = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let visibleTitle = title.isEmpty ? "Untitled" : title
        return "\(visibleTitle) (\(formatLabel), \(channelCount) \(Self.plural("Channel", channelCount)), \(patterns.count) \(Self.plural("Pattern", patterns.count)), \(playableInstrumentCount) \(Self.plural("Sample", playableInstrumentCount)))"
    }

    private static func plural(_ singular: String, _ count: Int) -> String {
        count == 1 ? singular : "\(singular)s"
    }

    var playableInstrumentCount: Int {
        instruments.filter(\.isPlayableInInstrumentList).count
    }

    var firstPlayableInstrumentIndex: Int? {
        instruments.firstIndex { $0.isPlayableInInstrumentList }
    }
}

private extension Instrument {
    var isPlayableInInstrumentList: Bool {
        switch self {
            case let .sample(sample):
                !sample.frames.isEmpty
            case .wavetable:
                true
            case .sid:
                // No audition until the SID kernel and chip runtime exist.
                false
        }
    }

    var supportsLoopedPreview: Bool {
        switch self {
            case let .sample(sample):
                sample.loop != nil
            case .wavetable:
                true
            case .sid:
                false
        }
    }

    var usesLoopForAudition: Bool {
        switch self {
            case let .sample(sample):
                sample.loop != nil
            case .wavetable, .sid:
                false
        }
    }
}
