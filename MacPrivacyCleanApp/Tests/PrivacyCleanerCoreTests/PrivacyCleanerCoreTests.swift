import Foundation
import PrivacyCleanerCore
import XCTest

final class PrivacyCleanerCoreTests: XCTestCase {
    private var tempRoot: URL!
    private var fakeHome: String!

    override func setUpWithError() throws {
        try super.setUpWithError()
        let base = FileManager.default.temporaryDirectory
            .appendingPathComponent("MacPrivacyCleanTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        let library = base.appendingPathComponent("Library")
        try FileManager.default.createDirectory(at: library, withIntermediateDirectories: true)
        tempRoot = base
        fakeHome = try XCTUnwrap(PosixInspect.resolveRealPath(base.path))
    }

    override func tearDownWithError() throws {
        if let tempRoot {
            try? FileManager.default.removeItem(at: tempRoot)
        }
        try super.tearDownWithError()
    }

    func testPathValidatorAcceptsValidAllowlistedPath() throws {
        let target = "\(fakeHome!)/Library/Caches/com.tencent.xinWeChat"
        try FileManager.default.createDirectory(atPath: target, withIntermediateDirectories: true)
        let validator = PathValidator(userHome: fakeHome)
        XCTAssertNoThrow(try validator.validate(target: target, allowlist: [target]))
    }

    func testPathValidatorRejectsOutsideLibraryAndMalformedPaths() {
        let validator = PathValidator(userHome: fakeHome)
        let outside = "\(fakeHome!)/Desktop/secret"
        XCTAssertThrowsError(try validator.validate(target: outside, allowlist: [outside]))

        let traversal = "\(fakeHome!)/Library/Caches/../Desktop"
        XCTAssertThrowsError(try validator.validate(target: traversal, allowlist: [traversal]))

        let trailingSlash = "\(fakeHome!)/Library/Caches/foo/"
        XCTAssertThrowsError(try validator.validate(target: trailingSlash, allowlist: [trailingSlash]))

        let notListed = "\(fakeHome!)/Library/Caches/unlisted"
        XCTAssertThrowsError(try validator.validate(target: notListed, allowlist: ["\(fakeHome!)/Library/Caches/other"]))
    }

    func testPathValidatorSymlinkProtectionAndLeafLinkOption() throws {
        let cachesDir = "\(fakeHome!)/Library/Caches"
        try FileManager.default.createDirectory(atPath: cachesDir, withIntermediateDirectories: true)

        let outsideTarget = "\(fakeHome!)/outside.txt"
        try "keep".write(toFile: outsideTarget, atomically: true, encoding: .utf8)

        let leafLink = "\(cachesDir)/SingletonLock"
        try FileManager.default.createSymbolicLink(atPath: leafLink, withDestinationPath: outsideTarget)

        let validator = PathValidator(userHome: fakeHome)
        // Rejected by default.
        XCTAssertThrowsError(try validator.validate(target: leafLink, allowlist: [leafLink], allowLeafLink: false))
        // Allowed only when leaf link deletion is explicitly permitted (e.g. Chrome keep-bookmarks mode).
        XCTAssertNoThrow(try validator.validate(target: leafLink, allowlist: [leafLink], allowLeafLink: true))

        // Ancestor symlink must ALWAYS be rejected, even when allowLeafLink is true.
        let realDir = "\(fakeHome!)/real_dir"
        try FileManager.default.createDirectory(atPath: realDir, withIntermediateDirectories: true)
        let ancestorLink = "\(cachesDir)/LinkedDir"
        try FileManager.default.createSymbolicLink(atPath: ancestorLink, withDestinationPath: realDir)
        let childInsideLinkedDir = "\(ancestorLink)/file.txt"
        try "data".write(toFile: "\(realDir)/file.txt", atomically: true, encoding: .utf8)

        XCTAssertThrowsError(
            try validator.validate(target: childInsideLinkedDir, allowlist: [childInsideLinkedDir], allowLeafLink: true)
        )
    }

    func testChromeBookmarkPlannerSingleProfileRemovesLocalState() throws {
        let chromeRoot = "\(fakeHome!)/Library/Application Support/Google/Chrome"
        let defaultProfile = "\(chromeRoot)/Default"
        try FileManager.default.createDirectory(atPath: defaultProfile, withIntermediateDirectories: true)

        try "{}".write(toFile: "\(chromeRoot)/Local State", atomically: true, encoding: .utf8)
        try "{}".write(toFile: "\(defaultProfile)/Bookmarks", atomically: true, encoding: .utf8)
        try "db".write(toFile: "\(defaultProfile)/History", atomically: true, encoding: .utf8)
        try FileManager.default.createSymbolicLink(
            atPath: "\(chromeRoot)/SingletonLock",
            withDestinationPath: "/tmp/nonexistent-lock"
        )

        let basePaths = BuiltinRules.chrome.resolveBasePaths(userHome: fakeHome)
        let planner = ChromeBookmarkPlanner(userHome: fakeHome)
        let plan = try XCTUnwrap(try planner.buildPlan(basePaths: basePaths))

        XCTAssertTrue(plan.removedLocalState)
        XCTAssertFalse(plan.keptLocalState)
        XCTAssertEqual(plan.keptItems.map(\.path), ["\(defaultProfile)/Bookmarks"])
        XCTAssertTrue(plan.plannedTargets.contains("\(defaultProfile)/History"))
        XCTAssertTrue(plan.plannedTargets.contains("\(chromeRoot)/Local State"))
        XCTAssertTrue(plan.plannedTargets.contains("\(chromeRoot)/SingletonLock"))
        XCTAssertFalse(plan.plannedTargets.contains("\(defaultProfile)/Bookmarks"))
    }

    func testChromeBookmarkPlannerMultiProfileKeepsLocalState() throws {
        let chromeRoot = "\(fakeHome!)/Library/Application Support/Google/Chrome"
        let defaultProfile = "\(chromeRoot)/Default"
        let profile1 = "\(chromeRoot)/Profile 1"
        try FileManager.default.createDirectory(atPath: defaultProfile, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(atPath: profile1, withIntermediateDirectories: true)

        try "{}".write(toFile: "\(chromeRoot)/Local State", atomically: true, encoding: .utf8)
        try "{}".write(toFile: "\(defaultProfile)/Bookmarks", atomically: true, encoding: .utf8)
        try "{}".write(toFile: "\(profile1)/AccountBookmarks", atomically: true, encoding: .utf8)

        let basePaths = BuiltinRules.chrome.resolveBasePaths(userHome: fakeHome)
        let planner = ChromeBookmarkPlanner(userHome: fakeHome)
        let plan = try XCTUnwrap(try planner.buildPlan(basePaths: basePaths))

        XCTAssertTrue(plan.keptLocalState)
        XCTAssertFalse(plan.removedLocalState)
        XCTAssertTrue(plan.keptItems.contains { $0.path == "\(chromeRoot)/Local State" && $0.isLocalState })
        XCTAssertTrue(plan.keptItems.contains { $0.path == "\(defaultProfile)/Bookmarks" })
        XCTAssertTrue(plan.keptItems.contains { $0.path == "\(profile1)/AccountBookmarks" })
        XCTAssertFalse(plan.plannedTargets.contains("\(chromeRoot)/Local State"))
    }

    func testChromeBookmarkPlannerRejectsSymlinkedBookmarkFile() throws {
        let chromeRoot = "\(fakeHome!)/Library/Application Support/Google/Chrome"
        let defaultProfile = "\(chromeRoot)/Default"
        try FileManager.default.createDirectory(atPath: defaultProfile, withIntermediateDirectories: true)

        let external = "\(fakeHome!)/external-bookmarks"
        try "{}".write(toFile: external, atomically: true, encoding: .utf8)
        try FileManager.default.createSymbolicLink(
            atPath: "\(defaultProfile)/Bookmarks",
            withDestinationPath: external
        )

        let basePaths = BuiltinRules.chrome.resolveBasePaths(userHome: fakeHome)
        let planner = ChromeBookmarkPlanner(userHome: fakeHome)
        XCTAssertThrowsError(try planner.buildPlan(basePaths: basePaths))
    }

    func testEngineCleanWeChatAndChromeKeepBookmarks() async throws {
        // Set up fake WeChat + Group Container + Chrome data.
        let wechatContainer = "\(fakeHome!)/Library/Containers/com.tencent.xinWeChat"
        let wechatGroup = "\(fakeHome!)/Library/Group Containers/5A4RE8SF68.com.tencent.xinWeChat"
        let chromeDefault = "\(fakeHome!)/Library/Application Support/Google/Chrome/Default"
        try FileManager.default.createDirectory(atPath: wechatContainer, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(atPath: wechatGroup, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(atPath: chromeDefault, withIntermediateDirectories: true)
        try "chat".write(toFile: "\(wechatContainer)/msg.db", atomically: true, encoding: .utf8)
        try "{}".write(toFile: "\(chromeDefault)/Bookmarks", atomically: true, encoding: .utf8)
        try "cookies".write(toFile: "\(chromeDefault)/Cookies", atomically: true, encoding: .utf8)

        let mockEnv = MockSystemEnvironment(fakeHome: fakeHome)
        let engine = PrivacyCleanerEngine(environment: mockEnv)

        let summary = try await engine.clean(
            options: CleanOptions(
                selectedApps: [.wechat, .chrome],
                chromeBookmarkMode: .keep,
                quitTimeoutSeconds: 1
            )
        )

        XCTAssertEqual(summary.cleanedApps, 2)
        XCTAssertEqual(summary.totalFailedItems, 0)
        XCTAssertFalse(PosixInspect.entryExists(atPath: wechatContainer))
        XCTAssertFalse(PosixInspect.entryExists(atPath: wechatGroup))
        XCTAssertTrue(PosixInspect.entryExists(atPath: "\(chromeDefault)/Bookmarks"))
        XCTAssertFalse(PosixInspect.entryExists(atPath: "\(chromeDefault)/Cookies"))
    }

    func testEngineSkipsCleanWhenAppDoesNotQuit() async throws {
        let firefoxDir = "\(fakeHome!)/Library/Application Support/Firefox"
        try FileManager.default.createDirectory(atPath: firefoxDir, withIntermediateDirectories: true)

        let stubbornProcess = RunningProcessInfo(pid: 9999, name: "firefox")
        let mockEnv = MockSystemEnvironment(
            fakeHome: fakeHome,
            stubbornProcesses: [stubbornProcess]
        )
        let engine = PrivacyCleanerEngine(environment: mockEnv)

        let summary = try await engine.clean(
            options: CleanOptions(selectedApps: [.firefox], quitTimeoutSeconds: 1)
        )

        XCTAssertEqual(summary.cleanedApps, 0)
        XCTAssertEqual(summary.totalFailedItems, 1)
        XCTAssertEqual(summary.outcomes.first?.remainingProcesses, [stubbornProcess])
        XCTAssertTrue(PosixInspect.entryExists(atPath: firefoxDir))
    }

    func testDryRunDeletesNothingAndLogsTargets() async throws {
        let wechatContainer = "\(fakeHome!)/Library/Containers/com.tencent.xinWeChat"
        let chromeDefault = "\(fakeHome!)/Library/Application Support/Google/Chrome/Default"
        try FileManager.default.createDirectory(atPath: wechatContainer, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(atPath: chromeDefault, withIntermediateDirectories: true)
        try "chat".write(toFile: "\(wechatContainer)/msg.db", atomically: true, encoding: .utf8)
        try "{}".write(toFile: "\(chromeDefault)/Bookmarks", atomically: true, encoding: .utf8)
        try "c".write(toFile: "\(chromeDefault)/Cookies", atomically: true, encoding: .utf8)

        let engine = PrivacyCleanerEngine(environment: MockSystemEnvironment(fakeHome: fakeHome))
        let summary = try await engine.clean(
            options: CleanOptions(selectedApps: [.wechat, .chrome], quitTimeoutSeconds: 1, dryRun: true)
        )

        XCTAssertEqual(summary.totalFailedItems, 0)
        XCTAssertTrue(PosixInspect.entryExists(atPath: "\(wechatContainer)/msg.db"))
        XCTAssertTrue(PosixInspect.entryExists(atPath: "\(chromeDefault)/Cookies"))
        XCTAssertTrue(PosixInspect.entryExists(atPath: "\(chromeDefault)/Bookmarks"))
        XCTAssertTrue(summary.logs.contains { $0.message.contains("[模拟] 将删除：\(wechatContainer)") })
        XCTAssertFalse(summary.logs.contains { $0.message.contains("已删除") })
    }

    func testDryRunDoesNotWaitForRunningApp() async throws {
        let firefoxDir = "\(fakeHome!)/Library/Application Support/Firefox"
        try FileManager.default.createDirectory(atPath: firefoxDir, withIntermediateDirectories: true)
        let mockEnv = MockSystemEnvironment(
            fakeHome: fakeHome,
            stubbornProcesses: [RunningProcessInfo(pid: 9999, name: "firefox")]
        )
        let summary = try await PrivacyCleanerEngine(environment: mockEnv).clean(
            options: CleanOptions(selectedApps: [.firefox], quitTimeoutSeconds: 1, dryRun: true)
        )
        XCTAssertEqual(summary.totalFailedItems, 0)
        XCTAssertTrue(PosixInspect.entryExists(atPath: firefoxDir))
    }
}

private struct MockSystemEnvironment: SystemEnvironment {
    let fakeHome: String
    let stubbornProcesses: [RunningProcessInfo]

    init(fakeHome: String, stubbornProcesses: [RunningProcessInfo] = []) {
        self.fakeHome = fakeHome
        self.stubbornProcesses = stubbornProcesses
    }

    func resolvedUserHome() throws -> String { fakeHome }
    func isRunningAsRoot() -> Bool { false }
    func measureSizeBytes(atPath path: String) -> Int64? { 4096 }

    func runningProcesses(matching pattern: String) -> Result<[RunningProcessInfo], Error> {
        .success(stubbornProcesses)
    }

    func requestGracefulQuit(bundleID: String) {}

    func removeItem(atPath path: String) -> DeleteResult {
        guard PosixInspect.entryExists(atPath: path) else { return .missing }
        do {
            try FileManager.default.removeItem(atPath: path)
            return .deleted
        } catch {
            return .failed(message: error.localizedDescription, isPermissionDenied: false)
        }
    }

    func clearPreferencesCache(domain: String) -> PreferenceClearResult { .cleared }
    func checkFullDiskAccess(userHome: String) -> FullDiskAccessStatus { .granted }
    func sleepSeconds(_ seconds: Double) async {}
}
