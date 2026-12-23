import XCTest
@testable import DuplexKit

/// The What's New window opens by itself once, the first time Duplex runs after an update, and
/// never on a fresh install.
final class WhatsNewTests: XCTestCase {
    private var defaults: UserDefaults!
    private var suiteName: String!
    private let current = WhatsNew.releases[0].version

    override func setUpWithError() throws {
        suiteName = "duplex-whatsnew-tests-\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suiteName)
    }

    override func tearDownWithError() throws {
        defaults.removePersistentDomain(forName: suiteName)
    }

    private func takeDue(_ version: String, hasInstances: Bool = false) -> ReleaseNotes? {
        WhatsNew.takeDue(current: version, defaults: defaults, hasInstances: hasInstances)
    }

    func testFreshInstallShowsNothingNowOrLater() {
        XCTAssertNil(takeDue(current))
        defaults.set(Date(), forKey: "update.lastChecked") // written later in the first run
        XCTAssertNil(takeDue(current, hasInstances: true))
    }

    /// Duplex 1.3.0 and earlier never recorded a version, so earlier use shows in other ways.
    func testFirstRunAfterAVersionThatRecordedNothing() {
        XCTAssertNotNil(takeDue(current, hasInstances: true))
        for key in ["update.lastChecked", "license.key"] {
            defaults.removeObject(forKey: WhatsNew.lastSeenKey)
            defaults.set("x", forKey: key)
            XCTAssertNotNil(takeDue(current), key)
            defaults.removeObject(forKey: key)
        }
    }

    func testShownOncePerVersion() {
        defaults.set("1.0.0", forKey: WhatsNew.lastSeenKey)
        XCTAssertEqual(takeDue(current)?.version, current)
        XCTAssertNil(takeDue(current, hasInstances: true))
    }

    func testRollingBackAndForwardDoesNotShowItAgain() {
        defaults.set(current, forKey: WhatsNew.lastSeenKey)
        XCTAssertNil(takeDue("1.0.0", hasInstances: true))
        XCTAssertNil(takeDue(current, hasInstances: true))
    }

    func testVersionWithoutNotesShowsNothingButCountsAsSeen() {
        defaults.set(current, forKey: WhatsNew.lastSeenKey)
        XCTAssertNil(takeDue("999.0"))
        XCTAssertEqual(defaults.string(forKey: WhatsNew.lastSeenKey), "999.0")
    }

    func testDevelopmentBuildRecordsNothing() {
        XCTAssertNil(takeDue("dev", hasInstances: true))
        XCTAssertNil(defaults.string(forKey: WhatsNew.lastSeenKey))
    }

    /// A reminder to write notes with every version bump.
    func testTheVersionBeingBuiltHasNotes() throws {
        let script = try String(contentsOf: URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("scripts/build-app.sh"), encoding: .utf8)
        let marker = "<key>CFBundleShortVersionString</key><string>"
        let start = try XCTUnwrap(script.range(of: marker)).upperBound
        let version = String(script[start...].prefix { $0 != "<" })
        XCTAssertNotNil(WhatsNew.notes(for: version),
                        "Duplex \(version) has no notes. Add them to WhatsNew.releases.")
    }

    func testInstanceNamesReadAsAList() {
        XCTAssertEqual(WhatsNew.list(["A"]), "A")
        XCTAssertEqual(WhatsNew.list(["A", "B"]), "A and B")
        XCTAssertEqual(WhatsNew.list(["A", "B", "C"]), "A, B and C")
    }
}
