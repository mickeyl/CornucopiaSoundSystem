import PaulincheCore
import SwiftUI
import UniformTypeIdentifiers

/// The wavetable synth editor, grouped by signal flow: Source → Timbre →
/// Modulation → Envelopes → Performance. Cards inside a group flow in an
/// adaptive grid so the window can resize meaningfully.
struct WavetableSynthEditorView: View {
    @Bindable var model: PaulincheAppModel
    var previewState: InstrumentPreviewState
    var index: Int
    var wavetable: WavetableInstrument

    private var sourceColumns: [GridItem] {
        [GridItem(.adaptive(minimum: 320, maximum: 560), spacing: Design.Spacing.md, alignment: .top)]
    }

    private var cardColumns: [GridItem] {
        [GridItem(.adaptive(minimum: 225, maximum: 380), spacing: Design.Spacing.md, alignment: .top)]
    }

    /// `duty` is only read where a single base cycle is generated from it: a
    /// pulse at one frame, or a pulse base under active timbre generators. A
    /// multi-frame bank without timbre IS the fixed 0.10–0.90 duty sweep (the
    /// knob is ignored), and saw/triangle asymmetry comes exclusively from
    /// that sweep — the knob never shapes those waveforms.
    private var isDutyRelevant: Bool {
        wavetable.waveform == .pulse
            && (wavetable.frameCount == 1 || wavetable.timbre.isActive)
    }

    /// The comb sits at multiples of the base notch, so a high cutoff pushes
    /// the upper notches past the cycle's last harmonic where they do nothing.
    /// Silently ignoring that would make the Notches control look broken.
    private var notchReachNote: String? {
        let filter = wavetable.timbre.filter
        guard filter.type == .notch, filter.notchCount > 1 else { return nil }
        let reach = [filter.cutoffStart, filter.cutoffEnd].map {
            filter.audibleNotchCount(cutoff: $0, frameSize: wavetable.frameSize)
        }
        let highest = reach.max() ?? filter.notchCount
        guard highest < filter.notchCount else { return nil }
        return "Only \(max(1, highest)) of \(filter.notchCount) notches fit below the cycle's top harmonic — lower the cutoff or raise the frame size."
    }

    private var dutyHelp: String {
        guard wavetable.waveform == .pulse else {
            return "Saw/triangle asymmetry comes from the baked frame sweep, not from this control."
        }
        return isDutyRelevant
            ? "Pulse width."
            : "A multi-frame pulse bank is the duty sweep itself (10–90 % across the frames); PWM, Frame Scan, and the Timbre Sweep choose which width plays. Use one frame or enable a timbre generator to shape the base cycle here."
    }

    var body: some View {
        InstrumentEditorContentLayout {
            WavetableInstrumentPreviewView(
                previewState: previewState,
                name: wavetable.name,
                instrumentID: wavetable.id,
                summary: WaveformSummary(frames: wavetable.frames),
                attackSummary: wavetable.attack.map { $0.waveformSummary.slice(frameRange: $0.activeFrameRange) },
                attackFraction: HybridTimelineLayout.attackFraction(for: wavetable),
                crossfadeFraction: HybridTimelineLayout.crossfadeFraction(for: wavetable),
                showsBodyPlayhead: wavetable.frameCount > 1,
                preview: { looped in model.toggleInstrumentPreview(at: index, looped: looped) }
            )
        } content: {
            VStack(alignment: .leading, spacing: Design.Spacing.xxl) {
                EditorGroup(title: "Source") {
                    LazyVGrid(columns: sourceColumns, alignment: .leading, spacing: Design.Spacing.md) {
                        oscillatorCard
                        tuningCard
                    }
                    tableCard
                }

                EditorGroup(title: "Hybrid") {
                    WavetableAttackCard(
                        model: model,
                        previewState: previewState,
                        instrumentIndex: index,
                        wavetable: wavetable
                    )
                }

                EditorGroup(title: "Performance") {
                    LazyVGrid(columns: cardColumns, alignment: .leading, spacing: Design.Spacing.md) {
                        InstrumentVarianceCard(
                            pitchCents: wavetable.variance.pitchCents,
                            startOffsetFrames: min(wavetable.variance.startOffsetFrames, max(0, wavetable.frameSize - 1)),
                            volumePercent: wavetable.variance.volumePercent,
                            startOffsetRange: 0...max(0, wavetable.frameSize - 1),
                            startOffsetTitle: "Wave Phase",
                            startOffsetUnit: "samples",
                            bankStartFrames: min(wavetable.variance.bankStartFrames, max(0, wavetable.frameCount - 1)),
                            bankStartRange: 0...max(0, wavetable.frameCount - 1),
                            scanPhasePercent: wavetable.variance.scanPhasePercent,
                            onPitchChanged: { model.updateSynthVariancePitchCents(at: index, to: $0) },
                            onStartOffsetChanged: { model.updateSynthVarianceStartOffset(at: index, to: $0) },
                            onVolumeChanged: { model.updateSynthVarianceVolumePercent(at: index, to: $0) },
                            onBankStartChanged: { model.updateSynthVarianceBankStart(at: index, to: $0) },
                            onScanPhaseChanged: { model.updateSynthVarianceScanPhase(at: index, to: $0) }
                        )
                    }
                }

                EditorGroup(title: "Timbre") {
                    LazyVGrid(columns: cardColumns, alignment: .leading, spacing: Design.Spacing.md) {
                        filterCard
                        ringModCard
                        timbreSweepCard
                    }
                }

                EditorGroup(title: "Modulation") {
                    if let table = wavetable.synthProgram.tickTable {
                        WavetableTickTableCard(model: model, instrumentIndex: index, table: table)
                    }
                    InstrumentStepSequenceCard(model: model, instrumentIndex: index, wavetable: wavetable)
                    SongBankModulationCard(model: model, wavetable: wavetable)
                    LazyVGrid(columns: cardColumns, alignment: .leading, spacing: Design.Spacing.md) {
                        pwmCard
                        vibratoCard
                        tremoloCard
                        frameScanCard
                    }
                }

                EditorGroup(title: "Envelopes") {
                    LazyVGrid(columns: cardColumns, alignment: .leading, spacing: Design.Spacing.md) {
                        amplitudeCard
                        pitchCard
                    }
                }

            }
        }
    }

    // MARK: Source

    private func ocsWarningRow(_ message: String) -> some View {
        Label(message, systemImage: "exclamationmark.triangle.fill")
            .font(.caption2)
            .foregroundStyle(.orange)
    }

