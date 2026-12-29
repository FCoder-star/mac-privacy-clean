import AppKit
import PrivacyCleanerCore
import SwiftUI

struct AppCardView: View {
    let report: AppScanReport
    let isSelected: Bool
    let chromeBookmarkMode: ChromeBookmarkMode
    let onToggleSelect: () -> Void
    let onChangeChromeBookmarkMode: (ChromeBookmarkMode) -> Void

    @State private var isExpanded: Bool = false

    private var canSelect: Bool {
        report.hasData && !report.hasValidationFailure
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 12) {
                Toggle(isOn: Binding(
                    get: { isSelected && canSelect },
                    set: { _ in
                        if canSelect { onToggleSelect() }
                    }
                )) {
                    EmptyView()
                }
                .toggleStyle(.checkbox)
                .disabled(!canSelect)
                .padding(.top, 6)

                appIconView

                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 8) {
                        Text(report.rule.displayName)
                            .font(.headline)

                        statusPill

                        Spacer()

                        Text(report.hasData ? ByteSizeFormatter.string(from: report.totalSizeBytes) : "无本地数据")
                            .font(.system(.subheadline, design: .rounded).weight(.semibold))
                            .foregroundStyle(report.hasData ? .primary : .secondary)
                    }

                    Text("将清理：\(report.rule.impactSummary)")
                        .font(.caption)
                        .foregroundStyle(.secondary)

                    if let warning = report.rule.warningNote {
                        Label(warning, systemImage: "exclamationmark.triangle")
                            .font(.caption)
                            .foregroundStyle(.orange)
                            .padding(.top, 2)
                    }

