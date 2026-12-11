import PaulincheCore
import SwiftUI

/// One side of a comparison in the sound lab: the rendered sound with its
/// play button and playhead. It reads the preview state itself, so a
/// running playhead repaints this strip and not the list around it.
struct SIDSoundLabAuditionStrip: View {
    var title: String
    /// nil while the sound is rendered.
    var sample: SampleInstrument?
    var previewState: InstrumentPreviewState
    var waveformHeight: CGFloat = 30
    var play: (SampleInstrument) -> Void
    var stop: () -> Void

    var body: some View {
        if let sample {
            AuditionableWaveformView(
                name: sample.name,
                subtitle: title,
                summary: sample.waveformSummary,
                waveformHeight: waveformHeight,
                playheadProgress: previewState.playheadProgress(for: sample.id),
                isPreviewing: previewState.isPreviewing(sample.id),
                isPreviewingLooped: false,
                supportsOneShot: !sample.frames.isEmpty,
                supportsLooped: false,
                preview: { _ in
                    if previewState.isPreviewing(sample.id) {
                        stop()
                    } else {
                        play(sample)
                    }
                }
            )
        } else {
            VStack(alignment: .leading, spacing: Design.Spacing.focusInset) {
                Text(title)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .frame(height: 20)
                RoundedRectangle(cornerRadius: Design.Radius.section)
                    .fill(Color.secondary.opacity(0.08))
                    .frame(height: waveformHeight)
                    .overlay {
                        ProgressView()
                            .controlSize(.small)
                    }
            }
        }
    }
}
