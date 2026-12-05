import Foundation

/// Which duplex-launcher an instance carries, recorded in its Info.plist
/// (DuplexPlistKey.launcherVersion) so Duplex can rebuild instances whose launcher is older
/// than the one it ships.
///
/// A number raised by hand, not a hash of the launcher file: release builds sign the launcher
/// with a timestamp, so its bytes change on every build even when its code does not, and every
/// rebuild costs the user a keychain prompt in each Claude instance.
/// LauncherUpdateTests.testLauncherVersionWasReviewedForTheCurrentLauncherSources fails when
/// the launcher's sources change, as the reminder to raise it.
public enum LauncherVersion {
    /// 1: the first launcher Duplex records (sign-in callbacks follow the copy in use,
    ///    relaunch notice for an instance behind the original).
    public static let current = "1"
}

/// Which instances Duplex should regenerate to carry its current launcher.
public struct LauncherUpdatePlan: Equatable {
    /// Outdated and not running: safe to regenerate now.
    public var update: [Instance] = []
    /// Outdated but running: replacing the bundle would pull it out from under the live
    /// process, so these wait until the user quits them.
    public var waitingToQuit: [Instance] = []

    /// Legacy (format 1) wrappers are left to the format migration, which installs the
    /// current launcher as well. `excluding` holds slugs whose update already failed.
    public static func make(instances: [Instance], currentLauncher: String?,
                            excluding: Set<String> = [],
                            isRunning: (Instance) -> Bool) -> LauncherUpdatePlan {
        var plan = LauncherUpdatePlan()
        guard let currentLauncher else { return plan }
        for instance in instances
        where !instance.isLegacy && !excluding.contains(instance.slug)
            && LauncherLogic.needsLauncherUpdate(recorded: instance.launcherVersion, current: currentLauncher) {
            if isRunning(instance) {
                plan.waitingToQuit.append(instance)
            } else {
                plan.update.append(instance)
            }
        }
        return plan
    }
}
