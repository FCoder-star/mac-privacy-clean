import PrivacyCleanerCore
import SwiftUI

struct ConfirmCleanSheet: View {
    @ObservedObject var viewModel: CleanerViewModel

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 12) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.system(size: 30))
                    .foregroundStyle(.red)
                VStack(alignment: .leading, spacing: 2) {
                    Text("确认永久清理所选本地数据？")
                        .font(.title3.weight(.semibold))
                    Text("文件将直接永久删除，不会进入废纸篓，也无法撤销。")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
            }

            Divider()

            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    ForEach(viewModel.selectedReports) { report in
                        VStack(alignment: .leading, spacing: 4) {
                            HStack {
                                Text(report.rule.displayName)
                                    .font(.headline)
                                Spacer()
                                Text(ByteSizeFormatter.string(from: report.totalSizeBytes))
                                    .font(.subheadline.weight(.medium))
                                    .foregroundStyle(.secondary)
                            }

                            if report.id == .chrome {
                                Text(
                                    viewModel.chromeBookmarkMode == .keep
                                        ? "书签选项：保留书签，清理其他本地数据。"
                                        : "书签选项：连同全部 Chrome 书签一并永久删除。"
                                )
                                .font(.caption)
                                .foregroundStyle(viewModel.chromeBookmarkMode == .keep ? .blue : .red)
                            } else if report.id == .firefox {
                                Text("注意：会连同全部 Firefox 本地书签一起永久删除。")
                                    .font(.caption)
                                    .foregroundStyle(.red)
                            }

                            if report.isRunning {
                                Text("将先请求 \(report.rule.displayName) 优雅退出；请留意应用内的保存提示。")
                                    .font(.caption)
                                    .foregroundStyle(.orange)
                            }
                        }
                        .padding(10)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(Color.secondary.opacity(0.08))
                        .clipShape(RoundedRectangle(cornerRadius: 8))
                    }
                }
            }
            .frame(maxHeight: 240)

            HStack {
                Text("共 \(viewModel.selectedReports.count) 个应用，预计释放约 \(ByteSizeFormatter.string(from: viewModel.selectedTotalBytes))")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer()
                Button("取消") {
                    viewModel.showConfirmSheet = false
                }
                .keyboardShortcut(.cancelAction)

                Button("永久删除", role: .destructive) {
                    viewModel.startConfirmedClean()
                }
                .buttonStyle(.borderedProminent)
                .tint(.red)
            }
        }
        .padding(20)
        .frame(width: 520)
    }
}

struct ExecutionSheetView: View {
    @ObservedObject var viewModel: CleanerViewModel

    private static let timeFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "HH:mm:ss"
        return f
    }()

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 10) {
                if viewModel.isCleaning {
                    ProgressView()
                        .controlSize(.small)
                    Text(viewModel.isDryRunSession ? "正在模拟清理（不会删除任何文件）…" : "正在执行本地隐私清理…")
                        .font(.title3.weight(.semibold))
                } else if let summary = viewModel.lastSummary {
                    Image(systemName: summary.totalFailedItems == 0 ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                        .font(.title2)
                        .foregroundStyle(summary.totalFailedItems == 0 ? .green : .orange)
                    Text(viewModel.isDryRunSession
                         ? (summary.totalFailedItems == 0 ? "模拟完成（未删除任何文件）" : "模拟结束（含检查失败项）")
                         : (summary.totalFailedItems == 0 ? "清理完成" : "清理结束（含部分失败项）"))
                        .font(.title3.weight(.semibold))
                } else {
                    Text("清理日志")
                        .font(.title3.weight(.semibold))
                }
                Spacer()
            }

            if let summary = viewModel.lastSummary {
                summaryStatsBar(summary)
                if summary.hasAnyPermissionError {
                    HStack(spacing: 8) {
                        Image(systemName: "lock.shield")
                            .foregroundStyle(.orange)
                        Text("检测到权限拦截（Operation not permitted）。请在“系统设置 → 隐私与安全性 → 完全磁盘访问权限”中允许本应用后重启重试。")
                            .font(.caption)
                        Spacer()
                        Button("打开系统设置") {
                            viewModel.openFullDiskAccessSettings()
                        }
                        .controlSize(.small)
                    }
                    .padding(10)
                    .background(Color.orange.opacity(0.12))
                    .clipShape(RoundedRectangle(cornerRadius: 8))
                }
            }

            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 6) {
                        ForEach(viewModel.liveLogs) { entry in
                            HStack(alignment: .top, spacing: 8) {
                                Text(Self.timeFormatter.string(from: entry.timestamp))
                                    .font(.system(.caption2, design: .monospaced))
                                    .foregroundStyle(.secondary)
                                Image(systemName: iconName(for: entry.level))
                                    .font(.caption)
                                    .foregroundStyle(iconColor(for: entry.level))
                                    .frame(width: 14)
                                Text(entry.message)
                                    .font(.system(.caption, design: .monospaced))
                                    .textSelection(.enabled)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                            }
                            .id(entry.id)
                        }
                    }
                    .padding(10)
                }
                .background(Color(nsColor: .textBackgroundColor))
                .overlay(
                    RoundedRectangle(cornerRadius: 8)
                        .stroke(Color.secondary.opacity(0.25), lineWidth: 1)
                )
                .clipShape(RoundedRectangle(cornerRadius: 8))
                .onChange(of: viewModel.liveLogs.count) { _ in
                    if let lastID = viewModel.liveLogs.last?.id {
                        withAnimation(.easeOut(duration: 0.15)) {
                            proxy.scrollTo(lastID, anchor: .bottom)
                        }
                    }
                }
            }
            .frame(minHeight: 260, maxHeight: 340)

            HStack {
                Button("复制日志") {
                    viewModel.copyLogsToPasteboard()
                }
                .disabled(viewModel.liveLogs.isEmpty)

                Spacer()

                Button("关闭") {
                    viewModel.showExecutionSheet = false
                }
                .buttonStyle(.borderedProminent)
                .disabled(viewModel.isCleaning)
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 640)
    }

    private func summaryStatsBar(_ summary: CleanSummary) -> some View {
        HStack(spacing: 16) {
            statBadge(title: "已清理应用", value: "\(summary.cleanedApps)", color: .green)
            statBadge(title: "删除路径", value: "\(summary.totalDeletedItems)", color: .blue)
            statBadge(title: "无数据", value: "\(summary.noDataApps)", color: .secondary)
            statBadge(title: "失败项", value: "\(summary.totalFailedItems)", color: summary.totalFailedItems > 0 ? .red : .secondary)
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.secondary.opacity(0.08))
        .clipShape(RoundedRectangle(cornerRadius: 8))
    }

    private func statBadge(title: String, value: String, color: Color) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
                .font(.caption2)
                .foregroundStyle(.secondary)
            Text(value)
                .font(.headline.monospacedDigit())
                .foregroundStyle(color)
        }
    }

    private func iconName(for level: CleanLogEntry.Level) -> String {
        switch level {
        case .info: return "info.circle"
        case .success: return "checkmark.circle.fill"
        case .warning: return "exclamationmark.triangle.fill"
        case .error: return "xmark.octagon.fill"
        }
    }

    private func iconColor(for level: CleanLogEntry.Level) -> Color {
        switch level {
        case .info: return .secondary
        case .success: return .green
        case .warning: return .orange
        case .error: return .red
        }
    }
}
