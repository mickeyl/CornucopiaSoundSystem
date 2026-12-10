import Foundation
import PaulincheCore

public enum ControlLampState: String, Codable, Equatable, Sendable {
    case off
    case dim
    case on
    case blink
}

/// Typed lamp identity for `SurfaceSceneChrome.lamps`. Raw values stay the
/// historical wire strings, so encoded scenes remain compatible; the surface
/// adapter matches exhaustively — a new case fails compilation instead of a
/// typo leaving its lamp silently dark.
public enum ControlLampName: String, Codable, CaseIterable, Sendable {
    case mute
    case solo
    case play
    case stop
    case record = "rec"
    case loop
    case metronome
    case navigateUp = "navigateup"
    case navigateDown = "navigatedown"
    case navigateLeft = "navigateleft"
    case navigateRight = "navigateright"
    case clear
    case pageLeft = "pageleft"
    case pageRight = "pageright"
    case presetUp = "presetup"
    case presetDown = "presetdown"
    case undo
    case fixedVelocity = "fixedvel"
    case auditionMode = "auditionmode"
    case padMode = "padmode"
    case plugin
    case pattern
    case scene
    case track
    case browser
    case mixer
    case midi
    case setup
    case function1
    case function2
    case function3
    case function4
    case function5
    case function6
    case function7
    case function8
    case instrument1
    case instrument2
    case instrument3
    case instrument4
    case instrument5
    case instrument6
    case instrument7
    case instrument8
}

public struct ControlSurfaceDeviceCapabilities: Equatable, Sendable {
    public var screenCount: Int
    public var keyCount: Int
    public var padCount: Int
    public var hasLightGuide: Bool
    public var hasTouchStrip: Bool

    public init(
        screenCount: Int,
        keyCount: Int,
        padCount: Int,
        hasLightGuide: Bool,
        hasTouchStrip: Bool
    ) {
        self.screenCount = max(0, screenCount)
        self.keyCount = max(0, keyCount)
        self.padCount = max(0, padCount)
        self.hasLightGuide = hasLightGuide
        self.hasTouchStrip = hasTouchStrip
    }

    public var hasNoteInput: Bool {
        keyCount > 0 || padCount > 0
    }
}

public struct ControlSurfaceDeviceInfo: Equatable, Sendable {
    public var name: String
    public var firmwareVersion: String?
    public var capabilities: ControlSurfaceDeviceCapabilities

    public init(
        name: String,
        firmwareVersion: String? = nil,
        capabilities: ControlSurfaceDeviceCapabilities
    ) {
        self.name = name
        self.firmwareVersion = firmwareVersion
        self.capabilities = capabilities
    }

    /// Compatibility identity for a daemon that predates structured device
    /// information. Such daemons only supported S-Series MK2 hardware.
    public static let legacyKompleteKontrol = ControlSurfaceDeviceInfo(
        name: "KOMPLETE KONTROL MK2",
        capabilities: ControlSurfaceDeviceCapabilities(
            screenCount: 2,
            keyCount: 61,
            padCount: 0,
            hasLightGuide: true,
            hasTouchStrip: true
        )
    )
}

public enum ControlSurfaceConnectionState: Equatable, Sendable {
    case stopped
    case connecting
    case connected(device: ControlSurfaceDeviceInfo)
    /// Daemon session healthy, hardware switched off or unplugged. Kept apart
    /// from `retrying` so the user can tell which side needs attention.
    case hardwareOffline(message: String)
    case retrying(message: String)

    public var isConnected: Bool {
        if case .connected = self { true } else { false }
    }

    public var device: ControlSurfaceDeviceInfo? {
        if case let .connected(device) = self { device } else { nil }
    }

    public var title: String {
        switch self {
            case .stopped:
                "CompleteControl stopped"
            case .connecting:
                "CompleteControl connecting"
            case let .connected(device):
                "\(device.name) connected"
            case .hardwareOffline:
                "CompleteControl hardware off"
            case .retrying:
                "CompleteControl retrying"
        }
    }

    public var detail: String {
        switch self {
            case .stopped:
                "No control surface session"
            case .connecting:
                "Looking for daemon and hardware"
            case let .connected(device):
                if let firmwareVersion = device.firmwareVersion {
                    "\(device.name) surface online, firmware \(firmwareVersion)"
                } else {
                    "\(device.name) surface online"
                }
            case let .hardwareOffline(message):
                message
            case let .retrying(message):
                message
        }
    }
}

public struct ControlSurfaceConfirmation: Equatable, Sendable {
    public var title: String
    public var message: [String]
    public var confirmTitle: String
    public var confirmDetail: String?

    public init(
        title: String,
        message: [String],
        confirmTitle: String,
        confirmDetail: String? = nil
    ) {
        self.title = title
        self.message = message
        self.confirmTitle = confirmTitle
        self.confirmDetail = confirmDetail
    }
}

public enum ControlSurfaceConfirmationResult: Equatable, Sendable {
    case confirmed
    case dismissed
}

public struct ControlRGB: Codable, Equatable, Sendable {
    public var red: UInt8
    public var green: UInt8
    public var blue: UInt8

    public init(red: UInt8, green: UInt8, blue: UInt8) {
        self.red = red
        self.green = green
        self.blue = blue
    }

    public static let off = ControlRGB(red: 0, green: 0, blue: 0)
}

/// Selects where realtime channel meters appear on a connected hardware surface.
/// The value is product-semantic so settings and future hardware adapters share
/// one stable contract without exposing CompleteControl LED identifiers.
public enum ControlSurfaceMeterStyle: String, Codable, CaseIterable, Equatable, Sendable {
    case off
    case functionKeys
    case auroraStrip
}

/// Realtime four-channel meter state, independent of the current surface scene.
/// Levels and peaks are normalized to 0...1; `phase` advances with tracker rows
/// and lets adapters render restrained transport-synchronous ambience.
public struct ControlSurfaceMeterFrame: Equatable, Sendable {
    public var style: ControlSurfaceMeterStyle
    public var levels: [Double]
    public var peaks: [Double]
    public var phase: Double

    public init(
        style: ControlSurfaceMeterStyle,
        levels: [Double],
        peaks: [Double],
        phase: Double = 0
    ) {
        self.style = style
        self.levels = levels.map { min(1, max(0, $0.isFinite ? $0 : 0)) }
        self.peaks = peaks.map { min(1, max(0, $0.isFinite ? $0 : 0)) }
        let finitePhase = phase.isFinite ? phase : 0
        self.phase = finitePhase - floor(finitePhase)
    }
}

public struct ControlDisplayCell: Codable, Equatable, Sendable {
    public var top: String
    public var bottom: String
    public var meter: Double?

    public init(top: String = "", bottom: String = "", meter: Double? = nil) {
        self.top = top
        self.bottom = bottom
        self.meter = meter.map { min(1, max(0, $0)) }
    }
}

public struct ControlSurfaceFrame: Codable, Equatable, Sendable {
    public var status: ControlDisplayCell
    public var cells: [ControlDisplayCell]
    public var lamps: [ControlLampName: ControlLampState]
    public var keyColors: [Int: ControlRGB]

    public init(
        status: ControlDisplayCell = ControlDisplayCell(),
        cells: [ControlDisplayCell] = Array(repeating: ControlDisplayCell(), count: 8),
        lamps: [ControlLampName: ControlLampState] = [:],
        keyColors: [Int: ControlRGB] = [:]
    ) {
        self.status = status
        self.cells = Array(cells.prefix(8))
        while self.cells.count < 8 {
            self.cells.append(ControlDisplayCell())
        }
        self.lamps = lamps
        self.keyColors = keyColors
    }
}

public struct ControlSurfaceInstrumentEditorContext: Equatable, Sendable {
    public var instrumentIndex: Int
    public var instrument: Instrument
    /// Total instruments in the song; drives the preset up/down lamps.
    public var instrumentCount: Int
    /// Song-wide assignments keep both A-H banks identical while an editor
    /// scene owns the displays. Missing entries use index-derived fallbacks.
    public var instrumentColors: [InstrumentColor?]
    /// Body-segment progress: sample position, or the wavetable *bank*
    /// position (latched frame + phase over the frame count) — never raw
    /// oscillator phase, which aliased into jitter on the displays.
    public var playheadProgress: Double?
    /// Progress through a hybrid wavetable's PCM attack region while the
    /// transient still sounds; nil once the voice reaches the body. Mutually
    /// exclusive with `playheadProgress`.
    public var attackPlayheadProgress: Double?
    public var canUndo: Bool
    /// The UNDO button means REDO on the shift layer; its lamp there follows this.
    public var canRedo: Bool
    /// Whether the active region excludes anything — the TRIM soft key's enable state.
    public var canTrim: Bool
    /// App-owned page selection for the hardware wavetable editor.
    public var wavetablePage: SurfaceWavetableEditorPage
    public var sequenceStep: Int
    /// Prompt mirrored from an app-side momentary input-capture control.
    public var inputCaptureOverlay: SurfaceInputCaptureOverlay?

    public init(
        instrumentIndex: Int,
        instrument: Instrument,
        instrumentCount: Int? = nil,
        instrumentColors: [InstrumentColor?] = [],
        playheadProgress: Double? = nil,
        attackPlayheadProgress: Double? = nil,
        canUndo: Bool = false,
        canRedo: Bool = false,
        canTrim: Bool = false,
        wavetablePage: SurfaceWavetableEditorPage = .source,
        sequenceStep: Int = 0,
        inputCaptureOverlay: SurfaceInputCaptureOverlay? = nil
    ) {
        self.instrumentIndex = instrumentIndex
        self.instrument = instrument
        self.instrumentCount = max(instrumentIndex + 1, instrumentCount ?? 0)
        self.instrumentColors = instrumentColors
        self.playheadProgress = playheadProgress.map { min(1, max(0, $0)) }
        self.attackPlayheadProgress = attackPlayheadProgress.map { min(1, max(0, $0)) }
        self.canUndo = canUndo
        self.canRedo = canRedo
        self.canTrim = canTrim
        self.sequenceStep = max(0, sequenceStep)
        self.wavetablePage = wavetablePage
        self.inputCaptureOverlay = inputCaptureOverlay
    }
}

public enum ControlSurfaceSceneID: String, Codable, Equatable, Sendable {
    case tracker
    case instrumentEditor
}

public struct ControlSurfaceProjectionContext: Equatable, Sendable {
    public var state: PaulincheAppState
    public var instrumentEditor: ControlSurfaceInstrumentEditorContext?
    public var uiState: SurfaceUIState

    public init(
        state: PaulincheAppState,
        instrumentEditor: ControlSurfaceInstrumentEditorContext? = nil,
        uiState: SurfaceUIState = SurfaceUIState()
    ) {
        self.state = state
        self.instrumentEditor = instrumentEditor
        self.uiState = uiState
    }
}

public enum ControlSurfaceSceneSource: Equatable, Sendable {
    case tracker(PaulincheAppState)
    case instrumentEditor(ControlSurfaceInstrumentEditorContext)

    public var id: ControlSurfaceSceneID {
        switch self {
            case .tracker:
                .tracker
            case .instrumentEditor:
                .instrumentEditor
        }
    }

    var priority: Int {
        switch self {
            case .tracker:
                0
            case .instrumentEditor:
                100
        }
    }
}

public enum ControlSurfaceTrace {
    private static let environment = ProcessInfo.processInfo.environment
    private static let lock = NSLock()

    public static var isEnabled: Bool {
        environment["PAULINCHE_SURFACE_TRACE"] == "1" || environment["PAULINCHE_SURFACE_TRACE_FILE"] != nil
    }

