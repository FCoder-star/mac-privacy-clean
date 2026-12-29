import PrivacyCleanerCore
import SwiftUI

struct ContentView: View {
    @ObservedObject var viewModel: CleanerViewModel

    var body: some View {
        VStack(spacing: 0) {
            headerView
            Divider()
            mainContent
            Divider()
            footerBar
        }
        .background(Color(nsColor: .windowBackgroundColor))
        .onAppear {
            if viewModel.reports.isEmpty && !viewModel.isScanning {
                viewModel.initialLoad()
            }
        }
        .sheet(isPresented: $viewModel.showConfirmSheet) {
            ConfirmCleanSheet(viewModel: viewModel)
        }
        .sheet(isPresented: $viewModel.showExecutionSheet) {
            ExecutionSheetView(viewModel: viewModel)
        }
    }

    private var headerView: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .center, spacing: 12) {
                Image(systemName: "shield.lefthalf.filled")
                    .font(.system(size: 28, weight: .semibold))
                    .foregroundStyle(.blue)

                VStack(alignment: .leading, spacing: 2) {
                    Text("macOS 本地隐私数据清理")
                        .font(.title2.weight(.semibold))
                    Text("仅清理所列当前用户 ~/Library 路径；不删除云端数据、钥匙串或应用本体。")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }

                Spacer()

                Button {
                    viewModel.refreshScan()
                } label: {
                    Label(viewModel.isScanning ? "扫描中…" : "重新扫描", systemImage: "arrow.clockwise")
                }
                .disabled(viewModel.isScanning || viewModel.isCleaning)
            }

            permissionBanner
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 14)
        .background(Color(nsColor: .controlBackgroundColor))
    }

    @ViewBuilder
    private var permissionBanner: some View {
        switch viewModel.fdaStatus {
        case .granted:
            HStack(spacing: 8) {
                Image(systemName: "checkmark.shield.fill")
                    .foregroundStyle(.green)
                Text("已获得“完全磁盘访问权限”，可访问微信容器等受保护目录。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer()
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(Color.green.opacity(0.08))
            .clipShape(RoundedRectangle(cornerRadius: 8))

        case .denied, .unknown:
            HStack(spacing: 10) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .foregroundStyle(.orange)
                VStack(alignment: .leading, spacing: 2) {
                    Text(
                        viewModel.fdaStatus == .denied
                            ? "尚未授予“完全磁盘访问权限”"
                            : "无法确认“完全磁盘访问权限”状态"
                    )
                    .font(.caption.weight(.semibold))
                    Text("清理微信容器（Containers / Group Containers）时可能出现 Operation not permitted。授权后需重启本应用生效。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button("前往设置") {
                    viewModel.openFullDiskAccessSettings()
                }
                .controlSize(.small)
                Button("重新检测") {
                    viewModel.refreshFullDiskAccessStatus()
                }
                .controlSize(.small)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(Color.orange.opacity(0.10))
            .overlay(
                RoundedRectangle(cornerRadius: 8)
                    .stroke(Color.orange.opacity(0.35), lineWidth: 1)
            )
            .clipShape(RoundedRectangle(cornerRadius: 8))
        }
    }

    @ViewBuilder
    private var mainContent: some View {
        if let errorText = viewModel.runtimeError {
            VStack(spacing: 12) {
                Image(systemName: "xmark.octagon.fill")
                    .font(.system(size: 36))
                    .foregroundStyle(.red)
                Text("运行环境检查未通过")
                    .font(.headline)
                Text(errorText)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                Button("重试") {
                    viewModel.refreshScan()
                }
                .buttonStyle(.borderedProminent)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .padding(32)
        } else if viewModel.reports.isEmpty && viewModel.isScanning {
            VStack(spacing: 12) {
                ProgressView()
                    .controlSize(.large)
                Text("正在安全扫描本地路径与体积（预览模式，不退出应用、不删除文件）…")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            ScrollView {
                VStack(spacing: 12) {
                    ForEach(viewModel.reports) { report in
                        AppCardView(
                            report: report,
                            isSelected: viewModel.selectedAppIDs.contains(report.id),
                            chromeBookmarkMode: viewModel.chromeBookmarkMode,
                            onToggleSelect: { viewModel.toggleSelection(for: report.id) },
                            onChangeChromeBookmarkMode: { viewModel.setChromeBookmarkMode($0) }
                        )
                    }

                    safetyFootnote
                }
                .padding(20)
            }
        }
    }

    private var safetyFootnote: some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: "info.circle")
                .foregroundStyle(.secondary)
                .padding(.top, 1)
            Text("删除不会进入废纸篓且无法撤销，也不会自动备份数据。清理时将优雅请求目标应用退出（不强制杀进程），并自动清除 cfprefsd 偏好缓存。这不是磁盘安全擦除，云端同步可能恢复部分数据。")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .padding(.horizontal, 4)
        .padding(.top, 4)
    }

    private var footerBar: some View {
        HStack(spacing: 12) {
            if let summary = viewModel.lastSummary {
                Button {
                    viewModel.showExecutionSheet = true
                } label: {
                    Label(
                        "上次结果：已清理 \(summary.cleanedApps) 个，失败 \(summary.totalFailedItems) 项",
                        systemImage: summary.totalFailedItems == 0 ? "checkmark.circle.fill" : "exclamationmark.circle.fill"
                    )
                    .font(.caption)
                }
                .buttonStyle(.link)
            } else {
                Text("预览模式：勾选要清理的应用后点击右侧按钮")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Spacer()

            if !viewModel.selectedReports.isEmpty {
                Text("已选 \(viewModel.selectedReports.count) 个应用 · 约 \(ByteSizeFormatter.string(from: viewModel.selectedTotalBytes))")
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(.primary)
            }

            Button {
                viewModel.startDryRun()
            } label: {
                Label("模拟清理（不删除）", systemImage: "eye")
                    .padding(.horizontal, 6)
            }
            .buttonStyle(.bordered)
            .disabled(!viewModel.canStartClean)

            Button(role: .destructive) {
                viewModel.requestCleanConfirmation()
            } label: {
                Label("清理所选应用…", systemImage: "trash.fill")
                    .padding(.horizontal, 6)
            }
            .buttonStyle(.borderedProminent)
            .tint(.red)
            .disabled(!viewModel.canStartClean)
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 12)
        .background(Color(nsColor: .controlBackgroundColor))
    }
}
