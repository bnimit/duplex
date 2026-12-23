import CryptoKit
import XCTest
@testable import DuplexKit

/// Instances record which duplex-launcher they carry, so Duplex can replace an outdated one
/// after Duplex itself updates.
final class LauncherUpdateTests: XCTestCase {
    var tmp: URL!
    override func setUpWithError() throws { tmp = try FixtureFactory.tempDir(name) }
    override func tearDownWithError() throws { try? FileManager.default.removeItem(at: tmp) }

    private func plist(of bundle: URL) throws -> [String: Any] {
        let data = try Data(contentsOf: bundle.appendingPathComponent("Contents/Info.plist"))
        return try PropertyListSerialization.propertyList(from: data, format: nil) as! [String: Any]
    }

    private func makeSpec(slug: String = "fake-work") throws -> InstanceSpec {
        let app = try FixtureFactory.makeFakeApp(
            named: "Fake", bundleID: "com.x.fake", electron: true, schemes: ["fake"], in: tmp)
        return InstanceSpec(name: "Fake Work", slug: slug, target: try AppInspector.inspect(app))
    }

    private func copyOfLS(named name: String) throws -> URL {
        let url = tmp.appendingPathComponent(name)
        try FileManager.default.copyItem(at: URL(fileURLWithPath: "/bin/ls"), to: url)
        return url
    }

    // MARK: - Launcher version

    /// Files of DuplexKit that only the Duplex app uses. Everything else is compiled into the
    /// launcher, so a change there can change what an instance's launcher does.
    static let appOnlySources: Set<String> = [
        "DodoLicenseClient.swift", "LicenseClient.swift", "LicenseGate.swift", "LicenseManager.swift",
        "UpdateChecker.swift", "UpdateManager.swift", "InstallMethod.swift", "InstanceFilter.swift",
        "InstanceStore.swift", "WhatsNew.swift",
    ]

    /// The launcher's sources as last reviewed for LauncherVersion.current.
    static let reviewedLauncherSources = "da5a761e7f43b50dd368137dd3087ed30b37790d95c1b519a5ca05c098ee999f"

    /// SHA-256 over the launcher's source files (name and contents, in name order).
    static func launcherSourceDigest() throws -> String {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
        let fm = FileManager.default
        var files: [URL] = []
        for dir in ["Sources/duplex-launcher", "Sources/DuplexKit"] {
            let url = root.appendingPathComponent(dir)
            for name in try fm.contentsOfDirectory(atPath: url.path)
            where name.hasSuffix(".swift") && !appOnlySources.contains(name) {
                files.append(url.appendingPathComponent(name))
            }
        }
        var hasher = SHA256()
        for file in files.sorted(by: { $0.path < $1.path }) {
            hasher.update(data: Data("\(file.deletingLastPathComponent().lastPathComponent)/\(file.lastPathComponent)\n".utf8))
            hasher.update(data: try Data(contentsOf: file))
        }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }

    /// Duplex rebuilds every instance whose recorded launcher differs from LauncherVersion.current,
    /// and each rebuild makes the user quit the instance first, so the version is a number raised by
    /// hand rather than a hash of the signed launcher (which changes on every release build).
    /// This test makes the hand-raising impossible to forget.
    func testLauncherVersionWasReviewedForTheCurrentLauncherSources() throws {
        let digest = try Self.launcherSourceDigest()
        XCTAssertEqual(digest, Self.reviewedLauncherSources, """
            The launcher's sources changed (duplex-launcher, or a DuplexKit file it compiles in). \
            If the change alters what an instance's launcher does, raise LauncherVersion.current \
            so existing instances get the new launcher. Either way, set reviewedLauncherSources \
            to \(digest).
            """)
    }

    func testLauncherVersionIsSet() {
        XCTAssertFalse(LauncherVersion.current.isEmpty)
    }

    // MARK: - Decision

    func testNeedsLauncherUpdate() {
        XCTAssertTrue(LauncherLogic.needsLauncherUpdate(recorded: nil, current: "abc"),
                      "instances made before launchers were recorded carry an old launcher")
        XCTAssertTrue(LauncherLogic.needsLauncherUpdate(recorded: "old", current: "abc"))
        XCTAssertFalse(LauncherLogic.needsLauncherUpdate(recorded: "abc", current: "abc"))
        XCTAssertFalse(LauncherLogic.needsLauncherUpdate(recorded: "old", current: nil),
                       "no bundled launcher to compare against: leave instances alone")
    }

    // MARK: - Recording

