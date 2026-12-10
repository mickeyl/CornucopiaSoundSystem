import Foundation
import PaulincheCore

public enum SurfaceSceneMode: String, Codable, Equatable, Sendable {
    case pattern
    case song
    case instrument
    case scope
}

/// The three intentional performance layouts exposed by MASCHINE PAD MODE.
/// Drum-kit pads remain independently retriggerable; "monophonic" describes
/// the chromatic layout's voice allocation, not a one-voice limit for the kit.
public enum PerformancePadMode: String, Codable, Equatable, Sendable {
    case chromaticMonophonic
    case drumKit
    case chromaticPolyphonic

    public var title: String {
        switch self {
            case .chromaticMonophonic: "Mono Chromatic"
            case .drumKit: "Drum Kit"
            case .chromaticPolyphonic: "Poly Chromatic"
        }
    }

    public var normalPressTarget: Self {
        switch self {
            case .chromaticMonophonic: .drumKit
            case .drumKit: .chromaticMonophonic
            case .chromaticPolyphonic: .drumKit
        }
    }

    public var shiftedPressTarget: Self {
        switch self {
            case .chromaticMonophonic: .chromaticPolyphonic
            case .drumKit: .chromaticPolyphonic
            case .chromaticPolyphonic: .chromaticMonophonic
        }
    }

    public var auditionVoiceMode: AuditionVoiceMode {
        self == .chromaticMonophonic ? .monophonic : .polyphonic
    }
}

/// The semantic scene-button plane shared by supported control surfaces. This
/// registry is the single source of truth for input names, semantic lamps,
/// availability and active-state rendering; adding a future scene starts here
/// rather than in every renderer.
public enum ControlSurfaceSceneButton: String, Codable, CaseIterable, Sendable {
    case scene
    case pattern
    case track
    case browser
    case plugin
    case mixer
    case midi
    case setup

    public var lampName: ControlLampName {
        switch self {
            case .scene: .scene
            case .pattern: .pattern
            case .track: .track
            case .browser: .browser
            case .plugin: .plugin
            case .mixer: .mixer
            case .midi: .midi
            case .setup: .setup
        }
    }
}

public struct SurfaceSceneNavigation: Codable, Equatable, Sendable {
    public var active: ControlSurfaceSceneButton
    public var available: Set<ControlSurfaceSceneButton>

    public init(active: ControlSurfaceSceneButton, available: Set<ControlSurfaceSceneButton> = []) {
        self.active = active
        self.available = available.union([active])
    }

    public var lampStates: [ControlLampName: ControlLampState] {
        var result = Dictionary(uniqueKeysWithValues: ControlSurfaceSceneButton.allCases.map { ($0.lampName, ControlLampState.off) })
        for button in available {
            result[button.lampName] = button == active ? .on : .dim
        }
        return result
    }
}

private extension SurfaceSceneMode {
    var defaultSceneButton: ControlSurfaceSceneButton {
        switch self {
            case .pattern: .pattern
            case .song: .scene
            case .instrument: .plugin
            case .scope: .track
        }
    }
}

public struct SurfaceUIState: Codable, Equatable, Sendable {
    public static let defaultNoteInputOctave = 2
    public static let noteInputOctaveRange = 0...7

    public var mode: SurfaceSceneMode
    public var patternChannelPage: Int
    public var instrumentScrollOffset: Int
    /// Drives the UNDO lamp; undo history lives app-side, not in `PaulincheAppState`.
    public var canUndo: Bool
    /// Drives the UNDO lamp on the shift layer, where the button means REDO.
    public var canRedo: Bool
    /// Drives the FIXED VEL lamp; the velocity override itself is app-side input policy.
    public var isFixedVelocityEnabled: Bool
    /// Drives KEY MODE on KONTROL and its PAD MODE equivalent on MASCHINE.
    public var auditionVoiceMode: AuditionVoiceMode
    /// MASCHINE performance-pad layout. KONTROL KEY MODE remains represented
    /// independently by `auditionVoiceMode`.
    public var performancePadMode: PerformancePadMode
    /// Currently struck pads and their calibrated MIDI velocities. Projection
    /// maps these to the controller's four brightness levels.
    public var performancePadVelocities: [Int: UInt8]
    /// Shared root octave for app-keyboard entry and chromatic performance pads.
    public var noteInputOctave: Int
    /// SHIFT+REC is a momentary count-in action; blink while its lead-in is active.
    public var isCountingIn: Bool

