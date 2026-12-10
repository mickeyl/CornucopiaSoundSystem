import Foundation
import KompleteKontrol
import KontrolSurfaceKit2
import PaulincheControl
import PaulincheCore
import PaulincheSurfaceKit

public enum CompleteControlSurfaceSceneMapper {
    public static func render(
        _ scene: SurfaceScene,
        renderer: FreeTypeTextRenderer? = nil,
        deviceModel: KompleteKontrolDeviceModel? = .s61MK2,
        onAction: (@Sendable (_ action: SurfaceCommandAction) -> Void)? = nil,
        onSoftKey: (@Sendable (_ index: Int, _ action: SurfaceCommandAction?) -> Void)? = nil,
        onShiftSoftKey: (@Sendable (_ index: Int, _ action: SurfaceCommandAction?) -> Void)? = nil,
        onCommandSoftKey: (@Sendable (_ index: Int, _ action: SurfaceCommandAction?) -> Void)? = nil,
        onNoteInputOctave: (@Sendable (_ octave: Int) -> Void)? = nil,
        onEncoderTouch: (@Sendable (_ index: Int, _ touching: Bool) -> Void)? = nil,
        onEncoderChange: (@Sendable (_ index: Int, _ delta: Int) -> Void)? = nil,
        onEncoderDoubleTouch: (@Sendable (_ index: Int) -> Void)? = nil
    ) -> MK2SurfaceScene2 {
        let rendered: MK2SurfaceScene2
        switch scene.content {
            case .pattern:
                rendered = MK2PaulinchePatternRenderer.surfaceScene(
                    patternScene(from: scene),
                    actions: MK2PaulinchePatternActions(
                        onSoftKey: softKeyHandler(
                            for: scene,
                            layer: .base,
                            onAction: onAction,
                            onSoftKey: onSoftKey
                        ),
                        onEncoderTouch: onEncoderTouch,
                        onEncoderChange: onEncoderChange
                    ),
                    renderer: renderer
                )
            case .instrument:
                rendered = MK2PaulincheInstrumentRenderer.surfaceScene(
                    instrumentScene(from: scene),
                    actions: MK2PaulincheInstrumentActions(
                        onSoftKey: softKeyHandler(
                            for: scene,
                            layer: .base,
                            onAction: onAction,
                            onSoftKey: onSoftKey
                        ),
                        onShiftSoftKey: softKeyHandler(
                            for: scene,
                            layer: .shift,
                            onAction: onAction,
                            onSoftKey: onShiftSoftKey
                        ),
                        onEncoderTouch: onEncoderTouch,
                        onEncoderChange: onEncoderChange,
                        onEncoderDoubleTouch: onEncoderDoubleTouch
                    ),
                    renderer: renderer
                )
            case .song:
                rendered = MK2PaulincheArrangementRenderer.surfaceScene(
                    arrangementScene(from: scene),
                    actions: MK2PaulincheArrangementActions(
                        onSoftKey: softKeyHandler(
                            for: scene,
                            layer: .base,
                            onAction: onAction,
                            onSoftKey: onSoftKey
                        ),
                        onEncoderTouch: onEncoderTouch,
                        onEncoderChange: onEncoderChange
                    ),
                    renderer: renderer
                )
        }

        var merged = rendered
        merged.lamps.merge(lamps(
            from: scene.chrome.lamps,
            colors: scene.chrome.lampColors
        )) { _, next in next }
        merged.keyColors.merge(keyColors(from: scene.chrome.keyColors, deviceModel: deviceModel)) { _, next in next }
        merged.padColors = scene.chrome.padColors.mapValues {
            KKRGB(red: $0.color.red, green: $0.color.green, blue: $0.color.blue)
        }
        merged.padIntensities = scene.chrome.padColors.mapValues(\.intensity)
        let shiftLamps = lamps(
            from: scene.chrome.shiftLamps,
            colors: scene.chrome.shiftLampColors
        )
        // Paulinche treats SHIFT as a complete second button plane. A scene may
        // vary only its lamps (UNDO -> REDO): nil frames keep the base OLEDs.
        var layer = merged.shift ?? MK2SurfaceScene2.ShiftLayer()
        layer.buttonPolicy = .exclusive
        layer.lamps.merge(shiftLamps) { _, next in next }
        merged.shift = layer
        if let commandLayer = scene.chrome.heldCommandLayer {
            var actions = Array(
                repeating: MK2HoldAction("", isEnabled: false),
                count: 8
            )
            for command in commandLayer.commands where actions.indices.contains(command.index) {
                actions[command.index] = MK2HoldAction(
                    command.label,
                    detail: command.detail,
                    isEnabled: command.isEnabled,
                    isDestructive: command.isDestructive
                )
            }
            let commandBar = MK2HoldCommandBarElement(
                trigger: button(for: commandLayer.trigger.lampName),
                title: commandLayer.title,
                actions: actions,
                onSelect: { index in
                    guard commandLayer.commands.contains(where: {
                        $0.index == index && $0.isEnabled
                    }) else { return }
                    let action = SurfaceSoftKeyResolver.action(for: index, layer: .command, in: scene)
                    if let action {
                        onAction?(action)
                    }
                    onCommandSoftKey?(index, action)
                }
            ).build(
                baseLeft: merged.displays.indices.contains(0) ? merged.displays[0] : nil,
                baseRight: merged.displays.indices.contains(1) ? merged.displays[1] : nil,
                renderer: renderer
            )
            merged.heldButtonLayers.append(commandBar)
        }
        if deviceModel == nil, let octave = scene.chrome.noteInputOctave {
            let octavePicker = MK2HoldActionOverlayElement(
                trigger: .keyboard,
                title: "Root Octave",
                helpText: "Press F1-F8 to set the shared app and pad input octave. New pad strikes use the selected range immediately; release KEYBOARD to return.",
                actions: SurfaceUIState.noteInputOctaveRange.map { candidate in
                    MK2HoldAction(
                        "OCT \(candidate)",
                        value: "C\(candidate)",
                        detail: "Chromatic pads C\(candidate)-D#\(candidate + 1)"
                    )
                },
                selectedIndex: octave,
                onSelect: { selected in
                    onNoteInputOctave?(selected)
                }
            ).build(renderer: renderer)
            merged.heldButtonLayers.append(octavePicker)
        }
        if let capture = scene.chrome.inputCaptureOverlay {
            MK2PopupOverlayElement(
                left: MK2PopupOverlayContent(
                    title: capture.title,
                    body: capture.prompt
                ),
                right: MK2PopupOverlayContent(
                    title: capture.capturedValue == nil ? "Waiting for Input" : "Input Captured",
                    body: capture.capturedValue.map { "Captured: \($0)" }
                        ?? "Play or move the requested MIDI control."
                )
            ).apply(to: &merged, renderer: renderer)
        }
        return merged
    }

