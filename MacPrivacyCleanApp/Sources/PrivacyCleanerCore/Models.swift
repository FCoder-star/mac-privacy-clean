import Foundation

/// Built-in target applications supported by the privacy cleaner.
public enum CleanableAppID: String, CaseIterable, Identifiable, Codable, Sendable {
    case wechat
    case chrome
    case firefox

    public var id: String { rawValue }
}

/// Strategy for handling Google Chrome bookmarks during cleanup.
public enum ChromeBookmarkMode: String, CaseIterable, Identifiable, Codable, Sendable {
    case keep
    case delete

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .keep: return "保留书签（默认）"
        case .delete: return "一并删除书签"
        }
    }
}

/// Declarative rule describing an application's local data footprint.
public struct AppCleanRule: Identifiable, Hashable, Sendable {
    public let id: CleanableAppID
    public let displayName: String
    public let bundleID: String
    /// Exact process name regex passed to `/usr/bin/pgrep -u <uid> -x <pattern>`.
    public let processPattern: String
    public let impactSummary: String
    public let warningNote: String?
    /// Relative paths under `~/Library/` (e.g. `Caches/com.tencent.xinWeChat`).
    public let libraryRelativePaths: [String]
    /// Optional suffix matched against entries inside `~/Library/Group Containers/`.
    public let groupContainerSuffix: String?
    /// Supports Chrome-style bookmark preservation inside the first path in `libraryRelativePaths`.
    public let supportsChromeBookmarkPreservation: Bool
    /// Fallback SF Symbol when the app is not installed on disk.
    public let fallbackSymbolName: String

    public init(
        id: CleanableAppID,
        displayName: String,
        bundleID: String,
        processPattern: String,
        impactSummary: String,
        warningNote: String? = nil,
        libraryRelativePaths: [String],
        groupContainerSuffix: String? = nil,
        supportsChromeBookmarkPreservation: Bool = false,
        fallbackSymbolName: String
    ) {
        self.id = id
        self.displayName = displayName
        self.bundleID = bundleID
        self.processPattern = processPattern
        self.impactSummary = impactSummary
        self.warningNote = warningNote
        self.libraryRelativePaths = libraryRelativePaths
        self.groupContainerSuffix = groupContainerSuffix
        self.supportsChromeBookmarkPreservation = supportsChromeBookmarkPreservation
        self.fallbackSymbolName = fallbackSymbolName
    }

    /// Expands this rule into absolute paths under `userHome`, including dynamic Group Containers.
    public func resolveBasePaths(userHome: String, fileManager: FileManager = .default) -> [String] {
        var resolved = libraryRelativePaths.map { "\(userHome)/Library/\($0)" }
        if let suffix = groupContainerSuffix {
            let groupContainersDir = "\(userHome)/Library/Group Containers"
            if let entries = try? fileManager.contentsOfDirectory(atPath: groupContainersDir) {
                for name in entries.sorted() where name.hasSuffix(suffix) {
                    resolved.append("\(groupContainersDir)/\(name)")
                }
            }
        }
        return resolved
    }
}

/// Represents a single scanned filesystem target for previewing.
public struct ScannedPathItem: Identifiable, Hashable, Sendable {
    public enum Status: Hashable, Sendable {
        case exists(sizeBytes: Int64?)
        case missing
        case validationFailed(reason: String)
    }

    public var id: String { path }
    public let path: String
    public let status: Status

    public init(path: String, status: Status) {
        self.path = path
        self.status = status
    }

    public var exists: Bool {
        if case .exists = status { return true }
        return false
    }

    public var sizeBytes: Int64 {
        if case .exists(let bytes) = status { return bytes ?? 0 }
        return 0
    }
}

/// Details of Chrome's keep-bookmarks plan computed before or after quitting Chrome.
public struct ChromeBookmarkPlan: Hashable, Sendable {
    public struct KeptItem: Identifiable, Hashable, Sendable {
        public var id: String { path }
        public let path: String
        public let isLocalState: Bool

        public init(path: String, isLocalState: Bool) {
            self.path = path
            self.isLocalState = isLocalState
        }
    }

    public let plannedTargets: [String]
    public let chromeRootPlannedCount: Int
    public let keptItems: [KeptItem]
    public let keptLocalState: Bool
    public let removedLocalState: Bool

    public init(
        plannedTargets: [String],
        chromeRootPlannedCount: Int,
        keptItems: [KeptItem],
        keptLocalState: Bool,
        removedLocalState: Bool
    ) {
        self.plannedTargets = plannedTargets
        self.chromeRootPlannedCount = chromeRootPlannedCount
        self.keptItems = keptItems
        self.keptLocalState = keptLocalState
        self.removedLocalState = removedLocalState
    }
}

