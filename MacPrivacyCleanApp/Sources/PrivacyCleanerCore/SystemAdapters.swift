import Darwin
import Foundation

#if canImport(AppKit)
import AppKit
#endif

/// Result of running a system command.
public struct CommandOutput: Sendable {
    public let exitCode: Int32
    public let stdout: String
    public let stderr: String

    public init(exitCode: Int32, stdout: String, stderr: String) {
        self.exitCode = exitCode
        self.stdout = stdout
        self.stderr = stderr
    }
}

/// Result of removing a single filesystem path.
public enum DeleteResult: Sendable {
    case deleted
    case missing
    case failed(message: String, isPermissionDenied: Bool)
}

/// Result of clearing macOS `cfprefsd` preference cache.
public enum PreferenceClearResult: Sendable {
    case cleared
    case notFound
    case failed(String)
}

/// Abstraction over macOS system operations to keep the cleaner engine deterministic and unit-testable.
public protocol SystemEnvironment: Sendable {
    func resolvedUserHome() throws -> String
    func isRunningAsRoot() -> Bool
    func measureSizeBytes(atPath path: String) -> Int64?
    func runningProcesses(matching pattern: String) -> Result<[RunningProcessInfo], Error>
    func requestGracefulQuit(bundleID: String)
    func removeItem(atPath path: String) -> DeleteResult
    func clearPreferencesCache(domain: String) -> PreferenceClearResult
    func checkFullDiskAccess(userHome: String) -> FullDiskAccessStatus
    func sleepSeconds(_ seconds: Double) async
}

public enum EnvironmentValidationError: LocalizedError, Sendable {
    case runningAsRoot
    case invalidHomeDirectory

    public var errorDescription: String? {
        switch self {
        case .runningAsRoot:
            return "请以普通用户运行，不要使用 root / sudo。"
        case .invalidHomeDirectory:
            return "无法确认当前用户主目录或 ~/Library 目录。"
        }
    }
}

/// Deadlock-free subprocess runner reading stdout & stderr concurrently.
public enum SubprocessRunner {
    public static func run(executable: String, arguments: [String]) -> CommandOutput? {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = arguments

        let stdoutPipe = Pipe()
        let stderrPipe = Pipe()
        process.standardOutput = stdoutPipe
        process.standardError = stderrPipe

        do {
            try process.run()
        } catch {
            return nil
        }

        let group = DispatchGroup()
        var outData = Data()
        var errData = Data()

        group.enter()
        DispatchQueue.global(qos: .userInitiated).async {
            outData = stdoutPipe.fileHandleForReading.readDataToEndOfFile()
            group.leave()
        }

        group.enter()
        DispatchQueue.global(qos: .userInitiated).async {
            errData = stderrPipe.fileHandleForReading.readDataToEndOfFile()
            group.leave()
        }

        process.waitUntilExit()
        group.wait()

        return CommandOutput(
            exitCode: process.terminationStatus,
            stdout: String(data: outData, encoding: .utf8) ?? "",
            stderr: String(data: errData, encoding: .utf8) ?? ""
        )
    }
}

/// Production macOS implementation of `SystemEnvironment`.
public struct MacOSSystemEnvironment: SystemEnvironment {
    public init() {}

    public func resolvedUserHome() throws -> String {
        let rawHome = ProcessInfo.processInfo.environment["HOME"] ?? NSHomeDirectory()
        guard rawHome.hasPrefix("/"),
              let resolved = PosixInspect.resolveRealPath(rawHome),
              resolved != "/",
              PosixInspect.kind(atPath: "\(resolved)/Library") == .directory
        else {
            throw EnvironmentValidationError.invalidHomeDirectory
        }
        return resolved
    }

    public func isRunningAsRoot() -> Bool {
        geteuid() == 0
    }

    public func measureSizeBytes(atPath path: String) -> Int64? {
        guard FileManager.default.isExecutableFile(atPath: "/usr/bin/du") else { return nil }
        // `-skP` reports physical kilobytes without following symlinks.
        guard let output = SubprocessRunner.run(
            executable: "/usr/bin/du",
            arguments: ["-skP", "--", path]
        ), output.exitCode == 0 else {
            return nil
        }
        let token = output.stdout
            .split(whereSeparator: { $0 == "\t" || $0 == " " || $0 == "\n" })
            .first
        guard let kib = token.flatMap({ Int64($0) }) else { return nil }
        return kib * 1024
    }

