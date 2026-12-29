import Foundation

public enum ChromeBookmarkPlanError: LocalizedError, Equatable, Sendable {
    case unreadableChromeRoot(String)
    case invalidLocalState(String)
    case unreadableProfileDirectory(String)
    case invalidBookmarkEntry(String)
    case validationFailed(String)

    public var errorDescription: String? {
        switch self {
        case .unreadableChromeRoot(let p):
            return "无法读取 Chrome 配置目录，取消清理：\(p)"
        case .invalidLocalState(let p):
            return "Chrome 配置索引不是普通文件：\(p)"
        case .unreadableProfileDirectory(let p):
            return "无法安全读取 Chrome 用户配置：\(p)"
        case .invalidBookmarkEntry(let p):
            return "书签路径不是普通文件：\(p)"
        case .validationFailed(let reason):
            return reason
        }
    }
}

/// Computes the exact set of Chrome sub-items to delete and keep when bookmark preservation is enabled.
/// Mirrors `prepare_chrome_keep_bookmarks` in `clean-all-privacy.sh`:
/// - Keeps `Bookmarks`, `Bookmarks.bak`, `AccountBookmarks`, `AccountBookmarks.bak` in place.
/// - Removes `Local State` when only the `Default` profile exists to minimize Google account metadata residue.
/// - Preserves `Local State` when additional profiles (`Profile *` or bookmark-bearing dirs) exist.
public struct ChromeBookmarkPlanner: Sendable {
    public static let bookmarkFileNames: Set<String> = [
        "Bookmarks",
        "Bookmarks.bak",
        "AccountBookmarks",
        "AccountBookmarks.bak",
    ]

    private let validator: PathValidator

    public init(userHome: String) {
        self.validator = PathValidator(userHome: userHome)
    }

    public func buildPlan(
        basePaths: [String],
        fileManager: FileManager = .default
    ) throws -> ChromeBookmarkPlan? {
        guard let root = basePaths.first else { return nil }

        let baseAllowlist = Set(basePaths)
        do {
            try validator.validate(target: root, allowlist: baseAllowlist, allowLeafLink: false)
        } catch {
            throw ChromeBookmarkPlanError.validationFailed(error.localizedDescription)
        }

        guard let rootKind = PosixInspect.kind(atPath: root) else {
            return nil
        }
        guard rootKind == .directory else {
            return nil
        }
        guard PosixInspect.isReadableExecutableDirectory(atPath: root) else {
            throw ChromeBookmarkPlanError.unreadableChromeRoot(root)
        }

        let rootEntries: [String]
        do {
            rootEntries = try fileManager.contentsOfDirectory(atPath: root).sorted()
        } catch {
            throw ChromeBookmarkPlanError.unreadableChromeRoot(root)
        }

        var planned: [String] = []
        var keptItems: [ChromeBookmarkPlan.KeptItem] = []
        var localStateEntry: String?
        var hasExtraProfiles = false

        for name in rootEntries {
            let entry = "\(root)/\(name)"
            guard PosixInspect.entryExists(atPath: entry) else { continue }

            if name == "Local State" {
                guard PosixInspect.kind(atPath: entry) == .regularFile else {
                    throw ChromeBookmarkPlanError.invalidLocalState(entry)
                }
                localStateEntry = entry
                continue
            }

            var shouldPreserveProfile = (name == "Default" || name.hasPrefix("Profile "))
            if !shouldPreserveProfile {
                for bookmarkName in Self.bookmarkFileNames {
                    if PosixInspect.entryExists(atPath: "\(entry)/\(bookmarkName)") {
                        shouldPreserveProfile = true
                        break
                    }
                }
            }

            if !shouldPreserveProfile {
                planned.append(entry)
                continue
            }

            guard PosixInspect.isReadableExecutableDirectory(atPath: entry) else {
                throw ChromeBookmarkPlanError.unreadableProfileDirectory(entry)
            }

            if name != "Default" {
                hasExtraProfiles = true
            }

            let profileEntries: [String]
            do {
                profileEntries = try fileManager.contentsOfDirectory(atPath: entry).sorted()
            } catch {
                throw ChromeBookmarkPlanError.unreadableProfileDirectory(entry)
            }

            for childName in profileEntries {
                let itemPath = "\(entry)/\(childName)"
                guard PosixInspect.entryExists(atPath: itemPath) else { continue }

                if Self.bookmarkFileNames.contains(childName) {
                    guard PosixInspect.kind(atPath: itemPath) == .regularFile else {
                        throw ChromeBookmarkPlanError.invalidBookmarkEntry(itemPath)
                    }
                    keptItems.append(
                        ChromeBookmarkPlan.KeptItem(path: itemPath, isLocalState: false)
                    )
                } else {
                    planned.append(itemPath)
                }
            }
        }

        var keptLocalState = false
        var removedLocalState = false
        if let localStateEntry {
            if hasExtraProfiles {
                keptItems.append(
                    ChromeBookmarkPlan.KeptItem(path: localStateEntry, isLocalState: true)
                )
                keptLocalState = true
            } else {
                planned.append(localStateEntry)
                removedLocalState = true
            }
        }

        let chromeRootPlannedCount = planned.count
        let finalTargets = planned + Array(basePaths.dropFirst())
        let finalAllowlist = Set(finalTargets)

        // Chrome's RunningChromeVersion / Singleton* entries may legitimately be leaf symlinks.
        // Removing them unlinks the symlink itself without following its target; profile dirs &
        // bookmarks were already rejected above if they were symlinks.
        for item in finalTargets {
            do {
                try validator.validate(target: item, allowlist: finalAllowlist, allowLeafLink: true)
            } catch {
                throw ChromeBookmarkPlanError.validationFailed(error.localizedDescription)
            }
        }

        return ChromeBookmarkPlan(
            plannedTargets: finalTargets,
            chromeRootPlannedCount: chromeRootPlannedCount,
            keptItems: keptItems,
            keptLocalState: keptLocalState,
            removedLocalState: removedLocalState
        )
    }
}