    public static func patternScene(from scene: SurfaceScene) -> MK2PaulinchePatternScene {
        guard case let .pattern(pattern) = scene.content else {
            return MK2PaulinchePatternScene(
                title: scene.chrome.title,
                subtitle: scene.chrome.subtitle,
                rowCount: 1,
                selectedRowIndex: 0,
                selectedChannelIndex: 0,
                rows: [],
                parameters: []
            )
        }

        let selectedChannel = pattern.channels.first(where: \.isSelected)?.index ?? 0
        return MK2PaulinchePatternScene(
            title: scene.chrome.title,
            subtitle: scene.chrome.subtitle,
            isPlaying: pattern.isPlaying,
            patternIndex: pattern.patternIndex,
            rowCount: pattern.rowCount,
            selectedRowIndex: pattern.rowIndex,
            selectedChannelIndex: selectedChannel,
            channelPage: pattern.channelPage,
            instrumentLabel: pattern.instrumentLabel,
            rows: pattern.rows.map {
                MK2PaulinchePatternRow(
                    index: $0.index,
                    cells: $0.channelCells.map {
                        MK2PaulinchePatternCell(note: $0.note, instrument: $0.instrument, effect: $0.effect)
                    }
                )
            },
            rowActivity: pattern.rowActivity,
            channels: pattern.channels.map {
                MK2PaulinchePatternChannel(
                    label: $0.label,
                    isMuted: $0.isMuted,
                    isSoloed: $0.isSoloed
                )
            },
            parameters: pattern.editParameters.map(parameter),
            rowInfo: (pattern.rowInfo ?? []).map(patternRowInfo),
            softKeys: softKeySlots(from: scene.chrome.softKeys)
        )
    }

    private static func patternRowInfo(_ source: SurfacePatternRowInfo) -> MK2PaulinchePatternRowInfo {
        let kind: MK2PaulinchePatternRowInfoKind = switch source.kind {
            case .instrument: .instrument
            case .volume: .volume
            case .effect: .effect
        }
        return MK2PaulinchePatternRowInfo(
            kind: kind,
            label: source.label,
            value: source.value,
            detail: source.detail
        )
    }

