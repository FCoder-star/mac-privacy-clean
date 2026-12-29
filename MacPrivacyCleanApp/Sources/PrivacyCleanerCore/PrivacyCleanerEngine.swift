import Foundation

/// Options passed to `PrivacyCleanerEngine.clean`.
public struct CleanOptions: Sendable {
    public let selectedApps: [CleanableAppID]
    public let chromeBookmarkMode: ChromeBookmarkMode
    public let quitTimeoutSeconds: Int
    /// When true, nothing is quit or deleted; only the would-be actions are logged.
    public let dryRun: Bool

    public init(
        selectedApps: [CleanableAppID],
        chromeBookmarkMode: ChromeBookmarkMode = .keep,
        quitTimeoutSeconds: Int = 15,
        dryRun: Bool = false
    ) {
        self.selectedApps = selectedApps
        self.chromeBookmarkMode = chromeBookmarkMode
        self.quitTimeoutSeconds = quitTimeoutSeconds
        self.dryRun = dryRun
    }
}

/// Core privacy cleaner engine orchestrating non-destructive scans and verified cleanups.
public struct PrivacyCleanerEngine: Sendable {
    public let environment: any SystemEnvironment
    public let rules: [AppCleanRule]

    public init(
        environment: any SystemEnvironment = MacOSSystemEnvironment(),
        rules: [AppCleanRule] = BuiltinRules.all
    ) {
        self.environment = environment
        self.rules = rules
    }

    public func validateRuntimeEnvironment() throws -> String {
        if environment.isRunningAsRoot() {
            throw EnvironmentValidationError.runningAsRoot
        }
        return try environment.resolvedUserHome()
    }

    public func checkFullDiskAccess() -> FullDiskAccessStatus {
        guard let home = try? environment.resolvedUserHome() else { return .unknown }
        return environment.checkFullDiskAccess(userHome: home)
    }

    /// Scans all configured apps in non-destructive preview mode (never quits apps or deletes files).
    public func scanAll(chromeBookmarkMode: ChromeBookmarkMode = .keep) throws -> [AppScanReport] {
        let userHome = try validateRuntimeEnvironment()
        return rules.map { rule in
            scan(rule: rule, userHome: userHome, chromeBookmarkMode: chromeBookmarkMode)
        }
    }

    /// Scans a single app in non-destructive preview mode.
    public func scan(
        rule: AppCleanRule,
        userHome: String,
        chromeBookmarkMode: ChromeBookmarkMode = .keep
    ) -> AppScanReport {
        let validator = PathValidator(userHome: userHome)
        let basePaths = rule.resolveBasePaths(userHome: userHome)
        let baseAllowlist = Set(basePaths)

        var items: [ScannedPathItem] = []
        var firstError: String?

        for path in basePaths {
            do {
                try validator.validate(target: path, allowlist: baseAllowlist, allowLeafLink: false)
                if PosixInspect.entryExists(atPath: path) {
                    let size = environment.measureSizeBytes(atPath: path)
                    items.append(ScannedPathItem(path: path, status: .exists(sizeBytes: size)))
                } else {
                    items.append(ScannedPathItem(path: path, status: .missing))
                }
            } catch {
                let reason = error.localizedDescription
                if firstError == nil { firstError = reason }
                items.append(ScannedPathItem(path: path, status: .validationFailed(reason: reason)))
            }
        }

        let procList: [RunningProcessInfo]
        switch environment.runningProcesses(matching: rule.processPattern) {
        case .success(let list):
            procList = list
        case .failure:
            procList = []
        }

        var chromePlan: ChromeBookmarkPlan?
        if rule.supportsChromeBookmarkPreservation,
           chromeBookmarkMode == .keep,
           firstError == nil,
           let root = basePaths.first,
           PosixInspect.kind(atPath: root) == .directory
        {
            let planner = ChromeBookmarkPlanner(userHome: userHome)
            do {
                chromePlan = try planner.buildPlan(basePaths: basePaths)
            } catch {
                firstError = error.localizedDescription
            }
        }

        return AppScanReport(
            rule: rule,
            items: items,
            isRunning: !procList.isEmpty,
            runningProcesses: procList,
            chromeBookmarkPlan: chromePlan,
            validationError: firstError
        )
    }