    public init(
        mode: SurfaceSceneMode = .pattern,
        patternChannelPage: Int = 0,
        instrumentScrollOffset: Int = 0,
        canUndo: Bool = false,
        canRedo: Bool = false,
        isFixedVelocityEnabled: Bool = false,
        auditionVoiceMode: AuditionVoiceMode = .polyphonic,
        performancePadMode: PerformancePadMode = .chromaticMonophonic,
        performancePadVelocities: [Int: UInt8] = [:],
        noteInputOctave: Int = Self.defaultNoteInputOctave,
        isCountingIn: Bool = false
    ) {
        self.mode = mode
        self.patternChannelPage = max(0, patternChannelPage)
        self.instrumentScrollOffset = max(0, instrumentScrollOffset)
        self.canUndo = canUndo
        self.canRedo = canRedo
        self.isFixedVelocityEnabled = isFixedVelocityEnabled
        self.auditionVoiceMode = auditionVoiceMode
        self.performancePadMode = performancePadMode
        self.performancePadVelocities = Dictionary(uniqueKeysWithValues: performancePadVelocities.compactMap { index, velocity in
            guard (0..<16).contains(index), velocity > 0 else { return nil }
            return (index, min(127, velocity))
        })
        self.noteInputOctave = Self.clampedNoteInputOctave(noteInputOctave)
        self.isCountingIn = isCountingIn
    }

    public static func clampedNoteInputOctave(_ octave: Int) -> Int {
        min(noteInputOctaveRange.upperBound, max(noteInputOctaveRange.lowerBound, octave))
    }

    private enum CodingKeys: String, CodingKey {
        case mode
        case patternChannelPage
        case instrumentScrollOffset
        case canUndo
        case canRedo
        case isFixedVelocityEnabled
        case auditionVoiceMode
        case performancePadMode
        case performancePadVelocities
        case noteInputOctave
        case isCountingIn
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            mode: try container.decodeIfPresent(SurfaceSceneMode.self, forKey: .mode) ?? .pattern,
            patternChannelPage: try container.decodeIfPresent(Int.self, forKey: .patternChannelPage) ?? 0,
            instrumentScrollOffset: try container.decodeIfPresent(Int.self, forKey: .instrumentScrollOffset) ?? 0,
            canUndo: try container.decodeIfPresent(Bool.self, forKey: .canUndo) ?? false,
            canRedo: try container.decodeIfPresent(Bool.self, forKey: .canRedo) ?? false,
            isFixedVelocityEnabled: try container.decodeIfPresent(Bool.self, forKey: .isFixedVelocityEnabled) ?? false,
            auditionVoiceMode: try container.decodeIfPresent(AuditionVoiceMode.self, forKey: .auditionVoiceMode) ?? .polyphonic,
            performancePadMode: try container.decodeIfPresent(PerformancePadMode.self, forKey: .performancePadMode) ?? .chromaticMonophonic,
            performancePadVelocities: try container.decodeIfPresent([Int: UInt8].self, forKey: .performancePadVelocities) ?? [:],
            noteInputOctave: try container.decodeIfPresent(Int.self, forKey: .noteInputOctave) ?? Self.defaultNoteInputOctave,
            isCountingIn: try container.decodeIfPresent(Bool.self, forKey: .isCountingIn) ?? false
        )
    }
}

public enum SurfaceInstrumentKind: String, Codable, Equatable, Sendable {
    case sample
    case wavetable
    /// A SID chip-voice instrument. Surfaces show it read-only until they get
    /// dedicated SID pages.
    case sid
}

/// The hardware wavetable editor follows the same card order as the desktop
/// editor, but keeps each surface page dense enough for one-knob-per-parameter
/// operation. Custom frame drawing deliberately remains a desktop workflow.
public enum SurfaceWavetableEditorPage: String, Codable, CaseIterable, Sendable {
    case source
    case attack
    case performance
    case filterBank
    case ringAndSweep
    case pwm
    case vibrato
    case frameScan
    case tremolo
    case envelopes
    case stepSequence