    public static func log(_ message: @autoclosure () -> String) {
        guard isEnabled else { return }
        lock.lock()
        defer { lock.unlock() }
        let line = "[PaulincheSurface] \(Date().timeIntervalSince1970) \(message())\n"
        if let path = environment["PAULINCHE_SURFACE_TRACE_FILE"] {
            let url = URL(fileURLWithPath: path)
            let data = Data(line.utf8)
            if FileManager.default.fileExists(atPath: path),
               let handle = try? FileHandle(forWritingTo: url) {
                defer { try? handle.close() }
                _ = try? handle.seekToEnd()
                try? handle.write(contentsOf: data)
            } else {
                try? data.write(to: url)
            }
        } else {
            FileHandle.standardError.write(Data(line.utf8))
        }
    }

    public static func signature(_ frame: ControlSurfaceFrame) -> String {
        let cells = ([frame.status] + frame.cells).enumerated().map { index, cell in
            let meter = cell.meter.map { String(format: "%.2f", $0) } ?? "--"
            return "\(index):\(cell.top)|\(cell.bottom)|\(meter)"
        }.joined(separator: " / ")
        let lamps = frame.lamps.map { "\($0.key.rawValue)=\($0.value.rawValue)" }.sorted().joined(separator: ",")
        return "cells[\(cells)] lamps[\(lamps)] keys=\(frame.keyColors.count)"
    }
}

/// A MIDI channel message that carries continuous expression rather than a discrete
/// note or surface control — the keybed's aftertouch, mod wheel/CC, and pitch bend.
public enum MIDIExpressionKind: Equatable, Sendable {
    case pressure
    case pitchBend
    case controlChange(controller: Int)
}

public enum ControlSurfaceNavigationDirection: Equatable, Sendable {
    case up
    case down
    case left
    case right
}

public enum ControlSurfacePageDirection: Equatable, Sendable {
    case previous
    case next
}

/// Closed semantic vocabulary for discrete control-surface input. Associated
/// values carry dynamic identity without encoding it into strings that must be
/// normalized or parsed again at the app boundary.
public enum ControlSurfaceAction: Equatable, Sendable {
    case command(PaulincheCommandID)
    case scene(ControlSurfaceSceneButton)
    case softKey(index: Int, layer: SurfaceSoftKeyLayer)
    case selectInstrument(index: Int)
    case navigate(ControlSurfaceNavigationDirection)
    case page(ControlSurfacePageDirection)
    case setNoteInputOctave(Int)
    case togglePerformancePadLayout
    case togglePerformancePadPolyphony
    case toggleFixedVelocity
    case undo
    case redo

    public var commandID: PaulincheCommandID? {
        if case let .command(commandID) = self { commandID } else { nil }
    }

    public var diagnosticName: String {
        switch self {
            case let .command(commandID):
                commandID.rawValue
            case let .scene(scene):
                scene.rawValue
            case let .softKey(index, layer):
                switch layer {
                    case .base: "soft\(index + 1)"
                    case .shift: "shift soft\(index + 1)"
                    case .command: "command soft\(index + 1)"
                }
            case let .selectInstrument(index):
                "instrument \(index + 1)"
            case let .navigate(direction):
                "navigate \(direction)"
            case let .page(direction):
                "page \(direction)"
            case let .setNoteInputOctave(octave):
                "root octave \(octave)"
            case .togglePerformancePadLayout:
                "pad layout"
            case .togglePerformancePadPolyphony:
                "pad polyphony"
            case .toggleFixedVelocity:
                "fixed velocity"
            case .undo:
                "undo"
            case .redo:
                "redo"
        }
    }
}

public enum ControlSurfacePadPhase: Equatable, Sendable {
    case down(velocity: UInt8)
    case up
}

public enum ControlSurfaceEvent: Equatable, Sendable {
    case encoder(index: Int, delta: Int)
    case encoderTouch(index: Int, touching: Bool)
    /// Two touch-downs within the surface's double-touch window — the
    /// "back to default" gesture; what "default" means is the scene's call.
    case encoderDoubleTouch(index: Int)
    case mainEncoder(delta: Int)
    case button(action: ControlSurfaceAction, pressed: Bool)
    case performancePad(index: Int, phase: ControlSurfacePadPhase)
    case strip(value: Double)
    case noteOn(note: Note, velocity: UInt8)
    case noteOff(note: Note)
    case midiExpression(kind: MIDIExpressionKind, value: Int)

    /// Whether this event originates from the physical MIDI/keybed input path
    /// (as opposed to the hardware surface's buttons/encoders), for UI that wants
    /// to react to "any MIDI input" regardless of what kind of message it was.
    public var isMIDIActivity: Bool {
        switch self {
            case .noteOn, .noteOff, .performancePad, .midiExpression, .strip:
                true
            case .button, .mainEncoder, .encoder, .encoderTouch, .encoderDoubleTouch:
                false
        }
    }
}

public struct ControlSurfaceIdentityCredits: Equatable, Sendable {
    public var copyrightLine: String
    public var versionLine: String

    public init(copyrightLine: String, versionLine: String) {
        self.copyrightLine = copyrightLine
        self.versionLine = versionLine
    }
}

public protocol PaulincheControlSurfacePort: AnyObject, Sendable {
    var connectionState: ControlSurfaceConnectionState { get }
    var connectionStates: AsyncStream<ControlSurfaceConnectionState> { get }

    func render(_ scene: SurfaceScene)
    func render(_ frame: ControlSurfaceFrame)
    /// Realtime channel levels, independent of scene/display rendering. Nil
    /// removes meter feedback and restores scene-owned hardware indicators.
    func renderPlaybackMeters(_ frame: ControlSurfaceMeterFrame?)
    /// Realtime audible notes, independent of scene rendering. A non-nil empty
    /// frame deliberately darkens the guide; nil restores scene-owned colors.
    func renderPlaybackLightGuide(_ frame: ControlSurfaceLightGuideFrame?)
    /// Present the ABOUT identity artwork across both displays (SETUP scene).
    func showAbout(artwork: Data?)
    /// Present a hardware-owned confirmation scene. The caller restores the
    /// product scene after receiving the result through the completion handler.
    func presentConfirmation(
        _ confirmation: ControlSurfaceConfirmation,
        completion: @escaping @MainActor @Sendable (ControlSurfaceConfirmationResult) -> Void
    )
}

public extension PaulincheControlSurfacePort {
    func render(_ scene: SurfaceScene) {
        render(ControlSurfaceProjector.frame(for: scene))
    }

    func renderPlaybackMeters(_ frame: ControlSurfaceMeterFrame?) {
        _ = frame
    }

    func renderPlaybackLightGuide(_ frame: ControlSurfaceLightGuideFrame?) {
        _ = frame
    }

    func showAbout(artwork: Data?) {
        _ = artwork
    }

    func presentConfirmation(
        _ confirmation: ControlSurfaceConfirmation,
        completion: @escaping @MainActor @Sendable (ControlSurfaceConfirmationResult) -> Void
    ) {
        _ = confirmation
        Task { @MainActor in
            completion(.dismissed)
        }
    }
}

public enum ControlSurfaceProjector {
    public static func frame(
        for state: PaulincheAppState,
        instrumentEditor editor: ControlSurfaceInstrumentEditorContext? = nil
    ) -> ControlSurfaceFrame {
        frame(for: ControlSurfaceProjectionContext(state: state, instrumentEditor: editor))
    }

    public static func frame(for context: ControlSurfaceProjectionContext) -> ControlSurfaceFrame {
        frame(for: activeScene(in: context))
    }

    public static func activeScene(in context: ControlSurfaceProjectionContext) -> SurfaceScene {
        surfaceScene(for: activeSceneSource(in: context), uiState: context.uiState)
    }

    public static func surfaceScene(for context: ControlSurfaceProjectionContext) -> SurfaceScene {
        activeScene(in: context)
    }

    public static func activeSceneSource(in context: ControlSurfaceProjectionContext) -> ControlSurfaceSceneSource {
        sceneCandidates(in: context).max { lhs, rhs in
            lhs.priority < rhs.priority
        } ?? .tracker(context.state)
    }

    public static func surfaceScene(
        for source: ControlSurfaceSceneSource,
        uiState: SurfaceUIState = SurfaceUIState()
    ) -> SurfaceScene {
        let scene: SurfaceScene
        let instrumentCount: Int
        let selectedInstrument: Int?
        let performanceInstrument: Int?
        let instrumentColors: [InstrumentColor?]
        switch source {
            case let .tracker(state):
                scene = uiState.mode == .song
                    ? songScene(state, uiState: uiState)
                    : trackerScene(state, uiState: uiState)
                instrumentCount = state.song.instruments.count
                selectedInstrument = state.selectedInstrument
                performanceInstrument = state.selectedInstrument ?? state.cell()?.instrument
                instrumentColors = state.song.instruments.map(\.color)
            case let .instrumentEditor(editor):
                scene = instrumentEditorScene(editor, uiState: uiState)
                instrumentCount = editor.instrumentCount
                selectedInstrument = editor.instrumentIndex
                performanceInstrument = editor.instrumentIndex
                instrumentColors = editor.instrumentColors
        }
        var withInstruments = applyingInstrumentShortcuts(
            to: scene,
            instrumentCount: instrumentCount,
            selectedInstrument: selectedInstrument,
            instrumentColors: instrumentColors
        )
        withInstruments.chrome.noteInputOctave = uiState.noteInputOctave
        withInstruments.chrome.padColors = performancePadColors(
            mode: uiState.performancePadMode,
            velocities: uiState.performancePadVelocities,
            instrumentCount: instrumentCount,
            selectedInstrument: performanceInstrument,
            instrumentColors: instrumentColors
        )
        return applyingSceneNavigation(to: withInstruments, source: source)
    }

    private static func performancePadColors(
        mode: PerformancePadMode,
        velocities: [Int: UInt8],
        instrumentCount: Int,
        selectedInstrument: Int?,
        instrumentColors: [InstrumentColor?]
    ) -> [Int: ControlLightGuideColor] {
        var colors: [Int: ControlLightGuideColor] = [:]
        switch mode {
            case .drumKit:
                for index in 0..<min(16, instrumentCount) {
                    let assigned = instrumentColors.indices.contains(index) ? instrumentColors[index] : nil
                    let base = InstrumentLightGuidePalette.color(
                        forInstrumentIndex: index,
                        assignedColor: assigned
                    )
                    colors[index] = ControlLightGuideColor(
                        color: base.color,
                        intensity: velocities[index].map(performancePadHitIntensity) ?? 0
                    )
                }

            case .chromaticMonophonic, .chromaticPolyphonic:
                guard let selectedInstrument,
                      selectedInstrument < instrumentCount
                else { return [:] }
                let assigned = instrumentColors.indices.contains(selectedInstrument)
                    ? instrumentColors[selectedInstrument]
                    : nil
                let base = InstrumentLightGuidePalette.color(
                    forInstrumentIndex: selectedInstrument,
                    assignedColor: assigned
                )
                for (index, velocity) in velocities where (0..<16).contains(index) {
                    colors[index] = ControlLightGuideColor(
                        color: base.color,
                        intensity: performancePadHitIntensity(velocity)
                    )
                }
        }
        return colors
    }

    private static func performancePadHitIntensity(_ velocity: UInt8) -> UInt8 {
        UInt8(1 + ((Int(max(1, velocity)) - 1) * 3 / 127))
    }

    private static let instrumentShortcutLamps: [ControlLampName] = [
        .instrument1, .instrument2, .instrument3, .instrument4,
        .instrument5, .instrument6, .instrument7, .instrument8,
    ]

