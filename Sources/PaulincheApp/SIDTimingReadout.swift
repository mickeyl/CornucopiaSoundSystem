import PaulincheCore
import SwiftUI

/// The row timing of a SID song. Host and C64 run the same player on the
/// same clock, so there is one line and no host/target split.
struct SIDTimingReadout: View {
    var speed: Int
    var groove: [Int]

    var body: some View {
        let callsPerRow = PlaybackTiming.averageTicksPerRow(baseSpeed: speed, groove: groove)
        let callRate = PlaybackTiming.playerFrameRate(soundTarget: .commodoreSID)
        let rowsPerSecond = callRate / callsPerRow
        let callRateText = AppUnitFormatter.decimal(callRate, fractionDigits: 2, unit: "Hz")
        let rowLengthText = AppUnitFormatter.decimal(
            callsPerRow,
            fractionDigits: groove.isEmpty ? 0 : 1,
            unit: SIDStrings.text("calls")
        )
        let tempoText = AppUnitFormatter.decimal(rowsPerSecond * 60 / 4, fractionDigits: 1, unit: "BPM")

        VStack(alignment: .leading, spacing: Design.Spacing.sm) {
            Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: Design.Spacing.lg, verticalSpacing: Design.Spacing.xs) {
                GridRow {
                    Text(SIDStrings.text("C64 (PAL) and macOS"))
                        .foregroundStyle(.secondary)
                    Text(AppUnitFormatter.decimal(rowsPerSecond, fractionDigits: 1, unit: SIDStrings.text("rows/s")))
                        .font(Design.Typography.value)
                        .gridColumnAlignment(.trailing)
                    Text(AppUnitFormatter.decimal(1_000 / rowsPerSecond, fractionDigits: 1, unit: SIDStrings.text("ms/row")))
                        .font(Design.Typography.value)
                        .foregroundStyle(.tertiary)
                        .gridColumnAlignment(.trailing)
                }
            }
            Divider()
            Text(SIDStrings.text("The player runs once per PAL frame, \(callRateText). A row lasts \(rowLengthText), which is ≈ \(tempoText) at four rows per beat. A SID song has no tempo value."))
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}
