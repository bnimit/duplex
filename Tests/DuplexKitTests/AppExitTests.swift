import XCTest
@testable import DuplexKit

/// macOS keeps an app that has quit in its running list, with isTerminated false, while any
/// process it started is alive. The link follower is such a process, so waiting for
/// isTerminated meant waiting for itself and "Relaunch Now" never reopened the instance.
final class AppExitTests: XCTestCase {
    private func sleeper() throws -> Process {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/sleep")
        process.arguments = ["30"]
        try process.run()
        return process
    }

    func testRunningProcessHasNotExited() throws {
        let process = try sleeper()
        defer { process.terminate() }
        XCTAssertFalse(AppExit.hasExited(pid: process.processIdentifier, isTerminated: false))
    }

    func testGoneProcessHasExitedEvenWhileMacOSStillListsTheApp() throws {
        let process = try sleeper()
        let pid = process.processIdentifier
        process.terminate()
        process.waitUntilExit()
        XCTAssertTrue(AppExit.hasExited(pid: pid, isTerminated: false))
    }

    func testTerminatedAppHasExited() {
        XCTAssertTrue(AppExit.hasExited(pid: -1, isTerminated: true))
    }

    /// A process of another user (launchd) refuses the probe but is alive.
    func testProcessWeMayNotSignalIsStillRunning() {
        XCTAssertFalse(AppExit.hasExited(pid: 1, isTerminated: false))
    }

    /// kill(-1, 0) would ask about every process, so an unknown pid must not reach it.
    func testUnknownPidFallsBackToIsTerminated() {
        XCTAssertFalse(AppExit.hasExited(pid: -1, isTerminated: false))
    }
}
