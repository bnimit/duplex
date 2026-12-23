import AppKit

/// Whether an app has really quit, and relaunching it once it has.
///
/// NSRunningApplication.isTerminated is not enough. When an app quits while a process it
/// started is still alive, macOS keeps the app in its running list (and in the Dock) and
/// isTerminated stays false until that process exits too. An instance nearly always leaves one:
/// the link follower is started by its launcher, and Claude leaves command line sessions.
public enum AppExit {
    public static func hasExited(_ app: NSRunningApplication) -> Bool {
        hasExited(pid: app.processIdentifier, isTerminated: app.isTerminated)
    }

    static func hasExited(pid: pid_t, isTerminated: Bool) -> Bool {
        if isTerminated { return true }
        guard pid > 0 else { return false } // kill(-1, 0) would ask about every process
        return kill(pid, 0) != 0 && errno == ESRCH
    }

    /// Quits the app the way ⌘Q does (it may ask to confirm), then opens `bundleURL` once its
    /// process is gone. Gives up quietly if it is still running after `timeout`, e.g. the user
    /// cancelled the quit. Call on the main thread; `completion` runs there too.
    public static func relaunch(_ app: NSRunningApplication, at bundleURL: URL, timeout: TimeInterval = 120,
                                completion: @escaping (_ reopened: Bool) -> Void) {
        app.terminate()
        let deadline = Date().addingTimeInterval(timeout)
        func check() {
            if hasExited(app) {
                DispatchQueue.main.asyncAfter(deadline: .now() + 1) {
                    NSWorkspace.shared.openApplication(at: bundleURL, configuration: NSWorkspace.OpenConfiguration()) { _, error in
                        DispatchQueue.main.async { completion(error == nil) }
                    }
                }
            } else if Date() < deadline {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.5, execute: check)
            } else {
                completion(false)
            }
        }
        check()
    }
}
