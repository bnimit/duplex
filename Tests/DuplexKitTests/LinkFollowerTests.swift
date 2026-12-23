import XCTest
@testable import DuplexKit

/// Claude (and other Electron apps) call setAsDefaultProtocolClient at startup, so whichever
/// copy launched last owns claude:// and a sign-in started in another copy calls back to the
/// wrong one. LinkFollower decides how to move the scheme to the copy the user is using.
final class LinkFollowerTests: XCTestCase {
    let original = LinkApp(bundleID: "com.anthropic.claudefordesktop",
                           bundleURL: URL(fileURLWithPath: "/Applications/Claude.app"),
                           duplexTargetBundleID: nil, schemes: ["claude", "msauth.x"])
    let personal = LinkApp(bundleID: "com.duplex.claude-personal",
                           bundleURL: URL(fileURLWithPath: "/Applications/Claude Personal.app"),
                           duplexTargetBundleID: "com.anthropic.claudefordesktop", schemes: ["claude", "msauth.x"])
    let work = LinkApp(bundleID: "com.duplex.claude-work",
                       bundleURL: URL(fileURLWithPath: "/Applications/Claude Work.app"),
                       duplexTargetBundleID: "com.anthropic.claudefordesktop", schemes: ["claude"])
    let codex = LinkApp(bundleID: "com.openai.codex",
                        bundleURL: URL(fileURLWithPath: "/Applications/Codex.app"),
                        duplexTargetBundleID: nil, schemes: ["codex"])
    let codexPersonal = LinkApp(bundleID: "com.duplex.codex-personal",
                                bundleURL: URL(fileURLWithPath: "/Applications/Codex Personal.app"),
                                duplexTargetBundleID: "com.openai.codex", schemes: ["codex"])
    let chatGPT = LinkApp(bundleID: "com.openai.chat",
                          bundleURL: URL(fileURLWithPath: "/Applications/ChatGPT.app"),
                          duplexTargetBundleID: nil, schemes: ["codex"])

    private func claims(_ activated: LinkApp, handlers: [String: [LinkApp]],
                        defaults: [String: LinkApp]) -> [String] {
        LinkFollower.schemesToClaim(activated: activated,
                                    handlers: { handlers[$0] ?? [] },
                                    currentDefault: { defaults[$0]?.bundleURL })
    }

    // The reported bug: sign-in started in Claude Personal, but claude:// belonged to Claude.app.
    func testActivatedInstanceClaimsSchemeOwnedByOriginal() {
        let handlers = ["claude": [original, personal], "msauth.x": [original, personal]]
        let result = claims(personal, handlers: handlers,
                            defaults: ["claude": original, "msauth.x": original])
        XCTAssertEqual(result, ["claude", "msauth.x"])
    }

    func testActivatedOriginalTakesSchemeBackFromInstance() {
        let handlers = ["claude": [original, personal, work]]
        XCTAssertEqual(claims(original, handlers: handlers, defaults: ["claude": work]), ["claude"])
    }

    func testInstanceTakesSchemeFromSiblingInstance() {
        let handlers = ["claude": [original, personal, work]]
        XCTAssertEqual(claims(work, handlers: handlers, defaults: ["claude": personal]), ["claude"])
    }

    func testSchemeAlreadyOwnedIsLeftAlone() {
        let handlers = ["claude": [original, personal], "msauth.x": [original, personal]]
        let result = claims(personal, handlers: handlers,
                            defaults: ["claude": personal, "msauth.x": original])
        XCTAssertEqual(result, ["msauth.x"])
    }

    /// An app with no Duplex instance is none of Duplex's business, even if it shares a scheme
    /// with nothing Duplex made.
    func testOriginalWithoutInstancesClaimsNothing() {
        XCTAssertEqual(claims(original, handlers: ["claude": [original]], defaults: [:]), [])
    }

    /// ChatGPT also registers codex://, but it is not the app a Codex instance was made from.
    func testUnrelatedAppSharingSchemeClaimsNothing() {
        let handlers = ["codex": [codex, codexPersonal, chatGPT]]
        XCTAssertEqual(claims(chatGPT, handlers: handlers, defaults: ["codex": codexPersonal]), [])
        XCTAssertEqual(claims(codex, handlers: handlers, defaults: ["codex": chatGPT]), ["codex"])
    }