    public var index: Int {
        Self.allCases.firstIndex(of: self) ?? 0
    }

    public var title: String {
        switch self {
            case .source: "SOURCE"
            case .attack: "PCM ATTACK"
            case .performance: "PERFORMANCE"
            case .filterBank: "FILTER BANK"
            case .ringAndSweep: "RING + SWEEP"
            case .pwm: "PWM"
            case .vibrato: "VIBRATO"
            case .frameScan: "FRAME SCAN"
            case .tremolo: "TREMOLO"
            case .envelopes: "ENVELOPES"
            case .stepSequence: "PITCH / VOLUME"
        }
    }

    public func advanced(by delta: Int) -> Self {
        let destination = min(Self.allCases.count - 1, max(0, index + delta))
        return Self.allCases[destination]
    }
}

public struct SurfaceSoftKey: Codable, Equatable, Sendable {
    public var index: Int
    public var label: String
    public var commandID: PaulincheCommandID?
    public var integerPayload: Int?
    public var isEnabled: Bool
    public var isSelected: Bool

    public init(
        index: Int,
        label: String,
        commandID: PaulincheCommandID? = nil,
        integerPayload: Int? = nil,
        isEnabled: Bool = true,
        isSelected: Bool = false
    ) {
        self.index = min(7, max(0, index))
        self.label = label
        self.commandID = commandID
        self.integerPayload = integerPayload
        self.isEnabled = isEnabled
        self.isSelected = isSelected
    }

    private enum CodingKeys: String, CodingKey {
        case index
        case label
        case commandID
        case integerPayload
        case isEnabled
        case isSelected
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            index: try container.decode(Int.self, forKey: .index),
            label: try container.decode(String.self, forKey: .label),
            commandID: try container.decodeIfPresent(PaulincheCommandID.self, forKey: .commandID),
            integerPayload: try container.decodeIfPresent(Int.self, forKey: .integerPayload),
            isEnabled: try container.decodeIfPresent(Bool.self, forKey: .isEnabled) ?? true,
            isSelected: try container.decodeIfPresent(Bool.self, forKey: .isSelected) ?? false
        )
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(index, forKey: .index)
        try container.encode(label, forKey: .label)
        try container.encodeIfPresent(commandID, forKey: .commandID)
        try container.encodeIfPresent(integerPayload, forKey: .integerPayload)
        try container.encode(isEnabled, forKey: .isEnabled)
        try container.encode(isSelected, forKey: .isSelected)
    }
}

/// One F-key action in a momentary scene-owned command plane. Unlike the base
/// soft keys, these actions carry compact help text because the held overlay
/// deliberately teaches the structural operation before it is invoked.
public struct SurfaceHeldCommand: Codable, Equatable, Sendable {
    public var index: Int
    public var label: String
    public var detail: String
    public var commandID: PaulincheCommandID
    public var integerPayload: Int?
    public var isEnabled: Bool
    public var isDestructive: Bool

    public init(
        index: Int,
        label: String,
        detail: String,
        commandID: PaulincheCommandID,
        integerPayload: Int? = nil,
        isEnabled: Bool = true,
        isDestructive: Bool = false
    ) {
        self.index = min(7, max(0, index))
        self.label = label
        self.detail = detail
        self.commandID = commandID
        self.integerPayload = integerPayload
        self.isEnabled = isEnabled
        self.isDestructive = isDestructive
    }
}

/// A contextual F1-F8 command layer opened by holding an already active scene
/// button such as SCENE or PATTERN.
public struct SurfaceHeldCommandLayer: Codable, Equatable, Sendable {
    public var trigger: ControlSurfaceSceneButton
    public var title: String
    public var commands: [SurfaceHeldCommand]

    public init(
        trigger: ControlSurfaceSceneButton,
        title: String,
        commands: [SurfaceHeldCommand]
    ) {
        self.trigger = trigger
        self.title = title
        self.commands = Array(commands.prefix(8))
    }
}

/// A passive capture prompt projected over the current app and hardware scene.
/// Input ownership stays with the app; the surface only mirrors the request and
/// the most recently accepted value.
public struct SurfaceInputCaptureOverlay: Codable, Equatable, Sendable {
    public var title: String
    public var prompt: String
    public var capturedValue: String?

