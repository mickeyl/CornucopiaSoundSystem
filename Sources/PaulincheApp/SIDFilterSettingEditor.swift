import PaulincheCore
import SwiftUI

/// Cutoff, resonance and mode of the chip's one filter. Used for the song's
/// idle filter and for the start state of an instrument's filter program.
struct SIDFilterSettingEditor: View {
    var setting: SIDFilterSetting
    var onChange: (_ continuous: Bool, _ mutate: (inout SIDFilterSetting) -> Void) -> Void

    private static let modes: [SIDFilterMode] = [.lowPass, .bandPass, .highPass]

    var body: some View {
        ParameterControlRow(title: SIDStrings.text("Mode")) {
            HStack(spacing: Design.Spacing.xs) {
                ForEach(Self.modes, id: \.rawValue) { mode in
                    Toggle(Self.name(of: mode), isOn: Binding(
                        get: { setting.mode.contains(mode) },
                        set: { isOn in
                            onChange(false) {
                                if isOn { $0.mode.insert(mode) } else { $0.mode.remove(mode) }
                            }
                        }
                    ))
                    .toggleStyle(.button)
                    .controlSize(.small)
                }
            }
        }

        if setting.mode.isEmpty {
            Text(SIDStrings.text("Without a mode the filter passes nothing; routed voices fall silent."))
                .font(.caption2)
                .foregroundStyle(.orange)
                .fixedSize(horizontal: false, vertical: true)
        }

        SIDRegisterRow(
            title: SIDStrings.text("Cutoff"),
            value: setting.cutoff,
            range: SIDFilterSetting.cutoffRange
        ) { value in
            onChange(true) { $0.cutoff = value }
        }

        SIDRegisterRow(
            title: SIDStrings.text("Resonance"),
            value: setting.resonance,
            range: SIDFilterSetting.resonanceRange
        ) { value in
            onChange(true) { $0.resonance = value }
        }
    }

    private static func name(of mode: SIDFilterMode) -> String {
        switch mode {
            case .lowPass: SIDStrings.text("Low-pass")
            case .bandPass: SIDStrings.text("Band-pass")
            default: SIDStrings.text("High-pass")
        }
    }
}