    /// An instance of one app never claims a scheme for a family it does not belong to.
    func testInstanceOnlyClaimsSchemesOfItsOwnFamily() {
        let otherInstance = LinkApp(bundleID: "com.duplex.other",
                                    bundleURL: URL(fileURLWithPath: "/Applications/Other.app"),
                                    duplexTargetBundleID: "com.example.other", schemes: ["claude"])
        let handlers = ["claude": [original, personal, otherInstance]]
        XCTAssertEqual(claims(otherInstance, handlers: handlers, defaults: ["claude": original]), [])
    }

    func testLinkAppReadsInstancePlistAndDropsSystemSchemes() {
        let plist: [String: Any] = [
            "CFBundleIdentifier": "com.duplex.claude-personal",
            DuplexPlistKey.targetBundleID: "com.anthropic.claudefordesktop",
            "CFBundleURLTypes": [
                ["CFBundleURLSchemes": ["claude"]],
                ["CFBundleURLSchemes": ["https", "msauth.x"]],
            ],
        ]
        let url = URL(fileURLWithPath: "/Applications/Claude Personal.app")
        let app = LinkApp(plist: plist, bundleURL: url)
        XCTAssertEqual(app, LinkApp(bundleID: "com.duplex.claude-personal", bundleURL: url,
                                    duplexTargetBundleID: "com.anthropic.claudefordesktop",
                                    schemes: ["claude", "msauth.x"]))
    }

    func testLinkAppNeedsABundleIdentifier() {
        XCTAssertNil(LinkApp(plist: [:], bundleURL: URL(fileURLWithPath: "/Applications/X.app")))
    }

    // When the last instance quits, a scheme left on a stopped instance goes back to the
    // original, so a later claude:// link does not launch an instance nobody is using.
    func testHandBackMovesSchemeFromStoppedInstanceToOriginal() {
        let result = LinkFollower.handBack(
            schemes: ["claude", "msauth.x"],
            currentDefault: { $0 == "claude" ? self.personal : self.original },
            isRunning: { _ in false },
            originalURL: { $0 == "com.anthropic.claudefordesktop" ? self.original.bundleURL : nil })
        XCTAssertEqual(result, ["claude": original.bundleURL])
    }

    func testHandBackLeavesRunningInstanceAlone() {
        let result = LinkFollower.handBack(
            schemes: ["claude"], currentDefault: { _ in self.personal },
            isRunning: { $0 == "com.duplex.claude-personal" },
            originalURL: { _ in self.original.bundleURL })
        XCTAssertEqual(result, [:])
    }

    func testFollowerArgumentIsRecognized() {
        XCTAssertTrue(LinkFollower.isFollowerInvocation(["/x/duplex-launcher", LinkFollower.argument]))
        XCTAssertFalse(LinkFollower.isFollowerInvocation(["/x/duplex-launcher"]))
        XCTAssertFalse(LinkFollower.isFollowerInvocation(["/x/duplex-launcher", "-psn_0_123"]))
    }

    func testLockLivesInDuplexSupportFolder() {
        XCTAssertEqual(LinkFollower.lockURL(homePath: "/Users/me").path,
                       "/Users/me/Library/Application Support/Duplex/link-follower.lock")
    }

    // MARK: - Replacing an older follower

    func testNewerFollowerReplacesAnOlderOne() {
        XCTAssertEqual(LinkFollower.outdatedFollower(lockText: "75546\n", current: "2"), 75546,
                       "launchers before version 2 wrote only their pid")
        XCTAssertEqual(LinkFollower.outdatedFollower(lockText: "75546 2\n", current: "3"), 75546)
    }

    func testSameOrNewerFollowerIsLeftRunning() {
        let own = LinkFollower.lockText(pid: 75546)
        XCTAssertNil(LinkFollower.outdatedFollower(lockText: own))
        XCTAssertNil(LinkFollower.outdatedFollower(lockText: "75546 3\n", current: "2"))
    }

    func testUnreadableLockStopsNothing() {
        for text in ["", "\n", "junk", "0\n", "1\n", "-1\n"] {
            XCTAssertNil(LinkFollower.outdatedFollower(lockText: text, current: "2"), text)
        }
    }
}
