import Foundation

/// What changed in one version of Duplex, in plain language.
public struct ReleaseNotes: Equatable, Identifiable, Sendable {
    public struct Highlight: Equatable, Sendable {
        public let title: String
        public let detail: String
    }

    public let version: String
    public let highlights: [Highlight]
    /// This version raised LauncherVersion.current, so Duplex rebuilds existing instances and
    /// the window also says what the user has to do for that.
    public let updatesInstances: Bool

    public var id: String { version }
}

/// The notes Duplex shows once after it has been updated, and again from its menu.
public enum WhatsNew {
    /// Newest first. Every version bump needs an entry; WhatsNewTests fails without one.
    /// At most four highlights, written for someone who uses Duplex, not someone who builds it.
    public static let releases: [ReleaseNotes] = [
        ReleaseNotes(version: "1.3.1", highlights: [
            .init(title: "Relaunch works again",
                  detail: "Relaunch Now closes your instance and brings it back updated. Before, it could close and stay closed."),
            .init(title: "Quitting is recognized right away",
                  detail: "Duplex no longer says an instance did not quit when it already has."),
        ], updatesInstances: true),
    ]

    static let lastSeenKey = "whatsNew.lastSeenVersion"
    /// Settings that Duplex wrote before it recorded the last seen version.
    private static let earlierUseKeys = ["update.lastChecked", "license.key"]

    public static func notes(for version: String) -> ReleaseNotes? {
        releases.first { $0.version == version }
    }

    /// The notes to show at launch, or nil, and records this version as seen. Call it before the
    /// first update check: that check writes one of the settings that mark earlier use, which
    /// would make a fresh install look like an update.
    public static func takeDue(current: String, defaults: UserDefaults = .standard,
                               hasInstances: Bool) -> ReleaseNotes? {
        guard SemanticVersion.components(current) != nil else { return nil } // "dev"
        if let lastSeen = defaults.string(forKey: lastSeenKey) {
            guard SemanticVersion.isNewer(current, than: lastSeen) else { return nil }
            defaults.set(current, forKey: lastSeenKey)
            return notes(for: current)
        }
        let usedBefore = hasInstances || earlierUseKeys.contains { defaults.object(forKey: $0) != nil }
        defaults.set(current, forKey: lastSeenKey)
        return usedBefore ? notes(for: current) : nil
    }

    /// "A", "A and B", "A, B and C".
    public static func list(_ names: [String]) -> String {
        guard let last = names.last, names.count > 1 else { return names.first ?? "" }
        return names.dropLast().joined(separator: ", ") + " and " + last
    }
}