    public static func arrangementScene(from scene: SurfaceScene) -> MK2PaulincheArrangementScene {
        guard case let .song(arrangement) = scene.content else {
            return MK2PaulincheArrangementScene(
                title: scene.chrome.title,
                subtitle: scene.chrome.subtitle,
                selectedOrderIndex: 0,
                orders: [],
                preview: MK2PaulincheArrangementPreview()
            )
        }
        return MK2PaulincheArrangementScene(
            title: scene.chrome.title,
            subtitle: scene.chrome.subtitle,
            isPlaying: arrangement.isPlaying,
            selectedOrderIndex: arrangement.selectedOrderIndex,
            orders: arrangement.orders.map {
                MK2PaulincheArrangementOrder(
                    patternLabel: $0.patternLabel,
                    length: $0.length,
                    repeatCount: $0.repeatCount,
                    isPlaying: $0.isPlaying
                )
            },
            preview: MK2PaulincheArrangementPreview(
                title: arrangement.previewTitle,
                rows: arrangement.previewRows.map { row in
                    MK2PatternGridElement.Row(
                        index: row.index,
                        cells: row.channelCells.map {
                            MK2PatternGridElement.Cell(note: $0.note, instrument: $0.instrument, effect: $0.effect)
                        }
                    )
                },
                channels: arrangement.previewChannels.map {
                    MK2PatternGridElement.Channel(label: $0.label, isMuted: $0.isMuted, isSoloed: $0.isSoloed)
                },
                selectedRowIndex: arrangement.previewSelectedRowIndex,
                rowCount: arrangement.previewRowCount,
                rowActivity: arrangement.previewRowActivity,
                isPlaying: arrangement.isPlaying,
                beatInterval: arrangement.previewBeatInterval
            ),
            parameters: arrangement.editParameters.map(parameter),
            softKeys: softKeySlots(from: scene.chrome.softKeys)
        )
    }

    public static func instrumentScene(from scene: SurfaceScene) -> MK2PaulincheInstrumentScene {
        guard case let .instrument(instrument) = scene.content else {
            return MK2PaulincheInstrumentScene(
                title: scene.chrome.title,
                subtitle: scene.chrome.subtitle,
                instrumentIndex: 0,
                kind: .sample,
                softKeys: softKeySlots(from: scene.chrome.softKeys)
            )
        }

        let loopRegion: ClosedRange<Double>? = {
            guard let start = instrument.loopStartFraction,
                  let end = instrument.loopEndFraction,
                  end > start else { return nil }
            return start...end
        }()
        let instrumentColor = instrument.instrumentColor
            ?? .fallback(forInstrumentIndex: instrument.instrumentIndex)
        return MK2PaulincheInstrumentScene(
            title: scene.chrome.title,
            subtitle: scene.chrome.subtitle,
            instrumentIndex: instrument.instrumentIndex,
            kind: mk2InstrumentKind(instrument.kind),
            wavetablePage: instrument.wavetablePage.map(wavetablePage),
            instrumentColorGradient: instrumentColorGradient(instrumentColor),
            infoLines: instrument.infoLines,
            playheadProgress: instrument.playheadProgress ?? scene.chrome.progress,
            waveform: MK2WaveformEnvelope(
                minima: instrument.waveform.minima,
                maxima: instrument.waveform.maxima,
                gain: instrument.waveform.gain
            ),
            hybridTimeline: instrument.hybridTimeline.map(hybridTimeline),
            loopRegion: loopRegion,
            markers: instrument.markerFractions,
            parameters: instrument.parameters.map(parameter),
            softKeys: softKeySlots(from: scene.chrome.softKeys),
            // An empty list must stay empty: eight padded disabled slots would
            // already declare a (pointless) shift layer on the surface.
            shiftSoftKeys: scene.chrome.shiftSoftKeys.isEmpty ? [] : softKeySlots(from: scene.chrome.shiftSoftKeys)
        )
    }

    /// PaulincheSurfaceKit has no SID page yet. A SID scene carries no page and
    /// no parameters, so it takes the plain layout the kit draws for the
    /// wavetable kind without a page.
    private static func mk2InstrumentKind(_ kind: SurfaceInstrumentKind) -> MK2PaulincheInstrumentKind {
        switch kind {
            case .sample: .sample
            case .wavetable, .sid: .wavetable
        }
    }

