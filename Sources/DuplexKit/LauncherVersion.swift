import CryptoKit
import Foundation

/// Identifies a duplex-launcher build by its content, so no version number has to be bumped
/// by hand for a launcher fix to reach existing instances.
///
/// Recorded in an instance's Info.plist (DuplexPlistKey.launcherVersion) from the launcher
/// file Duplex handed to WrapperGenerator. The copy inside the clone cannot be hashed instead:
/// codesigning the clone rewrites it.
public enum LauncherVersion {
    /// SHA-256 of the file, hex-encoded; nil when it cannot be read.
    public static func fingerprint(of url: URL) -> String? {
        guard let data = try? Data(contentsOf: url, options: .mappedIfSafe) else { return nil }
        return SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }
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
