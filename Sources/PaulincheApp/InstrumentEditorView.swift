import PaulincheCore
import SwiftUI

/// The instrument editor window: a fixed header band (name, type, metrics,
/// window actions) above the type-specific editor.
struct InstrumentEditorView: View {
    @Bindable var model: PaulincheAppModel
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        Group {
            if let index = selectedInstrumentIndex,
               model.song.instruments.indices.contains(index) {
                editor(for: model.song.instruments[index], at: index)
            } else {
                emptyState
            }
        }
        .padding(Design.Spacing.xl)
        .frame(
            minWidth: editorMinWidth,
            maxWidth: .infinity,
            minHeight: 560,
            maxHeight: .infinity,
            alignment: .topLeading
        )
        .midiInputCaptureOverlay(model: model)
        .sheet(item: $model.pendingEffectChainBake) { context in
            AUEffectChainView(
                context: context,
                masterGain: model.masterGain,
                presetStore: model.auChainPresetStore,
                onBake: { frames, sampleRate, effectCount in
                    model.commitEffectChainBake(frames: frames, sampleRate: sampleRate, effectCount: effectCount)
                },
                onCancel: { model.cancelEffectChainBake() }
            )
        }
    }

    private func editor(for instrument: Instrument, at index: Int) -> some View {
        VStack(alignment: .leading, spacing: Design.Spacing.lg) {
            InstrumentEditorHeader(model: model, instrument: instrument, index: index, close: close)

            Group {
                switch instrument {
                    case let .sample(sample):
                        SampleInstrumentEditorView(
                            model: model,
                            previewState: model.instrumentPreviewState,
                            index: index,
                            sample: sample
                        )
                    case let .wavetable(wavetable):
                        WavetableSynthEditorView(
                            model: model,
                            previewState: model.instrumentPreviewState,
                            index: index,
                            wavetable: wavetable
                        )
                    case let .sid(sid):
                        SIDInstrumentEditorView(model: model, index: index, instrument: sid)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
    }

    private var emptyState: some View {
        VStack(alignment: .leading, spacing: Design.Spacing.lg) {
            HStack {
                Text("Instrument Editor")
                    .font(.title2.weight(.semibold))
                Spacer()
                Button("Close", action: close)
                    .keyboardShortcut(.cancelAction)
            }

            ContentUnavailableView(
                "No Instrument Selected",
                systemImage: "pianokeys",
                description: Text("Choose an instrument from the instrument panel to edit it here.")
            )
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private func close() {
        model.closeInstrumentEditor()
        dismiss()
    }

    private var editorMinWidth: CGFloat {
        guard let index = selectedInstrumentIndex,
              model.song.instruments.indices.contains(index)
        else { return 560 }
        switch model.song.instruments[index] {
            case .sample:
                return 560
            case .sid:
                return 640
            case .wavetable:
                return 780
        }
    }

    private var selectedInstrumentIndex: Int? {
        model.selectedInstrument
    }
}

/// Shared instrument-editor body: a persistent waveform/audition header above
/// the independently scrolling parameter cards.
struct InstrumentEditorContentLayout<Header: View, Content: View>: View {
    @ViewBuilder var header: Header
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: Design.Spacing.lg) {
            header

            Divider()

            ScrollView {
                content
                    .frame(maxWidth: .infinity, alignment: .topLeading)
                    .padding(.bottom, Design.Spacing.sm)
            }
        }
    }
}

private struct InstrumentEditorHeader: View {
    @Bindable var model: PaulincheAppModel
    var instrument: Instrument
    var index: Int
    var close: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: Design.Spacing.xs) {
            HStack(spacing: Design.Spacing.md) {
                InstrumentColorPickerButton(
                    resolvedColor: instrument.resolvedColor(at: index),
                    usesAutomaticColor: instrument.color == nil,
                    setColor: { model.setInstrumentColor(at: index, to: $0) }
                )

                TextField("Instrument", text: Binding(
                    get: { instrument.name },
                    set: { model.renameInstrument(at: index, to: $0) }
                ))
                .textFieldStyle(.plain)
                .font(.title2.weight(.semibold))

                Spacer()

                if case .wavetable = instrument {
                    Menu {
                        ForEach(WavetableSynthPreset.Category.allCases, id: \.self) { category in
                            Section(category.rawValue) {
                                ForEach(WavetableSynthPreset.allCases.filter { $0.category == category }) { preset in
                                    Button(preset.title) {
                                        model.applyWavetableSynthPreset(at: index, preset: preset)
                                    }
                                }
                            }
                        }
                    } label: {
                        Image(systemName: "square.stack.3d.up")
                    }
                    .menuStyle(.borderlessButton)
                    .fixedSize()
                    .help("Load a synth preset — replaces every synthesis parameter")
                    .accessibilityLabel("Load synth preset")

                    Button {
                        model.copySynthProgram(at: index)
                    } label: {
                        Image(systemName: "doc.on.doc")
                    }
                    .buttonStyle(.borderless)
                    .help("Copy synth program")
                    .accessibilityLabel("Copy synth program")

                    Button {
                        model.pasteSynthProgram(at: index)
                    } label: {
                        Image(systemName: "doc.on.clipboard")
                    }
                    .buttonStyle(.borderless)
                    .disabled(model.copiedWavetableSynthProgram == nil)
                    .help("Paste synth program")
                    .accessibilityLabel("Paste synth program")
                }

                Button("Close", action: close)
                    .keyboardShortcut(.cancelAction)
            }

            HStack(spacing: Design.Spacing.sm) {
                Text(typeLabel)
                    .font(.caption2.weight(.semibold))
                    .kerning(0.5)
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, Design.Spacing.sm)
                    .padding(.vertical, 2)
                    .background(Capsule().fill(Color.secondary.opacity(0.12)))

                Text(metricsLabel)
                    .font(Design.Typography.valueCompact)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private var typeLabel: String {
        switch instrument {
            case .sample:
                "SAMPLE"
            case let .wavetable(wavetable):
                wavetable.attack == nil ? "WAVETABLE" : "HYBRID"
            case .sid:
                String(localized: "SID", table: "SID", bundle: .module)
        }
    }

    private var metricsLabel: String {
        switch instrument {
            case let .sample(sample):
                "\(AppUnitFormatter.integer(Int(sample.metadata.sampleRate.rounded()), unit: "Hz")) · \(AppUnitFormatter.integer(sample.metadata.channelCount, unit: "ch")) · \(AppUnitFormatter.integer(sample.metadata.frameCount, unit: "frames")) · Peak \(rawPeakLabel(sample))"
            case let .wavetable(wavetable):
                if let attack = wavetable.attack {
                    "PCM \(AppUnitFormatter.integer(attack.activeFrameRange.count, unit: "frames")) → \(wavetable.frameCount) × \(AppUnitFormatter.integer(wavetable.frameSize, unit: "frames"))"
                } else {
                    "\(wavetable.frameCount) × \(AppUnitFormatter.integer(wavetable.frameSize, unit: "frames")) · \(AppUnitFormatter.integer(wavetable.frameCount * wavetable.frameSize, unit: "samples"))"
                }
            case let .sid(sid):
                SIDInstrumentSummary.label(for: sid)
        }
    }

    private func rawPeakLabel(_ sample: SampleInstrument) -> String {
        guard let decibels = AudioMeterScale.decibelsFullScale(
            forAmplitude: Double(sample.waveformSummary.peak)
        ) else {
            return AppUnitFormatter.measured("−∞", unit: "dBFS")
        }
        return AppUnitFormatter.decimal(decibels, fractionDigits: 1, unit: "dBFS")
    }
}