/// Result of scanning one application in non-destructive preview mode.
public struct AppScanReport: Identifiable, Hashable, Sendable {
    public var id: CleanableAppID { rule.id }
    public let rule: AppCleanRule
    public let items: [ScannedPathItem]
    public let isRunning: Bool
    public let runningProcesses: [RunningProcessInfo]
    public let chromeBookmarkPlan: ChromeBookmarkPlan?
    public let validationError: String?

    public init(
        rule: AppCleanRule,
        items: [ScannedPathItem],
        isRunning: Bool,
        runningProcesses: [RunningProcessInfo],
        chromeBookmarkPlan: ChromeBookmarkPlan? = nil,
        validationError: String? = nil
    ) {
        self.rule = rule
        self.items = items
        self.isRunning = isRunning
        self.runningProcesses = runningProcesses
        self.chromeBookmarkPlan = chromeBookmarkPlan
        self.validationError = validationError
    }

    public var existingCount: Int {
        items.filter(\.exists).count
    }

    public var totalSizeBytes: Int64 {
        items.reduce(0) { $0 + $1.sizeBytes }
    }

    public var hasData: Bool {
        existingCount > 0
    }

    public var hasValidationFailure: Bool {
        if validationError != nil { return true }
        return items.contains {
            if case .validationFailed = $0.status { return true }
            return false
        }
    }
}

/// A process matching the application's process pattern.
public struct RunningProcessInfo: Identifiable, Hashable, Sendable {
    public var id: Int32 { pid }
    public let pid: Int32
    public let name: String

    public init(pid: Int32, name: String) {
        self.pid = pid
        self.name = name
    }
}

/// Structured event emitted during cleanup execution for UI logs and progress.
public struct CleanLogEntry: Identifiable, Hashable, Sendable {
    public enum Level: String, Sendable {
        case info
        case success
        case warning
        case error
    }

    public let id: UUID
    public let timestamp: Date
    public let appID: CleanableAppID?
    public let level: Level
    public let message: String
    public let needsFullDiskAccessHint: Bool

    public init(
        id: UUID = UUID(),
        timestamp: Date = Date(),
        appID: CleanableAppID? = nil,
        level: Level,
        message: String,
        needsFullDiskAccessHint: Bool = false
    ) {
        self.id = id
        self.timestamp = timestamp
        self.appID = appID
        self.level = level
        self.message = message
        self.needsFullDiskAccessHint = needsFullDiskAccessHint
    }
}

/// Execution outcome for a single application.
public struct AppCleanOutcome: Identifiable, Hashable, Sendable {
    public enum State: Hashable, Sendable {
        case cleaned
        case noData
        case skipped
        case failed
    }

    public var id: CleanableAppID { appID }
    public let appID: CleanableAppID
    public let displayName: String
    public let state: State
    public let deletedCount: Int
    public let missingCount: Int
    public let failedCount: Int
    public let remainingProcesses: [RunningProcessInfo]
    public let encounteredPermissionError: Bool

    public init(
        appID: CleanableAppID,
        displayName: String,
        state: State,
        deletedCount: Int,
        missingCount: Int,
        failedCount: Int,
        remainingProcesses: [RunningProcessInfo] = [],
        encounteredPermissionError: Bool = false
    ) {
        self.appID = appID
        self.displayName = displayName
        self.state = state
        self.deletedCount = deletedCount
        self.missingCount = missingCount
        self.failedCount = failedCount
        self.remainingProcesses = remainingProcesses
        self.encounteredPermissionError = encounteredPermissionError
    }
}

/// Overall cleanup summary across all selected apps.
public struct CleanSummary: Hashable, Sendable {
    public let outcomes: [AppCleanOutcome]
    public let logs: [CleanLogEntry]

    public init(outcomes: [AppCleanOutcome], logs: [CleanLogEntry]) {
        self.outcomes = outcomes
        self.logs = logs
    }

    public var cleanedApps: Int { outcomes.filter { $0.state == .cleaned }.count }
    public var noDataApps: Int { outcomes.filter { $0.state == .noData }.count }
    public var skippedApps: Int { outcomes.filter { $0.state == .skipped }.count }
    public var totalDeletedItems: Int { outcomes.reduce(0) { $0 + $1.deletedCount } }
    public var totalFailedItems: Int { outcomes.reduce(0) { $0 + $1.failedCount } }
    public var hasAnyPermissionError: Bool { outcomes.contains(where: \.encounteredPermissionError) }
}

/// Status of macOS Full Disk Access permission check.
public enum FullDiskAccessStatus: Hashable, Sendable {
    case granted
    case denied
    case unknown
}

/// Helper formatting byte sizes consistently across the app.
public enum ByteSizeFormatter {
    public static func string(from bytes: Int64?) -> String {
        guard let bytes else { return "大小未知" }
        let formatter = ByteCountFormatter()
        formatter.allowedUnits = [.useBytes, .useKB, .useMB, .useGB, .useTB]
        formatter.countStyle = .file
        return formatter.string(fromByteCount: bytes)
    }
}