    private static func hybridTimeline(_ source: SurfaceHybridTimeline) -> MK2PaulincheHybridTimeline {
        let segment: MK2PaulincheHybridTimelineSegment? = switch source.playheadSegment {
            case .attack?: .attack
            case .body?: .body
            case nil: nil
        }
        return MK2PaulincheHybridTimeline(
            attackWaveform: MK2WaveformEnvelope(
                minima: source.attackWaveform.minima,
                maxima: source.attackWaveform.maxima,
                gain: source.attackWaveform.gain
            ),
            bodyWaveform: MK2WaveformEnvelope(
                minima: source.bodyWaveform.minima,
                maxima: source.bodyWaveform.maxima,
                gain: source.bodyWaveform.gain
            ),
            bodyFrameCount: source.bodyFrameCount,
            attackStartFraction: source.attackStartFraction,
            attackEndFraction: source.attackEndFraction,
            crossfadeFraction: source.crossfadeFraction,
            playheadSegment: segment,
            playheadProgress: source.playheadProgress
        )
    }

    private static func instrumentColorGradient(
        _ color: InstrumentColor
    ) -> MK2PaulincheInstrumentColorGradient {
        let gradient = color.verticalGradientRGB
        return MK2PaulincheInstrumentColorGradient(
            top: KKRGB(
                red: gradient.top.red,
                green: gradient.top.green,
                blue: gradient.top.blue
            ),
            center: KKRGB(
                red: gradient.center.red,
                green: gradient.center.green,
                blue: gradient.center.blue
            ),
            bottom: KKRGB(
                red: gradient.bottom.red,
                green: gradient.bottom.green,
                blue: gradient.bottom.blue
            )
        )
    }

    private static func parameter(_ source: SurfaceParameter) -> MK2PaulinchePatternParameter {
        MK2PaulinchePatternParameter(
            label: source.label,
            iconGlyph: source.icon.map(iconGlyph),
            value: source.value,
            level: source.level,
            isFocused: source.isFocused,
            isEnabled: source.isEnabled
        )
    }

    /// The port names parameters semantically; the visual identity (Phosphor
    /// glyph) is this adapter's call, one icon position per screen (leading).
    private static func iconGlyph(_ icon: SurfaceParameterIcon) -> String {
        switch icon {
            case .note:
                MK2HIG.IconGlyph.musicNote
            case .instrument:
                MK2HIG.IconGlyph.pianoKeys
            case .volume, .level:
                MK2HIG.IconGlyph.speakerHigh
            case .effect:
                MK2HIG.IconGlyph.lightning
            case .loopStart, .loopEnd:
                MK2HIG.IconGlyph.loop
            case .sampleStart:
                MK2HIG.IconGlyph.arrowLineRight
            case .sampleEnd:
                MK2HIG.IconGlyph.arrowLineLeft
            case .fineTune:
                MK2HIG.IconGlyph.waveSine
            case .rootNote:
                MK2HIG.IconGlyph.anchor
            case .pattern:
                MK2HIG.IconGlyph.squaresFour
            case .repeatCount:
                MK2HIG.IconGlyph.loop
            case .length:
                MK2HIG.IconGlyph.ruler
            case .position:
                MK2HIG.IconGlyph.flag
        }
    }

    private static func softKeySlots(from softKeys: [SurfaceSoftKey]) -> [MK2PaulincheSoftKey] {
        var slots = Array(repeating: MK2PaulincheSoftKey(label: "", isEnabled: false), count: 8)
        for softKey in softKeys {
            guard (0..<slots.count).contains(softKey.index) else { continue }
            slots[softKey.index] = MK2PaulincheSoftKey(
                label: softKey.label,
                commandID: softKey.commandID?.rawValue,
                integerPayload: softKey.integerPayload,
                isEnabled: softKey.isEnabled,
                isSelected: softKey.isSelected
            )
        }
        return slots
    }

    private static func wavetablePage(_ page: SurfaceWavetableEditorPage) -> MK2PaulincheWavetablePage {
        switch page {
            case .source: .source
            case .attack: .attack
            case .performance: .performance
            case .filterBank: .filterBank
            case .ringAndSweep: .ringAndSweep
            case .pwm: .pwm
            case .vibrato: .vibrato
            case .frameScan: .frameScan
            case .tremolo: .tremolo
            case .envelopes: .envelopes
            case .stepSequence: .stepSequence
        }
    }

