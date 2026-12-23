import XCTest
@testable import DuplexKit

/// An instance only follows the original app's updates when it launches, so one left running
/// for weeks falls behind (Claude Personal stayed on 5.11492.5 while Claude updated to
/// 18.19841.1). RelaunchNotice decides when to suggest a relaunch and what to say.
final class RelaunchNoticeTests: XCTestCase {
    let now = Date(timeIntervalSince1970: 1_800_000_000)

    func testDueWhenOriginalUpdatedAndNeverShown() {
        XCTAssertTrue(RelaunchNotice.isDue(recorded: "5.11492.5 (5.11492.5)",
                                           installed: "18.19841.1 (18.19841.1)",
                                           lastShown: nil, now: now))
    }

    func testNotDueWhenInstanceIsCurrent() {
        XCTAssertFalse(RelaunchNotice.isDue(recorded: "18.19841.1 (18.19841.1)",
                                            installed: "18.19841.1 (18.19841.1)",
                                            lastShown: nil, now: now))
    }

    /// A rolled-back original is not an update: the launcher keeps the newer clone and asks at
    /// launch instead, so relaunching would not "update" anything.
    func testNotDueWhenOriginalWasRolledBack() {
        XCTAssertFalse(RelaunchNotice.isDue(recorded: "18.19841.1 (18.19841.1)",
                                            installed: "5.11492.5 (5.11492.5)",
                                            lastShown: nil, now: now))
    }

    /// Versions are ordered numerically, so 1.10 is newer than 1.9.
    func testDueWhenNumericallyNewer() {
        XCTAssertTrue(RelaunchNotice.isDue(recorded: "1.9", installed: "1.10", lastShown: nil, now: now))
    }

    /// Legacy wrappers and unreadable plists have no version: say nothing rather than guess.
    func testNotDueWhenEitherVersionIsUnknown() {
        XCTAssertFalse(RelaunchNotice.isDue(recorded: nil, installed: "2.0", lastShown: nil, now: now))
        XCTAssertFalse(RelaunchNotice.isDue(recorded: "1.0", installed: nil, lastShown: nil, now: now))
    }

    func testLaterKeepsQuietForADay() {
        let shortlyAgo = now.addingTimeInterval(-RelaunchNotice.remindInterval + 60)
        XCTAssertFalse(RelaunchNotice.isDue(recorded: "1.0", installed: "2.0", lastShown: shortlyAgo, now: now))
    }

    func testRemindsAgainAfterADay() {
        let dayAgo = now.addingTimeInterval(-RelaunchNotice.remindInterval - 1)
        XCTAssertTrue(RelaunchNotice.isDue(recorded: "1.0", installed: "2.0", lastShown: dayAgo, now: now))
    }

    func testDisplayVersionDropsRepeatedBuild() {
        XCTAssertEqual(RelaunchNotice.displayVersion("18.19841.1 (18.19841.1)"), "18.19841.1")
        XCTAssertEqual(RelaunchNotice.displayVersion("2.0 (200)"), "2.0 (200)")
        XCTAssertEqual(RelaunchNotice.displayVersion("2.0"), "2.0")
        XCTAssertEqual(RelaunchNotice.displayVersion("(200)"), "(200)")
    }

    func testTextNamesBothCopiesAndVersions() {
        let text = RelaunchNotice.text(instanceName: "Claude Personal", appName: "Claude", targetBundleID: "com.anthropic.claudefordesktop",
                                       recorded: "5.11492.5 (5.11492.5)", installed: "18.19841.1 (18.19841.1)")
        XCTAssertEqual(text.title, "Relaunch Claude Personal to update it")
        XCTAssertTrue(text.message.contains("Claude was updated to 18.19841.1"), text.message)
        XCTAssertTrue(text.message.contains("Claude Personal is still on 5.11492.5"), text.message)
        XCTAssertTrue(text.message.contains("closes everything open in Claude Personal"), text.message)
    }

    // MARK: - Password prompt

    private func message(target: String) -> String {
        RelaunchNotice.text(instanceName: "Claude Personal", appName: "Claude", targetBundleID: target,
                            recorded: "19.1 (19.1)", installed: "19.2 (19.2)").message
    }

    /// After a Claude update macOS asks before letting an instance read "Claude Safe Storage". Unannounced, that prompt looks like something is wrong.
    func testClaudeNoticeAnnouncesThePasswordPrompt() {
        XCTAssertTrue(message(target: "com.anthropic.claudefordesktop")
            .hasSuffix("If macOS then asks for your Mac password, it is so Claude can read its saved sign-in. Choose Always Allow."))
    }

    /// Other instances run on the mock keychain and never ask.
    func testOtherAppsDoNotMentionAPassword() {
        XCTAssertFalse(message(target: "com.openai.codex").contains("password"))
    }
}
