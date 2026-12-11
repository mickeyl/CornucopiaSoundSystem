import XCTest
@testable import PaulincheApp

/// A text asked for under a key the table does not hold comes back in
/// English without a complaint, so the keys are checked against the code.
final class SIDStringsKeyTests: XCTestCase {
    func testEveryTextAskedForIsInBothTables() throws {
        let sources = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Sources/PaulincheApp")
        let files = try FileManager.default.contentsOfDirectory(at: sources, includingPropertiesForKeys: nil)
            .filter { $0.pathExtension == "swift" }
        var keys: Set<String> = []
        for file in files {
            keys.formUnion(Self.keys(in: try String(contentsOf: file, encoding: .utf8)))
        }
        XCTAssertGreaterThan(keys.count, 200)

        for language in ["en", "de"] {
            let table = try XCTUnwrap(NSDictionary(contentsOf: sources.appendingPathComponent(
                "Resources/\(language).lproj/SID.strings"
            )) as? [String: String])
            // The scanner cannot tell an interpolated number from a string.
            let entries = Set(table.keys.map { $0.replacingOccurrences(of: "%lld", with: "%@") })
            for key in keys.sorted() where !entries.contains(key) {
                XCTFail("\(language): no entry for \"\(key)\"")
            }
        }
    }

    func testTheScannerReadsAKeyAsTheRuntimeBuildsIt() {
        let source = #"SIDStrings.text("\(a) of \(name(of: b)) \u{2013} \"x\" \("\(c)")")"#
        XCTAssertEqual(Self.keys(in: source), ["%@ of %@ \u{2013} \"x\" %@"])
    }

    /// The keys of all `SIDStrings.text("...")` calls, every interpolation
    /// written as `%@`.
    private static func keys(in source: String) -> Set<String> {
        var keys: Set<String> = []
        let marker = "SIDStrings.text("
        var rest = Substring(source)
        while let found = rest.range(of: marker) {
            rest = rest[found.upperBound...]
            var cursor = rest.drop { $0.isWhitespace }
            guard cursor.first == "\"" else { continue }
            cursor = cursor.dropFirst()
            var key = ""
            scan: while let character = cursor.first {
                cursor = cursor.dropFirst()
                switch character {
                    case "\"":
                        break scan
                    case "\\":
                        guard let escaped = cursor.first else { break scan }
                        cursor = cursor.dropFirst()
                        switch escaped {
                            case "(":
                                cursor = afterInterpolation(cursor)
                                key += "%@"
                            case "u":
                                let digits = cursor.dropFirst().prefix { $0 != "}" }
                                cursor = cursor.dropFirst(digits.count + 2)
                                if let scalar = UInt32(digits, radix: 16).flatMap(Unicode.Scalar.init) {
                                    key.unicodeScalars.append(scalar)
                                }
                            case "n":
                                key += "\n"
                            default:
                                key.append(escaped)
                        }
                    default:
                        key.append(character)
                }
            }
            keys.insert(key)
        }
        return keys
    }

    /// What follows the parenthesis that closes an interpolation, strings
    /// inside it skipped.
    private static func afterInterpolation(_ text: Substring) -> Substring {
        var cursor = text
        var depth = 1
        var inString = false
        while let character = cursor.first {
            cursor = cursor.dropFirst()
            switch character {
                case "\\":
                    guard inString, let escaped = cursor.first else { continue }
                    cursor = cursor.dropFirst()
                    if escaped == "(" { cursor = afterInterpolation(cursor) }
                case "\"":
                    inString.toggle()
                case "(" where !inString:
                    depth += 1
                case ")" where !inString:
                    depth -= 1
                    if depth == 0 { return cursor }
                default:
                    break
            }
        }
        return cursor
    }
}
