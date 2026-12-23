import XCTest
@testable import DuplexKit

/// Full-loop test: generate a wrapper with the REAL duplex-launcher binary around a fake
/// Electron app whose executable dumps its argv, run the wrapper's launcher with a
/// redirected HOME, and assert the target ran with --user-data-dir and the data dir exists.
final class EndToEndTests: XCTestCase {
    var tmp: URL!
    override func setUpWithError() throws { tmp = try FixtureFactory.tempDir(name) }
    override func tearDownWithError() throws {
        // Every launch starts a link follower that outlives the launcher (it stays up while
        // any Duplex instance on this Mac runs), so stop the one this test started.
        if let pid = followerPID(home: tmp.appendingPathComponent("home"), wait: 2) { kill(pid, SIGTERM) }
        try? FileManager.default.removeItem(at: tmp)
    }

    /// The follower writes its pid into its lock file once it holds the lock.
    private func followerPID(home: URL, wait: TimeInterval) -> pid_t? {
        let lock = LinkFollower.lockURL(homePath: home.path)
        let deadline = Date().addingTimeInterval(wait)
        repeat {
            if let text = try? String(contentsOf: lock, encoding: .utf8),
               let pid = text.split(whereSeparator: \.isWhitespace).first.flatMap({ pid_t($0) }) { return pid }
            Thread.sleep(forTimeInterval: 0.05)
        } while Date() < deadline
        return nil
    }

