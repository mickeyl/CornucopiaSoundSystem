import PaulincheCore
import SwiftUI

/// The filter state a table segment sets, in the width of a table row.
struct SIDFilterSegmentEditor: View {
    var setting: SIDFilterSetting
    var onChange: (SIDFilterSetting) -> Void

    private static let modes: [SIDFilterMode] = [.lowPass, .bandPass, .highPass]

    var body: some View {
        HStack(spacing: Design.Spacing.xs) {
            SIDIntegerField(
                title: SIDStrings.text("Cutoff"),
                value: setting.cutoff,
                range: SIDFilterSetting.cutoffRange
            ) { cutoff in change { $0.cutoff = cutoff } }
            .help(SIDStrings.text("Cutoff"))

            Text(SIDStrings.text("Resonance"))
                .font(.caption)
                .foregroundStyle(.tertiary)
            SIDIntegerField(
                title: SIDStrings.text("Resonance"),
                value: setting.resonance,
                range: SIDFilterSetting.resonanceRange
            ) { resonance in change { $0.resonance = resonance } }

            ForEach(Self.modes, id: \.rawValue) { mode in
                Toggle(Self.shortName(of: mode), isOn: Binding(
                    get: { setting.mode.contains(mode) },
                    set: { isOn in
                        change { if isOn { $0.mode.insert(mode) } else { $0.mode.remove(mode) } }
                    }
                ))
                .toggleStyle(.button)
                .controlSize(.small)
                .help(Self.name(of: mode))
                .accessibilityLabel(Self.name(of: mode))
            }
        }
    }

    private func change(_ mutate: (inout SIDFilterSetting) -> Void) {
        var changed = setting
        mutate(&changed)
        onChange(changed)
    }

    private static func name(of mode: SIDFilterMode) -> String {
        switch mode {
            case .lowPass: SIDStrings.text("Low-pass")
            case .bandPass: SIDStrings.text("Band-pass")
            default: SIDStrings.text("High-pass")
        }
    }

    private static func shortName(of mode: SIDFilterMode) -> String {
        switch mode {
            case .lowPass: SIDStrings.text("LP")
            case .bandPass: SIDStrings.text("BP")
            default: SIDStrings.text("HP")
        }
    }
}
