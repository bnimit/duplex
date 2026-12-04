import Foundation

public enum InstanceStoreError: Error, LocalizedError {
    case invalidSlug(String)
    public var errorDescription: String? {
        switch self {
        case .invalidSlug(let s): return "Refusing to delete data for malformed instance id \"\(s)\"."
        }
    }
}

public struct Instance: Equatable, Identifiable {
    public var id: String { slug }
    public let wrapperURL: URL
    public let name: String
    public let slug: String
    public let targetBundleID: String
    public let targetPath: String
    public let urlSchemes: [String]
    public let dataDir: URL
    /// 1 for a 1.1 thin wrapper, 2 for a cloned app with its own identity.
    public let formatVersion: Int
    /// Target version the clone was made from; nil for legacy wrappers.
    public let sourceVersion: String?
    /// Launcher the instance was built with; nil when it predates the record (an old launcher).
    public let launcherVersion: String?

    /// The identity the instance's process reports to macOS (clones only; a legacy wrapper's
    /// process reports the target app's identity).
    public var bundleID: String { DuplexPlistKey.bundleIDPrefix + slug }
    public var isLegacy: Bool { formatVersion < DuplexPlistKey.currentFormatVersion }
}

public enum InstanceStore {
    /// Slugs come from external Info.plists: only SlugGenerator's alphabet is trusted
    /// because the slug becomes a filesystem path that delete() removes recursively.
    static func isValidSlug(_ slug: String) -> Bool {
        slug.range(of: "^[a-z0-9]+(-[a-z0-9]+)*$", options: .regularExpression) != nil
    }

    public static func scan(outputDir: URL, homePath: String) -> [Instance] {
        let fm = FileManager.default
        let bundles = (try? fm.contentsOfDirectory(at: outputDir, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles])) ?? []
        var instances: [Instance] = []
        for bundle in bundles where bundle.pathExtension == "app" {
            let plistURL = bundle.appendingPathComponent("Contents/Info.plist")
            guard let data = try? Data(contentsOf: plistURL),
                  let plist = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
                  let slug = plist[DuplexPlistKey.instanceSlug] as? String, isValidSlug(slug),
                  let targetBundleID = plist[DuplexPlistKey.targetBundleID] as? String,
                  let targetPath = plist[DuplexPlistKey.targetPath] as? String
            else { continue }
            let name = plist[DuplexPlistKey.instanceName] as? String ?? slug
            var schemes: [String] = []
            if let urlTypes = plist["CFBundleURLTypes"] as? [[String: Any]] {
                for entry in urlTypes {
                    schemes.append(contentsOf: entry["CFBundleURLSchemes"] as? [String] ?? [])
                }
            }
            instances.append(Instance(
                wrapperURL: bundle, name: name, slug: slug,
                targetBundleID: targetBundleID, targetPath: targetPath,
                urlSchemes: URLSchemeRouter.routable(schemes),
                dataDir: LauncherLogic.dataDir(slug: slug, homePath: homePath),
                formatVersion: plist[DuplexPlistKey.formatVersion] as? Int ?? 1,
                sourceVersion: plist[DuplexPlistKey.sourceVersion] as? String,
                launcherVersion: plist[DuplexPlistKey.launcherVersion] as? String))
        }
        return instances.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    /// Measures the whole <slug> folder, not just <slug>/data, so per-app folders kept beside
    /// the profile (a Codex instance's codex-home) count too.
    public static func dataSize(of instance: Instance) -> Int64 {
        let fm = FileManager.default
        guard let enumerator = fm.enumerator(
            at: instance.dataDir.deletingLastPathComponent(), includingPropertiesForKeys: [.totalFileAllocatedSizeKey],
            options: [], errorHandler: nil)
        else { return 0 }
        var total: Int64 = 0
        for case let file as URL in enumerator {
            let values = try? file.resourceValues(forKeys: [.totalFileAllocatedSizeKey])
            total += Int64(values?.totalFileAllocatedSize ?? 0)
        }
        return total
    }

    public static func delete(_ instance: Instance, includingData: Bool) throws {
        guard isValidSlug(instance.slug) else { throw InstanceStoreError.invalidSlug(instance.slug) }
        let fm = FileManager.default
        // Trash is friendlier than rm; fall back to remove if trashing is unavailable (e.g. tmpfs in tests).
        do { try fm.trashItem(at: instance.wrapperURL, resultingItemURL: nil) }
        catch { try fm.removeItem(at: instance.wrapperURL) }
        if includingData, fm.fileExists(atPath: instance.dataDir.path) {
            // Remove the whole <slug> folder, not just <slug>/data.
            let slugRoot = instance.dataDir.deletingLastPathComponent()
            do { try fm.trashItem(at: slugRoot, resultingItemURL: nil) }
            catch { try fm.removeItem(at: slugRoot) }
        }
    }
}
