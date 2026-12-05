import AppKit
import DuplexKit

/// The background half of LinkFollower: duplex-launcher run with LinkFollower.argument.
/// It moves each shared URL scheme (claude://, msauth.…) to the copy of an app the user last
/// activated, so a sign-in callback returns to the copy that started the sign-in. It runs while
/// any Duplex instance runs, one per user, detached from every app.
enum LinkFollowerAgent {
    /// Environment keys LaunchServices sets on the launcher, which a helper must not inherit.
    private static let launchServicesKeys = ["__CFBundleIdentifier", "XPC_SERVICE_NAME"]

    /// Starts the follower from the launcher. The first child spawns the real follower and
    /// exits at once, and the launcher waits for it, so the follower is adopted by launchd
    /// rather than left as a child of the app the launcher is about to become.
    static func start(launcherPath: String) {
        if let pid = spawn(launcherPath, [LinkFollower.argument]) {
            var status: Int32 = 0
            waitpid(pid, &status, 0)
        }
    }

    /// Returns the pid, or nil when the spawn failed. stdin, stdout and stderr go to /dev/null.
    @discardableResult
    private static func spawn(_ path: String, _ arguments: [String]) -> pid_t? {
        var actions: posix_spawn_file_actions_t?
        posix_spawn_file_actions_init(&actions)
        defer { posix_spawn_file_actions_destroy(&actions) }
        posix_spawn_file_actions_addopen(&actions, 0, "/dev/null", O_RDONLY, 0)
        posix_spawn_file_actions_addopen(&actions, 1, "/dev/null", O_WRONLY, 0)
        posix_spawn_file_actions_addopen(&actions, 2, "/dev/null", O_WRONLY, 0)
        var attributes: posix_spawnattr_t?
        posix_spawnattr_init(&attributes)
        defer { posix_spawnattr_destroy(&attributes) }
        posix_spawnattr_setflags(&attributes, Int16(POSIX_SPAWN_SETSID))

        let environment = ProcessInfo.processInfo.environment
            .filter { !launchServicesKeys.contains($0.key) }
            .map { "\($0.key)=\($0.value)" }
        let argv = ([path] + arguments).map { strdup($0) } + [nil]
        let envp = environment.map { strdup($0) } + [nil]
        defer { (argv + envp).forEach { free($0) } }
        var pid = pid_t()
        guard posix_spawn(&pid, path, &actions, &attributes, argv, envp) == 0 else { return nil }
        return pid
    }

    static func run() -> Never {
        // Still the launcher's child: hand off to a grandchild and let the launcher go on.
        if getppid() != 1 {
            spawn(CommandLine.arguments[0], [LinkFollower.argument])
            exit(0)
        }
        let home = ProcessInfo.processInfo.environment["HOME"] ?? NSHomeDirectory()
        let lockURL = LinkFollower.lockURL(homePath: home)
        try? FileManager.default.createDirectory(at: lockURL.deletingLastPathComponent(),
                                                 withIntermediateDirectories: true)
        let fd = open(lockURL.path, O_CREAT | O_RDWR, 0o644)
        guard fd >= 0, flock(fd, LOCK_EX | LOCK_NB) == 0 else { exit(0) } // one is already running
        ftruncate(fd, 0)
        let pidText = "\(getpid())\n"
        _ = pidText.withCString { write(fd, $0, strlen($0)) }

        let follower = Follower()
        follower.observe()
        RunLoop.main.run()
        exit(0)
    }
}

private final class Follower {
    private let workspace = NSWorkspace.shared
    /// Per app family (the original's bundle ID), the copy the user activated last.
    private var lastActive: [String: (app: LinkApp, pid: pid_t)] = [:]
    /// Schemes this follower has moved, handed back to the original when it stops.
    private var managedSchemes: Set<String> = []

    func observe() {
        let center = workspace.notificationCenter
        center.addObserver(forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) {
            [weak self] note in
            guard let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication else { return }
            self?.follow(app)
        }
        // Claude claims its schemes during startup, after it launches, possibly in the
        // background while the user works in another copy. Put the scheme back once it has.
        center.addObserver(forName: NSWorkspace.didLaunchApplicationNotification, object: nil, queue: .main) {
            [weak self] _ in
            for delay in [3.0, 10.0] {
                DispatchQueue.main.asyncAfter(deadline: .now() + delay) { self?.reassert() }
            }
        }
        center.addObserver(forName: NSWorkspace.didTerminateApplicationNotification, object: nil, queue: .main) {
            [weak self] _ in self?.stopIfNoInstanceRuns()
        }
        // The instance that started this follower may not have registered yet, so the first
        // check waits; later ones also cover a missed termination notice.
        Timer.scheduledTimer(withTimeInterval: 30, repeats: true) { [weak self] _ in
            self?.stopIfNoInstanceRuns()
        }
        if let front = workspace.frontmostApplication { follow(front) }
    }

    private func linkApp(_ url: URL) -> LinkApp? { LinkApp(bundleURL: url) }

    private func handlers(_ scheme: String) -> [LinkApp] {
        guard let probe = URL(string: "\(scheme)://duplex-probe") else { return [] }
        return workspace.urlsForApplications(toOpen: probe).compactMap(linkApp)
    }

    private func follow(_ running: NSRunningApplication) {
        guard let url = running.bundleURL, let app = linkApp(url), !app.schemes.isEmpty,
              !LinkFollower.sharedSchemes(of: app, handlers: handlers).isEmpty
        else { return }
        // Remembered even when it already owns every scheme, so reassert() knows whom to restore.
        lastActive[app.family] = (app, running.processIdentifier)
        claim(LinkFollower.schemesToClaim(activated: app, handlers: handlers,
                                          currentDefault: URLSchemeRouter.currentHandler(forScheme:)),
              for: app)
    }

    private func claim(_ schemes: [String], for app: LinkApp) {
        for scheme in schemes {
            managedSchemes.insert(scheme)
            URLSchemeRouter.setHandler(appURL: app.bundleURL, forScheme: scheme) { _ in }
        }
    }

    private func reassert() {
        for (_, entry) in lastActive {
            guard let running = NSRunningApplication(processIdentifier: entry.pid), !running.isTerminated else { continue }
            claim(LinkFollower.schemesToClaim(activated: entry.app, handlers: handlers,
                                              currentDefault: URLSchemeRouter.currentHandler(forScheme:)),
                  for: entry.app)
        }
    }

    private func instanceIsRunning() -> Bool {
        workspace.runningApplications.contains {
            $0.processIdentifier != getpid()
                && ($0.bundleIdentifier?.hasPrefix(DuplexPlistKey.bundleIDPrefix) ?? false)
                && !$0.isTerminated
        }
    }

    private func stopIfNoInstanceRuns() {
        guard !instanceIsRunning() else { return }
        let changes = LinkFollower.handBack(
            schemes: Array(managedSchemes),
            currentDefault: { scheme in URLSchemeRouter.currentHandler(forScheme: scheme).flatMap(self.linkApp) },
            isRunning: { !NSRunningApplication.runningApplications(withBundleIdentifier: $0).isEmpty },
            originalURL: { self.workspace.urlForApplication(withBundleIdentifier: $0) })
        guard !changes.isEmpty else { exit(0) }
        let group = DispatchGroup()
        for (scheme, url) in changes {
            group.enter()
            URLSchemeRouter.setHandler(appURL: url, forScheme: scheme) { _ in group.leave() }
        }
        // setHandler completes on a background queue; give it a moment, never hang.
        _ = group.wait(timeout: .now() + 5)
        exit(0)
    }
}
