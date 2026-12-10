import SwiftUI

/// A table's value call by call, drawn as the staircase the player produces.
struct SIDModulationCurve: Shape {
    /// The start value followed by the value of every call after it.
    var values: [Int]
    var range: ClosedRange<Int>

    func path(in rect: CGRect) -> Path {
        var path = Path()
        guard values.count > 1 else { return path }
        let span = Double(max(1, range.upperBound - range.lowerBound))
        let callWidth = rect.width / Double(values.count)
        func y(_ value: Int) -> Double {
            rect.maxY - rect.height * Double(value - range.lowerBound) / span
        }
        path.move(to: CGPoint(x: rect.minX, y: y(values[0])))
        for (index, value) in values.enumerated() {
            let x = rect.minX + Double(index) * callWidth
            path.addLine(to: CGPoint(x: x, y: y(value)))
            path.addLine(to: CGPoint(x: x + callWidth, y: y(value)))
        }
        return path
    }
}
