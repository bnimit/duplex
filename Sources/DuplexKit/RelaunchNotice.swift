import Foundation

/// An instance follows the original app's updates only when it launches, and the app's own
/// updater cannot install into a clone, so an instance left open for weeks falls behind the
/// original. The link follower uses this to suggest a relaunch when the user switches to such
/// an instance.
public enum RelaunchNotice {
    /// How long "Later" keeps the notice away for one instance.
    public static let remindInterval: TimeInterval = 24 * 3600

    /// True when relaunching would rebuild the instance on the installed original (the same
    /// test the launcher uses, so never for a rolled-back original), and the user was not
    /// asked recently.
    public static func isDue(recorded: String?, installed: String?, lastShown: Date?, now: Date) -> Bool {
        guard LauncherLogic.versionChange(recorded: recorded, installed: installed).rebuilds else { return false }
        guard let lastShown else { return true }
        return now.timeIntervalSince(lastShown) >= remindInterval
    }

    /// InstancePlist.sourceVersion gives "<short> (<build>)"; Claude repeats the short version
    /// as its build, which reads badly twice.
    public static func displayVersion(_ version: String) -> String {
        guard let open = version.range(of: " ("), version.hasSuffix(")") else { return version }
        let short = String(version[..<open.lowerBound])
        let build = String(version[open.upperBound...].dropLast())
        return short == build ? short : version
    }

    public static func text(instanceName: String, appName: String,
                            recorded: String, installed: String) -> (title: String, message: String) {
        let title = "Relaunch \(instanceName) to update it"
        let message = "\(appName) was updated to \(displayVersion(installed)), but \(instanceName) "
            + "is still on \(displayVersion(recorded)). It updates the next time it opens. "
            + "Relaunching now closes everything open in \(instanceName), including running sessions."
        return (title, message)
    }
}