    private static func softKeyHandler(
        for scene: SurfaceScene,
        layer: SurfaceSoftKeyLayer,
        onAction: (@Sendable (_ action: SurfaceCommandAction) -> Void)?,
        onSoftKey: (@Sendable (_ index: Int, _ action: SurfaceCommandAction?) -> Void)?
    ) -> (@Sendable (_ index: Int, _ softKey: MK2PaulincheSoftKey) -> Void)? {
        guard onAction != nil || onSoftKey != nil else { return nil }
        let softKeys: [SurfaceSoftKey] = switch layer {
            case .base: scene.chrome.softKeys
            case .shift: scene.chrome.shiftSoftKeys
            case .command: []
        }
        return { index, _ in
            // Soft keys without a command (editor workflow actions like TRIM,
            // handled by name on the app side) must still reach onSoftKey —
            // only the command dispatch is conditional on the resolver.
            guard softKeys.contains(where: { $0.index == index && $0.isEnabled }) else { return }
            let action = SurfaceSoftKeyResolver.action(for: index, layer: layer, in: scene)
            if let action {
                onAction?(action)
            }
            onSoftKey?(index, action)
        }
    }

    private static func lamps(
        from lamps: [ControlLampName: ControlLampState],
        colors: [ControlLampName: ControlRGB] = [:]
    ) -> [KKMK2ButtonLED: MK2LampState2] {
        Dictionary(uniqueKeysWithValues: lamps.map { name, state in
            let led = button(for: name)
            let color = colors[name].map {
                KKRGB(red: $0.red, green: $0.green, blue: $0.blue)
            }
            return (led, lampState(from: state, led: led, color: color))
        })
    }

    public static func sceneButtonLamps(_ navigation: SurfaceSceneNavigation) -> [KKMK2ButtonLED: MK2LampState2] {
        lamps(from: navigation.lampStates)
    }

    private static func lampState(
        from state: ControlLampState,
        led: KKMK2ButtonLED,
        color customColor: KKRGB? = nil
    ) -> MK2LampState2 {
        let color = customColor ?? lampColor(for: led)
        return switch state {
            case .off:
                .off
            case .dim:
                .on(color, intensity: 0x01)
            case .on:
                .on(color, intensity: 0x03)
            case .blink:
                .blink(color, period: 0.6)
        }
    }

    /// The M/S buttons are RGB-capable and mirror the app's semantic colours
    /// (mute = red, solo = blue, same hues as the on-screen channel toggles);
    /// everything else stays white — monochrome buttons ignore the hue anyway.
    private static func lampColor(for led: KKMK2ButtonLED) -> KKRGB {
        switch led {
            case .m: KKRGB(red: 0xf8, green: 0x18, blue: 0x18)
            case .s: KKRGB(red: 0x00, green: 0x7c, blue: 0xf8)
            default: KKRGB(red: 0xff, green: 0xff, blue: 0xff)
        }
    }

    /// Chrome key colors arrive keyed by MIDI note; the light guide wants
    /// physical key indices, which depend on the connected keybed.
    private static func keyColors(from colors: [Int: ControlRGB], deviceModel: KompleteKontrolDeviceModel?) -> [Int: KKRGB] {
        guard let deviceModel else { return [:] }
        return Dictionary(uniqueKeysWithValues: colors.compactMap { midiNote, color in
            guard let key = deviceModel.lightGuideKeyIndex(forMIDINote: midiNote) else { return nil }
            return (key, KKRGB(red: color.red, green: color.green, blue: color.blue))
        })
    }

    /// Exhaustive by design: a new `ControlLampName` case fails compilation
    /// here instead of falling through to a silently dark lamp.
    private static func button(for name: ControlLampName) -> KKMK2ButtonLED {
        switch name {
            case .mute: .m
            case .solo: .s
            case .function1: .function1
            case .function2: .function2
            case .function3: .function3
            case .function4: .function4
            case .function5: .function5
            case .function6: .function6
            case .function7: .function7
            case .function8: .function8
            case .play: .play
            case .stop: .stop
            case .record: .record
            case .loop: .loop
            case .metronome: .metro
            case .navigateUp: .jogUp
            case .navigateDown: .jogDown
            case .navigateLeft: .jogLeft
            case .navigateRight: .jogRight
            case .clear: .clear
            case .pageLeft: .pageLeft
            case .pageRight: .pageRight
            case .presetUp: .presetUp
            case .presetDown: .presetDown
            case .undo: .undoRedo
            case .fixedVelocity: .fixedVel
            case .auditionMode: .keyMode
            case .padMode: .padMode
            case .plugin: .plugin
            case .pattern: .pattern
            case .scene: .scene
            case .track: .track
            case .browser: .browser
            case .mixer: .mixer
            case .midi: .midi
            case .setup: .setup
            case .instrument1: .instrument1
            case .instrument2: .instrument2
            case .instrument3: .instrument3
            case .instrument4: .instrument4
            case .instrument5: .instrument5
            case .instrument6: .instrument6
            case .instrument7: .instrument7
            case .instrument8: .instrument8
        }
    }
}
