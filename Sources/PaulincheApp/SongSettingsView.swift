import PaulincheCore
import SwiftUI

/// Per-document settings — the song's title and its default tempo/speed.
/// Unlike the app-wide `SettingsView`, everything here is stored in the
/// project and travels with the file. The timing readout makes the coarse
/// OCS speed steps explicit against the finer host clock.
struct SongSettingsView: View {
    @Bindable var model: PaulincheAppModel

    @State private var titleDraft: String = ""

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Design.Spacing.lg) {
                EditorCard(title: "Project") {
                    LabeledContent("Title") {
                        TextField("Untitled", text: $titleDraft)
                            .textFieldStyle(.roundedBorder)
                            .frame(maxWidth: 320)
                            .onSubmit { commitTitle() }
                    }
                }

                EditorCard(title: isSIDSong ? SIDStrings.text("Default Speed") : "Default Tempo") {
                    let groove = model.song.groove
                    let grooveIsActive = !groove.isEmpty

                    if grooveIsActive {
                        HStack(alignment: .firstTextBaseline, spacing: Design.Spacing.md) {
                            Text("Groove \(groove.map(String.init).joined(separator: "–")) controls timing; these default values are currently inactive.")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                            Button("Disable Groove") {
                                model.setSongGroove([])
                            }
                            .controlSize(.small)
                        }
                    }

                    if !isSIDSong {
                        tempoControl.disabled(grooveIsActive)
                    }
                    speedControl.disabled(grooveIsActive)

                    if !grooveIsActive {
                        Text(LocalizedStringKey(defaultTempoNote))
                            .font(.caption)
                            .foregroundStyle(.tertiary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }

                if !isSIDSong {
                    EditorCard(title: "Playback") {
                        playbackModeControl
                    }
                }

                EditorCard(title: "Groove") {
                    grooveControl
                }

                EditorCard(title: "Resulting Timing") {
                    if isSIDSong {
                        SIDTimingReadout(speed: model.song.speed, groove: model.song.groove)
                    } else {
                        timingReadout
                    }
                }

                if isSIDSong {
                    SIDChipSettingsCard(model: model)
                    SIDIdleFilterCard(model: model)
                }
            }
            .padding(Design.Spacing.xxl)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(minWidth: 480, minHeight: 420)
        .onAppear { titleDraft = model.song.title }
        .onChange(of: model.song.title) { _, newValue in
            // Keep the field live when the title changes elsewhere (rename,
            // open, undo) but do not clobber an in-progress edit.
            if titleDraft != newValue { titleDraft = newValue }
        }
    }

    private var isSIDSong: Bool {
        model.song.soundTarget == .commodoreSID
    }

    private var defaultTempoNote: String {
        isSIDSong
            ? SIDStrings.text("Speed is the number of player calls a row lasts; `F01` to `F1F` in a pattern change it from that row on.")
            : "Tempo and speed are the song's starting values; pattern `Fxx` effects still override them per row."
    }

    private var grooveNote: String {
        isSIDSong
            ? SIDStrings.text("Row lengths cycle through these call counts. This gives an average tempo between two speeds, and swing. A groove overrides `Fxx` speed changes while active.")
            : "Row lengths cycle through these tick counts. The steps are whole 50 Hz frames, so the sequence gives an average tempo between two speeds — and swing — without a CIA timer. A groove overrides `Fxx` speed changes while active."
    }

    private var playbackModeControl: some View {
        VStack(alignment: .leading, spacing: Design.Spacing.sm) {
            Picker("Mode", selection: Binding(
                get: { model.song.playbackMode },
                set: { model.setSongPlaybackMode($0) }
            )) {
                ForEach(SongPlaybackMode.allCases, id: \.self) { mode in
                    Text(mode.displayName).tag(mode)
                }
            }
            .pickerStyle(.segmented)
            .frame(maxWidth: 360)

            Text(playbackModeDescription)
                .font(.caption)
                .foregroundStyle(.tertiary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var tempoControl: some View {
        ParameterControlRow(title: "Tempo") {
            HStack(spacing: Design.Spacing.md) {
                Slider(
                    value: Binding(
                        get: { Double(model.song.tempo) },
                        set: { model.setSongTempo(Int($0.rounded())) }
                    ),
                    in: 32...255,
                    step: 1
                )
                Stepper(
                    value: Binding(
                        get: { model.song.tempo },
                        set: { model.setSongTempo($0) }
                    ),
                    in: 32...255
                ) {
                    Text(AppUnitFormatter.integer(model.song.tempo, unit: "BPM"))
                        .font(Design.Typography.value)
                        .foregroundStyle(.secondary)
                        .frame(width: 84, alignment: .trailing)
                }
            }
        }
    }

    private var speedControl: some View {
        ParameterControlRow(title: "Speed") {
            HStack(spacing: Design.Spacing.md) {
                Slider(
                    value: Binding(
                        get: { Double(model.song.speed) },
                        set: { model.setSongSpeed(Int($0.rounded())) }
                    ),
                    in: 1...31,
                    step: 1
                )
                Stepper(
                    value: Binding(
                        get: { model.song.speed },
                        set: { model.setSongSpeed($0) }
                    ),
                    in: 1...31
                ) {
                    Text(AppUnitFormatter.integer(model.song.speed, unit: isSIDSong ? SIDStrings.text("calls") : "ticks"))
                        .font(Design.Typography.value)
                        .foregroundStyle(.secondary)
                        .frame(width: 84, alignment: .trailing)
                }
            }
        }
    }

    @ViewBuilder
    private var grooveControl: some View {
        let groove = model.song.groove
        let isOn = !groove.isEmpty

        Toggle("Use a groove (per-row tick pattern)", isOn: Binding(
            get: { isOn },
            set: { enabled in
                if enabled {
                    // Seed an intermediate tempo between the current speed and
                    // the next slower step.
                    let speed = model.song.speed
                    model.setSongGroove([speed, min(31, speed + 1)])
                } else {
                    model.setSongGroove([])
                }
            }
        ))
        .toggleStyle(.checkbox)

        if isOn {
            HStack(spacing: Design.Spacing.xs) {
                ForEach(Array(groove.enumerated()), id: \.offset) { index, ticks in
                    Stepper(
                        value: Binding(
                            get: { ticks },
                            set: { newValue in
                                var next = groove
                                next[index] = newValue
                                model.setSongGroove(next)
                            }
                        ),
                        in: 1...31
                    ) {
                        Text("\(ticks)")
                            .font(Design.Typography.value)
                            .frame(width: 24, alignment: .trailing)
                    }
                    .fixedSize()
                }

                Divider().frame(height: 18)

                Button {
                    model.setSongGroove(groove + [groove.last ?? model.song.speed])
                } label: {
                    Image(systemName: "plus")
                }
                .disabled(groove.count >= PaulincheConstants.maxGrooveLength)
                .help("Add a step")

                Button {
                    model.setSongGroove(Array(groove.dropLast()))
                } label: {
                    Image(systemName: "minus")
                }
                .disabled(groove.count <= 2)
                .help("Remove the last step")
            }

            HStack(spacing: Design.Spacing.sm) {
                Text("Presets")
                    .font(.caption)
                    .foregroundStyle(.tertiary)
                Button("Swing") {
                    let speed = model.song.speed
                    model.setSongGroove([min(31, speed + 1), max(1, speed - 1)])
                }
                Button("Finer +½") {
                    let speed = model.song.speed
                    model.setSongGroove([speed, min(31, speed + 1)])
                }
                Button("Triplet feel") {
                    let speed = model.song.speed
                    model.setSongGroove([min(31, speed + 1), speed, max(1, speed - 1)])
                }
            }
            .buttonStyle(.bordered)
            .controlSize(.small)

            Text(LocalizedStringKey(grooveNote))
                .font(.caption)
                .foregroundStyle(.tertiary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var timingReadout: some View {
        let tempo = model.song.tempo
        let speed = model.song.speed
        let groove = model.song.groove
        let averageTicks = PlaybackTiming.averageTicksPerRow(baseSpeed: speed, groove: groove)
        let hostRowsPerSecond = groove.isEmpty
            ? PlaybackTiming.hostRowsPerSecond(tempo: tempo, speed: Int(averageTicks.rounded()))
            : PlaybackTiming.palFrameRate / averageTicks
        let hostRowMs = groove.isEmpty
            ? averageTicks * PlaybackTiming.hostTickSeconds(tempo: tempo) * 1_000
            : averageTicks / PlaybackTiming.palFrameRate * 1_000
        let ocsRowsPerSecond = PlaybackTiming.palFrameRate / averageTicks
        let ocsRowMs = averageTicks / PlaybackTiming.palFrameRate * 1_000
        let ocsBPM = PlaybackTiming.ocsBeatsPerMinute(baseSpeed: speed, groove: groove)

        return VStack(alignment: .leading, spacing: Design.Spacing.sm) {
            Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: Design.Spacing.lg, verticalSpacing: Design.Spacing.xs) {
                timingRow(
                    "Host (macOS)",
                    AppUnitFormatter.measured(format(hostRowsPerSecond), unit: "rows/s"),
                    AppUnitFormatter.measured(format(hostRowMs), unit: "ms/row")
                )
                timingRow(
                    "Amiga OCS (PAL VBlank)",
                    AppUnitFormatter.measured(format(ocsRowsPerSecond), unit: "rows/s"),
                    AppUnitFormatter.measured(format(ocsRowMs), unit: "ms/row")
                )
            }
            Divider()
            if groove.isEmpty {
                let slowerBPM = PlaybackTiming.ocsBeatsPerMinute(speed: speed + 1)
                let fasterBPM = speed > 1 ? PlaybackTiming.ocsBeatsPerMinute(speed: speed - 1) : nil
                Text("On OCS the row advances every \(speed) VBlank tick\(speed == 1 ? "" : "s"); tempo is ignored. At 4 rows/beat that is ≈ \(AppUnitFormatter.measured(format(ocsBPM), unit: "BPM")).")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Text(neighbourText(faster: fasterBPM, current: ocsBPM, slower: slowerBPM, speed: speed))
                    .font(.caption)
                    .foregroundStyle(.tertiary)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                let sequence = groove.map(String.init).joined(separator: "–")
                Text("Groove \(sequence): macOS and OCS both use the PAL VBlank clock; rows average \(AppUnitFormatter.measured(format(averageTicks), unit: "ticks")) ≈ \(AppUnitFormatter.measured(format(ocsBPM), unit: "BPM")) at 4 rows/beat. Tempo is ignored in this mode.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func timingRow(_ title: String, _ primary: String, _ secondary: String) -> some View {
        GridRow {
            Text(title)
                .foregroundStyle(.secondary)
            Text(primary)
                .font(Design.Typography.value)
                .gridColumnAlignment(.trailing)
            Text(secondary)
                .font(Design.Typography.value)
                .foregroundStyle(.tertiary)
                .gridColumnAlignment(.trailing)
        }
    }

    private func neighbourText(faster: Double?, current: Double, slower: Double, speed: Int) -> String {
        let currentText = "speed \(speed) ≈ \(AppUnitFormatter.measured(format(current), unit: "BPM"))"
        let slowerText = "speed \(speed + 1) ≈ \(AppUnitFormatter.measured(format(slower), unit: "BPM"))"
        guard let faster else {
            return "Neighbouring OCS steps: \(currentText), \(slowerText). The steps are wide because they are whole VBlank frames."
        }
        return "Neighbouring OCS steps: speed \(speed - 1) ≈ \(AppUnitFormatter.measured(format(faster), unit: "BPM")), \(currentText), \(slowerText). The steps are wide because they are whole VBlank frames."
    }

    private func format(_ value: Double) -> String {
        String(format: "%.1f", value)
    }

    private var playbackModeDescription: String {
        switch model.song.playbackMode {
            case .paulincheNative:
                "`900` starts samples at frame 0. Use this for Paulinche-authored songs."
            case .modCompatible:
                "`900` reuses the channel's previous `9xx` offset, matching legacy MOD replay quirks."
        }
    }

    private func commitTitle() {
        let trimmed = titleDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        model.renameSong(to: trimmed.isEmpty ? "Untitled" : trimmed)
    }
}