    private func parentPID(of pid: pid_t) -> pid_t? {
        var info = kinfo_proc()
        var size = MemoryLayout<kinfo_proc>.stride
        var mib: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_PID, pid]
        guard sysctl(&mib, 4, &info, &size, nil, 0) == 0, size > 0 else { return nil }
        return info.kp_eproc.e_ppid
    }

    /// Claude makes itself the claude:// handler every time it starts, so a sign-in callback
    /// goes to the copy launched last. The follower that fixes this must be running whenever
    /// an instance is, detached from the instance's process, and only once per user.
    func testLauncherStartsOneDetachedLinkFollower() throws {
        let (_, wrapper) = try makeWrapper()
        let fakeHome = tmp.appendingPathComponent("home")
        XCTAssertEqual(try runLauncher(in: wrapper, home: fakeHome), 0)

        let pid = try XCTUnwrap(followerPID(home: fakeHome, wait: 5), "launcher should start the link follower")
        XCTAssertEqual(kill(pid, 0), 0, "follower should still be running after the launcher is done")
        XCTAssertEqual(parentPID(of: pid), 1, "follower must be detached from the app's process")

        XCTAssertEqual(try runLauncher(in: wrapper, home: fakeHome), 0)
        Thread.sleep(forTimeInterval: 1)
        XCTAssertEqual(followerPID(home: fakeHome, wait: 0), pid, "a second launch must not start another follower")
        XCTAssertEqual(kill(pid, 0), 0)
    }

    /// The test bundle lives in .build/<config>/; the launcher product sits alongside it.
    private func builtLauncherURL() throws -> URL {
        let buildDir = Bundle(for: EndToEndTests.self).bundleURL.deletingLastPathComponent()
        let launcher = buildDir.appendingPathComponent("duplex-launcher")
        try XCTSkipUnless(
            FileManager.default.isExecutableFile(atPath: launcher.path),
            "duplex-launcher not built; run `swift build` first")
        return launcher
    }

    private func runLauncher(in wrapper: URL, home: URL) throws -> Int32 {
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        let p = Process()
        p.executableURL = wrapper.appendingPathComponent("Contents/MacOS/duplex-launcher")
        var env = ProcessInfo.processInfo.environment
        env["HOME"] = home.path
        p.environment = env
        try p.run()
        p.waitUntilExit()
        return p.terminationStatus
    }

    private func plist(of bundle: URL) throws -> [String: Any] {
        let data = try Data(contentsOf: bundle.appendingPathComponent("Contents/Info.plist"))
        return try PropertyListSerialization.propertyList(from: data, format: nil) as! [String: Any]
    }

    /// The fixture script writes "$0 $@" next to the bundle it ran from: for a clone, that is
    /// the wrappers directory.
    private func recordedArgs() throws -> String {
        let argsFile = tmp.appendingPathComponent("wrappers/args.txt")
        XCTAssertTrue(FileManager.default.fileExists(atPath: argsFile.path), "the clone's binary should have run")
        return try String(contentsOf: argsFile, encoding: .utf8)
    }

    private func makeWrapper() throws -> (app: URL, wrapper: URL) {
        let fakeApp = try FixtureFactory.makeFakeApp(
            named: "FakeTron", bundleID: "com.duplex-tests.faketron", electron: true, in: tmp)
        let spec = InstanceSpec(name: "FakeTron Work", slug: "faketron-work",
                                target: try AppInspector.inspect(fakeApp))
        let gen = WrapperGenerator(launcherBinary: try builtLauncherURL())
        let wrapper = try gen.generate(spec: spec, icon: .badge(.green),
                                       outputDir: tmp.appendingPathComponent("wrappers"))
        return (fakeApp, wrapper)
    }

    func testLauncherRunsTheClonesOwnBinaryWithUserDataDir() throws {
        let (_, wrapper) = try makeWrapper()
        let fakeHome = tmp.appendingPathComponent("home")
        XCTAssertEqual(try runLauncher(in: wrapper, home: fakeHome), 0)

        let args = try recordedArgs()
        XCTAssertTrue(args.hasPrefix(wrapper.appendingPathComponent("Contents/MacOS/FakeTron").path),
                      "must run the binary inside the clone, not the original; got: \(args)")
        let expectedDataDir = fakeHome.path + "/Library/Application Support/Duplex/faketron-work/data"
        XCTAssertTrue(args.contains("--user-data-dir=\(expectedDataDir)"), "got: \(args)")
        XCTAssertTrue(args.contains("--use-mock-keychain"), "got: \(args)")
        XCTAssertTrue(FileManager.default.fileExists(atPath: expectedDataDir), "launcher must create the data dir")
    }

    func testLauncherGivesCodexItsOwnCodexHome() throws {
        let codex = try FixtureFactory.makeFakeApp(
            // Never the real com.openai.codex: LaunchServices would resolve the installed Codex,
            // and the launcher would rebuild from it and run it. The bundled codex-cli is what
            // marks this fake as Codex.
            named: "Codex", bundleID: "com.duplex-tests.codex", electron: false, renamedElectron: true, in: tmp)
        let spec = InstanceSpec(name: "Codex Work", slug: "codex-work", target: try AppInspector.inspect(codex))
        let wrapper = try WrapperGenerator(launcherBinary: try builtLauncherURL())
            .generate(spec: spec, icon: .badge(.green), outputDir: tmp.appendingPathComponent("wrappers"))
        let fakeHome = tmp.appendingPathComponent("home")
        XCTAssertEqual(try runLauncher(in: wrapper, home: fakeHome), 0)

        let codexHome = fakeHome.path + "/Library/Application Support/Duplex/codex-work/codex-home"
        let env = try String(contentsOf: tmp.appendingPathComponent("wrappers/env.txt"), encoding: .utf8)
        XCTAssertEqual(env.trimmingCharacters(in: .newlines), "CODEX_HOME=\(codexHome)")
        XCTAssertTrue(FileManager.default.fileExists(atPath: codexHome), "launcher must create CODEX_HOME")
    }

    func testLauncherLeavesCodexHomeAloneForOtherApps() throws {
        let (_, wrapper) = try makeWrapper()
        var env = ProcessInfo.processInfo.environment
        env.removeValue(forKey: "CODEX_HOME")
        let fakeHome = tmp.appendingPathComponent("home")
        try FileManager.default.createDirectory(at: fakeHome, withIntermediateDirectories: true)
        env["HOME"] = fakeHome.path
        let p = Process()
        p.executableURL = wrapper.appendingPathComponent("Contents/MacOS/duplex-launcher")
        p.environment = env
        try p.run()
        p.waitUntilExit()
        XCTAssertEqual(p.terminationStatus, 0)
        let recorded = try String(contentsOf: tmp.appendingPathComponent("wrappers/env.txt"), encoding: .utf8)
        XCTAssertEqual(recorded.trimmingCharacters(in: .newlines), "CODEX_HOME=")
    }

    func testLauncherRegeneratesCloneWhenTargetVersionChanges() throws {
        let (fakeApp, wrapper) = try makeWrapper()
        XCTAssertEqual(try plist(of: wrapper)[DuplexPlistKey.sourceVersion] as? String, "1.0 (100)")

        try FixtureFactory.setVersion(of: fakeApp, short: "2.0", build: "200")
        XCTAssertEqual(try runLauncher(in: wrapper, home: tmp.appendingPathComponent("home")), 0)

        XCTAssertEqual(try plist(of: wrapper)[DuplexPlistKey.sourceVersion] as? String, "2.0 (200)",
                       "clone should have been rebuilt from the updated original")
        XCTAssertEqual(try plist(of: wrapper)["CFBundleShortVersionString"] as? String, "2.0")
        XCTAssertTrue(try recordedArgs().contains("--user-data-dir="))
        let leftovers = try FileManager.default.contentsOfDirectory(atPath: tmp.appendingPathComponent("wrappers").path)
            .filter { $0.hasPrefix(".duplex-staging") }
        XCTAssertEqual(leftovers, [])
        XCTAssertTrue(FileManager.default.fileExists(
            atPath: tmp.appendingPathComponent("home/Library/Application Support/Duplex/faketron-work/resync.lock").path),
            "lock file is created under the instance's App Support folder")
    }

    func testLauncherRunsExistingCloneWhenRegenerationFails() throws {
        let (fakeApp, wrapper) = try makeWrapper()
        try FixtureFactory.setVersion(of: fakeApp, short: "2.0", build: "200")
        // Without the framework the original no longer passes AppInspector, so regeneration
        // fails; the launcher must still run the stale clone.
        try FileManager.default.removeItem(at: fakeApp.appendingPathComponent("Contents/Frameworks/Electron Framework.framework"))

        XCTAssertEqual(try runLauncher(in: wrapper, home: tmp.appendingPathComponent("home")), 0)
        XCTAssertEqual(try plist(of: wrapper)[DuplexPlistKey.sourceVersion] as? String, "1.0 (100)", "unchanged")
        XCTAssertTrue(try recordedArgs().contains("--use-mock-keychain"))
    }

    func testLauncherRebuildsCloneWhoseBinaryIsMissing() throws {
        let (_, wrapper) = try makeWrapper()
        let cloneBinary = wrapper.appendingPathComponent("Contents/MacOS/FakeTron")
        try FileManager.default.removeItem(at: cloneBinary)

        XCTAssertEqual(try runLauncher(in: wrapper, home: tmp.appendingPathComponent("home")), 0)
        XCTAssertTrue(FileManager.default.isExecutableFile(atPath: cloneBinary.path), "clone should have been rebuilt")
        XCTAssertTrue(try recordedArgs().hasPrefix(cloneBinary.path), "the rebuilt clone's binary should have run")
    }
}
