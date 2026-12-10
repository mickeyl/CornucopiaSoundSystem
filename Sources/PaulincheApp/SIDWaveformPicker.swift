import PaulincheCore
import SwiftUI

/// Four toggles for the waveform bits of a voice. The chip accepts any
/// combination, so this is a set and not a single choice.
struct SIDWaveformPicker: View {
    var selection: SIDWaveformMask
    var showsNames = false
    var onChange: (SIDWaveformMask) -> Void

    private static let waveforms: [SIDWaveformMask] = [.triangle, .sawtooth, .pulse, .noise]

    var body: some View {
        HStack(spacing: Design.Spacing.sm) {
            HStack(spacing: 2) {
                ForEach(Self.waveforms, id: \.rawValue) { waveform in
                    Toggle(isOn: Binding(
                        get: { selection.contains(waveform) },
                        set: { isOn in
                            var next = selection
                            if isOn { next.insert(waveform) } else { next.remove(waveform) }
                            onChange(next)
                        }
                    )) {
                        SIDWaveformGlyph(waveform: waveform)
                            .stroke(style: StrokeStyle(lineWidth: 1.25, lineJoin: .round))
                            .frame(width: showsNames ? 22 : 16, height: showsNames ? 11 : 9)
                    }
                    .toggleStyle(.button)
                    .controlSize(.small)
                    .help(Self.name(of: waveform))
                    .accessibilityLabel(Self.name(of: waveform))
                }
            }

            if showsNames {
                Text(selectionName)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        }
    }

    /// Four names side by side do not fit a narrow card; the glyphs carry
    /// the choice and this spells out what is selected.
    private var selectionName: String {
        let names = Self.waveforms.filter(selection.contains).map(Self.name(of:))
        return names.isEmpty ? SIDStrings.text("No waveform") : names.joined(separator: " + ")
    }

    static func name(of waveform: SIDWaveformMask) -> String {
        switch waveform {
            case .triangle: SIDStrings.text("Triangle")
            case .sawtooth: SIDStrings.text("Sawtooth")
            case .pulse: SIDStrings.text("Pulse")
            default: SIDStrings.text("Noise")
        }
    }
}
