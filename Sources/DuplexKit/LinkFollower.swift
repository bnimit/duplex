import Foundation

/// An app as far as link routing cares: who it is, where it is, which of Duplex's families it
/// belongs to, and which URL schemes it handles.
public struct LinkApp: Equatable {
    public let bundleID: String
    public let bundleURL: URL
    /// The original app's bundle ID for a Duplex instance; nil for any other app.
    public let duplexTargetBundleID: String?
    /// Routable schemes only: never http, https, file or mailto.
    public let schemes: [String]

    public init(bundleID: String, bundleURL: URL, duplexTargetBundleID: String?, schemes: [String]) {
        self.bundleID = bundleID
        self.bundleURL = bundleURL
        self.duplexTargetBundleID = duplexTargetBundleID
        self.schemes = schemes
    }

    public init?(plist: [String: Any], bundleURL: URL) {
        guard let bundleID = plist["CFBundleIdentifier"] as? String else { return nil }
        var schemes: [String] = []
        for entry in plist["CFBundleURLTypes"] as? [[String: Any]] ?? [] {
            schemes.append(contentsOf: entry["CFBundleURLSchemes"] as? [String] ?? [])
        }
        self.init(bundleID: bundleID, bundleURL: bundleURL,
                  duplexTargetBundleID: plist[DuplexPlistKey.targetBundleID] as? String,
                  schemes: URLSchemeRouter.routable(schemes))
    }

    public init?(bundleURL: URL) {
        let plistURL = bundleURL.appendingPathComponent("Contents/Info.plist")
        guard let data = try? Data(contentsOf: plistURL),
              let plist = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any]
        else { return nil }
        self.init(plist: plist, bundleURL: bundleURL)
    }

    /// The bundle ID of the original app this one is, or is a copy of.
    public var family: String { duplexTargetBundleID ?? bundleID }
}

/// Keeps an app's sign-in callbacks with the copy the user is working in.
///
/// macOS hands a URL such as claude://… to one default app per scheme, and Electron apps like
/// Claude make themselves that default every time they start. So the copy launched last, not
/// the one that started a sign-in, receives the callback. While any instance runs, the follower
/// (a background mode of duplex-launcher) moves each shared scheme to whichever copy of the app,
/// original or instance, the user activated last: the one they clicked "Connect" in before the
/// browser took over.
public enum LinkFollower {
    public static let argument = "--duplex-link-follower"

    public static func isFollowerInvocation(_ arguments: [String]) -> Bool {
        arguments.dropFirst().contains(argument)
    }

    /// Held by the running follower so that only one runs per user.
    public static func lockURL(homePath: String) -> URL {
        URL(fileURLWithPath: homePath)
            .appendingPathComponent("Library/Application Support/Duplex/link-follower.lock")
    }

    /// What the running follower writes into its lock file: its pid and launcher version.
    public static func lockText(pid: pid_t, version: String = LauncherVersion.current) -> String {
        "\(pid) \(version)\n"
    }

    /// The pid of the follower holding the lock when it comes from an older launcher, and so
    /// should make way for this one; nil to leave it running. A follower can outlive many
    /// relaunches of its instances, so without this an updated launcher's fixes to the follower
    /// would wait until the next login. Launchers before version 2 wrote only their pid.
    public static func outdatedFollower(lockText: String, current: String = LauncherVersion.current) -> pid_t? {
        let fields = lockText.split(whereSeparator: \.isWhitespace)
        guard let first = fields.first, let pid = pid_t(first), pid > 1, let current = Int(current) else { return nil }
        let recorded = fields.count > 1 ? Int(fields[1]) ?? 0 : 1
        return recorded < current ? pid : nil
    }

    /// Schemes whose default should move to `activated`. A scheme qualifies when another copy
    /// of the same app (the original, or another Duplex instance of it) also handles it. Since
    /// two copies share a family only through Duplex, apps Duplex never copied are left alone,
    /// and so is an unrelated app sharing the scheme (ChatGPT also handles codex://).
    public static func schemesToClaim(activated: LinkApp, handlers: (String) -> [LinkApp],
                                      currentDefault: (String) -> URL?) -> [String] {
        sharedSchemes(of: activated, handlers: handlers).filter {
            currentDefault($0)?.standardizedFileURL != activated.bundleURL.standardizedFileURL
        }
    }

    /// The app's schemes that another copy of the same app also handles; empty for an app
    /// Duplex has no instance of.
    public static func sharedSchemes(of app: LinkApp, handlers: (String) -> [LinkApp]) -> [String] {
        app.schemes.filter { scheme in
            handlers(scheme).contains { $0.family == app.family && $0.bundleID != app.bundleID }
        }
    }

    /// Run when the follower stops because no instance is running: any scheme left on a
    /// stopped instance goes back to the original app, so a later link does not launch an
    /// instance nobody is using. Returns the new default for each scheme to change.
    public static func handBack(schemes: [String], currentDefault: (String) -> LinkApp?,
                                isRunning: (String) -> Bool,
                                originalURL: (String) -> URL?) -> [String: URL] {
        var result: [String: URL] = [:]
        for scheme in schemes {
            guard let owner = currentDefault(scheme), let target = owner.duplexTargetBundleID,
                  !isRunning(owner.bundleID), let original = originalURL(target)
            else { continue }
            result[scheme] = original
        }
        return result
    }
}