    public init(title: String, prompt: String, capturedValue: String? = nil) {
        self.title = title
        self.prompt = prompt
        self.capturedValue = capturedValue
    }
}

public struct SurfaceSceneChrome: Codable, Equatable, Sendable {
    public var title: String
    public var subtitle: String
    public var progress: Double?
    public var softKeys: [SurfaceSoftKey]
    /// Alternate soft keys shown while the hardware SHIFT is held. A non-empty
    /// list opens the surface's shift layer: unassigned slots go dark and
    /// swallow their press instead of falling through to the base action.
    public var shiftSoftKeys: [SurfaceSoftKey]
    /// Optional scene-specific structural command plane. It is rendered over
    /// the base screens only while its scene button is held.
    public var heldCommandLayer: SurfaceHeldCommandLayer?
    /// Passive cross-surface prompt for a temporarily captured input stream.
    public var inputCaptureOverlay: SurfaceInputCaptureOverlay?
    public var lamps: [ControlLampName: ControlLampState]
    /// Optional semantic hue overrides. State continues to own brightness, so
    /// `.dim` and `.on` can share an instrument's stable color.
    public var lampColors: [ControlLampName: ControlRGB]
    /// Lamp states while the hardware SHIFT is held; merged over `lamps` on
    /// the surface's shift layer. A button whose meaning changes under shift
    /// (UNDO → REDO) must publish its shifted availability here — otherwise
    /// the base lamp lies while the layer is active.
    public var shiftLamps: [ControlLampName: ControlLampState]
    public var shiftLampColors: [ControlLampName: ControlRGB]
    /// Root octave exposed to hardware note-input affordances such as the
    /// MASCHINE KEYBOARD + F1-F8 picker. Nil means the scene has no such picker.
    public var noteInputOctave: Int?
    /// Keyed by MIDI note (hardware-agnostic); the adapter maps notes onto
    /// the connected keybed's physical light-guide keys.
    public var keyColors: [Int: ControlRGB]
    /// Performance-pad colors in physical panel order. Intensity remains
    /// separate so idle kit assignments and velocity-sensitive hits share hue.
    public var padColors: [Int: ControlLightGuideColor]

    public init(
        title: String = "",
        subtitle: String = "",
        progress: Double? = nil,
        softKeys: [SurfaceSoftKey] = [],
        shiftSoftKeys: [SurfaceSoftKey] = [],
        heldCommandLayer: SurfaceHeldCommandLayer? = nil,
        inputCaptureOverlay: SurfaceInputCaptureOverlay? = nil,
        lamps: [ControlLampName: ControlLampState] = [:],
        lampColors: [ControlLampName: ControlRGB] = [:],
        shiftLamps: [ControlLampName: ControlLampState] = [:],
        shiftLampColors: [ControlLampName: ControlRGB] = [:],
        noteInputOctave: Int? = nil,
        keyColors: [Int: ControlRGB] = [:],
        padColors: [Int: ControlLightGuideColor] = [:]
    ) {
        self.title = title
        self.subtitle = subtitle
        self.progress = progress.map { min(1, max(0, $0)) }
        self.softKeys = Array(softKeys.prefix(8))
        self.shiftSoftKeys = Array(shiftSoftKeys.prefix(8))
        self.heldCommandLayer = heldCommandLayer
        self.inputCaptureOverlay = inputCaptureOverlay
        self.lamps = lamps
        self.lampColors = lampColors
        self.shiftLamps = shiftLamps
        self.shiftLampColors = shiftLampColors
        self.noteInputOctave = noteInputOctave.map(SurfaceUIState.clampedNoteInputOctave)
        self.keyColors = keyColors
        self.padColors = Dictionary(uniqueKeysWithValues: padColors.compactMap { index, color in
            (0..<16).contains(index) ? (index, color) : nil
        })
    }