    /// Projects the same eight physical shortcuts in two banks. The group
    /// buttons are a hardware detail owned by CompleteControl; Paulinche only
    /// publishes instrument slots, their colors, and their availability.
    private static func applyingInstrumentShortcuts(
        to scene: SurfaceScene,
        instrumentCount: Int,
        selectedInstrument: Int?,
        instrumentColors: [InstrumentColor?]
    ) -> SurfaceScene {
        var result = scene
        for (slot, lamp) in instrumentShortcutLamps.enumerated() {
            applyInstrumentShortcut(
                lamp,
                instrumentIndex: slot,
                instrumentCount: instrumentCount,
                selectedInstrument: selectedInstrument,
                assignedColor: instrumentColors.indices.contains(slot) ? instrumentColors[slot] : nil,
                states: &result.chrome.lamps,
                colors: &result.chrome.lampColors
            )
            applyInstrumentShortcut(
                lamp,
                instrumentIndex: slot + instrumentShortcutLamps.count,
                instrumentCount: instrumentCount,
                selectedInstrument: selectedInstrument,
                assignedColor: instrumentColors.indices.contains(slot + instrumentShortcutLamps.count)
                    ? instrumentColors[slot + instrumentShortcutLamps.count]
                    : nil,
                states: &result.chrome.shiftLamps,
                colors: &result.chrome.shiftLampColors
            )
        }
        return result
    }

    private static func applyInstrumentShortcut(
        _ lamp: ControlLampName,
        instrumentIndex: Int,
        instrumentCount: Int,
        selectedInstrument: Int?,
        assignedColor: InstrumentColor?,
        states: inout [ControlLampName: ControlLampState],
        colors: inout [ControlLampName: ControlRGB]
    ) {
        guard instrumentIndex < instrumentCount else {
            states[lamp] = .off
            colors.removeValue(forKey: lamp)
            return
        }
        states[lamp] = selectedInstrument == instrumentIndex ? .on : .dim
        colors[lamp] = InstrumentLightGuidePalette.color(
            forInstrumentIndex: instrumentIndex,
            assignedColor: assignedColor
        ).color
    }

    private static func applyingSceneNavigation(
        to scene: SurfaceScene,
        source: ControlSurfaceSceneSource
    ) -> SurfaceScene {
        var result = scene
        var available: Set<ControlSurfaceSceneButton> = [.scene, .pattern, .setup]
        switch source {
            case let .tracker(state):
                if !state.song.instruments.isEmpty { available.insert(.plugin) }
            case .instrumentEditor:
                available.insert(.plugin)
        }
        result.navigation = SurfaceSceneNavigation(active: scene.navigation.active, available: available)
        result.chrome.lamps.merge(result.navigation.lampStates) { _, centralized in centralized }
        return result
    }

    public static func frame(for scene: SurfaceScene) -> ControlSurfaceFrame {
        ControlSurfaceFrame(
            status: ControlDisplayCell(
                top: scene.chrome.title,
                bottom: scene.chrome.subtitle,
                meter: scene.chrome.progress
            ),
            cells: frameCells(for: scene),
            lamps: scene.chrome.lamps,
            keyColors: scene.chrome.keyColors
        )
    }

    private static func sceneCandidates(in context: ControlSurfaceProjectionContext) -> [ControlSurfaceSceneSource] {
        var scenes: [ControlSurfaceSceneSource] = [.tracker(context.state)]
        if let instrumentEditor = context.instrumentEditor {
            scenes.append(.instrumentEditor(instrumentEditor))
        }
        return scenes
    }

    /// The pattern window mirrors the widget-lab tracker: 13 visible rows with the
    /// cursor centered (slot 6), clamped at the pattern edges.
    public static let visiblePatternRowCount = 13

    private static func songScene(_ state: PaulincheAppState, uiState: SurfaceUIState) -> SurfaceScene {
        let orderCount = max(1, state.song.orders.count)
        let selectedOrder = min(max(0, state.cursor.order), orderCount - 1)

        let orders: [SurfaceArrangementOrderRow] = state.song.orders.enumerated().map { index, entry in
            let pattern = state.song.patterns.first { $0.id == entry.patternID }
            return SurfaceArrangementOrderRow(
                patternLabel: orderPatternLabel(entry, pattern: pattern),
                length: pattern?.rows.count ?? 0,
                repeatCount: entry.repeatCount,
                isPlaying: state.playback.isPlaying && index == state.cursor.order
            )
        }

        let selectedPattern = state.song.orders.indices.contains(selectedOrder)
            ? state.song.patterns.first { $0.id == state.song.orders[selectedOrder].patternID }
            : nil
        // The right screen previews the selected order's pattern with the very
        // same projection the pattern editor uses (cursor.order is the selected
        // order in song mode), so it renders identically.
        let grid = patternGridContent(state, uiState: uiState)
        let repeatCount = state.song.orders.indices.contains(selectedOrder) ? state.song.orders[selectedOrder].repeatCount : 1

        let editParameters = [
            SurfaceParameter(label: "PATTERN", icon: .pattern, value: selectedPattern.map { "\($0.id)" } ?? "--"),
            SurfaceParameter(label: "REPEAT", icon: .repeatCount, value: "x\(repeatCount)", isFocused: true),
            SurfaceParameter(label: "LEN", icon: .length, value: "\(grid.rowCount)"),
            SurfaceParameter(label: "POS", icon: .position, value: String(format: "%02d", selectedOrder)),
        ]

        return SurfaceScene(
            id: .tracker,
            mode: .song,
            chrome: SurfaceSceneChrome(
                title: compact(state.song.title, fallback: "PAULINCH"),
                subtitle: String(format: "ORD %02d/%02d", selectedOrder + 1, orderCount),
                progress: Double(selectedOrder) / Double(max(1, orderCount - 1)),
                heldCommandLayer: arrangementCommandLayer(state),
                lamps: [
                    .play: state.playback.isPlaying ? .on : .dim,
                    .stop: state.playback.isTransportActive ? .dim : .on,
                    .record: state.playback.isRecording ? .on : .dim,
                    .loop: state.playback.isLooping ? .on : .dim,
                    .metronome: state.playback.isMetronomeEnabled ? .on : .dim,
                    .undo: uiState.canUndo ? .dim : .off,
                    .auditionMode: auditionModeLamp(uiState.auditionVoiceMode),
                    .padMode: uiState.performancePadMode == .drumKit ? .on : .dim,
                    .navigateUp: selectedOrder > 0 ? .dim : .off,
                    .navigateDown: selectedOrder < orderCount - 1 ? .dim : .off,
                ],
                shiftLamps: [
                    .play: state.playback.isPlaying ? .on : .dim,
                    .record: uiState.isCountingIn ? .blink : .dim,
                    .undo: uiState.canRedo ? .dim : .off,
                    .padMode: uiState.performancePadMode == .chromaticPolyphonic ? .on : .dim,
                ],
                keyColors: [:]
            ),
            content: .song(SurfaceArrangementScene(
                selectedOrderIndex: selectedOrder,
                isPlaying: state.playback.isPlaying,
                orders: orders,
                editParameters: editParameters,
                previewTitle: grid.patternName,
                previewRows: grid.rows,
                previewChannels: grid.channels,
                previewSelectedRowIndex: state.cursor.row,
                previewRowCount: grid.rowCount,
                previewRowActivity: grid.rowActivity,
                previewBeatInterval: 4
            ))
        )
    }

    private struct PatternGridContent {
        var rows: [SurfacePatternRow]
        var rowActivity: [Bool]
        var channels: [SurfaceChannelSummary]
        var rowCount: Int
        var visibleRowStart: Int
        var patternName: String
    }

    /// The pattern grid the cursor sits on, windowed to the visible rows — shared
    /// by the pattern editor's grid and the arrangement's read-only preview.
    private static func patternGridContent(_ state: PaulincheAppState, uiState: SurfaceUIState) -> PatternGridContent {
        let currentPattern = state.currentPatternIndex.map { state.song.patterns[$0] }
        let rowCount = max(1, currentPattern?.rows.count ?? PaulincheConstants.defaultPatternRows)
        let currentRow = currentPattern?.rows.indices.contains(state.cursor.row) == true
            ? currentPattern?.rows[state.cursor.row]
            : nil
        let visibleChannelCount = min(state.song.channelCount, 4)
        let channelPageStart = uiState.patternChannelPage * 4
        let visibleRowStart = min(
            max(0, state.cursor.row - visiblePatternRowCount / 2),
            max(0, rowCount - visiblePatternRowCount)
        )
        let visibleRows: [SurfacePatternRow] = (visibleRowStart..<min(rowCount, visibleRowStart + visiblePatternRowCount)).map { rowIndex in
            let row = currentPattern?.rows.indices.contains(rowIndex) == true ? currentPattern?.rows[rowIndex] : nil
            let cells = (0..<visibleChannelCount).map { visibleChannel -> SurfacePatternCell in
                let channel = channelPageStart + visibleChannel
                guard let row, row.cells.indices.contains(channel) else { return SurfacePatternCell() }
                return gridCell(row.cells[channel])
            }
            return SurfacePatternRow(index: rowIndex, channelCells: cells)
        }
        let rowActivity = currentPattern?.rows.map { row in
            row.cells.contains { !$0.isEmpty }
        } ?? []
        let channels: [SurfaceChannelSummary] = (0..<visibleChannelCount).map { channel in
            let absoluteChannel = channelPageStart + channel
            let cell = currentRow?.cells.indices.contains(absoluteChannel) == true ? currentRow?.cells[absoluteChannel] : nil
            return SurfaceChannelSummary(
                index: absoluteChannel,
                label: "CHANNEL \(absoluteChannel + 1)",
                value: cellSummary(cell),
                isSelected: absoluteChannel == state.cursor.channel,
                isMuted: state.playback.mutedChannels.contains(absoluteChannel),
                isSoloed: state.playback.soloedChannels.contains(absoluteChannel)
            )
        }
        return PatternGridContent(
            rows: visibleRows,
            rowActivity: rowActivity,
            channels: channels,
            rowCount: rowCount,
            visibleRowStart: visibleRowStart,
            patternName: currentPattern?.name ?? ""
        )
    }

    private static func orderPatternLabel(_ entry: OrderEntry, pattern: Pattern?) -> String {
        guard let pattern else { return "—" }
        let name = pattern.name.trimmingCharacters(in: .whitespacesAndNewlines)
        return name.isEmpty ? "PAT \(pattern.id)" : name
    }

    private static func arrangementCommandLayer(_ state: PaulincheAppState) -> SurfaceHeldCommandLayer {
        SurfaceHeldCommandLayer(
            trigger: .scene,
            title: "Arrangement Commands",
            commands: [
                SurfaceHeldCommand(index: 0, label: "NEW", detail: "Blank pattern", commandID: .appendPattern),
                SurfaceHeldCommand(index: 1, label: "DUP", detail: "Independent", commandID: .duplicateCurrentPattern),
                SurfaceHeldCommand(index: 2, label: "REUSE", detail: "Linked data", commandID: .reuseCurrentPattern),
                SurfaceHeldCommand(
                    index: 3,
                    label: "CLEAR",
                    detail: "All linked",
                    commandID: .clearCurrentPattern,
                    isEnabled: currentPatternHasEvents(state),
                    isDestructive: true
                ),
                SurfaceHeldCommand(
                    index: 4,
                    label: "MOVE-",
                    detail: "Earlier",
                    commandID: .moveOrderUp,
                    isEnabled: state.cursor.order > 0
                ),
                SurfaceHeldCommand(
                    index: 5,
                    label: "MOVE+",
                    detail: "Later",
                    commandID: .moveOrderDown,
                    isEnabled: state.cursor.order < state.song.orders.count - 1
                ),
                SurfaceHeldCommand(
                    index: 7,
                    label: "DEL POS",
                    detail: "Keep pattern",
                    commandID: .deleteCurrentOrder,
                    isEnabled: state.song.orders.count > 1,
                    isDestructive: true
                ),
            ]
        )
    }

