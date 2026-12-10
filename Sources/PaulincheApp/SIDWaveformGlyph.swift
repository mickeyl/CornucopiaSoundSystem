import PaulincheCore
import SwiftUI

/// One cycle of a chip waveform as a line drawing, so waveform toggles read
/// without words in the narrow step table.
struct SIDWaveformGlyph: Shape {
    var waveform: SIDWaveformMask

    func path(in rect: CGRect) -> Path {
        var path = Path()
        func point(_ x: Double, _ y: Double) -> CGPoint {
            CGPoint(x: rect.minX + rect.width * x, y: rect.minY + rect.height * (1 - y))
        }
        let points: [(Double, Double)] = switch waveform {
            case .triangle:
                [(0, 0.5), (0.25, 1), (0.75, 0), (1, 0.5)]
            case .sawtooth:
                [(0, 0), (0.5, 1), (0.5, 0), (1, 1), (1, 0)]
            case .pulse:
                [(0, 0), (0, 1), (0.4, 1), (0.4, 0), (1, 0), (1, 1)]
            default:
                // Fixed, so the noise glyph does not flicker between redraws.
                [(0, 0.5), (0.1, 0.9), (0.2, 0.2), (0.3, 0.7), (0.4, 0.05), (0.5, 0.6),
                 (0.6, 0.35), (0.7, 1), (0.8, 0.15), (0.9, 0.75), (1, 0.4)]
        }
        path.addLines(points.map { point($0.0, $0.1) })
        return path
    }
}