    func testGeneratedInstanceRecordsTheCurrentLauncherVersion() throws {
        let launcher = try copyOfLS(named: "duplex-launcher")
        let wrapper = try WrapperGenerator(launcherBinary: launcher)
            .generate(spec: try makeSpec(), icon: .badge(.blue), outputDir: tmp.appendingPathComponent("wrappers"))
        XCTAssertEqual(try plist(of: wrapper)[DuplexPlistKey.launcherVersion] as? String, LauncherVersion.current)
    }

    func testResyncFromTheCloneKeepsTheRecordedLauncherVersion() throws {
        let out = tmp.appendingPathComponent("wrappers")
        let spec = try makeSpec()
        let shipped = try copyOfLS(named: "duplex-launcher")
        let wrapper = try WrapperGenerator(launcherBinary: shipped)
            .generate(spec: spec, icon: .badge(.blue), outputDir: out)
        let recorded = try plist(of: wrapper)[DuplexPlistKey.launcherVersion] as? String

        // The launcher's in-place resync regenerates from the clone's own (signed) launcher copy.
        let ownCopy = tmp.appendingPathComponent("own-copy")
        try FileManager.default.copyItem(at: wrapper.appendingPathComponent("Contents/MacOS/duplex-launcher"), to: ownCopy)
        let config = try XCTUnwrap(LauncherLogic.config(from: try plist(of: wrapper)))
        XCTAssertEqual(config.launcherVersion, recorded)

        let rebuilt = try WrapperGenerator(launcherBinary: ownCopy, launcherVersion: config.launcherVersion)
            .generate(spec: spec, icon: .keepExisting, outputDir: out)
        XCTAssertEqual(try plist(of: rebuilt)[DuplexPlistKey.launcherVersion] as? String, recorded)
    }

    func testResyncOfAnUnrecordedInstanceStaysUnrecorded() throws {
        let rebuilt = try WrapperGenerator(launcherBinary: URL(fileURLWithPath: "/bin/ls"), launcherVersion: nil)
            .generate(spec: try makeSpec(), icon: .badge(.blue), outputDir: tmp.appendingPathComponent("wrappers"))
        XCTAssertNil(try plist(of: rebuilt)[DuplexPlistKey.launcherVersion],
                     "an old launcher copy must not be passed off as current")
    }

    func testScanReportsLauncherVersion() throws {
        let launcher = try copyOfLS(named: "duplex-launcher")
        _ = try WrapperGenerator(launcherBinary: launcher)
            .generate(spec: try makeSpec(), icon: .badge(.blue), outputDir: tmp.appendingPathComponent("wrappers"))
        let instances = InstanceStore.scan(outputDir: tmp.appendingPathComponent("wrappers"), homePath: "/tmp/h")
        XCTAssertEqual(instances.map(\.launcherVersion), [LauncherVersion.current])
    }

    // MARK: - Plan

    private func instance(_ slug: String, format: Int = 2, launcher: String?) -> Instance {
        Instance(wrapperURL: URL(fileURLWithPath: "/Applications/\(slug).app"), name: slug, slug: slug,
                 targetBundleID: "com.x.fake", targetPath: "/Applications/Fake.app", urlSchemes: [],
                 dataDir: URL(fileURLWithPath: "/tmp/\(slug)"), formatVersion: format,
                 sourceVersion: "1.0", launcherVersion: launcher)
    }

    func testPlanUpdatesOutdatedIdleInstancesAndWaitsForRunningOnes() {
        let current = instance("current", launcher: "new")
        let idle = instance("idle", launcher: "old")
        let unrecorded = instance("unrecorded", launcher: nil)
        let running = instance("running", launcher: "old")
        let legacy = instance("legacy", format: 1, launcher: nil)
        let failed = instance("failed", launcher: "old")

        let plan = LauncherUpdatePlan.make(
            instances: [current, idle, unrecorded, running, legacy, failed], currentLauncher: "new",
            excluding: ["failed"], isRunning: { $0.slug == "running" })

        XCTAssertEqual(plan.update.map(\.slug), ["idle", "unrecorded"])
        XCTAssertEqual(plan.waitingToQuit.map(\.slug), ["running"])
    }

    func testPlanIsEmptyWithoutABundledLauncher() {
        let plan = LauncherUpdatePlan.make(
            instances: [instance("idle", launcher: "old")], currentLauncher: nil, isRunning: { _ in false })
        XCTAssertTrue(plan.update.isEmpty)
        XCTAssertTrue(plan.waitingToQuit.isEmpty)
    }
}