    private static func trackerScene(_ state: PaulincheAppState, uiState: SurfaceUIState) -> SurfaceScene {
        let orderCount = max(1, state.song.orders.count)
        let selectedCell = state.cell()
        let subtitle = String(
            format: "POS %02d/%02d %@",
            state.cursor.order + 1,
            orderCount,
            state.cursor.field.shortLabel
        )
        let grid = patternGridContent(state, uiState: uiState)
        let rowCount = grid.rowCount
        let editCells = [
            SurfaceParameter(
                label: fieldLabel(.note),
                icon: .note,
                value: noteSummary(selectedCell),
                level: fieldMeter(.note, state: state),
                isFocused: state.cursor.field == .note
            ),
            SurfaceParameter(
                label: fieldLabel(.instrument),
                icon: .instrument,
                value: instrumentSummary(selectedCell, state: state),
                level: fieldMeter(.instrument, state: state),
                isFocused: state.cursor.field == .instrument
            ),
            SurfaceParameter(
                label: fieldLabel(.volume),
                icon: .volume,
                value: selectedCell?.volume.map { "\($0)" } ?? "--",
                level: fieldMeter(.volume, state: state),
                isFocused: state.cursor.field == .volume
            ),
            SurfaceParameter(
                label: fieldLabel(.effectCommand),
                icon: .effect,
                value: effectSummary(selectedCell),
                level: effectMeter(state),
                isFocused: state.cursor.field == .effectCommand || state.cursor.field == .effectArgument
            ),
        ]
        return SurfaceScene(
            id: .tracker,
            mode: .pattern,
            chrome: SurfaceSceneChrome(
                title: compact(state.song.title, fallback: "PAULINCH"),
                subtitle: subtitle,
                progress: Double(state.cursor.row) / Double(max(1, rowCount - 1)),
                softKeys: patternSoftKeys(),
                shiftSoftKeys: [
                    SurfaceSoftKey(
                        index: 7,
                        label: "CONT",
                        commandID: .applyPatternContinuation,
                        isEnabled: rowCount > 0
                    ),
                ],
                heldCommandLayer: patternCommandLayer(state),
                lamps: [
                    .mute: state.playback.mutedChannels.contains(state.cursor.channel) ? .on : .dim,
                    .solo: state.playback.soloedChannels.contains(state.cursor.channel) ? .on : .dim,
                    .play: state.playback.isPlaying ? .on : .dim,
                    .stop: state.playback.isTransportActive ? .dim : .on,
                    .record: state.playback.isRecording ? .on : .dim,
                    .loop: state.playback.isLooping ? .on : .dim,
                    .metronome: state.playback.isMetronomeEnabled ? .on : .dim,
                    .navigateUp: state.cursor.row > 0 ? .dim : .off,
                    .navigateDown: state.cursor.row < rowCount - 1 ? .dim : .off,
                    .navigateLeft: state.cursor.channel > 0 ? .dim : .off,
                    .navigateRight: state.cursor.channel < state.song.channelCount - 1 ? .dim : .off,
                    .clear: .dim,
                    .presetUp: (state.selectedInstrument ?? 0) > 0 ? .dim : .off,
                    .presetDown: (state.selectedInstrument ?? -1) + 1 < state.song.instruments.count ? .dim : .off,
                    .undo: uiState.canUndo ? .dim : .off,
                    .fixedVelocity: uiState.isFixedVelocityEnabled ? .on : .dim,
                    .auditionMode: auditionModeLamp(uiState.auditionVoiceMode),
                    .padMode: uiState.performancePadMode == .drumKit ? .on : .dim,
                ],
                // The exclusive layer is a complete truth table: only these
                // advertised alternates bind while SHIFT is held.
                shiftLamps: [
                    .play: state.playback.isPlaying ? .on : .dim,
                    .undo: uiState.canRedo ? .dim : .off,
                    .record: uiState.isCountingIn ? .blink : .dim,
                    .clear: .dim,
                    .padMode: uiState.performancePadMode == .chromaticPolyphonic ? .on : .dim,
                ],
                keyColors: keyColors(for: selectedCell)
            ),
            content: .pattern(SurfacePatternScene(
                orderIndex: state.cursor.order,
                orderCount: orderCount,
                patternIndex: state.currentPatternIndex ?? 0,
                rowIndex: state.cursor.row,
                rowCount: rowCount,
                visibleRowStart: grid.visibleRowStart,
                channelPage: uiState.patternChannelPage,
                fieldLabel: state.cursor.field.shortLabel,
                isPlaying: state.playback.isPlaying,
                instrumentLabel: instrumentLabel(state),
                rows: grid.rows,
                rowActivity: grid.rowActivity,
                channels: grid.channels,
                editParameters: editCells,
                rowInfo: patternRowInfo(for: selectedCell, state: state)
            ))
        )
    }

    private static func patternRowInfo(
        for cell: PatternCell?,
        state: PaulincheAppState
    ) -> [SurfacePatternRowInfo] {
        [
            patternInstrumentInfo(for: cell, state: state),
            patternVolumeInfo(for: cell),
            patternEffectInfo(for: cell),
        ]
    }

    private static func patternInstrumentInfo(
        for cell: PatternCell?,
        state: PaulincheAppState
    ) -> SurfacePatternRowInfo {
        guard let index = cell?.instrument else {
            return SurfacePatternRowInfo(
                kind: .instrument,
                label: "INSTRUMENT",
                value: "--  No instrument command",
                detail: "The current voice or insert instrument remains active"
            )
        }
        guard state.song.instruments.indices.contains(index) else {
            return SurfacePatternRowInfo(
                kind: .instrument,
                label: "INSTRUMENT",
                value: String(format: "%02d  Missing instrument", index + 1),
                detail: "This row references an unavailable instrument slot"
            )
        }

        let instrument = state.song.instruments[index]
        let value = String(format: "%02d  %@", index + 1, instrument.name)
        let detail: String = switch instrument {
            case let .sample(sample):
                sampleRowDetail(sample)
            case let .wavetable(wavetable):
                "Wavetable · \(wavetable.waveform.rawValue) · \(wavetable.frameCount)x\(wavetable.frameSize)"
            case let .sid(sid):
                "SID · \(sid.sequence.steps.count) step\(sid.sequence.steps.count == 1 ? "" : "s")"
        }
        return SurfacePatternRowInfo(kind: .instrument, label: "INSTRUMENT", value: value, detail: detail)
    }

    private static func sampleRowDetail(_ sample: SampleInstrument) -> String {
        let rate = sample.metadata.sampleRate >= 1_000
            ? String(format: "%.1f kHz", sample.metadata.sampleRate / 1_000)
            : "\(Int(sample.metadata.sampleRate.rounded())) Hz"
        return "Sample · \(rate) · \(sample.loop == nil ? "one-shot" : "looped")"
    }

    private static func patternVolumeInfo(for cell: PatternCell?) -> SurfacePatternRowInfo {
        guard let volume = cell?.volume else {
            return SurfacePatternRowInfo(
                kind: .volume,
                label: "VOLUME",
                value: "--",
                detail: "No row volume"
            )
        }
        let percent = Int((Double(volume) / 64 * 100).rounded())
        return SurfacePatternRowInfo(
            kind: .volume,
            label: "VOLUME",
            value: "\(volume) / 64",
            detail: "\(percent)% tracker level"
        )
    }

    private static func patternEffectInfo(for cell: PatternCell?) -> SurfacePatternRowInfo {
        guard let effect = cell?.effect else {
            return SurfacePatternRowInfo(
                kind: .effect,
                label: "EFFECT",
                value: "---  No effect command",
                detail: "No new effect starts on this row"
            )
        }
        let raw = "\(effect.code)\(String(format: "%02X", effect.argument))"
        let explanation = effectExplanation(effect)
        return SurfacePatternRowInfo(
            kind: .effect,
            label: "EFFECT",
            value: "\(raw)  \(explanation.title)",
            detail: explanation.detail
        )
    }

    private static func effectExplanation(_ effect: EffectCommand) -> (title: String, detail: String) {
        let argument = effect.argument
        let x = Int(argument >> 4)
        let y = Int(argument & 0x0F)
        switch effect.code.uppercased() {
            case "0":
                return argument == 0
                    ? ("Arpeggio off", "Stops the current arpeggio")
                    : ("Arpeggio", "Cycles the note, +\(x) and +\(y) semitones")
            case "1":
                return ("Pitch slide up", argument == 0 ? "Continues the previous slide speed" : "Pitch rises at speed \(argument) per tick")
            case "2":
                return ("Pitch slide down", argument == 0 ? "Continues the previous slide speed" : "Pitch falls at speed \(argument) per tick")
            case "3":
                return ("Tone portamento", argument == 0 ? "Continues the legato glide to the target note" : "Legato glide to the target note · speed \(argument)")
            case "G":
                let rate = effect.tonePortamentoRate ?? 0
                return ("Precise glide", "Native legato glide · \(String(format: "%.3f", rate)) periods per tick · OCS live")
            case "H":
                let multiplier = effect.rhythmicGateMultiplier ?? 1
                let mask = effect.rhythmicGateMask ?? 0
                return (
                    "Fast rhythmic gate",
                    "Native \(multiplier)× gate · row mask \(String(format: "%X", mask)) · OCS live"
                )
            case "L":
                return ("Legato tie", "Lands on the note at once · no retrigger · OCS live")
            case "I":
                return (
                    "Paulinche note off",
                    "Native release · \(argument) OCS ticks · host envelope + OCS live"
                )
            case "4":
                return ("Vibrato", "Pitch wobble · speed \(continuedNibble(x)) · depth \(continuedNibble(y))")
            case "5":
                return ("Portamento + volume", "Continues the glide · \(volumeSlideDetail(x: x, y: y)) · host only")
            case "6":
                return ("Vibrato + volume", "Continues vibrato · \(volumeSlideDetail(x: x, y: y)) · host only")
            case "7":
                return ("Tremolo", "Volume wobble · speed \(continuedNibble(x)) · depth \(continuedNibble(y))")
            case "9":
                let frames = effect.exactSampleOffsetFrame ?? Int(argument) * EffectCommand.sampleOffsetQuantumFrames
                return ("Sample offset", "Starts the sample at frame \(frames) · host only")
            case "A":
                return ("Volume slide", volumeSlideDetail(x: x, y: y))
            case "B":
                return ("Position jump", "Continues at order index \(argument), row 0")
            case "C":
                return ("Set volume", "Sets tracker volume to \(min(64, Int(argument))) / 64")
            case "D":
                return ("Pattern break", "Continues at row \(x * 10 + y) of the next order")
            case "E":
                return extendedEffectExplanation(subcommand: x, value: y)
            case "F":
                return argument < 0x20
                    ? ("Set speed", "\(argument) ticks per row; song groove can override this")
                    : ("Set tempo", "\(argument) BPM · host only on Amiga OCS")
            default:
                return ("Unknown effect", "Command \(effect.code), argument \(String(format: "%02X", argument))")
        }
    }

    private static func extendedEffectExplanation(subcommand: Int, value: Int) -> (title: String, detail: String) {
        switch subcommand {
            case 0x1: ("Fine pitch slide up", "Raises pitch by \(value) once · host only")
            case 0x2: ("Fine pitch slide down", "Lowers pitch by \(value) once · host only")
            case 0x3: ("Glissando", value == 0 ? "Disables semitone steps · host only" : "Quantizes portamento to semitone steps · host only")
            case 0x4: ("Vibrato waveform", "Selects waveform \(value) · host only")
            case 0x6: ("Pattern loop", value == 0 ? "Marks the loop start · host only" : "Repeats the marked section \(value) times · host only")
            case 0x7: ("Tremolo waveform", "Selects waveform \(value) · host only")
            case 0x9: ("Note retrigger", "Retriggers every \(value) ticks · host only")
            case 0xA: ("Fine volume slide up", "Raises volume by \(value) once · host only")
            case 0xB: ("Fine volume slide down", "Lowers volume by \(value) once · host only")
            case 0xC: ("Note cut", "Cuts the note at tick \(value) · host only")
            case 0xD: ("Note delay", "Starts the note at tick \(value) · host only")
            default: ("Extended effect", "Subcommand \(String(format: "%X", subcommand)), value \(value) · host only")
        }
    }