    public func runningProcesses(matching pattern: String) -> Result<[RunningProcessInfo], Error> {
        let uid = String(getuid())
        guard let output = SubprocessRunner.run(
            executable: "/usr/bin/pgrep",
            arguments: ["-u", uid, "-x", "-l", pattern]
        ) else {
            return .failure(NSError(
                domain: "PrivacyCleanerCore",
                code: 2,
                userInfo: [NSLocalizedDescriptionKey: "无法调用 /usr/bin/pgrep 检测运行进程。"]
            ))
        }

        switch output.exitCode {
        case 0:
            let procs: [RunningProcessInfo] = output.stdout
                .split(separator: "\n")
                .compactMap { line in
                    let trimmed = line.trimmingCharacters(in: .whitespaces)
                    guard let spaceIdx = trimmed.firstIndex(of: " "),
                          let pid = Int32(trimmed[..<spaceIdx])
                    else {
                        return nil
                    }
                    let name = String(trimmed[trimmed.index(after: spaceIdx)...])
                    return RunningProcessInfo(pid: pid, name: name)
                }
            return .success(procs)
        case 1:
            return .success([])
        default:
            let errText = output.stderr.trimmingCharacters(in: .whitespacesAndNewlines)
            return .failure(NSError(
                domain: "PrivacyCleanerCore",
                code: Int(output.exitCode),
                userInfo: [
                    NSLocalizedDescriptionKey: errText.isEmpty ? "进程检测失败（pgrep 退出码 \(output.exitCode)）" : errText,
                ]
            ))
        }
    }

    public func requestGracefulQuit(bundleID: String) {
        #if canImport(AppKit)
        let running = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID)
        for app in running where !app.isTerminated {
            _ = app.terminate()
        }
        #endif
    }

    public func removeItem(atPath path: String) -> DeleteResult {
        guard PosixInspect.entryExists(atPath: path) else {
            return .missing
        }
        do {
            try FileManager.default.removeItem(atPath: path)
            if PosixInspect.entryExists(atPath: path) {
                return .failed(message: "删除后路径仍存在：\(path)", isPermissionDenied: false)
            }
            return .deleted
        } catch {
            let permissionDenied = Self.isPermissionDenied(error)
            return .failed(message: error.localizedDescription, isPermissionDenied: permissionDenied)
        }
    }

    public func clearPreferencesCache(domain: String) -> PreferenceClearResult {
        guard !domain.isEmpty,
              FileManager.default.isExecutableFile(atPath: "/usr/bin/defaults")
        else {
            return .notFound
        }
        guard let output = SubprocessRunner.run(
            executable: "/usr/bin/defaults",
            arguments: ["delete", domain]
        ) else {
            return .failed("无法调用 /usr/bin/defaults")
        }
        if output.exitCode == 0 {
            return .cleared
        }
        let err = output.stderr.trimmingCharacters(in: .whitespacesAndNewlines)
        if err.localizedCaseInsensitiveContains("not found") {
            return .notFound
        }
        return .failed(err.isEmpty ? "退出码 \(output.exitCode)" : err)
    }

    public func checkFullDiskAccess(userHome: String) -> FullDiskAccessStatus {
        let probes = [
            "\(userHome)/Library/Containers/com.tencent.xinWeChat/Data",
            "\(userHome)/Library/Group Containers/5A4RE8SF68.com.tencent.xinWeChat",
            "/Library/Application Support/com.apple.TCC/TCC.db",
            "\(userHome)/Library/Application Support/com.apple.TCC/TCC.db",
            "\(userHome)/Library/Safari/Bookmarks.plist",
            "\(userHome)/Library/Safari/CloudTabs.db",
            "\(userHome)/Library/Mail",
            "\(userHome)/Library/Messages",
        ]

        var sawDenied = false
        for probe in probes {
            let fd = open(probe, O_RDONLY)
            if fd >= 0 {
                close(fd)
                return .granted
            }
            if errno == EPERM || errno == EACCES {
                sawDenied = true
            }
        }
        return sawDenied ? .denied : .unknown
    }

    public func sleepSeconds(_ seconds: Double) async {
        let nanos = UInt64(max(0, seconds) * 1_000_000_000)
        try? await Task.sleep(nanoseconds: nanos)
    }

    private static func isPermissionDenied(_ error: Error) -> Bool {
        var current: NSError? = error as NSError
        while let err = current {
            if err.domain == NSPOSIXErrorDomain && (err.code == Int(EPERM) || err.code == Int(EACCES)) {
                return true
            }
            if err.domain == NSCocoaErrorDomain
                && (err.code == NSFileWriteNoPermissionError || err.code == NSFileReadNoPermissionError)
            {
                return true
            }
            if err.localizedDescription.localizedCaseInsensitiveContains("Operation not permitted")
                || err.localizedDescription.localizedCaseInsensitiveContains("Permission denied")
            {
                return true
            }
            current = err.userInfo[NSUnderlyingErrorKey] as? NSError
        }
        return false
    }
}

#if canImport(AppKit)
public enum MacOSSettingsOpener {
    public static func openFullDiskAccessSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles") {
            NSWorkspace.shared.open(url)
        }
    }

    public static func revealInFinder(path: String) {
        NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)])
    }

    public static func applicationIcon(bundleID: String) -> NSImage? {
        guard let appURL = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) else {
            return nil
        }
        return NSWorkspace.shared.icon(forFile: appURL.path)
    }
}
#endif