    /// Executes cleanup for selected apps, emitting structured progress logs in real time.
    public func clean(
        options: CleanOptions,
        onLog: (@Sendable (CleanLogEntry) -> Void)? = nil
    ) async throws -> CleanSummary {
        let userHome = try validateRuntimeEnvironment()
        var allLogs: [CleanLogEntry] = []
        var outcomes: [AppCleanOutcome] = []

        let selectedSet = Set(options.selectedApps)
        let selectedRules = rules.filter { selectedSet.contains($0.id) }

        for rule in selectedRules {
            let (outcome, appLogs) = await cleanSingleApp(
                rule: rule,
                userHome: userHome,
                options: options,
                onLog: onLog
            )
            outcomes.append(outcome)
            allLogs.append(contentsOf: appLogs)
        }

        return CleanSummary(outcomes: outcomes, logs: allLogs)
    }

    private func cleanSingleApp(
        rule: AppCleanRule,
        userHome: String,
        options: CleanOptions,
        onLog: (@Sendable (CleanLogEntry) -> Void)?
    ) async -> (AppCleanOutcome, [CleanLogEntry]) {
        let validator = PathValidator(userHome: userHome)
        let basePaths = rule.resolveBasePaths(userHome: userHome)
        let baseAllowlist = Set(basePaths)
        var logs: [CleanLogEntry] = []

        func record(_ entry: CleanLogEntry) {
            logs.append(entry)
            onLog?(entry)
        }

        record(CleanLogEntry(
            appID: rule.id,
            level: .info,
            message: "开始处理 \(rule.displayName)…"
        ))

        var existingCount = 0
        for path in basePaths {
            do {
                try validator.validate(target: path, allowlist: baseAllowlist, allowLeafLink: false)
                if PosixInspect.entryExists(atPath: path) {
                    existingCount += 1
                }
            } catch {
                record(CleanLogEntry(
                    appID: rule.id,
                    level: .error,
                    message: "路径安全检查失败，跳过 \(rule.displayName)：\(error.localizedDescription)"
                ))
                return (AppCleanOutcome(
                    appID: rule.id,
                    displayName: rule.displayName,
                    state: .failed,
                    deletedCount: 0,
                    missingCount: 0,
                    failedCount: 1
                ), logs)
            }
        }

        if existingCount == 0 {
            record(CleanLogEntry(
                appID: rule.id,
                level: .info,
                message: "\(rule.displayName) 未检测到可清理的本地数据。"
            ))
            return (AppCleanOutcome(
                appID: rule.id,
                displayName: rule.displayName,
                state: .noData,
                deletedCount: 0,
                missingCount: basePaths.count,
                failedCount: 0
            ), logs)
        }

        let chromeRootExists: Bool = {
            guard rule.supportsChromeBookmarkPreservation,
                  let root = basePaths.first
            else { return false }
            return PosixInspect.kind(atPath: root) == .directory
        }()

        // Pre-check Chrome bookmark preservation BEFORE asking Chrome to quit.
        if chromeRootExists && options.chromeBookmarkMode == .keep {
            let planner = ChromeBookmarkPlanner(userHome: userHome)
            do {
                _ = try planner.buildPlan(basePaths: basePaths)
            } catch {
                record(CleanLogEntry(
                    appID: rule.id,
                    level: .error,
                    message: "书签保留预检查失败，未退出也未清理 \(rule.displayName)：\(error.localizedDescription)"
                ))
                return (AppCleanOutcome(
                    appID: rule.id,
                    displayName: rule.displayName,
                    state: .failed,
                    deletedCount: 0,
                    missingCount: 0,
                    failedCount: 1
                ), logs)
            }
        }

        if options.dryRun {
            var targets = basePaths
            var leafLinks = false
            if chromeRootExists && options.chromeBookmarkMode == .keep,
               let plan = try? ChromeBookmarkPlanner(userHome: userHome).buildPlan(basePaths: basePaths) {
                targets = plan.plannedTargets
                leafLinks = true
                record(CleanLogEntry(
                    appID: rule.id,
                    level: .info,
                    message: "[模拟] Chrome 保留模式：将保留 \(plan.keptItems.count) 项，Chrome 根目录内 \(plan.chromeRootPlannedCount) 个非书签子项将被清理。"
                ))
            }
            if case .success(let procs) = environment.runningProcesses(matching: rule.processPattern),
               !procs.isEmpty {
                record(CleanLogEntry(
                    appID: rule.id,
                    level: .info,
                    message: "[模拟] \(rule.displayName) 正在运行，真实清理时将先请求其优雅退出（模拟模式不会退出它）。"
                ))
            }
            let allow = Set(targets)
            var wouldDelete = 0
            var failed = 0
            for target in targets {
                do {
                    try validator.validate(target: target, allowlist: allow, allowLeafLink: leafLinks)
                } catch {
                    failed += 1
                    record(CleanLogEntry(appID: rule.id, level: .error, message: "[模拟] \(error.localizedDescription)"))
                    continue
                }
                guard PosixInspect.entryExists(atPath: target) else { continue }
                wouldDelete += 1
                let size = environment.measureSizeBytes(atPath: target) ?? 0
                record(CleanLogEntry(
                    appID: rule.id,
                    level: .info,
                    message: "[模拟] 将删除：\(target)（\(size) 字节）"
                ))
            }
            record(CleanLogEntry(
                appID: rule.id,
                level: failed == 0 ? .success : .warning,
                message: "[模拟] \(rule.displayName)：共 \(wouldDelete) 项将被删除（未做任何改动）。"
            ))
            return (AppCleanOutcome(
                appID: rule.id,
                displayName: rule.displayName,
                state: failed == 0 ? .cleaned : .failed,
                deletedCount: wouldDelete,
                missingCount: 0,
                failedCount: failed
            ), logs)
        }

        // Gracefully quit the application if running; never force-kill.
        let (quitResult, quitLogs) = await ensureAppQuit(
            rule: rule,
            timeoutSeconds: options.quitTimeoutSeconds,
            onLog: onLog
        )
        logs.append(contentsOf: quitLogs)
        switch quitResult {
        case .stopped:
            break
        case .stillRunning(let remaining):
            let procDesc = remaining.map { "\($0.name) (PID \($0.pid))" }.joined(separator: ", ")
            record(CleanLogEntry(
                appID: rule.id,
                level: .error,
                message: "无法确认 \(rule.displayName) 已退出，已跳过清理。残留进程：\(procDesc)"
            ))
            return (AppCleanOutcome(
                appID: rule.id,
                displayName: rule.displayName,
                state: .failed,
                deletedCount: 0,
                missingCount: 0,
                failedCount: 1,
                remainingProcesses: remaining
            ), logs)
        case .detectionFailed(let reason):
            record(CleanLogEntry(
                appID: rule.id,
                level: .error,
                message: "无法检测 \(rule.displayName) 进程状态，已跳过清理：\(reason)"
            ))
            return (AppCleanOutcome(
                appID: rule.id,
                displayName: rule.displayName,
                state: .failed,
                deletedCount: 0,
                missingCount: 0,
                failedCount: 1
            ), logs)
        }

        // Re-scan Chrome directory after Chrome has fully exited to prevent shutdown race conditions.
        var targetsToDelete = basePaths
        var allowLeafLinks = false

        if chromeRootExists && options.chromeBookmarkMode == .keep {
            let planner = ChromeBookmarkPlanner(userHome: userHome)
            do {
                if let plan = try planner.buildPlan(basePaths: basePaths) {
                    targetsToDelete = plan.plannedTargets
                    allowLeafLinks = true
                    record(CleanLogEntry(
                        appID: rule.id,
                        level: .info,
                        message: "Chrome 保留模式就绪：保留 \(plan.keptItems.count) 项，待清理 Chrome 根目录内 \(plan.chromeRootPlannedCount) 个非书签子项。"
                    ))
                }
            } catch {
                record(CleanLogEntry(
                    appID: rule.id,
                    level: .error,
                    message: "退出后重扫 Chrome 书签保留检查失败，未清理：\(error.localizedDescription)"
                ))
                return (AppCleanOutcome(
                    appID: rule.id,
                    displayName: rule.displayName,
                    state: .failed,
                    deletedCount: 0,
                    missingCount: 0,
                    failedCount: 1
                ), logs)
            }
        }

        let targetAllowlist = Set(targetsToDelete)
        var deletedCount = 0
        var missingCount = 0
        var failedCount = 0
        var sawPermissionError = false

        for target in targetsToDelete {
            do {
                try validator.validate(
                    target: target,
                    allowlist: targetAllowlist,
                    allowLeafLink: allowLeafLinks
                )
            } catch {
                failedCount += 1
                record(CleanLogEntry(
                    appID: rule.id,
                    level: .error,
                    message: error.localizedDescription
                ))
                continue
            }

            switch environment.removeItem(atPath: target) {
            case .deleted:
                deletedCount += 1
                record(CleanLogEntry(
                    appID: rule.id,
                    level: .success,
                    message: "已删除：\(target)"
                ))
            case .missing:
                missingCount += 1
            case .failed(let message, let isPerm):
                failedCount += 1
                if isPerm { sawPermissionError = true }
                record(CleanLogEntry(
                    appID: rule.id,
                    level: .error,
                    message: "删除失败：\(target)（\(message)）",
                    needsFullDiskAccessHint: isPerm
                ))
            }
        }

        switch environment.clearPreferencesCache(domain: rule.bundleID) {
        case .cleared:
            record(CleanLogEntry(
                appID: rule.id,
                level: .success,
                message: "已清除系统偏好缓存（cfprefsd）：\(rule.bundleID)"
            ))
        case .notFound:
            break
        case .failed(let err):
            record(CleanLogEntry(
                appID: rule.id,
                level: .warning,
                message: "清除系统偏好缓存失败（cfprefsd）：\(rule.bundleID)（\(err)）"
            ))
        }

        let state: AppCleanOutcome.State = (failedCount == 0) ? .cleaned : .failed
        record(CleanLogEntry(
            appID: rule.id,
            level: failedCount == 0 ? .success : .warning,
            message: failedCount == 0
                ? "\(rule.displayName) 已按所选选项完成清理（共删除 \(deletedCount) 项）。"
                : "\(rule.displayName) 部分路径清理失败（成功 \(deletedCount) 项，失败 \(failedCount) 项）。"
        ))

        return (AppCleanOutcome(
            appID: rule.id,
            displayName: rule.displayName,
            state: state,
            deletedCount: deletedCount,
            missingCount: missingCount,
            failedCount: failedCount,
            encounteredPermissionError: sawPermissionError
        ), logs)
    }