    private static func continuedNibble(_ value: Int) -> String {
        value == 0 ? "continue" : "\(value)"
    }

    private static func volumeSlideDetail(x: Int, y: Int) -> String {
        if x > 0 { return "Volume +\(x) per tick" }
        if y > 0 { return "Volume -\(y) per tick" }
        return "Continues the previous volume slide"
    }

    private static func instrumentEditorScene(
        _ editor: ControlSurfaceInstrumentEditorContext,
        uiState: SurfaceUIState
    ) -> SurfaceScene {
        switch editor.instrument {
            case let .sample(sample):
                sampleInstrumentEditorScene(editor, sample: sample, uiState: uiState)
            case let .wavetable(wavetable):
                wavetableInstrumentEditorScene(editor, wavetable: wavetable, uiState: uiState)
            case let .sid(sid):
                sidInstrumentEditorScene(editor, sid: sid, uiState: uiState)
        }
    }

    /// SID instruments have no hardware editor yet. The scene names the
    /// instrument and offers no parameters, so no encoder pretends to edit a
    /// sample or wavetable property.
    private static func sidInstrumentEditorScene(
        _ editor: ControlSurfaceInstrumentEditorContext,
        sid: SIDInstrument,
        uiState: SurfaceUIState
    ) -> SurfaceScene {
        let name = compact(sid.name, fallback: String(format: "INS %02d", editor.instrumentIndex + 1))
        return SurfaceScene(
            id: .instrumentEditor,
            mode: .instrument,
            chrome: SurfaceSceneChrome(
                title: name,
                subtitle: String(format: "EDIT %02d SID", editor.instrumentIndex + 1),
                inputCaptureOverlay: editor.inputCaptureOverlay,
                lamps: [
                    .play: .off,
                    .stop: .off,
                    .undo: editor.canUndo ? .dim : .off,
                    .presetUp: editor.instrumentIndex > 0 ? .dim : .off,
                    .presetDown: editor.instrumentIndex + 1 < editor.instrumentCount ? .dim : .off,
                ],
                shiftLamps: [
                    .undo: editor.canRedo ? .dim : .off,
                ]
            ),
            content: .instrument(SurfaceInstrumentScene(
                instrumentIndex: editor.instrumentIndex,
                name: name,
                kind: .sid,
                instrumentColor: editor.instrument.resolvedColor(at: editor.instrumentIndex),
                parameters: [],
                infoLines: [
                    "SID INSTRUMENT · \(sid.sequence.steps.count) STEPS",
                    "EDIT IN THE APP",
                ]
            ))
        )
    }

    /// Columns of the reduced waveform envelope shipped to the surface. Matches
    /// the drawable width of one MK2 display so the renderer maps 1:1.
    static let surfaceWaveformColumns = 464

    private static func sampleInstrumentEditorScene(
        _ editor: ControlSurfaceInstrumentEditorContext,
        sample: SampleInstrument,
        uiState: SurfaceUIState
    ) -> SurfaceScene {
        let frameCount = max(1, sample.metadata.frameCount)
        let loop = sample.loop
        let name = compact(sample.name, fallback: String(format: "INS %02d", editor.instrumentIndex + 1))
        let subtitle = String(format: "EDIT %02d SAMPLE", editor.instrumentIndex + 1)
        let infoLines = [
            "\(sample.metadata.frameCount) FRAMES · \(Int(sample.metadata.sampleRate.rounded())) HZ",
            loop.map { "LOOP \($0.startFrame)…\($0.endFrame) · \($0.endFrame - $0.startFrame) FRM" } ?? "LOOP OFF",
        ]
        return SurfaceScene(
            id: .instrumentEditor,
            mode: .instrument,
            chrome: SurfaceSceneChrome(
                title: name,
                subtitle: subtitle,
                progress: editor.playheadProgress,
                softKeys: [
                    SurfaceSoftKey(index: 4, label: "NORM", isEnabled: !sample.frames.isEmpty),
                    SurfaceSoftKey(index: 5, label: "REV", isEnabled: sample.frames.count > 1),
                    SurfaceSoftKey(index: 6, label: "FADE", isEnabled: sample.clampedStartOffsetFrame > 0 || sample.endFrame != nil),
                    SurfaceSoftKey(index: 7, label: "TRIM", isEnabled: editor.canTrim),
                ],
                // Rarer loop-seam edits live on the shift layer, each in the slot
                // of its base relative: BAKE REV above REV, XFADE LP above FADE.
                shiftSoftKeys: [
                    SurfaceSoftKey(index: 5, label: "BAKE REV", isEnabled: sample.maximumLoopCrossFadeFrameCount != nil),
                    SurfaceSoftKey(index: 6, label: "XFADE LP", isEnabled: sample.maximumLoopCrossFadeFrameCount != nil),
                ],
                inputCaptureOverlay: editor.inputCaptureOverlay,
                lamps: [
                    // Auditioning runs through the keybed here; the transport
                    // stays dark and LOOP mirrors the sample loop it toggles.
                    .play: .off,
                    .stop: .off,
                    .loop: loop == nil ? .dim : .on,
                    .undo: editor.canUndo ? .dim : .off,
                    .presetUp: editor.instrumentIndex > 0 ? .dim : .off,
                    .presetDown: editor.instrumentIndex + 1 < editor.instrumentCount ? .dim : .off,
                    .fixedVelocity: uiState.isFixedVelocityEnabled ? .on : .dim,
                    .auditionMode: auditionModeLamp(uiState.auditionVoiceMode),
                    .padMode: uiState.performancePadMode == .drumKit ? .on : .dim,
                ],
                shiftLamps: [
                    .undo: editor.canRedo ? .dim : .off,
                    .record: uiState.isCountingIn ? .blink : .dim,
                    .padMode: uiState.performancePadMode == .chromaticPolyphonic ? .on : .dim,
                ],
                keyColors: keyColors(forMIDINote: sample.rootNote.midiNote)
            ),
            content: .instrument(SurfaceInstrumentScene(
                instrumentIndex: editor.instrumentIndex,
                name: name,
                kind: .sample,
                instrumentColor: editor.instrument.resolvedColor(at: editor.instrumentIndex),
                playheadProgress: editor.playheadProgress,
                parameters: sampleEncoderSlots(sample, loop: loop, frameCount: frameCount),
                waveform: surfaceWaveform(from: sample.waveformSummary),
                loopStartFraction: loop.map { Double($0.startFrame) / Double(frameCount) },
                loopEndFraction: loop.map { Double($0.endFrame) / Double(frameCount) },
                markerFractions: regionMarkerFractions(sample, frameCount: frameCount),
                infoLines: infoLines
            ))
        )
    }

    private static func regionMarkerFractions(_ sample: SampleInstrument, frameCount: Int) -> [Double] {
        var fractions: [Double] = []
        if sample.startOffsetFrame > 0 {
            fractions.append(Double(sample.startOffsetFrame) / Double(frameCount))
        }
        if let end = sample.endFrame {
            fractions.append(Double(end) / Double(frameCount))
        }
        return fractions
    }

    /// Slot index is the encoder index: E1–E3 move the loop and start markers
    /// shown right above them in the waveform, E4 bounds the region end, and
    /// E5…E7 carry the mix-relevant values. Values are bare frame numbers —
    /// the totals live in the info lines on the right screen.
    private static func sampleEncoderSlots(
        _ sample: SampleInstrument,
        loop: SampleLoop?,
        frameCount: Int
    ) -> [SurfaceParameter] {
        let empty = SurfaceParameter(label: "", value: "")
        return [
            SurfaceParameter(
                label: "LOOP ST",
                icon: .loopStart,
                value: loop.map { "\($0.startFrame)" } ?? "--",
                level: loop.map { Double($0.startFrame) / Double(max(1, frameCount - 1)) }
            ),
            SurfaceParameter(
                label: "LOOP END",
                icon: .loopEnd,
                value: loop.map { "\($0.endFrame)" } ?? "--",
                level: loop.map { Double($0.endFrame) / Double(max(1, frameCount)) }
            ),
            SurfaceParameter(
                label: "START",
                icon: .sampleStart,
                value: "\(sample.startOffsetFrame)",
                level: Double(sample.startOffsetFrame) / Double(max(1, frameCount - 1))
            ),
            SurfaceParameter(
                label: "END",
                icon: .sampleEnd,
                value: sample.endFrame.map { "\($0)" } ?? "--",
                level: Double(sample.effectiveEndFrame) / Double(max(1, frameCount))
            ),
            SurfaceParameter(label: "LEVEL", icon: .level, value: percentLabel(sample.outputLevel), level: sample.outputLevel),
            SurfaceParameter(label: "FINE", icon: .fineTune, value: "\(sample.fineTuneCents)ct", level: Double(sample.fineTuneCents + 100) / 200.0),
            SurfaceParameter(label: "ROOT", icon: .rootNote, value: sample.rootNote.trackerName, level: Double(sample.rootNote.midiNote) / 127.0),
            empty,
        ]
    }

    private static func surfaceWaveform(from summary: WaveformSummary) -> SurfaceWaveform {
        let bins = summary.maxima.count
        guard bins > 0 else { return SurfaceWaveform(minima: [], maxima: []) }
        let columns = surfaceWaveformColumns
        guard bins > columns else {
            return SurfaceWaveform(minima: summary.minima, maxima: summary.maxima, gain: summary.displayGain)
        }
        var minima = [Float](repeating: 0, count: columns)
        var maxima = [Float](repeating: 0, count: columns)
        for column in 0..<columns {
            let start = column * bins / columns
            let end = max(start + 1, (column + 1) * bins / columns)
            var low = summary.minima[start]
            var high = summary.maxima[start]
            for bin in (start + 1)..<end {
                if summary.minima[bin] < low { low = summary.minima[bin] }
                if summary.maxima[bin] > high { high = summary.maxima[bin] }
            }
            minima[column] = low
            maxima[column] = high
        }
        return SurfaceWaveform(minima: minima, maxima: maxima, gain: summary.displayGain)
    }

