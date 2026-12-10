import PaulincheCore
import SwiftUI

/// The envelope of a held and then released note. Times are compressed so
/// the shortest attack and the longest release both stay readable; the sustain stretch has
/// a fixed width because its length is the note's, not the instrument's.
struct SIDEnvelopeCurve: Shape {
    var adsr: SIDADSR

    func path(in rect: CGRect) -> Path {
        func width(seconds: Double) -> Double {
            log10(1 + seconds * 1_000)
        }
        let attack = width(seconds: SIDADSR.nominalAttackSeconds(rate: adsr.attack))
        let decay = width(seconds: SIDADSR.nominalDecayReleaseSeconds(rate: adsr.decay))
        let release = width(seconds: SIDADSR.nominalDecayReleaseSeconds(rate: adsr.release))
        let longest = width(seconds: SIDADSR.nominalDecayReleaseSeconds(rate: SIDADSR.range.upperBound))
        let hold = longest / 2
        let scale = rect.width / (3 * longest + hold)
        let sustainY = rect.maxY - rect.height * Double(adsr.sustain) / Double(SIDADSR.range.upperBound)

        var path = Path()
        var x = rect.minX
        path.move(to: CGPoint(x: x, y: rect.maxY))
        x += attack * scale
        path.addLine(to: CGPoint(x: x, y: rect.minY))
        x += decay * scale
        path.addLine(to: CGPoint(x: x, y: sustainY))
        x += hold * scale
        path.addLine(to: CGPoint(x: x, y: sustainY))
        x += release * scale
        path.addLine(to: CGPoint(x: x, y: rect.maxY))
        return path
    }
}
