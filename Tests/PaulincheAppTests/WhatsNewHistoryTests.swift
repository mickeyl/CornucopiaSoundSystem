import XCTest
@testable import PaulincheApp

final class WhatsNewHistoryTests: XCTestCase {
    func testEachMarketingVersionIsShownOnlyOnceIncludingAfterDowngrading() throws {
        let name = "WhatsNewHistoryTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        let history = WhatsNewHistory(defaults: defaults)
        XCTAssertFalse(history.hasSeen("1.1.0"))
        history.markSeen("1.1.0")
        XCTAssertTrue(WhatsNewHistory(defaults: defaults).hasSeen("1.1.0"))
        XCTAssertFalse(history.hasSeen("1.2.0"))
        history.markSeen("1.2.0")
        history.markSeen("1.1.0")
        XCTAssertTrue(history.hasSeen("1.1.0"))
        XCTAssertTrue(history.hasSeen("1.2.0"))
        XCTAssertEqual(defaults.stringArray(forKey: "Paulinche.WhatsNew.seenVersions"), ["1.1.0", "1.2.0"])
    }
}