    private enum QuitCheckResult {
        case stopped
        case stillRunning([RunningProcessInfo])
        case detectionFailed(String)
    }

    private func ensureAppQuit(
        rule: AppCleanRule,
        timeoutSeconds: Int,
        onLog: (@Sendable (CleanLogEntry) -> Void)?
    ) async -> (QuitCheckResult, [CleanLogEntry]) {
        var logs: [CleanLogEntry] = []

        switch environment.runningProcesses(matching: rule.processPattern) {
        case .success(let initial) where initial.isEmpty:
            return (.stopped, logs)
        case .failure(let error):
            return (.detectionFailed(error.localizedDescription), logs)
        case .success:
            break
        }

        let entry = CleanLogEntry(
            appID: rule.id,
            level: .info,
            message: "正在请求 \(rule.displayName) 优雅退出，请处理应用内的保存提示……"
        )
        logs.append(entry)
        onLog?(entry)

        environment.requestGracefulQuit(bundleID: rule.bundleID)

        for _ in 0..<max(1, timeoutSeconds) {
            await environment.sleepSeconds(1.0)
            switch environment.runningProcesses(matching: rule.processPattern) {
            case .success(let list) where list.isEmpty:
                return (.stopped, logs)
            case .failure(let error):
                return (.detectionFailed(error.localizedDescription), logs)
            case .success:
                continue
            }
        }

        switch environment.runningProcesses(matching: rule.processPattern) {
        case .success(let remaining) where remaining.isEmpty:
            return (.stopped, logs)
        case .success(let remaining):
            return (.stillRunning(remaining), logs)
        case .failure(let error):
            return (.detectionFailed(error.localizedDescription), logs)
        }
    }
}