    private enum CodingKeys: String, CodingKey {
        case title
        case subtitle
        case progress
        case softKeys
        case shiftSoftKeys
        case heldCommandLayer
        case inputCaptureOverlay
        case lamps
        case lampColors
        case shiftLamps
        case shiftLampColors
        case noteInputOctave
        case keyColors
        case padColors
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            title: try container.decodeIfPresent(String.self, forKey: .title) ?? "",
            subtitle: try container.decodeIfPresent(String.self, forKey: .subtitle) ?? "",
            progress: try container.decodeIfPresent(Double.self, forKey: .progress),
            softKeys: try container.decodeIfPresent([SurfaceSoftKey].self, forKey: .softKeys) ?? [],
            shiftSoftKeys: try container.decodeIfPresent([SurfaceSoftKey].self, forKey: .shiftSoftKeys) ?? [],
            heldCommandLayer: try container.decodeIfPresent(SurfaceHeldCommandLayer.self, forKey: .heldCommandLayer),
            inputCaptureOverlay: try container.decodeIfPresent(SurfaceInputCaptureOverlay.self, forKey: .inputCaptureOverlay),
            lamps: try container.decodeIfPresent([ControlLampName: ControlLampState].self, forKey: .lamps) ?? [:],
            lampColors: try container.decodeIfPresent([ControlLampName: ControlRGB].self, forKey: .lampColors) ?? [:],
            shiftLamps: try container.decodeIfPresent([ControlLampName: ControlLampState].self, forKey: .shiftLamps) ?? [:],
            shiftLampColors: try container.decodeIfPresent([ControlLampName: ControlRGB].self, forKey: .shiftLampColors) ?? [:],
            noteInputOctave: try container.decodeIfPresent(Int.self, forKey: .noteInputOctave),
            keyColors: try container.decodeIfPresent([Int: ControlRGB].self, forKey: .keyColors) ?? [:],
            padColors: try container.decodeIfPresent([Int: ControlLightGuideColor].self, forKey: .padColors) ?? [:]
        )
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(title, forKey: .title)
        try container.encode(subtitle, forKey: .subtitle)
        try container.encodeIfPresent(progress, forKey: .progress)
        try container.encode(softKeys, forKey: .softKeys)
        try container.encode(shiftSoftKeys, forKey: .shiftSoftKeys)
        try container.encodeIfPresent(heldCommandLayer, forKey: .heldCommandLayer)
        try container.encodeIfPresent(inputCaptureOverlay, forKey: .inputCaptureOverlay)
        try container.encode(lamps, forKey: .lamps)
        try container.encode(lampColors, forKey: .lampColors)
        try container.encode(shiftLamps, forKey: .shiftLamps)
        try container.encode(shiftLampColors, forKey: .shiftLampColors)
        try container.encodeIfPresent(noteInputOctave, forKey: .noteInputOctave)
        try container.encode(keyColors, forKey: .keyColors)
        try container.encode(padColors, forKey: .padColors)
    }
}

public struct SurfaceChannelSummary: Codable, Equatable, Sendable {
    public var index: Int
    public var label: String
    public var value: String
    public var isSelected: Bool
    public var isMuted: Bool
    public var isSoloed: Bool
    public var level: Double?

    public init(
        index: Int,
        label: String,
        value: String,
        isSelected: Bool = false,
        isMuted: Bool = false,
        isSoloed: Bool = false,
        level: Double? = nil
    ) {
        self.index = index
        self.label = label
        self.value = value
        self.isSelected = isSelected
        self.isMuted = isMuted
        self.isSoloed = isSoloed
        self.level = level.map { min(1, max(0, $0)) }
    }
}

/// Semantic identity of an encoder-bound parameter, so a surface adapter can
/// pick a fitting label-line icon without the port knowing any icon font.
public enum SurfaceParameterIcon: String, Codable, Equatable, Sendable {
    case note
    case instrument
    case volume
    case effect
    case loopStart
    case loopEnd
    case sampleStart
    case sampleEnd
    case level
    case fineTune
    case rootNote
    case pattern
    case repeatCount
    case length
    case position
}

public struct SurfaceParameter: Codable, Equatable, Sendable {
    public var label: String
    public var icon: SurfaceParameterIcon?
    public var value: String
    public var level: Double?
    public var isFocused: Bool
    public var isEnabled: Bool