    private static func wavetableInstrumentEditorScene(
        _ editor: ControlSurfaceInstrumentEditorContext,
        wavetable: WavetableInstrument,
        uiState: SurfaceUIState
    ) -> SurfaceScene {
        let name = compact(wavetable.name, fallback: String(format: "INS %02d", editor.instrumentIndex + 1))
        let page = editor.wavetablePage
        let subtitle = String(format: "%02d · %@ · %d/%d", editor.instrumentIndex + 1, page.title, page.index + 1, SurfaceWavetableEditorPage.allCases.count)
        let pageContent = wavetablePageContent(page, wavetable: wavetable, sequenceStep: editor.sequenceStep)
        let bodyWaveform = surfaceWaveform(from: WaveformSummary(frames: wavetable.frames))
        let hybridTimeline = surfaceHybridTimeline(
            wavetable,
            editor: editor,
            bodyWaveform: bodyWaveform
        )
        // The display's playhead must match the waveform the page shows: the
        // attack page draws the PCM sample (attack-segment progress mapped
        // into full-sample x), every other page draws the frame bank
        // (body-segment bank progress; hidden for a single-frame bank where
        // the position carries no information).
        let waveformPlayhead: Double? = if page == .attack {
            wavetable.attack.flatMap { attackWaveformFraction($0, attackProgress: editor.attackPlayheadProgress) }
        } else if wavetable.frameCount > 1 {
            editor.playheadProgress
        } else {
            nil
        }
        return SurfaceScene(
            id: .instrumentEditor,
            mode: .instrument,
            chrome: SurfaceSceneChrome(
                title: name,
                subtitle: subtitle,
                progress: editor.playheadProgress ?? editor.attackPlayheadProgress,
                softKeys: pageContent.softKeys,
                inputCaptureOverlay: editor.inputCaptureOverlay,
                lamps: [
                    .play: .off,
                    .stop: .off,
                    .loop: .off,
                    .pageLeft: page.index > 0 ? .dim : .off,
                    .pageRight: page.index + 1 < SurfaceWavetableEditorPage.allCases.count ? .dim : .off,
                    .undo: editor.canUndo ? .dim : .off,
                    .presetUp: editor.instrumentIndex > 0 ? .dim : .off,
                    .presetDown: editor.instrumentIndex + 1 < editor.instrumentCount ? .dim : .off,
                    .fixedVelocity: uiState.isFixedVelocityEnabled ? .on : .dim,
                    .auditionMode: auditionModeLamp(uiState.auditionVoiceMode),
                    .padMode: uiState.performancePadMode == .drumKit ? .on : .dim,
                ],
                shiftLamps: [
                    .undo: editor.canRedo ? .dim : .off,
                    .record: uiState.isCountingIn ? .blink : .dim,
                    .padMode: uiState.performancePadMode == .chromaticPolyphonic ? .on : .dim,
                ],
                keyColors: keyColors(forMIDINote: Note(.c, octave: 4).midiNote)
            ),
            content: .instrument(SurfaceInstrumentScene(
                instrumentIndex: editor.instrumentIndex,
                name: name,
                kind: .wavetable,
                wavetablePage: page,
                instrumentColor: editor.instrument.resolvedColor(at: editor.instrumentIndex),
                playheadProgress: waveformPlayhead,
                parameters: pageContent.parameters,
                // Hybrid scenes keep both regions in one semantic timeline;
                // avoid duplicating either envelope in this generic slot on
                // every high-frequency playhead projection.
                waveform: hybridTimeline == nil && page != .attack
                    ? bodyWaveform
                    : SurfaceWaveform(minima: [], maxima: []),
                hybridTimeline: hybridTimeline,
                markerFractions: page == .attack
                    ? wavetable.attack.map(attackRegionMarkerFractions) ?? []
                    : [],
                infoLines: pageContent.infoLines
            ))
        )
    }

    private static func surfaceHybridTimeline(
        _ wavetable: WavetableInstrument,
        editor: ControlSurfaceInstrumentEditorContext,
        bodyWaveform: SurfaceWaveform
    ) -> SurfaceHybridTimeline? {
        guard let attack = wavetable.attack, !attack.frames.isEmpty else { return nil }
        let frameCount = Double(max(1, attack.frames.count))
        let playhead: (SurfaceHybridTimelineSegment, Double)?
        if let progress = editor.attackPlayheadProgress {
            playhead = (.attack, progress)
        } else if wavetable.frameCount > 1, let progress = editor.playheadProgress {
            playhead = (.body, progress)
        } else {
            playhead = nil
        }
        let bodyMIDINote = Double(Note(.c, octave: 4).midiNote) + wavetable.tuningSemitones
        return SurfaceHybridTimeline(
            attackWaveform: surfaceWaveform(from: attack.waveformSummary),
            bodyWaveform: bodyWaveform,
            bodyFrameCount: wavetable.frameCount,
            attackStartFraction: Double(attack.clampedStartOffsetFrame) / frameCount,
            attackEndFraction: Double(attack.effectiveEndFrame) / frameCount,
            crossfadeFraction: attack.crossfadeFraction(atBodyMIDINote: bodyMIDINote),
            playheadSegment: playhead?.0,
            playheadProgress: playhead?.1
        )
    }

    private static func attackWaveformFraction(_ attack: WavetableAttack, attackProgress: Double?) -> Double? {
        guard let attackProgress, attack.frames.count > 0 else { return nil }
        let region = attack.activeFrameRange
        let position = Double(region.lowerBound) + (attackProgress * Double(region.count))
        return position / Double(attack.frames.count)
    }

    private static func attackRegionMarkerFractions(_ attack: WavetableAttack) -> [Double] {
        let frameCount = Double(max(1, attack.frames.count))
        var fractions: [Double] = []
        if attack.clampedStartOffsetFrame > 0 {
            fractions.append(Double(attack.clampedStartOffsetFrame) / frameCount)
        }
        if attack.effectiveEndFrame < attack.frames.count {
            fractions.append(Double(attack.effectiveEndFrame) / frameCount)
        }
        return fractions
    }

    private struct WavetableHardwarePageContent {
        var parameters: [SurfaceParameter]
        var softKeys: [SurfaceSoftKey]
        var infoLines: [String]
    }

