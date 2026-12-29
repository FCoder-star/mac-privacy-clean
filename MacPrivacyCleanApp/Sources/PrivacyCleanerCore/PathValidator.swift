import Darwin
import Foundation

/// Explicit file type inspected via POSIX `lstat` (never follows symlinks).
public enum LStatKind: Equatable, Sendable {
    case regularFile
    case directory
    case symlink
    case other
}

/// Low-level POSIX inspection helpers mirroring the shell script's safety semantics.
public enum PosixInspect {
    /// Inspects a path using `lstat` without following symlinks. Returns `nil` if the entry does not exist.
    public static func kind(atPath path: String) -> LStatKind? {
        var st = stat()
        guard lstat(path, &st) == 0 else { return nil }
        switch st.st_mode & S_IFMT {
        case S_IFLNK:
            return .symlink
        case S_IFDIR:
            return .directory
        case S_IFREG:
            return .regularFile
        default:
            return .other
        }
    }

    /// Returns `true` if a file, directory, or dangling symlink exists at `path`.
    public static func entryExists(atPath path: String) -> Bool {
        kind(atPath: path) != nil
    }

    /// Returns `true` if the current process can read and traverse a directory.
    public static func isReadableExecutableDirectory(atPath path: String) -> Bool {
        kind(atPath: path) == .directory && access(path, R_OK | X_OK) == 0
    }

    /// Canonicalizes a path using POSIX `realpath` (equivalent to `cd -- "$path" && pwd -P`).
    public static func resolveRealPath(_ path: String) -> String? {
        guard let resolved = realpath(path, nil) else { return nil }
        defer { free(resolved) }
        return String(cString: resolved)
    }
}

public enum PathValidationError: LocalizedError, Equatable, Sendable {
    case outsideLibrary(String)
    case invalidFormat(String)
    case emptyAllowlist(String)
    case notInAllowlist(String)
    case symlinkRejected(String)
    case traversalAnomaly(String)

    public var errorDescription: String? {
        switch self {
        case .outsideLibrary(let p):
            return "拒绝范围外路径：\(p)"
        case .invalidFormat(let p):
            return "拒绝非法格式路径：\(p)"
        case .emptyAllowlist(let p):
            return "路径白名单为空，拒绝路径：\(p)"
        case .notInAllowlist(let p):
            return "拒绝未授权路径：\(p)"
        case .symlinkRejected(let p):
            return "拒绝符号链接路径：\(p)"
        case .traversalAnomaly(let p):
            return "路径校验异常：\(p)"
        }
    }
}

/// Validates every deletion target against strict Library boundaries, an explicit allowlist,
/// and ancestor symlink checks (matching `valid_target` in `clean-all-privacy.sh`).
public struct PathValidator: Sendable {
    public let userHome: String

    public init(userHome: String) {
        self.userHome = userHome
    }

    public func validate(
        target: String,
        allowlist: Set<String>,
        allowLeafLink: Bool = false
    ) throws {
        let libraryPrefix = "\(userHome)/Library/"
        guard target.hasPrefix(libraryPrefix) else {
            throw PathValidationError.outsideLibrary(target)
        }

        if target.hasSuffix("/")
            || target.contains("//")
            || target.contains("/../")
            || target.contains("/./")
            || target.hasSuffix("/..")
            || target.hasSuffix("/.")
        {
            throw PathValidationError.invalidFormat(target)
        }

        guard !allowlist.isEmpty else {
            throw PathValidationError.emptyAllowlist(target)
        }

        guard allowlist.contains(target) else {
            throw PathValidationError.notInAllowlist(target)
        }

        var cursor = target
        while cursor != userHome && !cursor.isEmpty && cursor != "/" {
            if PosixInspect.kind(atPath: cursor) == .symlink {
                let isAllowedLeaf = (cursor == target) && allowLeafLink
                if !isAllowedLeaf {
                    throw PathValidationError.symlinkRejected(cursor)
                }
            }
            guard let slashIndex = cursor.lastIndex(of: "/") else {
                break
            }
            if slashIndex == cursor.startIndex {
                cursor = "/"
            } else {
                cursor = String(cursor[..<slashIndex])
            }
        }

        guard cursor == userHome else {
            throw PathValidationError.traversalAnomaly(target)
        }
    }
}