    public init(
        label: String,
        icon: SurfaceParameterIcon? = nil,
        value: String,
        level: Double? = nil,
        isFocused: Bool = false,
        isEnabled: Bool = true
    ) {
        self.label = label
        self.icon = icon
        self.value = value
        self.level = level.map { min(1, max(0, $0)) }
        self.isFocused = isFocused
        self.isEnabled = isEnabled
    }

    private enum CodingKeys: String, CodingKey {
        case label
        case icon
        case value
        case level
        case isFocused
        case isEnabled
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            label: try container.decode(String.self, forKey: .label),
            icon: try container.decodeIfPresent(SurfaceParameterIcon.self, forKey: .icon),
            value: try container.decode(String.self, forKey: .value),
            level: try container.decodeIfPresent(Double.self, forKey: .level),
            isFocused: try container.decodeIfPresent(Bool.self, forKey: .isFocused) ?? false,
            isEnabled: try container.decodeIfPresent(Bool.self, forKey: .isEnabled) ?? true
        )
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(label, forKey: .label)
        try container.encodeIfPresent(icon, forKey: .icon)
        try container.encode(value, forKey: .value)
        try container.encodeIfPresent(level, forKey: .level)
        try container.encode(isFocused, forKey: .isFocused)
        try container.encode(isEnabled, forKey: .isEnabled)
    }
}

public struct SurfacePatternCell: Codable, Equatable, Sendable {
    public var note: String?
    public var instrument: String?
    public var volume: String?
    public var effect: String?

    public init(note: String? = nil, instrument: String? = nil, volume: String? = nil, effect: String? = nil) {
        self.note = note
        self.instrument = instrument
        self.volume = volume
        self.effect = effect
    }

    public var isEmpty: Bool {
        note == nil && instrument == nil && volume == nil && effect == nil
    }
}

public struct SurfacePatternRow: Codable, Equatable, Sendable {
    public var index: Int
    public var channelCells: [SurfacePatternCell]

    public init(index: Int, channelCells: [SurfacePatternCell]) {
        self.index = max(0, index)
        self.channelCells = channelCells
    }
}

public enum SurfacePatternRowInfoKind: String, Codable, Equatable, Sendable {
    case instrument
    case volume
    case effect
}

public struct SurfacePatternRowInfo: Codable, Equatable, Sendable {
    public var kind: SurfacePatternRowInfoKind
    public var label: String
    public var value: String
    public var detail: String

    public init(kind: SurfacePatternRowInfoKind, label: String, value: String, detail: String) {
        self.kind = kind
        self.label = label
        self.value = value
        self.detail = detail
    }
}

public struct SurfacePatternScene: Codable, Equatable, Sendable {
    public var orderIndex: Int
    public var orderCount: Int
    public var patternIndex: Int
    public var rowIndex: Int
    public var rowCount: Int
    public var visibleRowStart: Int
    public var channelPage: Int
    public var fieldLabel: String
    public var isPlaying: Bool
    public var instrumentLabel: String
    public var rows: [SurfacePatternRow]
    public var rowActivity: [Bool]
    public var channels: [SurfaceChannelSummary]
    public var editParameters: [SurfaceParameter]
    public var rowInfo: [SurfacePatternRowInfo]?

    public init(
        orderIndex: Int,
        orderCount: Int,
        patternIndex: Int = 0,
        rowIndex: Int,
        rowCount: Int,
        visibleRowStart: Int = 0,
        channelPage: Int = 0,
        fieldLabel: String,
        isPlaying: Bool = false,
        instrumentLabel: String = "",
        rows: [SurfacePatternRow] = [],
        rowActivity: [Bool] = [],
        channels: [SurfaceChannelSummary],
        editParameters: [SurfaceParameter],
        rowInfo: [SurfacePatternRowInfo]? = nil
    ) {
        self.orderIndex = max(0, orderIndex)
        self.orderCount = max(1, orderCount)
        self.patternIndex = max(0, patternIndex)
        self.rowIndex = max(0, rowIndex)
        self.rowCount = max(1, rowCount)
        self.visibleRowStart = max(0, visibleRowStart)
        self.channelPage = max(0, channelPage)
        self.fieldLabel = fieldLabel
        self.isPlaying = isPlaying
        self.instrumentLabel = instrumentLabel
        self.rows = rows
        self.rowActivity = rowActivity
        self.channels = channels
        self.editParameters = editParameters
        self.rowInfo = rowInfo
    }
}