    private static func wavetablePageContent(
        _ page: SurfaceWavetableEditorPage,
        wavetable: WavetableInstrument,
        sequenceStep: Int
    ) -> WavetableHardwarePageContent {
        let empty = SurfaceParameter(label: "", value: "", isEnabled: false)
        let generatedBank = wavetable.waveform != .custom
        let hasFrames = wavetable.frameCount > 1
        switch page {
            case .source:
                let dutyEnabled = ChipWaveform.pwmCapable.contains(wavetable.waveform)
                return WavetableHardwarePageContent(
                    parameters: paddedParameters([
                        SurfaceParameter(label: "WAVE", value: waveformTitle(wavetable.waveform), level: waveformLevel(wavetable.waveform)),
                        SurfaceParameter(label: "BASE", icon: .level, value: percentLabel(wavetable.outputLevel), level: wavetable.outputLevel),
                        SurfaceParameter(label: "DUTY", value: percentLabel(wavetable.duty), level: wavetable.duty, isEnabled: dutyEnabled),
                        SurfaceParameter(label: "FRAMES", value: "\(wavetable.frameCount)", level: Double(wavetable.frameCount) / Double(WavetableInstrument.maxFrameCount)),
                        SurfaceParameter(label: "SIZE", value: "\(wavetable.frameSize)", level: Double(wavetable.frameSize - 16) / 240),
                        SurfaceParameter(label: "OCTAVE", value: signedLabel(wavetable.octaveOffset), level: Double(wavetable.octaveOffset + 2) / 4),
                        SurfaceParameter(label: "FINE", icon: .fineTune, value: signedUnitLabel(wavetable.fineTuneCents, unit: "ct"), level: Double(wavetable.fineTuneCents + 100) / 200),
                    ], empty: empty),
                    softKeys: [
                        SurfaceSoftKey(index: 0, label: "PULSE", isSelected: wavetable.waveform == .pulse),
                        SurfaceSoftKey(index: 1, label: "SAW", isSelected: wavetable.waveform == .saw),
                        SurfaceSoftKey(index: 2, label: "TRI", isSelected: wavetable.waveform == .triangle),
                        SurfaceSoftKey(index: 6, label: "INIT"),
                        SurfaceSoftKey(index: 7, label: "RANDOM"),
                    ],
                    infoLines: [
                        wavetable.waveform == .custom ? "CUSTOM BANK · DRAWING ON MAC" : "GENERATED \(waveformTitle(wavetable.waveform)) BANK",
                        "\(wavetable.frameCount) FRAMES × \(wavetable.frameSize) SAMPLES",
                    ]
                )
            case .attack:
                guard let attack = wavetable.attack else {
                    return WavetableHardwarePageContent(
                        parameters: [
                            SurfaceParameter(label: "SAMPLE", value: "NONE", level: 0),
                            SurfaceParameter(label: "LEVEL", icon: .level, value: "--", level: 0, isEnabled: false),
                            SurfaceParameter(label: "ROOT", value: "--", level: 0, isEnabled: false),
                            SurfaceParameter(label: "FINE", icon: .fineTune, value: "--", level: 0, isEnabled: false),
                            SurfaceParameter(label: "START", value: "--", level: 0, isEnabled: false),
                            SurfaceParameter(label: "END", value: "--", level: 0, isEnabled: false),
                            SurfaceParameter(label: "HANDOFF", value: "--", level: 0, isEnabled: false),
                            empty,
                        ],
                        softKeys: [
                            SurfaceSoftKey(index: 0, label: "PREV"),
                            SurfaceSoftKey(index: 1, label: "NEXT"),
                            SurfaceSoftKey(index: 2, label: "REMOVE", isEnabled: false),
                        ],
                        infoLines: [
                            "NO PCM ATTACK",
                            "TURN SAMPLE OR PRESS PREV / NEXT",
                        ]
                    )
                }
                return WavetableHardwarePageContent(
                    parameters: [
                        SurfaceParameter(label: "SAMPLE", value: compact(attack.name, fallback: "ATTACK"), level: 1),
                        SurfaceParameter(label: "LEVEL", icon: .level, value: percentLabel(attack.level), level: attack.level),
                        SurfaceParameter(label: "ROOT", value: attack.rootNote.trackerName, level: Double(attack.rootNote.midiNote) / 127),
                        SurfaceParameter(label: "FINE", icon: .fineTune, value: signedUnitLabel(attack.fineTuneCents, unit: "ct"), level: Double(attack.fineTuneCents + 100) / 200),
                        SurfaceParameter(label: "START", value: "\(attack.clampedStartOffsetFrame)", level: Double(attack.clampedStartOffsetFrame) / Double(max(1, attack.frames.count - 1))),
                        SurfaceParameter(label: "END", value: "\(attack.effectiveEndFrame)", level: Double(attack.effectiveEndFrame) / Double(max(1, attack.frames.count))),
                        SurfaceParameter(label: "HANDOFF", value: "\(attack.crossfadeCycles)cy", level: Double(attack.crossfadeCycles) / Double(WavetableAttack.maximumCrossfadeCycles)),
                        empty,
                    ],
                    softKeys: [
                        SurfaceSoftKey(index: 0, label: "PREV"),
                        SurfaceSoftKey(index: 1, label: "NEXT"),
                        SurfaceSoftKey(index: 2, label: "REMOVE"),
                    ],
                    infoLines: [
                        "PCM \(attack.name) → WAVETABLE",
                        "\(attack.activeFrameRange.count) FRAMES · \(attack.crossfadeCycles) CYCLE HANDOFF",
                    ]
                )
            case .performance:
                let variance = wavetable.variance
                return WavetableHardwarePageContent(
                    parameters: [
                        SurfaceParameter(label: "PITCH", value: "±\(variance.pitchCents)ct", level: Double(variance.pitchCents) / 1_200),
                        SurfaceParameter(label: "VOLUME", value: "±\(variance.volumePercent)%", level: Double(variance.volumePercent) / 100),
                        SurfaceParameter(label: "WAVE PH", value: "±\(variance.startOffsetFrames)", level: Double(variance.startOffsetFrames) / Double(max(1, wavetable.frameSize - 1))),
                        SurfaceParameter(label: "BANK ST", value: "±\(variance.bankStartFrames)", level: Double(variance.bankStartFrames) / Double(max(1, wavetable.frameCount - 1))),
                        SurfaceParameter(label: "SCAN PH", value: "±\(variance.scanPhasePercent)%", level: Double(variance.scanPhasePercent) / 100),
                        empty, empty, empty,
                    ],
                    softKeys: [
                        SurfaceSoftKey(
                            index: 0,
                            label: "ZERO",
                            isSelected: variance.pitchCents == 0
                                && variance.volumePercent == 0
                                && variance.startOffsetFrames == 0
                                && variance.bankStartFrames == 0
                                && variance.scanPhasePercent == 0
                        ),
                        SurfaceSoftKey(index: 1, label: "SUBTLE"),
                        SurfaceSoftKey(index: 2, label: "WIDE"),
                        SurfaceSoftKey(index: 3, label: "RANDOM"),
                    ],
                    infoLines: [
                        "PER-NOTE HUMANIZATION",
                        "PITCH · LEVEL · PHASE · BANK · SCAN",
                    ]
                )
            case .filterBank:
                let filter = wavetable.timbre.filter
                let available = generatedBank && hasFrames
                return WavetableHardwarePageContent(
                    parameters: paddedParameters([
                        SurfaceParameter(label: "TYPE", value: filterTypeTitle(filter.type), level: filterTypeLevel(filter.type), isEnabled: available),
                        SurfaceParameter(label: "SLOPE", value: "\(filter.poleCount)P", level: Double(filter.poleCount - 1) / 3, isEnabled: available),
                        SurfaceParameter(label: "CUT ST", value: percentLabel(filter.cutoffStart), level: filter.cutoffStart, isEnabled: available),
                        SurfaceParameter(label: "CUT END", value: percentLabel(filter.cutoffEnd), level: filter.cutoffEnd, isEnabled: available),
                        SurfaceParameter(label: "RESON", value: percentLabel(filter.resonance), level: filter.resonance, isEnabled: available),
                    ], empty: empty),
                    softKeys: modulationSoftKeys(
                        isEnabled: filter.isEnabled,
                        available: available,
                        toggleIndex: 0,
                        initIndex: 1,
                        randomIndex: 2,
                        label: "FILTER"
                    ),
                    infoLines: available
                        ? ["BAKED \(filterTypeTitle(filter.type)) · \(filter.poleCount * 6) DB/OCT", filter.resonance >= 0.9 ? "SELF-OSCILLATION REGION" : "RESONANT FRAME FILTER"]
                        : [wavetable.waveform == .custom ? "CUSTOM BANK · FILTER UNAVAILABLE" : "NEEDS AT LEAST 2 FRAMES"]
                )
            case .ringAndSweep:
                let ring = wavetable.timbre.ringMod
                let sweep = wavetable.synthProgram.timbreSweep
                let ringAvailable = generatedBank && hasFrames
                let sweepAvailable = hasFrames
                return WavetableHardwarePageContent(
                    parameters: [
                        SurfaceParameter(label: "HARM", value: "\(ring.harmonic)×", level: Double(ring.harmonic - 1) / 15, isEnabled: ringAvailable),
                        SurfaceParameter(label: "DEPTH", value: percentLabel(ring.depth), level: ring.depth, isEnabled: ringAvailable),
                        SurfaceParameter(label: "ACROSS", value: ring.sweepsAcrossBank ? "YES" : "NO", level: ring.sweepsAcrossBank ? 1 : 0, isEnabled: ringAvailable),
                        empty,
                        SurfaceParameter(label: "START", value: percentLabel(sweep.startPosition), level: sweep.startPosition, isEnabled: sweepAvailable),
                        SurfaceParameter(label: "END", value: percentLabel(sweep.endPosition), level: sweep.endPosition, isEnabled: sweepAvailable),
                        // A beat-locked ride derives its seconds from the song
                        // grid, so the encoder shows the musical value and
                        // stops editing the now-inert free duration.
                        SurfaceParameter(
                            label: "TIME",
                            value: sweep.beatSyncDuration == nil ? secondsLabel(sweep.duration) : beatSyncTitle(sweep.beatSyncDuration),
                            level: sweep.beatSyncDuration == nil ? sweep.duration / 5 : beatSyncLevel(sweep.beatSyncDuration),
                            isEnabled: sweepAvailable && sweep.beatSyncDuration == nil
                        ),
                        SurfaceParameter(label: "MODE", value: sweepModeTitle(sweep.loopMode), level: sweepModeLevel(sweep.loopMode), isEnabled: sweepAvailable),
                    ],
                    softKeys: modulationSoftKeys(isEnabled: ring.isEnabled, available: ringAvailable, toggleIndex: 0, initIndex: 1, randomIndex: 2, label: "RING")
                        + modulationSoftKeys(isEnabled: sweep.isEnabled, available: sweepAvailable, toggleIndex: 4, initIndex: 5, randomIndex: 6, label: "SWEEP"),
                    infoLines: [
                        ringAvailable ? "RING \(ring.isEnabled ? "ON" : "OFF") · HARMONIC \(ring.harmonic)" : "RING UNAVAILABLE",
                        sweepAvailable ? "SWEEP \(sweep.isEnabled ? "ON" : "OFF") · \(sweepModeTitle(sweep.loopMode))" : "SWEEP NEEDS 2 FRAMES",
                    ]
                )
            case .pwm:
                let modulation = wavetable.synthProgram.pwm
                let available = ChipWaveform.pwmCapable.contains(wavetable.waveform)
                return periodicPageContent(
                    shape: modulation.shape,
                    rate: modulation.rate,
                    sync: modulation.beatSyncPeriod,
                    depth: modulation.depth,
                    depthMaximum: 0.45,
                    depthValue: percentLabel(modulation.depth),
                    delay: modulation.delayDuration,
                    fade: modulation.fadeInDuration,
                    isEnabled: modulation.isEnabled,
                    available: available,
                    title: "PWM",
                    empty: empty
                )
            case .vibrato:
                let modulation = wavetable.synthProgram.vibrato
                return periodicPageContent(
                    shape: modulation.shape,
                    rate: modulation.rate,
                    sync: modulation.beatSyncPeriod,
                    depth: modulation.depthSemitones,
                    depthMaximum: 2,
                    depthValue: String(format: "%.2fst", modulation.depthSemitones),
                    delay: modulation.delayDuration,
                    fade: modulation.fadeInDuration,
                    isEnabled: modulation.isEnabled,
                    available: true,
                    title: "VIBRATO",
                    empty: empty
                )
            case .frameScan:
                let modulation = wavetable.synthProgram.frameScan
                return periodicPageContent(
                    shape: modulation.shape,
                    rate: modulation.rate,
                    sync: modulation.beatSyncPeriod,
                    depth: modulation.depthFrames,
                    depthMaximum: Double(max(1, wavetable.frameCount - 1)),
                    depthValue: String(format: "%.1ffr", modulation.depthFrames),
                    delay: modulation.delayDuration,
                    fade: modulation.fadeInDuration,
                    isEnabled: modulation.isEnabled,
                    available: hasFrames,
                    title: "FRAME SCAN",
                    empty: empty
                )
            case .tremolo:
                let modulation = wavetable.synthProgram.tremolo
                return periodicPageContent(
                    shape: modulation.shape,
                    rate: modulation.rate,
                    sync: modulation.beatSyncPeriod,
                    depth: modulation.depth,
                    depthMaximum: 1,
                    depthValue: percentLabel(modulation.depth),
                    delay: modulation.delayDuration,
                    fade: modulation.fadeInDuration,
                    isEnabled: modulation.isEnabled,
                    available: true,
                    title: "TREMOLO",
                    empty: empty
                )
            case .stepSequence:
                let sequence = wavetable.synthProgram.stepSequence
                let index = min(sequence.steps.count - 1, max(0, sequenceStep))
                let step = sequence.steps[index]
                return WavetableHardwarePageContent(
                    parameters: [
                        SurfaceParameter(label: "STEP", value: "\(index + 1)", level: Double(index + 1) / Double(sequence.steps.count)),
                        SurfaceParameter(label: "PITCH", value: signedUnitLabel(step.pitch, unit: "st"), level: Double(step.pitch + 24) / 48),
                        SurfaceParameter(label: "VOLUME", value: "\(step.volume)", level: Double(step.volume) / 64),
                        SurfaceParameter(label: "TICKS", value: "\(sequence.ticksPerStep)", level: Double(sequence.ticksPerStep) / 16),
                        SurfaceParameter(label: "LOOP", value: sequence.loopStart == nil ? "HOLD" : "LOOP"),
                        SurfaceParameter(label: "FROM", value: sequence.loopStart.map { "\($0 + 1)" } ?? "-", isEnabled: sequence.loopStart != nil),
                        SurfaceParameter(label: "LENGTH", value: "\(sequence.steps.count)", level: Double(sequence.steps.count) / 32),
                        SurfaceParameter(label: "ENABLED", value: sequence.isEnabled ? "ON" : "OFF"),
                    ],
                    softKeys: [SurfaceSoftKey(index: 0, label: "ON", isSelected: sequence.isEnabled),
                               SurfaceSoftKey(index: 1, label: "ADD", isEnabled: sequence.steps.count < 32),
                               SurfaceSoftKey(index: 2, label: "DELETE", isEnabled: sequence.steps.count > 1)],
                    infoLines: ["NOTE-RELATIVE PITCH + VOLUME", "\(sequence.steps.count) STEPS · \(sequence.ticksPerStep) TICKS / STEP"]
                )
            case .envelopes:
                let amplitude = wavetable.synthProgram.amplitudeEnvelope
                let pitch = wavetable.synthProgram.pitchEnvelope
                return WavetableHardwarePageContent(
                    parameters: [
                        SurfaceParameter(label: "ATTACK", value: secondsLabel(amplitude.attack), level: amplitude.attack / 0.5),
                        SurfaceParameter(label: "DECAY", value: secondsLabel(amplitude.decay), level: amplitude.decay / 1.2),
                        SurfaceParameter(label: "SUSTAIN", value: percentLabel(amplitude.sustain), level: amplitude.sustain),
                        SurfaceParameter(label: "RELEASE", value: secondsLabel(amplitude.release), level: amplitude.release / 2),
                        SurfaceParameter(label: "P START", value: signedDoubleUnitLabel(pitch.startSemitones, unit: "st"), level: (pitch.startSemitones + 24) / 48),
                        SurfaceParameter(label: "P END", value: signedDoubleUnitLabel(pitch.endSemitones, unit: "st"), level: (pitch.endSemitones + 24) / 48),
                        SurfaceParameter(label: "P TIME", value: secondsLabel(pitch.duration), level: pitch.duration / 1.2),
                        empty,
                    ],
                    softKeys: modulationSoftKeys(isEnabled: amplitude.isEnabled, available: true, toggleIndex: 0, initIndex: 1, randomIndex: 2, label: "AMP")
                        + modulationSoftKeys(isEnabled: pitch.isEnabled, available: true, toggleIndex: 4, initIndex: 5, randomIndex: 6, label: "PITCH"),
                    infoLines: [
                        "AMP \(amplitude.isEnabled ? "ON" : "OFF") · ADSR",
                        "PITCH \(pitch.isEnabled ? "ON" : "OFF") · ONE-SHOT",
                    ]
                )
        }
    }

    private static func periodicPageContent(
        shape: WavetableLFOShape,
        rate: Double,
        sync: Double?,
        depth: Double,
        depthMaximum: Double,
        depthValue: String,
        delay: Double,
        fade: Double,
        isEnabled: Bool,
        available: Bool,
        title: String,
        empty: SurfaceParameter
    ) -> WavetableHardwarePageContent {
        WavetableHardwarePageContent(
            parameters: [
                SurfaceParameter(label: "SHAPE", value: lfoShapeTitle(shape), level: lfoShapeLevel(shape), isEnabled: available),
                SurfaceParameter(label: "RATE", value: sync == nil ? String(format: "%.1fHz", rate) : "SYNC", level: rate / 20, isEnabled: available && sync == nil),
                SurfaceParameter(label: "SYNC", value: beatSyncTitle(sync), level: beatSyncLevel(sync), isEnabled: available),
                SurfaceParameter(label: "DEPTH", value: depthValue, level: depth / max(0.001, depthMaximum), isEnabled: available),
                SurfaceParameter(label: "DELAY", value: secondsLabel(delay), level: delay / WavetableModulationOnset.maximumDelayDuration, isEnabled: available),
                SurfaceParameter(label: "FADE", value: secondsLabel(fade), level: fade / WavetableModulationOnset.maximumFadeInDuration, isEnabled: available),
                empty, empty,
            ],
            softKeys: modulationSoftKeys(isEnabled: isEnabled, available: available, toggleIndex: 0, initIndex: 1, randomIndex: 2, label: title),
            infoLines: available
                ? ["\(title) \(isEnabled ? "ON" : "OFF") · \(lfoShapeTitle(shape))", sync.map { "SYNC \(beatSyncTitle($0))" } ?? String(format: "FREE %.2f HZ", rate)]
                : ["\(title) UNAVAILABLE FOR THIS SOURCE"]
        )
    }

