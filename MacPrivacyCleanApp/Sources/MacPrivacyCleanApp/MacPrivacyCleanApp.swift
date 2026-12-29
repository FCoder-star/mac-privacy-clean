import AppKit
import SwiftUI

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        // Ensure standard Dock icon & window focus when launched via `swift run` or `.app`.
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        true
    }
}

@main
struct MacPrivacyCleanApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @StateObject private var viewModel = CleanerViewModel()

    var body: some Scene {
        WindowGroup("macOS 本地隐私数据清理") {
            ContentView(viewModel: viewModel)
                .frame(minWidth: 720, minHeight: 560)
        }
        .defaultSize(width: 800, height: 680)
        .windowResizability(.contentMinSize)
        .commands {
            CommandGroup(replacing: .newItem) {}
            CommandMenu("操作") {
                Button("重新扫描") {
                    viewModel.refreshScan()
                }
                .keyboardShortcut("r", modifiers: [.command])
                .disabled(viewModel.isScanning || viewModel.isCleaning)

                Divider()

                Button("打开“完全磁盘访问权限”设置") {
                    viewModel.openFullDiskAccessSettings()
                }
            }
        }
    }
}
