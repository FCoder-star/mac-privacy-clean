import AppKit
import Foundation
import PrivacyCleanerCore
import SwiftUI

@MainActor
final class CleanerViewModel: ObservableObject {
    @Published var reports: [AppScanReport] = []
    @Published var selectedAppIDs: Set<CleanableAppID> = []
    @Published var chromeBookmarkMode: ChromeBookmarkMode = .keep
    @Published var fdaStatus: FullDiskAccessStatus = .unknown

    @Published var isScanning: Bool = false
    @Published var isCleaning: Bool = false
    @Published var runtimeError: String?

    @Published var showConfirmSheet: Bool = false
    @Published var showExecutionSheet: Bool = false
    @Published var liveLogs: [CleanLogEntry] = []
    @Published var lastSummary: CleanSummary?
    @Published var isDryRunSession: Bool = false

    private let engine: PrivacyCleanerEngine
    private var hasInitializedSelection = false

    init(engine: PrivacyCleanerEngine = PrivacyCleanerEngine()) {
        self.engine = engine
    }

    var selectedReports: [AppScanReport] {
        reports.filter { selectedAppIDs.contains($0.id) }
    }

    var selectedTotalBytes: Int64 {
        selectedReports.reduce(0) { $0 + $1.totalSizeBytes }
    }

    var canStartClean: Bool {
        !isScanning && !isCleaning && runtimeError == nil && !selectedReports.isEmpty
    }

    func initialLoad() {
        refreshFullDiskAccessStatus()
        refreshScan()
    }

    func refreshFullDiskAccessStatus() {
        fdaStatus = engine.checkFullDiskAccess()
    }

    func openFullDiskAccessSettings() {
        MacOSSettingsOpener.openFullDiskAccessSettings()
    }

    func refreshScan() {
        guard !isScanning && !isCleaning else { return }
        isScanning = true
        runtimeError = nil
        refreshFullDiskAccessStatus()

        let mode = chromeBookmarkMode
        let engineCopy = engine

        Task.detached(priority: .userInitiated) {
            do {
                let scanned = try engineCopy.scanAll(chromeBookmarkMode: mode)
                await MainActor.run {
                    self.reports = scanned
                    if !self.hasInitializedSelection {
                        self.selectedAppIDs = Set(
                            scanned
                                .filter { $0.hasData && !$0.hasValidationFailure }
                                .map(\.id)
                        )
                        self.hasInitializedSelection = true
                    } else {
                        // Drop selections that no longer have data or failed path validation.
                        let validIDs = Set(
                            scanned
                                .filter { $0.hasData && !$0.hasValidationFailure }
                                .map(\.id)
                        )
                        self.selectedAppIDs = self.selectedAppIDs.intersection(validIDs)
                    }
                    self.isScanning = false
                }
            } catch {
                await MainActor.run {
                    self.runtimeError = error.localizedDescription
                    self.isScanning = false
                }
            }
        }
    }

    func toggleSelection(for id: CleanableAppID) {
        if selectedAppIDs.contains(id) {
            selectedAppIDs.remove(id)
        } else {
            selectedAppIDs.insert(id)
        }
    }

    func setChromeBookmarkMode(_ newMode: ChromeBookmarkMode) {
        guard chromeBookmarkMode != newMode else { return }
        chromeBookmarkMode = newMode
        refreshScan()
    }

    func requestCleanConfirmation() {
        guard canStartClean else { return }
        showConfirmSheet = true
    }

    func startConfirmedClean() {
        guard canStartClean else { return }
        showConfirmSheet = false
        run(dry: false)
    }

    /// Simulated cleanup: validates and lists what would be deleted; changes nothing.
    func startDryRun() {
        guard canStartClean else { return }
        run(dry: true)
    }

    private func run(dry: Bool) {
        isDryRunSession = dry
        showExecutionSheet = true
        isCleaning = true
        liveLogs = []
        lastSummary = nil

        let orderedSelected = reports
            .map(\.id)
            .filter { selectedAppIDs.contains($0) }
        let options = CleanOptions(
            selectedApps: orderedSelected,
            chromeBookmarkMode: chromeBookmarkMode,
            dryRun: dry
        )
        let engineCopy = engine

        Task.detached(priority: .userInitiated) {
            do {
                let summary = try await engineCopy.clean(options: options) { entry in
                    Task { @MainActor [weak self] in
                        self?.liveLogs.append(entry)
                    }
                }
                await MainActor.run {
                    self.lastSummary = summary
                    self.isCleaning = false
                    self.refreshScan()
                }
            } catch {
                await MainActor.run {
                    self.liveLogs.append(
                        CleanLogEntry(
                            level: .error,
                            message: "清理中止：\(error.localizedDescription)"
                        )
                    )
                    self.isCleaning = false
                }
            }
        }
    }

    func copyLogsToPasteboard() {
        let formatter = DateFormatter()
        formatter.dateFormat = "HH:mm:ss"
        let text = liveLogs.map { entry in
            "[\(formatter.string(from: entry.timestamp))] [\(entry.level.rawValue.uppercased())] \(entry.message)"
        }.joined(separator: "\n")
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }
}