/// A render-ready min/max amplitude envelope for the hardware displays,
/// reduced from the instrument's `WaveformSummary` to surface resolution so
/// the renderer never touches raw frames.
public struct SurfaceWaveform: Codable, Equatable, Sendable {
    public var minima: [Float]
    public var maxima: [Float]
    public var gain: Double

    public init(minima: [Float], maxima: [Float], gain: Double = 1) {
        let count = min(minima.count, maxima.count)
        self.minima = Array(minima.prefix(count))
        self.maxima = Array(maxima.prefix(count))
        self.gain = gain.isFinite ? max(0, gain) : 1
    }

    public var isEmpty: Bool { maxima.isEmpty }
}

public enum SurfaceHybridTimelineSegment: String, Codable, Equatable, Sendable {
    case attack
    case body
}

/// Render-ready hybrid signal flow for constrained companion surfaces. The
/// product port carries the two audible regions and their shared playhead;
/// each hardware adapter remains free to lay them out for its displays.
public struct SurfaceHybridTimeline: Codable, Equatable, Sendable {
    public var attackWaveform: SurfaceWaveform
    public var bodyWaveform: SurfaceWaveform
    public var bodyFrameCount: Int
    public var attackStartFraction: Double
    public var attackEndFraction: Double
    /// Crossfade width as a share of the active attack region.
    public var crossfadeFraction: Double
    public var playheadSegment: SurfaceHybridTimelineSegment?
    /// Progress within `playheadSegment`, never across the combined timeline.
    public var playheadProgress: Double?

    public init(
        attackWaveform: SurfaceWaveform,
        bodyWaveform: SurfaceWaveform,
        bodyFrameCount: Int,
        attackStartFraction: Double,
        attackEndFraction: Double,
        crossfadeFraction: Double,
        playheadSegment: SurfaceHybridTimelineSegment? = nil,
        playheadProgress: Double? = nil
    ) {
        let start = min(1, max(0, attackStartFraction))
        self.attackWaveform = attackWaveform
        self.bodyWaveform = bodyWaveform
        self.bodyFrameCount = max(1, bodyFrameCount)
        self.attackStartFraction = start
        self.attackEndFraction = min(1, max(start, attackEndFraction))
        self.crossfadeFraction = min(1, max(0, crossfadeFraction))
        if let playheadSegment, let playheadProgress {
            self.playheadSegment = playheadSegment
            self.playheadProgress = min(1, max(0, playheadProgress))
        } else {
            self.playheadSegment = nil
            self.playheadProgress = nil
        }
    }
}

public struct SurfaceInstrumentScene: Codable, Equatable, Sendable {
    public var instrumentIndex: Int
    public var name: String
    public var kind: SurfaceInstrumentKind
    /// Non-nil for the page-based wavetable hardware editor.
    public var wavetablePage: SurfaceWavetableEditorPage?
    /// Resolved product color; nil remains decodable for older scene payloads.
    public var instrumentColor: InstrumentColor?
    public var playheadProgress: Double?
    /// Fixed eight slots; the slot index is the encoder index (E1…E8).
    public var parameters: [SurfaceParameter]
    public var waveform: SurfaceWaveform
    /// Present when a wavetable contains a sampled attack. This remains
    /// independent of the selected hardware page so the audible signal flow
    /// can stay visible while editing any part of the patch.
    public var hybridTimeline: SurfaceHybridTimeline?
    /// Loop region as fractions of the full sample, when a loop is set.
    public var loopStartFraction: Double?
    public var loopEndFraction: Double?
    /// Additional marker positions (e.g. the start offset) as fractions.
    public var markerFractions: [Double]
    /// Prebuilt info lines for the detail pane (frame count, rate, loop, …).
    public var infoLines: [String]

