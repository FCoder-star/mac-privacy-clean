# MacPrivacyCleanApp（原生 SwiftUI macOS 应用）

基于仓库根目录的 `clean-all-privacy.sh` 重写为原生 macOS SwiftUI 应用（面向自用，不开启 App Sandbox，无需 Apple 付费开发者账号）。

## 环境要求

- macOS 13.0 (Ventura) 或更高版本
- Xcode 15+ 或仅安装 Apple Command Line Tools（`xcode-select --install`）

## 快速打包并安装（推荐）

在你的 Mac 终端中拉取仓库后执行：

```bash
git clone https://github.com/FCoder-star/mac-privacy-clean.git
cd mac-privacy-clean

# 1. 运行测试并打包成 MacPrivacyCleanApp/dist/MacPrivacyClean.app
./MacPrivacyCleanApp/scripts/build-app.sh

# 2. 直接安装到 /Applications/MacPrivacyClean.app
./MacPrivacyCleanApp/scripts/build-app.sh --install
```

安装后即可像普通 macOS 应用一样在“应用程序”或聚焦搜索（Spotlight）中打开 **隐私清理工具（MacPrivacyClean）**。

## 使用 Xcode 运行或调试

也可以直接用 Xcode 打开 Swift Package（无需 `.xcodeproj`）：

```bash
open MacPrivacyCleanApp/Package.swift
```

在顶部 Scheme 选择 `MacPrivacyCleanApp` 和 `My Mac`，点击 Run（`⌘R`）即可启动；运行 `⌘U` 可执行核心安全引擎单元测试。

## 权限配置（首次清理微信必看）

由于本应用直接清理 `~/Library/Containers/com.tencent.xinWeChat` 等受 macOS TCC 保护的容器目录：

1. 打开 App 后，若顶部出现橙色提示条，点击 **前往设置**（会直接跳转到「系统设置 → 隐私与安全性 → 完全磁盘访问权限」）。
2. 点击 `+` 添加 `/Applications/MacPrivacyClean.app` 并打开开关。
3. **完全退出并重新打开** 本应用，顶部提示条会变为绿色「已获得完全磁盘访问权限」。

> **自用进阶小技巧（保持每次重新编译后无需重新授权）：**
> 默认构建脚本使用 Ad-hoc 签名（`-`），每次重新打包后二进制签名哈希会变化，macOS 可能会要求重新勾选一次“完全磁盘访问权限”。
> 如果你准备经常二次开发，可以在「钥匙串访问 → 证书助理 → 创建证书」里建一个本机“代码签名”自签名证书（例如命名为 `MacPrivacyClean Local`），之后构建时传入：
> ```bash
> SIGN_IDENTITY="MacPrivacyClean Local" ./MacPrivacyCleanApp/scripts/build-app.sh --install
> ```
> 这样即使重新编译替换，系统也会记住已授予的权限。

## 架构说明

```text
MacPrivacyCleanApp/
├── Package.swift                             # Swift 5.9+, macOS 13+
├── Sources/
│   ├── PrivacyCleanerCore/                   # 核心清理引擎（零 UI 依赖，完整单测覆盖）
│   │   ├── Models.swift                      # 扫描报告、Chrome 书签计划、执行日志与统计模型
│   │   ├── BuiltinRules.swift                # 微信 / Chrome / Firefox 规则（可在此扩展更多应用）
│   │   ├── PathValidator.swift               # ~/Library 边界、白名单与 lstat 逐级防符号链接校验
│   │   ├── ChromeBookmarkPlanner.swift       # Chrome 书签保留与 Local State 单/多配置差异化策略
│   │   ├── SystemAdapters.swift              # NSRunningApplication 优雅退出、pgrep、du、cfprefsd、FDA 检测
│   │   └── PrivacyCleanerEngine.swift        # 预览扫描（Dry-Run）与安全清理编排（含退出后二次重扫）
│   └── MacPrivacyCleanApp/                   # 原生 SwiftUI 界面层
│       ├── MacPrivacyCleanApp.swift          # 应用入口与菜单快捷键（⌘R 重新扫描）
│       ├── CleanerViewModel.swift            # 异步扫描、选择状态与实时日志流
│       ├── ContentView.swift                 # 主窗口（权限引导条 + 应用卡片列表 + 底部操作栏）
│       ├── AppCardView.swift                 # 应用图标、运行状态、体积、Chrome 书签开关与路径明细
│       └── ExecutionSheetView.swift          # 不可恢复二次确认弹窗 + 实时日志与结果统计
├── Tests/
│   └── PrivacyCleanerCoreTests/              # 核心路径保护、软链拦截、书签保留、未退出保护单测
└── scripts/
    └── build-app.sh                          # 一键测试、Release 编译、生成图标并封装 .app
```

## 后续扩展更多应用

只需要在 `Sources/PrivacyCleanerCore/Models.swift` 的 `CleanableAppID` 中增加枚举项，并在 `Sources/PrivacyCleanerCore/BuiltinRules.swift` 中添加对应的 `AppCleanRule`（Bundle ID、进程名模式、`~/Library/` 相对路径列表），UI 和安全校验引擎会自动生效。

## 模拟清理（Dry-Run）

底部栏的“模拟清理（不删除）”会走完整流程（路径校验、Chrome 书签保留计划），但不会退出应用、不会删除任何文件、不会清 cfprefsd 缓存，只在日志里列出“[模拟] 将删除：路径”。确认无误后再点红色“清理所选应用…”。