    private static func modulationSoftKeys(
        isEnabled: Bool,
        available: Bool,
        toggleIndex: Int,
        initIndex: Int,
        randomIndex: Int,
        label: String
    ) -> [SurfaceSoftKey] {
        [
            SurfaceSoftKey(index: toggleIndex, label: label, isEnabled: available, isSelected: isEnabled),
            SurfaceSoftKey(index: initIndex, label: "INIT", isEnabled: available),
            SurfaceSoftKey(index: randomIndex, label: "RANDOM", isEnabled: available),
        ]
    }

    private static func paddedParameters(_ parameters: [SurfaceParameter], empty: SurfaceParameter) -> [SurfaceParameter] {
        parameters + Array(repeating: empty, count: max(0, 8 - parameters.count))
    }

    private static func waveformTitle(_ waveform: ChipWaveform) -> String {
        switch waveform {
            case .pulse: "PULSE"
            case .saw: "SAW"
            case .triangle: "TRIANGLE"
            case .custom: "CUSTOM"
        }
    }

    private static func waveformLevel(_ waveform: ChipWaveform) -> Double {
        Double(ChipWaveform.allCases.firstIndex(of: waveform) ?? 0) / Double(max(1, ChipWaveform.allCases.count - 1))
    }

    private static func filterTypeTitle(_ type: WavetableFilterBank.FilterType) -> String {
        switch type {
            case .lowpass: "LP"
            case .bandpass: "BP"
            case .highpass: "HP"
            case .notch: "NOTCH"
        }
    }

    private static func filterTypeLevel(_ type: WavetableFilterBank.FilterType) -> Double {
        Double(WavetableFilterBank.FilterType.allCases.firstIndex(of: type) ?? 0) / Double(max(1, WavetableFilterBank.FilterType.allCases.count - 1))
    }

    private static func sweepModeTitle(_ mode: WavetableTimbreSweep.LoopMode) -> String {
        switch mode {
            case .holdEnd: "HOLD"
            case .pingPong: "PING-PONG"
            case .repeating: "REPEAT"
        }
    }

    private static func sweepModeLevel(_ mode: WavetableTimbreSweep.LoopMode) -> Double {
        Double(WavetableTimbreSweep.LoopMode.allCases.firstIndex(of: mode) ?? 0) / Double(max(1, WavetableTimbreSweep.LoopMode.allCases.count - 1))
    }

    private static func lfoShapeTitle(_ shape: WavetableLFOShape) -> String {
        switch shape {
            case .sine: "SINE"
            case .triangle: "TRIANGLE"
            case .saw: "SAW"
            case .square: "SQUARE"
        }
    }

    private static func lfoShapeLevel(_ shape: WavetableLFOShape) -> Double {
        Double(WavetableLFOShape.allCases.firstIndex(of: shape) ?? 0) / Double(max(1, WavetableLFOShape.allCases.count - 1))
    }

    private static let hardwareBeatSyncChoices: [Double] = [
        0.125, 1.0 / 6.0, 0.25, 1.0 / 3.0, 0.375, 0.5, 2.0 / 3.0,
        0.75, 1, 1.5, 2, 3, 4, 6, 8, 16,
    ]

    private static func beatSyncTitle(_ beats: Double?) -> String {
        guard let beats else { return "FREE" }
        if beats < 1 { return String(format: "%.3gB", beats) }
        return String(format: "%gB", beats)
    }

    private static func beatSyncLevel(_ beats: Double?) -> Double {
        guard let beats, let index = hardwareBeatSyncChoices.firstIndex(of: beats) else { return 0 }
        return Double(index + 1) / Double(hardwareBeatSyncChoices.count)
    }

    private static func secondsLabel(_ seconds: Double) -> String {
        seconds < 1 ? String(format: "%.3fs", seconds) : String(format: "%.2fs", seconds)
    }

    private static func signedLabel(_ value: Int) -> String {
        value > 0 ? "+\(value)" : "\(value)"
    }

    private static func signedUnitLabel(_ value: Int, unit: String) -> String {
        "\(signedLabel(value))\(unit)"
    }

    private static func signedDoubleUnitLabel(_ value: Double, unit: String) -> String {
        String(format: value > 0 ? "+%.1f%@" : "%.1f%@", value, unit)
    }

    private static func patternSoftKeys() -> [SurfaceSoftKey] {
        [
            SurfaceSoftKey(index: 0, label: "CLEAR", commandID: .clearCell),
            SurfaceSoftKey(index: 1, label: "SEL CLR", commandID: .clearPatternEventSelection),
            SurfaceSoftKey(index: 2, label: "NUDGE+", commandID: .nudgeCellRows, integerPayload: 1),
            SurfaceSoftKey(index: 3, label: "NUDGE-", commandID: .nudgeCellRows, integerPayload: -1),
            SurfaceSoftKey(index: 4, label: "OCT+", commandID: .transposeFocusedNotes, integerPayload: 12),
            SurfaceSoftKey(index: 5, label: "OCT-", commandID: .transposeFocusedNotes, integerPayload: -12),
            SurfaceSoftKey(index: 6, label: "STEP-", commandID: .decreaseStepSize),
            SurfaceSoftKey(index: 7, label: "STEP+", commandID: .increaseStepSize),
        ]
    }

    private static func patternCommandLayer(_ state: PaulincheAppState) -> SurfaceHeldCommandLayer {
        let rowCount = state.currentPatternIndex.map { state.song.patterns[$0].rows.count } ?? 0
        let hasNotes = state.currentPatternIndex.map { patternIndex in
            state.song.patterns[patternIndex].rows.contains { row in
                row.cells.contains { $0.note != nil }
            }
        } ?? false
        return SurfaceHeldCommandLayer(
            trigger: .pattern,
            title: "Pattern Commands",
            commands: [
                SurfaceHeldCommand(index: 0, label: "DUP", detail: "Independent", commandID: .duplicateCurrentPattern),
                SurfaceHeldCommand(
                    index: 1,
                    label: "ROWS-",
                    detail: "-16 rows",
                    commandID: .changePatternLength,
                    integerPayload: -1,
                    isEnabled: rowCount > PaulincheConstants.minPatternRows
                ),
                SurfaceHeldCommand(
                    index: 2,
                    label: "ROWS+",
                    detail: "+16 rows",
                    commandID: .changePatternLength,
                    integerPayload: 1,
                    isEnabled: rowCount < PaulincheConstants.maxPatternRows
                ),
                SurfaceHeldCommand(
                    index: 3,
                    label: "CLEAR",
                    detail: "Erase events",
                    commandID: .clearCurrentPattern,
                    isEnabled: currentPatternHasEvents(state),
                    isDestructive: true
                ),
                SurfaceHeldCommand(index: 4, label: "ROT UP", detail: "Wrap one row", commandID: .rotateCurrentPatternRows, integerPayload: -1),
                SurfaceHeldCommand(index: 5, label: "ROT DN", detail: "Wrap one row", commandID: .rotateCurrentPatternRows, integerPayload: 1),
                SurfaceHeldCommand(index: 6, label: "OCT-", detail: "All notes", commandID: .transposeCurrentPattern, integerPayload: -12, isEnabled: hasNotes),
                SurfaceHeldCommand(index: 7, label: "OCT+", detail: "All notes", commandID: .transposeCurrentPattern, integerPayload: 12, isEnabled: hasNotes),
            ]
        )
    }

    private static func currentPatternHasEvents(_ state: PaulincheAppState) -> Bool {
        guard let patternIndex = state.currentPatternIndex else { return false }
        return state.song.patterns[patternIndex].rows.contains { row in
            row.cells.contains { !$0.isEmpty }
        }
    }

    private static func frameCells(for scene: SurfaceScene) -> [ControlDisplayCell] {
        switch scene.content {
            case let .pattern(pattern):
                let channelCells = pattern.channels.map { channel in
                    ControlDisplayCell(
                        top: channel.isSelected ? "\(channel.label)*" : channel.label,
                        bottom: channel.value,
                        meter: channel.level
                    )
                }
                return channelCells + pattern.editParameters.map(displayCell)
            case let .instrument(instrument):
                return instrument.parameters.map(displayCell)
            case let .song(arrangement):
                return arrangement.editParameters.map(displayCell)
        }
    }

    private static func displayCell(for parameter: SurfaceParameter) -> ControlDisplayCell {
        ControlDisplayCell(
            top: parameter.isFocused ? "\(parameter.label)*" : parameter.label,
            bottom: parameter.value,
            meter: parameter.level
        )
    }

    private static func compact(_ text: String, fallback: String) -> String {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? fallback : trimmed
    }

    private static func cellSummary(_ cell: PatternCell?) -> String {
        guard let cell, !cell.isEmpty else { return "--- --" }
        let note = cell.note?.trackerName ?? "---"
        let instrument = cell.instrument.map { String(format: "%02d", $0 + 1) } ?? "--"
        return "\(note) \(instrument)"
    }

    private static func gridCell(_ cell: PatternCell?) -> SurfacePatternCell {
        guard let cell, !cell.isEmpty else { return SurfacePatternCell() }
        return SurfacePatternCell(
            note: cell.note.map(\.trackerName),
            instrument: cell.instrument.map { String(format: "%02d", $0 + 1) },
            volume: cell.volume.map { String(format: "%02d", $0) },
            effect: cell.effect.map { "\($0.code)\(String(format: "%02X", $0.argument))" }
        )
    }

    private static func instrumentLabel(_ state: PaulincheAppState) -> String {
        guard let selected = state.selectedInstrument,
              state.song.instruments.indices.contains(selected)
        else { return "" }
        let name: String = switch state.song.instruments[selected] {
            case let .sample(sample):
                sample.name
            case let .wavetable(wavetable):
                wavetable.name
            case let .sid(sid):
                sid.name
        }
        return String(format: "INST %02d %@", selected + 1, name)
    }

    private static func fieldLabel(_ field: TrackerField) -> String {
        field.shortLabel
    }

    private static func fieldMeter(_ field: TrackerField, state: PaulincheAppState) -> Double {
        state.cursor.field == field ? 1 : 0
    }

    private static func effectMeter(_ state: PaulincheAppState) -> Double {
        state.cursor.field == .effectCommand || state.cursor.field == .effectArgument ? 1 : 0
    }

    private static func noteSummary(_ cell: PatternCell?) -> String {
        cell?.note?.trackerName ?? "---"
    }

    private static func instrumentSummary(_ cell: PatternCell?, state: PaulincheAppState) -> String {
        let instrument = cell?.instrument ?? state.selectedInstrument
        return instrument.map { String(format: "%02d", $0 + 1) } ?? "--"
    }

    private static func effectSummary(_ cell: PatternCell?) -> String {
        guard let effect = cell?.effect else { return "---" }
        return "\(effect.code)\(String(format: "%02X", effect.argument))"
    }

    private static func keyColors(for cell: PatternCell?) -> [Int: ControlRGB] {
        guard let note = cell?.note else { return [:] }
        return keyColors(forMIDINote: note.midiNote)
    }

    /// Key colors are published by MIDI note — this layer stays
    /// hardware-agnostic; the adapter maps notes onto the connected
    /// keybed's physical light-guide keys.
    private static func keyColors(forMIDINote midiNote: Int) -> [Int: ControlRGB] {
        guard (0...127).contains(midiNote) else { return [:] }
        return [midiNote: ControlRGB(red: 0x00, green: 0x60, blue: 0x7f)]
    }

    private static func percentLabel(_ value: Double) -> String {
        "\(Int((min(1, max(0, value)) * 100).rounded()))%"
    }

    private static func auditionModeLamp(_ mode: AuditionVoiceMode) -> ControlLampState {
        switch mode {
            case .polyphonic: .on
            case .monophonic: .dim
            case .arpeggio: .blink
        }
    }

}