    public init(
        instrumentIndex: Int,
        name: String,
        kind: SurfaceInstrumentKind,
        wavetablePage: SurfaceWavetableEditorPage? = nil,
        instrumentColor: InstrumentColor? = nil,
        playheadProgress: Double? = nil,
        parameters: [SurfaceParameter],
        waveform: SurfaceWaveform = SurfaceWaveform(minima: [], maxima: []),
        hybridTimeline: SurfaceHybridTimeline? = nil,
        loopStartFraction: Double? = nil,
        loopEndFraction: Double? = nil,
        markerFractions: [Double] = [],
        infoLines: [String] = []
    ) {
        self.instrumentIndex = max(0, instrumentIndex)
        self.name = name
        self.kind = kind
        self.wavetablePage = wavetablePage
        self.instrumentColor = instrumentColor
        self.playheadProgress = playheadProgress.map { min(1, max(0, $0)) }
        self.parameters = parameters
        self.waveform = waveform
        self.hybridTimeline = hybridTimeline
        self.loopStartFraction = loopStartFraction.map { min(1, max(0, $0)) }
        self.loopEndFraction = loopEndFraction.map { min(1, max(0, $0)) }
        self.markerFractions = markerFractions.map { min(1, max(0, $0)) }
        self.infoLines = infoLines
    }
}

/// One order slot in the arrangement list.
public struct SurfaceArrangementOrderRow: Codable, Equatable, Sendable {
    public var patternLabel: String
    public var length: Int
    public var repeatCount: Int
    public var isPlaying: Bool

    public init(patternLabel: String, length: Int, repeatCount: Int = 1, isPlaying: Bool = false) {
        self.patternLabel = patternLabel
        self.length = max(0, length)
        self.repeatCount = max(1, repeatCount)
        self.isPlaying = isPlaying
    }
}

/// The arrangement ("song"/scene) surface: the order list plus a read-only
/// pattern grid of the selected order (right screen) and its editable order
/// properties on the E1–E4 footer under the list (left screen). The preview
/// reuses the pattern-grid projection, so it renders identically to the editor.
public struct SurfaceArrangementScene: Codable, Equatable, Sendable {
    public var selectedOrderIndex: Int
    public var isPlaying: Bool
    public var orders: [SurfaceArrangementOrderRow]
    public var editParameters: [SurfaceParameter]
    public var previewTitle: String
    public var previewRows: [SurfacePatternRow]
    public var previewChannels: [SurfaceChannelSummary]
    public var previewSelectedRowIndex: Int
    public var previewRowCount: Int
    public var previewRowActivity: [Bool]
    public var previewBeatInterval: Int

    public init(
        selectedOrderIndex: Int,
        isPlaying: Bool = false,
        orders: [SurfaceArrangementOrderRow],
        editParameters: [SurfaceParameter] = [],
        previewTitle: String = "",
        previewRows: [SurfacePatternRow] = [],
        previewChannels: [SurfaceChannelSummary] = [],
        previewSelectedRowIndex: Int = 0,
        previewRowCount: Int = 1,
        previewRowActivity: [Bool] = [],
        previewBeatInterval: Int = 4
    ) {
        self.selectedOrderIndex = max(0, selectedOrderIndex)
        self.isPlaying = isPlaying
        self.orders = orders
        self.editParameters = editParameters
        self.previewTitle = previewTitle
        self.previewRows = previewRows
        self.previewChannels = previewChannels
        self.previewSelectedRowIndex = max(0, previewSelectedRowIndex)
        self.previewRowCount = max(1, previewRowCount)
        self.previewRowActivity = previewRowActivity
        self.previewBeatInterval = max(1, previewBeatInterval)
    }
}

public enum SurfaceSceneContent: Codable, Equatable, Sendable {
    case pattern(SurfacePatternScene)
    case instrument(SurfaceInstrumentScene)
    case song(SurfaceArrangementScene)
}

public struct SurfaceScene: Codable, Equatable, Sendable {
    public var id: ControlSurfaceSceneID
    public var mode: SurfaceSceneMode
    public var chrome: SurfaceSceneChrome
    public var content: SurfaceSceneContent
    public var navigation: SurfaceSceneNavigation

    public init(
        id: ControlSurfaceSceneID,
        mode: SurfaceSceneMode,
        chrome: SurfaceSceneChrome,
        content: SurfaceSceneContent,
        navigation: SurfaceSceneNavigation? = nil
    ) {
        self.id = id
        self.mode = mode
        self.chrome = chrome
        self.content = content
        self.navigation = navigation ?? SurfaceSceneNavigation(active: mode.defaultSceneButton)
    }
}