    private var oscillatorCard: some View {
        EditorCard(title: "Oscillator") {
            ParameterControlRow(title: "Waveform") {
                Picker("Waveform", selection: Binding(
                    get: { wavetable.waveform },
                    set: { model.updateSynthWaveform(at: index, to: $0) }
                )) {
                    ForEach(ChipWaveform.allCases, id: \.self) { waveform in
                        Text(waveform.editorTitle).tag(waveform)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
            }

            ParameterRow.percent(
                title: "Base",
                value: wavetable.outputLevel,
                defaultValue: 1.0,
                setValue: { model.updateSynthOutputLevel(at: index, to: $0) }
            )

            ParameterRow.percent(
                title: "Duty",
                value: wavetable.duty,
                range: 0.05...0.95,
                defaultValue: 0.5,
                setValue: { model.updateSynthDuty(at: index, to: $0) }
            )
            .disabled(!isDutyRelevant)
            .opacity(isDutyRelevant ? 1 : 0.35)
            .help(dutyHelp)
        }
    }

    private var tableCard: some View {
        EditorCard(title: "Table") {
            HStack(spacing: Design.Spacing.lg) {
                tableStepper(
                    title: "Frames",
                    value: wavetable.frameCount,
                    range: 1...WavetableInstrument.maxFrameCount,
                    step: 1,
                    set: { model.updateSynthFrameCount(at: index, to: $0) }
                )

                tableStepper(
                    title: "Frame Size",
                    value: wavetable.frameSize,
                    range: 16...256,
                    step: 16,
                    set: { model.updateSynthFrameSize(at: index, to: $0) }
                )

                Spacer(minLength: 0)
            }
            .disabled(wavetable.windowBank != nil)

            if let windowBank = wavetable.windowBank {
                Label(
                    "Sample windows: \(windowBank.frameOffsets.count) × \(wavetable.frameSize)\u{202F}samples from «\(windowBank.sourceName)». Drawing a frame turns the scan into ordinary frames.",
                    systemImage: "waveform.path.ecg"
                )
                .font(.caption2)
                .foregroundStyle(.secondary)
            }

            if wavetable.waveform == .custom {
                WavetableFrameEditorView(model: model, index: index, wavetable: wavetable)
            } else {
                WavetableFrameStripView(wavetable: wavetable)
                    .frame(height: 96)

                HStack {
                    Text("The strip shows the generated bank currently sent to playback.")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                    Spacer(minLength: Design.Spacing.md)
                    Button("Edit Bank as Custom", systemImage: "pencil.and.outline") {
                        model.updateSynthWaveform(at: index, to: .custom)
                    }
                    .controlSize(.small)
                    .help("Keep the complete current bank and open it for frame-by-frame editing.")
                }
            }
        }
    }

    private func tableStepper(
        title: String,
        value: Int,
        range: ClosedRange<Int>,
        step: Int,
        set: @escaping (Int) -> Void
    ) -> some View {
        HStack(spacing: Design.Spacing.xs) {
            Text(title)
                .font(.caption)
                .foregroundStyle(.secondary)
            Text("\(value)")
                .font(Design.Typography.valueCompact)
                .foregroundStyle(.secondary)
            Stepper(
                value: Binding(
                    get: { value },
                    set: { newValue in set(newValue) }
                ),
                in: range,
                step: step
            ) {
                EmptyView()
            }
            .labelsHidden()
            .controlSize(.small)
        }
    }

    private var tuningCard: some View {
        EditorCard(title: "Tuning") {
            IntegerParameterRow(
                title: "Octave",
                value: wavetable.octaveOffset,
                range: -2...2,
                unit: "oct",
                onChange: { model.updateSynthOctaveOffset(at: index, to: $0) }
            )

            IntegerParameterRow(
                title: "Fine",
                value: wavetable.fineTuneCents,
                range: -100...100,
                unit: "ct",
                onChange: { model.updateSynthFineTuneCents(at: index, cents: $0) }
            )
        }
    }

    // MARK: Timbre

    private var multiFrameReason: String? {
        wavetable.frameCount < 2 ? "Needs at least 2 frames" : nil
    }

    private var bankGeneratorUnavailableReason: String? {
        wavetable.waveform == .custom ? "Custom banks are edited directly in Table" : multiFrameReason
    }

    private var filterCard: some View {
        EditorCard(
            title: "Filter Bank",
            isOn: Binding(
                get: { wavetable.timbre.filter.isEnabled },
                set: { model.updateSynthFilterEnabled(at: index, to: $0) }
            ),
            unavailableReason: bankGeneratorUnavailableReason,
            onInitialize: { model.initializeSynthModulation(at: index, block: .filterBank) },
            onRandomize: { model.randomizeSynthModulation(at: index, block: .filterBank) }
        ) {
            FilterResponseSketchView(
                type: wavetable.timbre.filter.type,
                cutoffStart: wavetable.timbre.filter.cutoffStart,
                cutoffEnd: wavetable.timbre.filter.cutoffEnd,
                poleCount: wavetable.timbre.filter.poleCount,
                resonance: wavetable.timbre.filter.resonance,
                notchCount: wavetable.timbre.filter.notchCount,
                frameSize: wavetable.frameSize
            )

            ParameterControlRow(title: "Type") {
                Picker("Type", selection: Binding(
                    get: { wavetable.timbre.filter.type },
                    set: { model.updateSynthFilterType(at: index, to: $0) }
                )) {
                    ForEach(WavetableFilterBank.FilterType.allCases, id: \.self) { type in
                        Text(type.editorTitle).tag(type)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
            }

            ParameterControlRow(title: "Slope") {
                Picker("Slope", selection: Binding(
                    get: { wavetable.timbre.filter.poleCount },
                    set: { model.updateSynthFilterPoleCount(at: index, to: $0) }
                )) {
                    ForEach(1...4, id: \.self) { poleCount in
                        Text("\(poleCount)P").tag(poleCount)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .help(
                    wavetable.timbre.filter.type == .notch
                        ? "Deepens the notches' flanks."
                        : "1–4 poles: 6, 12, 18, or 24\u{202F}dB per octave."
                )
            }

            if wavetable.timbre.filter.type == .notch {
                // A slider, not a segmented control: eight segments do not fit
                // the card column and push the whole grid out of the pane.
                ParameterRow(
                    title: "Notches",
                    value: Double(wavetable.timbre.filter.notchCount),
                    range: 1...Double(WavetableFilterBank.maxNotchCount),
                    unit: "×",
                    fractionDigits: 0,
                    defaultValue: 1,
                    setValue: { model.updateSynthFilterNotchCount(at: index, to: Int($0.rounded())) }
                )
                .help("A comb of notches at integer multiples of the cutoff — sweeping the cutoff slides the whole comb.")

                if let reachNote = notchReachNote {
                    Text(reachNote)
                        .font(.caption2)
                        .foregroundStyle(.orange)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            ParameterRow.percent(
                title: "Cutoff Start",
                value: wavetable.timbre.filter.cutoffStart,
                range: 0.01...1,
                defaultValue: 1.0,
                setValue: { model.updateSynthFilterCutoffStart(at: index, to: $0) }
            )

            ParameterRow.percent(
                title: "Cutoff End",
                value: wavetable.timbre.filter.cutoffEnd,
                range: 0.01...1,
                defaultValue: 0.08,
                setValue: { model.updateSynthFilterCutoffEnd(at: index, to: $0) }
            )

            ParameterRow.percent(
                title: "Resonance",
                value: wavetable.timbre.filter.resonance,
                defaultValue: 0.6,
                setValue: { model.updateSynthFilterResonance(at: index, to: $0) }
            )
            .help(
                wavetable.timbre.filter.type == .notch
                    ? "Narrows the notches — a notch never self-oscillates."
                    : "Emphasizes the cutoff. The top 10% enters controlled, baked self-oscillation."
            )
        }
        .disabled(wavetable.waveform == .custom)
    }

    private var ringModCard: some View {
        EditorCard(
            title: "Ring Mod",
            isOn: Binding(
                get: { wavetable.timbre.ringMod.isEnabled },
                set: { model.updateSynthRingModEnabled(at: index, to: $0) }
            ),
            unavailableReason: bankGeneratorUnavailableReason,
            onInitialize: { model.initializeSynthModulation(at: index, block: .ringMod) },
            onRandomize: { model.randomizeSynthModulation(at: index, block: .ringMod) }
        ) {
            ParameterRow(
                title: "Harmonic",
                value: Double(wavetable.timbre.ringMod.harmonic),
                range: 1...16,
                unit: "×",
                fractionDigits: 0,
                defaultValue: 3,
                setValue: { model.updateSynthRingModHarmonic(at: index, to: Int($0.rounded())) }
            )

            ParameterRow.percent(
                title: "Depth",
                value: wavetable.timbre.ringMod.depth,
                defaultValue: 0.8,
                setValue: { model.updateSynthRingModDepth(at: index, to: $0) }
            )

            Toggle("Sweep across bank", isOn: Binding(
                get: { wavetable.timbre.ringMod.sweepsAcrossBank },
                set: { model.updateSynthRingModSweeps(at: index, to: $0) }
            ))
            .toggleStyle(.checkbox)
            .font(.caption)
        }
        .disabled(wavetable.waveform == .custom)
    }

    private var timbreSweepCard: some View {
        EditorCard(
            title: "Timbre Sweep",
            isOn: Binding(
                get: { wavetable.synthProgram.timbreSweep.isEnabled },
                set: { model.updateSynthTimbreSweepEnabled(at: index, to: $0) }
            ),
            unavailableReason: multiFrameReason,
            onInitialize: { model.initializeSynthModulation(at: index, block: .timbreSweep) },
            onRandomize: { model.randomizeSynthModulation(at: index, block: .timbreSweep) }
        ) {
            EnvelopeSketchView(points: [
                CGPoint(x: 0, y: wavetable.synthProgram.timbreSweep.startPosition),
                CGPoint(x: 1, y: wavetable.synthProgram.timbreSweep.endPosition)
            ])

            ParameterRow.percent(
                title: "Start",
                value: wavetable.synthProgram.timbreSweep.startPosition,
                defaultValue: 1.0,
                setValue: { model.updateSynthTimbreSweepStart(at: index, to: $0) }
            )

            ParameterRow.percent(
                title: "End",
                value: wavetable.synthProgram.timbreSweep.endPosition,
                defaultValue: 0.0,
                setValue: { model.updateSynthTimbreSweepEnd(at: index, to: $0) }
            )

            ParameterRow(
                title: "Duration",
                value: wavetable.synthProgram.timbreSweep.duration,
                range: 0.02...WavetableTimbreSweep.maximumFreeDuration,
                unit: "s",
                fractionDigits: 2,
                defaultValue: 0.5,
                setValue: { model.updateSynthTimbreSweepDuration(at: index, to: $0) }
            )
            .disabled(wavetable.synthProgram.timbreSweep.beatSyncDuration != nil)
            .opacity(wavetable.synthProgram.timbreSweep.beatSyncDuration == nil ? 1 : 0.35)

            ParameterControlRow(title: "Sync") {
                beatSyncPicker(
                    value: wavetable.synthProgram.timbreSweep.beatSyncDuration,
                    freeLabel: "Free (s)",
                    help: "Free rides for the duration in seconds; a beat value locks the one-way ride to the beat grid (independent of BPM, exact on the 50\u{202F}Hz tick raster). Ping-Pong takes two of these for a full cycle.",
                    setValue: { model.updateSynthTimbreSweepBeatSync(at: index, to: $0) }
                )
            }

            if wavetable.synthProgram.timbreSweep.beatSyncDuration != nil {
                Text(AppUnitFormatter.decimal(
                    wavetable.synthProgram.timbreSweep.effectiveDuration(ticksPerBeat: model.beatSyncTicksPerBeat),
                    fractionDigits: 2,
                    unit: "s"
                ) + " at the current speed")
                .font(.caption2)
                .foregroundStyle(.secondary)
            }

            ParameterControlRow(title: String(localized: "Bank Clock", table: "Synthesis", bundle: .module)) {
                Picker(String(localized: "Bank Clock", table: "Synthesis", bundle: .module), selection: Binding(
                    get: { wavetable.synthProgram.timbreClock },
                    set: { model.updateSynthTimbreClock(at: index, to: $0) }
                )) {
                    Text(String(localized: "Note", table: "Synthesis", bundle: .module)).tag(WavetableTimbreClock.note)
                    Text(String(localized: "Pattern", table: "Synthesis", bundle: .module)).tag(WavetableTimbreClock.pattern)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .help(String(localized: "Pattern keeps the bank motion running across note attacks. Pitch and volume envelopes restart with each note.", table: "Synthesis", bundle: .module))
            }

            ParameterControlRow(title: "Loop") {
                Picker("Loop", selection: Binding(
                    get: { wavetable.synthProgram.timbreSweep.loopMode },
                    set: { model.updateSynthTimbreSweepLoopMode(at: index, to: $0) }
                )) {
                    ForEach(WavetableTimbreSweep.LoopMode.allCases, id: \.self) { loopMode in
                        Text(loopMode.editorTitle).tag(loopMode)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .help("Hold: stay at End. Ping-Pong: ride back and forth. Repeat: jump back to Start and ride again.")
            }
        }
    }

    // MARK: Modulation

    private var pwmCard: some View {
        EditorCard(
            title: "PWM",
            isOn: Binding(
                get: { wavetable.synthProgram.pwm.isEnabled },
                set: { model.updateSynthPWMEnabled(at: index, to: $0) }
            ),
            unavailableReason: ChipWaveform.pwmCapable.contains(wavetable.waveform) ? nil : "Pulse, saw, or triangle only",
            onInitialize: { model.initializeSynthModulation(at: index, block: .pwm) },
            onRandomize: { model.randomizeSynthModulation(at: index, block: .pwm) }
        ) {
            lfoShapeRow(selection: Binding(
                get: { wavetable.synthProgram.pwm.shape },
                set: { model.updateSynthPWMShape(at: index, to: $0) }
            ))

            ParameterRow(
                title: "Rate",
                value: wavetable.synthProgram.pwm.rate,
                range: 0...20,
                unit: "Hz",
                fractionDigits: 1,
                defaultValue: 0.625,
                setValue: { model.updateSynthPWMRate(at: index, to: $0) }
            )
            .disabled(wavetable.synthProgram.pwm.beatSyncPeriod != nil)
            .opacity(wavetable.synthProgram.pwm.beatSyncPeriod == nil ? 1 : 0.35)

            ParameterControlRow(title: "Sync") {
                beatSyncPicker(
                    value: wavetable.synthProgram.pwm.beatSyncPeriod,
                    setValue: { model.updateSynthPWMBeatSync(at: index, to: $0) }
                )
            }

            if wavetable.synthProgram.pwm.effectiveRate(ticksPerBeat: model.beatSyncTicksPerBeat) > 1.5 {
                ocsWarningRow("Above ~1.5 Hz the 50 Hz tick grid audibly steps — prefer slower PWM rates.")
            }

            ParameterRow.percent(
                title: "Depth",
                value: wavetable.synthProgram.pwm.depth,
                range: 0...0.45,
                defaultValue: 0.20,
                setValue: { model.updateSynthPWMDepth(at: index, to: $0) }
            )

            ModulationOnsetControls(
                delayDuration: wavetable.synthProgram.pwm.delayDuration,
                fadeInDuration: wavetable.synthProgram.pwm.fadeInDuration,
                setDelay: { model.updateSynthPWMDelay(at: index, to: $0) },
                setFadeIn: { model.updateSynthPWMFadeIn(at: index, to: $0) }
            )
        }
    }

    private var vibratoCard: some View {
        EditorCard(
            title: "Vibrato",
            isOn: Binding(
                get: { wavetable.synthProgram.vibrato.isEnabled },
                set: { model.updateSynthVibratoEnabled(at: index, to: $0) }
            ),
            onInitialize: { model.initializeSynthModulation(at: index, block: .vibrato) },
            onRandomize: { model.randomizeSynthModulation(at: index, block: .vibrato) }
        ) {
            lfoShapeRow(selection: Binding(
                get: { wavetable.synthProgram.vibrato.shape },
                set: { model.updateSynthVibratoShape(at: index, to: $0) }
            ))

            ParameterRow(
                title: "Rate",
                value: wavetable.synthProgram.vibrato.rate,
                range: 0...20,
                unit: "Hz",
                fractionDigits: 1,
                defaultValue: 5.0,
                setValue: { model.updateSynthVibratoRate(at: index, to: $0) }
            )
            .disabled(wavetable.synthProgram.vibrato.beatSyncPeriod != nil)
            .opacity(wavetable.synthProgram.vibrato.beatSyncPeriod == nil ? 1 : 0.35)

            ParameterControlRow(title: "Sync") {
                beatSyncPicker(
                    value: wavetable.synthProgram.vibrato.beatSyncPeriod,
                    setValue: { model.updateSynthVibratoBeatSync(at: index, to: $0) }
                )
            }

            ParameterRow(
                title: "Depth",
                value: wavetable.synthProgram.vibrato.depthSemitones,
                range: 0...2,
                unit: "st",
                fractionDigits: 2,
                defaultValue: 0.20,
                setValue: { model.updateSynthVibratoDepth(at: index, to: $0) }
            )

            ModulationOnsetControls(
                delayDuration: wavetable.synthProgram.vibrato.delayDuration,
                fadeInDuration: wavetable.synthProgram.vibrato.fadeInDuration,
                setDelay: { model.updateSynthVibratoDelay(at: index, to: $0) },
                setFadeIn: { model.updateSynthVibratoFadeIn(at: index, to: $0) }
            )
        }
    }

    private var tremoloCard: some View {
        EditorCard(
            title: "Tremolo",
            isOn: Binding(
                get: { wavetable.synthProgram.tremolo.isEnabled },
                set: { model.updateSynthTremoloEnabled(at: index, to: $0) }
            ),
            onInitialize: { model.initializeSynthModulation(at: index, block: .tremolo) },
            onRandomize: { model.randomizeSynthModulation(at: index, block: .tremolo) }
        ) {
            lfoShapeRow(selection: Binding(
                get: { wavetable.synthProgram.tremolo.shape },
                set: { model.updateSynthTremoloShape(at: index, to: $0) }
            ))

            ParameterRow(
                title: "Rate",
                value: wavetable.synthProgram.tremolo.rate,
                range: 0...20,
                unit: "Hz",
                fractionDigits: 1,
                defaultValue: 4.0,
                setValue: { model.updateSynthTremoloRate(at: index, to: $0) }
            )
            .disabled(wavetable.synthProgram.tremolo.beatSyncPeriod != nil)
            .opacity(wavetable.synthProgram.tremolo.beatSyncPeriod == nil ? 1 : 0.35)

            ParameterControlRow(title: "Sync") {
                beatSyncPicker(
                    value: wavetable.synthProgram.tremolo.beatSyncPeriod,
                    setValue: { model.updateSynthTremoloBeatSync(at: index, to: $0) }
                )
            }

            ParameterRow.percent(
                title: "Depth",
                value: wavetable.synthProgram.tremolo.depth,
                defaultValue: 0.35,
                setValue: { model.updateSynthTremoloDepth(at: index, to: $0) }
            )

            ModulationOnsetControls(
                delayDuration: wavetable.synthProgram.tremolo.delayDuration,
                fadeInDuration: wavetable.synthProgram.tremolo.fadeInDuration,
                setDelay: { model.updateSynthTremoloDelay(at: index, to: $0) },
                setFadeIn: { model.updateSynthTremoloFadeIn(at: index, to: $0) }
            )
        }
    }

    private var frameScanCard: some View {
        EditorCard(
            title: "Frame Scan",
            isOn: Binding(
                get: { wavetable.synthProgram.frameScan.isEnabled },
                set: { model.updateSynthFrameScanEnabled(at: index, to: $0) }
            ),
            unavailableReason: multiFrameReason,
            onInitialize: { model.initializeSynthModulation(at: index, block: .frameScan) },
            onRandomize: { model.randomizeSynthModulation(at: index, block: .frameScan) }
        ) {
            lfoShapeRow(selection: Binding(
                get: { wavetable.synthProgram.frameScan.shape },
                set: { model.updateSynthFrameScanShape(at: index, to: $0) }
            ))

            ParameterRow(
                title: "Rate",
                value: wavetable.synthProgram.frameScan.rate,
                range: 0...20,
                unit: "Hz",
                fractionDigits: 1,
                defaultValue: 1.0,
                setValue: { model.updateSynthFrameScanRate(at: index, to: $0) }
            )
            .disabled(wavetable.synthProgram.frameScan.beatSyncPeriod != nil)
            .opacity(wavetable.synthProgram.frameScan.beatSyncPeriod == nil ? 1 : 0.35)

            ParameterControlRow(title: "Sync") {
                beatSyncPicker(
                    value: wavetable.synthProgram.frameScan.beatSyncPeriod,
                    setValue: { model.updateSynthFrameScanBeatSync(at: index, to: $0) }
                )
            }

            ParameterRow(
                title: "Depth",
                value: min(Double(max(0, wavetable.frameCount - 1)), wavetable.synthProgram.frameScan.depthFrames),
                range: 0...Double(max(1, wavetable.frameCount - 1)),
                unit: "fr",
                fractionDigits: 1,
                defaultValue: 1.0,
                setValue: { model.updateSynthFrameScanDepth(at: index, to: $0) }
            )

            ModulationOnsetControls(
                delayDuration: wavetable.synthProgram.frameScan.delayDuration,
                fadeInDuration: wavetable.synthProgram.frameScan.fadeInDuration,
                setDelay: { model.updateSynthFrameScanDelay(at: index, to: $0) },
                setFadeIn: { model.updateSynthFrameScanFadeIn(at: index, to: $0) }
            )
        }
    }

    // MARK: Envelopes

    private var amplitudeCard: some View {
        EditorCard(
            title: "Amplitude",
            isOn: Binding(
                get: { wavetable.synthProgram.amplitudeEnvelope.isEnabled },
                set: { model.updateSynthAmplitudeEnvelopeEnabled(at: index, to: $0) }
            ),
            onInitialize: { model.initializeSynthModulation(at: index, block: .amplitudeEnvelope) },
            onRandomize: { model.randomizeSynthModulation(at: index, block: .amplitudeEnvelope) }
        ) {
            EnvelopeSketchView(points: amplitudeEnvelopePoints)

            ParameterRow(
                title: "Attack",
                value: wavetable.synthProgram.amplitudeEnvelope.attack,
                range: 0...0.5,
                unit: "s",
                fractionDigits: 3,
                defaultValue: 0.0,
                setValue: { model.updateSynthAmplitudeEnvelopeAttack(at: index, to: $0) }
            )

            ParameterRow(
                title: "Decay",
                value: wavetable.synthProgram.amplitudeEnvelope.decay,
                range: 0.001...1.2,
                unit: "s",
                fractionDigits: 3,
                defaultValue: 0.18,
                setValue: { model.updateSynthAmplitudeEnvelopeDecay(at: index, to: $0) }
            )

            ParameterRow.percent(
                title: "Sustain",
                value: wavetable.synthProgram.amplitudeEnvelope.sustain,
                defaultValue: 0.0,
                setValue: { model.updateSynthAmplitudeEnvelopeSustain(at: index, to: $0) }
            )

            ParameterRow(
                title: "Release",
                value: wavetable.synthProgram.amplitudeEnvelope.release,
                range: 0...2.0,
                unit: "s",
                fractionDigits: 3,
                defaultValue: 0.08,
                setValue: { model.updateSynthAmplitudeEnvelopeRelease(at: index, to: $0) }
            )
        }
    }

    private var amplitudeEnvelopePoints: [CGPoint] {
        let envelope = wavetable.synthProgram.amplitudeEnvelope
        let sustainDisplayTime = 0.20
        let total = max(0.05, envelope.attack + envelope.decay + sustainDisplayTime + envelope.release)
        let attackFraction = envelope.attack / total
        let decayFraction = envelope.decay / total
        let releaseStart = (envelope.attack + envelope.decay + sustainDisplayTime) / total
        return [
            CGPoint(x: 0, y: 0),
            CGPoint(x: attackFraction, y: 1),
            CGPoint(x: min(1, attackFraction + decayFraction), y: envelope.sustain),
            CGPoint(x: min(1, releaseStart), y: envelope.sustain),
            CGPoint(x: 1, y: 0)
        ]
    }

    private var pitchCard: some View {
        EditorCard(
            title: "Pitch",
            isOn: Binding(
                get: { wavetable.synthProgram.pitchEnvelope.isEnabled },
                set: { model.updateSynthPitchEnvelopeEnabled(at: index, to: $0) }
            ),
            onInitialize: { model.initializeSynthModulation(at: index, block: .pitchEnvelope) },
            onRandomize: { model.randomizeSynthModulation(at: index, block: .pitchEnvelope) }
        ) {
            EnvelopeSketchView(points: pitchEnvelopePoints, showsCenterLine: true)

            ParameterRow(
                title: "Start",
                value: wavetable.synthProgram.pitchEnvelope.startSemitones,
                range: -24...24,
                unit: "st",
                fractionDigits: 1,
                defaultValue: 12,
                setValue: { model.updateSynthPitchEnvelopeStart(at: index, to: $0) }
            )

            ParameterRow(
                title: "End",
                value: wavetable.synthProgram.pitchEnvelope.endSemitones,
                range: -24...24,
                unit: "st",
                fractionDigits: 1,
                defaultValue: 0,
                setValue: { model.updateSynthPitchEnvelopeEnd(at: index, to: $0) }
            )

            ParameterRow(
                title: "Duration",
                value: wavetable.synthProgram.pitchEnvelope.duration,
                range: 0.005...1.2,
                unit: "s",
                fractionDigits: 3,
                defaultValue: 0.12,
                setValue: { model.updateSynthPitchEnvelopeDuration(at: index, to: $0) }
            )
        }
    }

    /// Semitone range is bipolar (-24…24); map onto the sketch's 0…1 canvas
    /// around a dashed center line at y = 0.5.
    private var pitchEnvelopePoints: [CGPoint] {
        let envelope = wavetable.synthProgram.pitchEnvelope
        func normalized(_ semitones: Double) -> Double {
            0.5 + (semitones / 48)
        }
        return [
            CGPoint(x: 0, y: normalized(envelope.startSemitones)),
            CGPoint(x: 1, y: normalized(envelope.endSemitones))
        ]
    }

    /// Period per LFO cycle in beats. Straight values plus the dotted (×1.5)
    /// and triplet (×2/3) neighbours; fractions are spelled as expressions so
    /// the picker tags bit-match the persisted Double.
    private static let beatSyncChoices: [(label: String, beats: Double)] = [
        ("1/8 Beat", 0.125),
        ("1/6 Beat (¼T)", 1.0 / 6.0),
        ("1/4 Beat", 0.25),
        ("1/3 Beat (½T)", 1.0 / 3.0),
        ("3/8 Beat (¼D)", 0.375),
        ("1/2 Beat", 0.5),
        ("2/3 Beat (1T)", 2.0 / 3.0),
        ("3/4 Beat (½D)", 0.75),
        ("1 Beat", 1),
        ("1 1/2 Beats (1D)", 1.5),
        ("2 Beats", 2),
        ("3 Beats", 3),
        ("4 Beats", 4),
        ("6 Beats", 6),
        ("8 Beats", 8),
        ("16 Beats", 16),
    ]

    /// One LFO period locked to the song's beat grid. A beat is
    /// rowsPerBeat x speed ticks, so synced periods are exact tick counts and
    /// follow BPM changes for free; the Hz rate row is bypassed while synced.
    private func beatSyncPicker(
        value: Double?,
        freeLabel: String = "Free (Hz)",
        help: String = "Free runs the LFO at the Hz rate; a beat value locks one LFO period to the beat grid (independent of BPM, exact on the 50\u{202F}Hz tick raster)",
        setValue: @escaping (Double?) -> Void
    ) -> some View {
        Picker("Sync", selection: Binding(
            get: { value ?? 0 },
            set: { setValue($0 == 0 ? nil : $0) }
        )) {
            Text(freeLabel).tag(0.0)
            ForEach(Self.beatSyncChoices, id: \.beats) { choice in
                Text(choice.label).tag(choice.beats)
            }
        }
        .pickerStyle(.menu)
        .labelsHidden()
        .help(help)
    }

    private func lfoShapeRow(selection: Binding<WavetableLFOShape>) -> some View {
        ParameterControlRow(title: "Shape") {
            LFOShapePicker(selection: selection)
        }
    }
}

/// Shared depth-onset controls for every periodic modulator. Keeping this as
/// a real view gives all four cards one consistent UI and update boundary.
private struct ModulationOnsetControls: View {
    let delayDuration: Double
    let fadeInDuration: Double
    let setDelay: (Double) -> Void
    let setFadeIn: (Double) -> Void

    var body: some View {
        ParameterRow(
            title: "Delay",
            value: delayDuration,
            range: 0...WavetableModulationOnset.maximumDelayDuration,
            unit: "s",
            fractionDigits: 2,
            defaultValue: 0.1,
            setValue: setDelay
        )

        ParameterRow(
            title: "Fade In",
            value: fadeInDuration,
            range: 0...WavetableModulationOnset.maximumFadeInDuration,
            unit: "s",
            fractionDigits: 2,
            defaultValue: 0.2,
            setValue: setFadeIn
        )
    }
}

/// One tile per wavetable frame; fixed tile width with horizontal scrolling so
/// large tables stay readable instead of shrinking into slivers.
private struct WavetableFrameStripView: View {
    var wavetable: WavetableInstrument

    var body: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 6) {
                ForEach(0..<wavetable.frameCount, id: \.self) { frameIndex in
                    VStack(spacing: 4) {
                        SampleWaveformView(
                            frames: frame(frameIndex),
                            loop: nil,
                            cornerRadius: 4,
                            centerLineOpacity: 0.22
                        )
                        Text("\(frameIndex + 1)")
                            .font(.system(size: 10, design: .monospaced))
                            .foregroundStyle(.secondary)
                    }
                    .frame(width: 56)
                }
            }
        }
    }

    private func frame(_ index: Int) -> [Float] {
        WavetableEditor.frame(at: index, in: wavetable) ?? []
    }
}

private struct WavetableAttackCard: View {
    @Bindable var model: PaulincheAppModel
    var previewState: InstrumentPreviewState
    let instrumentIndex: Int
    let wavetable: WavetableInstrument

    @State private var isImportingAudio = false
    @State private var isDropTargeted = false
    // Local drag state for the region beacons, model-committed on release —
    // same split the sample editor uses.
    @State private var startOffsetFrame = 0
    @State private var endFrame = 1

    private var attack: WavetableAttack? { wavetable.attack }

    private var sampleChoices: [(index: Int, sample: SampleInstrument)] {
        model.state.song.instruments.enumerated().compactMap { index, instrument in
            guard case let .sample(sample) = instrument, !sample.frames.isEmpty else { return nil }
            return (index, sample)
        }
    }

    var body: some View {
        EditorCard(title: "PCM Attack") {
            if let attack {
                configuredContent(attack)
            } else {
                emptyContent
            }
        }
        // Sample instruments, library entries, and Finder files all arrive as
        // a drag: the first two already publish their payloads for the mixer
        // and for Finder exports, so the card only has to accept them.
        .overlay {
            if isDropTargeted {
                RoundedRectangle(cornerRadius: Design.Radius.section)
                    .stroke(Color.accentColor, lineWidth: 2)
                    .allowsHitTesting(false)
            }
        }
        .onDrop(
            of: [.paulincheInstrumentRef, .fileURL],
            isTargeted: $isDropTargeted,
            perform: acceptAttackDrop
        )
        .onAppear(perform: syncFromAttack)
        .onChange(of: attack?.id) { _, _ in syncFromAttack() }
        .onChange(of: attack?.frames.count) { _, _ in syncFromAttack() }
        .onChange(of: attack?.startOffsetFrame) { _, _ in syncFromAttack() }
        .onChange(of: attack?.endFrame) { _, _ in syncFromAttack() }
        .fileImporter(
            isPresented: $isImportingAudio,
            allowedContentTypes: [.audio],
            allowsMultipleSelection: false
        ) { result in
            guard case let .success(urls) = result, let url = urls.first else { return }
            let accessed = url.startAccessingSecurityScopedResource()
            defer {
                if accessed { url.stopAccessingSecurityScopedResource() }
            }
            model.loadWavetableAttackFile(url, intoInstrumentAt: instrumentIndex)
        }
    }

    private var emptyContent: some View {
        VStack(alignment: .leading, spacing: Design.Spacing.md) {
            Label("Add a sampled transient before the modulated wavetable body.", systemImage: "waveform.path.ecg")
                .font(.callout)
                .foregroundStyle(.secondary)

            Text("Drop a sample from the instrument list, the library, or the Finder here — or pick one below. The audio is copied into this patch. The body envelope and modulation begin at the handoff.")
                .font(.caption)
                .foregroundStyle(.tertiary)

            sourceMenu(title: "Add PCM Attack", systemImage: "plus")
        }
    }

    /// One drop target for all three sources. An in-app sample instrument
    /// arrives as its own id and is copied straight from the song, so it keeps
    /// its exact frames instead of a WAV round-trip; library entries and
    /// Finder files arrive as file URLs and go through the audio importer.
    private func acceptAttackDrop(_ providers: [NSItemProvider]) -> Bool {
        if let provider = providers.first(where: { $0.hasItemConformingToTypeIdentifier(UTType.paulincheInstrumentRef.identifier) }) {
            provider.loadDataRepresentation(forTypeIdentifier: UTType.paulincheInstrumentRef.identifier) { data, _ in
                guard let data,
                      let id = UUID(uuidString: String(decoding: data, as: UTF8.self))
                else { return }
                Task { @MainActor in
                    model.setWavetableAttack(at: instrumentIndex, fromInstrumentID: id)
                }
            }
            return true
        }

        guard let provider = providers.first(where: { $0.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) }) else {
            return false
        }
        _ = provider.loadObject(ofClass: URL.self) { url, _ in
            guard let url else { return }
            Task { @MainActor in
                let accessed = url.startAccessingSecurityScopedResource()
                defer {
                    if accessed { url.stopAccessingSecurityScopedResource() }
                }
                model.loadWavetableAttackFile(url, intoInstrumentAt: instrumentIndex)
            }
        }
        return true
    }

    /// Attack-segment playhead mapped onto the card's full-sample x-axis.
    /// During the body the head has left this card (it lives in the header
    /// timeline), so nil hides it here.
    private func cardPlayheadProgress(_ attack: WavetableAttack) -> Double? {
        guard let playhead = previewState.playhead(for: wavetable.id),
              playhead.segment == .attack,
              attack.frames.count > 0
        else { return nil }
        let region = attack.activeFrameRange
        let position = Double(region.lowerBound) + (playhead.progress * Double(region.count))
        return position / Double(attack.frames.count)
    }

    private func configuredContent(_ attack: WavetableAttack) -> some View {
        VStack(alignment: .leading, spacing: Design.Spacing.md) {
            SampleWaveformView(
                summary: attack.waveformSummary,
                playheadProgress: cardPlayheadProgress(attack),
                centerLineOpacity: 0.3
            )
            .frame(height: 104)
            .overlay {
                AttackCrossfadeShade(
                    activeFrameRange: attack.activeFrameRange,
                    frameCount: attack.frames.count,
                    crossfadeFraction: HybridTimelineLayout.crossfadeFraction(for: wavetable)
                )
            }
            .overlay {
                WaveformBeaconOverlay(
                    frames: attack.frames,
                    beacons: AuditionableWaveformView.Beacons(
                        startOffset: $startOffsetFrame,
                        end: $endFrame,
                        loopStart: .constant(0),
                        loopEnd: .constant(1),
                        loopEnabled: .constant(false),
                        displayedStartOffset: attack.clampedStartOffsetFrame,
                        displayedEnd: attack.effectiveEndFrame,
                        displayedLoopStart: 0,
                        displayedLoopEnd: 1,
                        displayedLoopEnabled: false,
                        snapLoopDragToZeroCrossings: false,
                        changedStartOffset: { model.updateWavetableAttackStart(at: instrumentIndex, frame: startOffsetFrame) },
                        changedEnd: { model.updateWavetableAttackEnd(at: instrumentIndex, frame: endFrame) },
                        changedLoop: {}
                    )
                )
            }
            .accessibilityLabel("PCM attack waveform")

            HStack(alignment: .firstTextBaseline, spacing: Design.Spacing.sm) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(attack.name)
                        .font(.headline)
                        .lineLimit(1)
                    Text(
                        "\(AppUnitFormatter.integer(Int(attack.metadata.sampleRate.rounded()), unit: "Hz")) · "
                            + "\(AppUnitFormatter.integer(attack.activeFrameRange.count, unit: "frames"))"
                    )
                    .font(Design.Typography.valueCompact)
                    .foregroundStyle(.secondary)
                }
                Spacer(minLength: Design.Spacing.md)
                sourceMenu(title: "Replace", systemImage: "arrow.triangle.2.circlepath")
                Button("Remove", systemImage: "trash", role: .destructive) {
                    model.clearWavetableAttack(at: instrumentIndex)
                }
                .controlSize(.small)
            }

            Divider()

            ParameterRow.percent(
                title: "Level",
                value: attack.level,
                defaultValue: 1,
                setValue: { model.updateWavetableAttackLevel(at: instrumentIndex, to: $0) }
            )

            IntegerParameterRow(
                title: "Root Note",
                value: attack.rootNote.midiNote,
                range: 0...127,
                prefix: attack.rootNote.trackerName,
                unit: "MIDI",
                onChange: { model.updateWavetableAttackRootNote(at: instrumentIndex, midiNote: $0) }
            )

            IntegerParameterRow(
                title: "Fine",
                value: attack.fineTuneCents,
                range: -100...100,
                unit: "ct",
                onChange: { model.updateWavetableAttackFineTune(at: instrumentIndex, cents: $0) }
            )

            IntegerParameterRow(
                title: "Start",
                value: attack.clampedStartOffsetFrame,
                range: 0...max(0, attack.frames.count - 1),
                unit: "frames",
                onChange: { model.updateWavetableAttackStart(at: instrumentIndex, frame: $0) }
            )

            IntegerParameterRow(
                title: "End",
                value: attack.effectiveEndFrame,
                range: min(attack.frames.count, attack.clampedStartOffsetFrame + 1)...max(1, attack.frames.count),
                unit: "frames",
                onChange: { model.updateWavetableAttackEnd(at: instrumentIndex, frame: $0) }
            )

            IntegerParameterRow(
                title: "Handoff",
                value: attack.crossfadeCycles,
                range: 0...WavetableAttack.maximumCrossfadeCycles,
                unit: "cycles",
                onChange: { model.updateWavetableAttackCrossfadeCycles(at: instrumentIndex, cycles: $0) }
            )
            .help("Blend this many wavetable cycles into the end of the PCM attack. Zero makes a hard handoff.")
        }
    }

    private func syncFromAttack() {
        guard let attack else { return }
        startOffsetFrame = attack.clampedStartOffsetFrame
        endFrame = attack.effectiveEndFrame
    }

    private func sourceMenu(title: String, systemImage: String) -> some View {
        Menu {
            if sampleChoices.isEmpty {
                Text("No sample instruments")
            } else {
                ForEach(sampleChoices, id: \.sample.id) { choice in
                    Button("\(choice.index + 1). \(choice.sample.name)") {
                        model.setWavetableAttack(at: instrumentIndex, fromSampleAt: choice.index)
                    }
                }
                Divider()
            }
            Button("Import Audio…", systemImage: "square.and.arrow.down") {
                isImportingAudio = true
            }
        } label: {
            Label(title, systemImage: systemImage)
        }
        .controlSize(.small)
        .accessibilityLabel(title)
    }
}

/// Shared layout math for the hybrid header timeline and the attack card:
/// segment shares derive from real durations at the C-4 audition pitch (the
/// same reference the audition engine uses for its one-shot length).
enum HybridTimelineLayout {
    static let auditionMIDINote = Note(.c, octave: 4).midiNote
    /// Nominal body display length pairing with the attack duration; keeps a
    /// millisecond-scale transient readable and a seconds-long pad from
    /// swallowing the bank.
    private static let bodyDisplaySeconds = 0.6

    static func attackDurationSeconds(for wavetable: WavetableInstrument) -> Double {
        guard let attack = wavetable.attack else { return 0 }
        return attack.durationSeconds(atMIDINote: Double(auditionMIDINote) + wavetable.tuningSemitones)
    }

    static func attackFraction(for wavetable: WavetableInstrument) -> CGFloat {
        let seconds = attackDurationSeconds(for: wavetable)
        guard seconds > 0 else { return 0 }
        return CGFloat(min(0.5, max(0.18, seconds / (seconds + bodyDisplaySeconds))))
    }

    /// Crossfade tail as a share of the attack duration (clamped like the
    /// runtime clamps the crossfade to the attack length).
    static func crossfadeFraction(for wavetable: WavetableInstrument) -> Double {
        guard let attack = wavetable.attack else { return 0 }
        let bodyNote = Double(auditionMIDINote) + wavetable.tuningSemitones
        return attack.crossfadeFraction(atBodyMIDINote: bodyNote)
    }
}

/// Shades the crossfade handoff at the tail of the active PCM region, in the
/// attack card's full-sample coordinates. Gives the "Handoff cycles" number a
/// visible counterpart.
private struct AttackCrossfadeShade: View {
    var activeFrameRange: Range<Int>
    var frameCount: Int
    var crossfadeFraction: Double

    var body: some View {
        GeometryReader { proxy in
            let width = proxy.size.width
            let denominator = Double(max(1, frameCount))
            let endX = Double(activeFrameRange.upperBound) / denominator * width
            let shadeWidth = min(1, max(0, crossfadeFraction)) * Double(activeFrameRange.count) / denominator * width
            LinearGradient(
                colors: [Design.Accent.trim.opacity(0), Design.Accent.trim.opacity(0.22)],
                startPoint: .leading,
                endPoint: .trailing
            )
            .frame(width: shadeWidth)
            .offset(x: endX - shadeWidth)
        }
        .allowsHitTesting(false)
    }
}

/// Keeps preview progress from invalidating and remeasuring every synthesis
/// card on each telemetry update.
private struct WavetableInstrumentPreviewView: View {
    let previewState: InstrumentPreviewState
    let name: String
    let instrumentID: UUID
    let summary: WaveformSummary
    let attackSummary: WaveformSummary?
    let attackFraction: CGFloat
    let crossfadeFraction: Double
    let showsBodyPlayhead: Bool
    let preview: (_ looped: Bool) -> Void

    var body: some View {
        AuditionableWaveformView(
            name: name,
            summary: summary,
            waveformHeight: 76,
            cornerRadius: Design.Radius.section,
            centerLineOpacity: 0.30,
            playheadProgress: showsBodyPlayhead ? previewState.playheadProgress(for: instrumentID) : nil,
            isPreviewing: previewState.isPreviewing(instrumentID),
            isPreviewingLooped: previewState.isLooping(instrumentID),
            supportsOneShot: true,
            supportsLooped: true,
            preview: preview,
            waveformContent: attackSummary.map { attackSummary in
                {
                    AnyView(
                        HybridWaveformTimelineView(
                            attackSummary: attackSummary,
                            bodySummary: summary,
                            attackFraction: attackFraction,
                            crossfadeFraction: crossfadeFraction,
                            playhead: previewState.playhead(for: instrumentID),
                            showsBodyPlayhead: showsBodyPlayhead,
                            cornerRadius: Design.Radius.section,
                            centerLineOpacity: 0.30
                        )
                    )
                }
            }
        )
    }
}

private extension ChipWaveform {
    var editorTitle: String {
        switch self {
            case .pulse:
                "Pulse"
            case .saw:
                "Saw"
            case .triangle:
                "Triangle"
            case .custom:
                "Custom"
        }
    }
}

private extension WavetableTimbreSweep.LoopMode {
    var editorTitle: String {
        switch self {
            case .holdEnd:
                "Hold"
            case .pingPong:
                "Ping-Pong"
            case .repeating:
                "Repeat"
        }
    }
}

private extension WavetableFilterBank.FilterType {
    var editorTitle: String {
        switch self {
            case .lowpass:
                "LP"
            case .bandpass:
                "BP"
            case .highpass:
                "HP"
            case .notch:
                "NOTCH"
        }
    }
}