                    if let validationError = report.validationError {
                        Label(validationError, systemImage: "hand.raised.fill")
                            .font(.caption)
                            .foregroundStyle(.red)
                            .padding(.top, 2)
                    }
                }
            }

            if report.rule.supportsChromeBookmarkPreservation && report.hasData {
                chromeBookmarkSection
            }

            DisclosureGroup(isExpanded: $isExpanded) {
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(report.items) { item in
                        pathRow(item)
                    }

                    if let plan = report.chromeBookmarkPlan, chromeBookmarkMode == .keep {
                        Divider()
                            .padding(.vertical, 4)
                        chromePlanDetailView(plan)
                    }
                }
                .padding(.top, 6)
            } label: {
                Text("查看扫描路径明细（检测到 \(report.existingCount) / \(report.items.count) 项）")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.secondary)
            }
        }
        .padding(14)
        .background(Color(nsColor: .controlBackgroundColor))
        .overlay(
            RoundedRectangle(cornerRadius: 10)
                .stroke(
                    isSelected && canSelect
                        ? Color.accentColor.opacity(0.6)
                        : Color.secondary.opacity(0.2),
                    lineWidth: isSelected && canSelect ? 1.5 : 1
                )
        )
        .clipShape(RoundedRectangle(cornerRadius: 10))
    }

    @ViewBuilder
    private var appIconView: some View {
        if let nsImage = MacOSSettingsOpener.applicationIcon(bundleID: report.rule.bundleID) {
            Image(nsImage: nsImage)
                .resizable()
                .aspectRatio(contentMode: .fit)
                .frame(width: 36, height: 36)
        } else {
            Image(systemName: report.rule.fallbackSymbolName)
                .font(.system(size: 22))
                .foregroundStyle(.secondary)
                .frame(width: 36, height: 36)
                .background(Color.secondary.opacity(0.12))
                .clipShape(RoundedRectangle(cornerRadius: 8))
        }
    }

    private var statusPill: some View {
        HStack(spacing: 4) {
            Circle()
                .fill(report.isRunning ? Color.orange : Color.secondary.opacity(0.5))
                .frame(width: 7, height: 7)
            Text(report.isRunning ? "运行中（\(report.runningProcesses.count) 个进程）" : "未运行")
                .font(.caption2.weight(.medium))
                .foregroundStyle(report.isRunning ? .orange : .secondary)
        }
        .padding(.horizontal, 7)
        .padding(.vertical, 2)
        .background((report.isRunning ? Color.orange : Color.secondary).opacity(0.12))
        .clipShape(Capsule())
    }

    private var chromeBookmarkSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("Chrome 书签策略：")
                    .font(.caption.weight(.semibold))
                Picker("", selection: Binding(
                    get: { chromeBookmarkMode },
                    set: { onChangeChromeBookmarkMode($0) }
                )) {
                    ForEach(ChromeBookmarkMode.allCases) { mode in
                        Text(mode.title).tag(mode)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(maxWidth: 260)
                Spacer()
            }

            if chromeBookmarkMode == .keep, let plan = report.chromeBookmarkPlan {
                if plan.keptLocalState {
                    Label(
                        "检测到多个 Chrome 配置，将保留 Local State 索引（注意：含 Google 账号邮箱/姓名等元数据）与 \(plan.keptItems.filter { !$0.isLocalState }.count) 个书签文件。",
                        systemImage: "bookmark.fill"
                    )
                    .font(.caption)
                    .foregroundStyle(.orange)
                } else if plan.removedLocalState {
                    Label(
                        "仅检测到 Default 单配置，将保留 \(plan.keptItems.count) 个书签文件，并一并清理 Local State 以减少账号元数据残留。",
                        systemImage: "bookmark.fill"
                    )
                    .font(.caption)
                    .foregroundStyle(.blue)
                } else {
                    Label(
                        "保留模式：待清理 Chrome 目录内 \(plan.chromeRootPlannedCount) 个非书签子项（保留 \(plan.keptItems.count) 项）。",
                        systemImage: "bookmark.fill"
                    )
                    .font(.caption)
                    .foregroundStyle(.blue)
                }
            } else if chromeBookmarkMode == .delete {
                Label("注意：当前选择会连同全部本地 Chrome 书签与 Local State 一并永久删除。", systemImage: "exclamationmark.triangle")
                    .font(.caption)
                    .foregroundStyle(.red)
            }
        }
        .padding(10)
        .background(Color.secondary.opacity(0.06))
        .clipShape(RoundedRectangle(cornerRadius: 8))
    }

    private func chromePlanDetailView(_ plan: ChromeBookmarkPlan) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("Chrome 保留清单（将清理 Chrome 目录内 \(plan.chromeRootPlannedCount) 个非书签子项）：")
                .font(.caption.weight(.semibold))
            if plan.keptItems.isEmpty {
                Text("未检测到书签文件，将按保留模式清理其他子项。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else {
                ForEach(plan.keptItems) { item in
                    HStack(spacing: 6) {
                        Text("保留")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(.blue)
                            .padding(.horizontal, 5)
                            .padding(.vertical, 1)
                            .background(Color.blue.opacity(0.12))
                            .clipShape(RoundedRectangle(cornerRadius: 4))
                        Text(item.path)
                            .font(.system(.caption, design: .monospaced))
                            .lineLimit(1)
                            .truncationMode(.middle)
                            .textSelection(.enabled)
                        if item.isLocalState {
                            Text("（多配置索引）")
                                .font(.caption2)
                                .foregroundStyle(.orange)
                        }
                    }
                }
            }
        }
    }

    private func pathRow(_ item: ScannedPathItem) -> some View {
        HStack(spacing: 8) {
            switch item.status {
            case .exists(let bytes):
                Text("存在")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.green)
                    .padding(.horizontal, 5)
                    .padding(.vertical, 1)
                    .background(Color.green.opacity(0.12))
                    .clipShape(RoundedRectangle(cornerRadius: 4))
                Text(item.path)
                    .font(.system(.caption, design: .monospaced))
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .textSelection(.enabled)
                Spacer()
                Text(ByteSizeFormatter.string(from: bytes))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Button {
                    MacOSSettingsOpener.revealInFinder(path: item.path)
                } label: {
                    Image(systemName: "magnifyingglass")
                }
                .buttonStyle(.borderless)
                .help("在 Finder 中显示")

            case .missing:
                Text("未找到")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 5)
                    .padding(.vertical, 1)
                    .background(Color.secondary.opacity(0.10))
                    .clipShape(RoundedRectangle(cornerRadius: 4))
                Text(item.path)
                    .font(.system(.caption, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Spacer()

            case .validationFailed(let reason):
                Text("拦截")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.red)
                    .padding(.horizontal, 5)
                    .padding(.vertical, 1)
                    .background(Color.red.opacity(0.12))
                    .clipShape(RoundedRectangle(cornerRadius: 4))
                VStack(alignment: .leading, spacing: 1) {
                    Text(item.path)
                        .font(.system(.caption, design: .monospaced))
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Text(reason)
                        .font(.caption2)
                        .foregroundStyle(.red)
                }
                Spacer()
            }
        }
    }
}
