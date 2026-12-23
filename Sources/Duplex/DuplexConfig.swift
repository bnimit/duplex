import Foundation

enum DuplexConfig {
    /// Where "Buy for $9" sends people: the live Dodo Payments checkout for
    /// the Duplex license product.
    static let checkoutURL = URL(string: "https://checkout.dodopayments.com/buy/pdt_0NoINwY9AdV4LZ5RIX0dH?quantity=1")!

    /// The newest published release. Read at most once a day to tell the user
    /// an update exists; nothing about them is sent with the request.
    static let releasesFeedURL = URL(string: "https://api.github.com/repos/bnimit/duplex/releases/latest")!

    /// Notes for every release, for readers who skipped a version or want the details.
    static let releaseNotesURL = URL(string: "https://github.com/bnimit/duplex/releases")!

    /// This build's marketing version, shown in the status bar. Falls back to
    /// "dev" when running outside a bundle (swift run).
    static var appVersion: String {
        Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "dev"
    }

    /// The command that upgrades a Homebrew install, offered in the update banner.
    static let upgradeCommand = "brew upgrade --cask duplex"
}
