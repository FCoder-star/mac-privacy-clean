import Foundation

/// Built-in cleanup rules matching `clean-all-privacy.sh` 1:1.
/// Add new entries here to support additional macOS applications cleanly.
public enum BuiltinRules {
    public static let all: [AppCleanRule] = [
        wechat,
        chrome,
        firefox,
    ]

    public static func rule(for id: CleanableAppID) -> AppCleanRule {
        switch id {
        case .wechat: return wechat
        case .chrome: return chrome
        case .firefox: return firefox
        }
    }

    public static let wechat = AppCleanRule(
        id: .wechat,
        displayName: "微信",
        bundleID: "com.tencent.xinWeChat",
        processPattern: "(WeChat|Weixin|WeChatAppEx|WeChatAppEx Helper.*)",
        impactSummary: "聊天记录、附件、登录状态、网页存储（HTTPStorages / WebKit）、设置、偏好缓存及群组容器",
        warningNote: "清理微信容器目录通常需要授予本应用“完全磁盘访问权限”。聊天记录无法从废纸篓恢复，请先备份。",
        libraryRelativePaths: [
            "Containers/com.tencent.xinWeChat",
            "Application Support/com.tencent.xinWeChat",
            "Caches/com.tencent.xinWeChat",
            "Preferences/com.tencent.xinWeChat.plist",
            "Saved Application State/com.tencent.xinWeChat.savedState",
            "HTTPStorages/com.tencent.xinWeChat",
            "HTTPStorages/com.tencent.xinWeChat.binarycookies",
            "WebKit/com.tencent.xinWeChat",
        ],
        groupContainerSuffix: ".com.tencent.xinWeChat",
        supportsChromeBookmarkPreservation: false,
        fallbackSymbolName: "message.fill"
    )

    public static let chrome = AppCleanRule(
        id: .chrome,
        displayName: "Google Chrome",
        bundleID: "com.google.Chrome",
        processPattern: "Google Chrome( Helper.*)?",
        impactSummary: "已保存密码、扩展、历史、Cookie、缓存、HTTPStorages 及其他本地配置；书签默认保留",
        warningNote: nil,
        libraryRelativePaths: [
            "Application Support/Google/Chrome",
            "Caches/Google/Chrome",
            "Caches/com.google.Chrome",
            "Preferences/com.google.Chrome.plist",
            "Saved Application State/com.google.Chrome.savedState",
            "Application Support/com.google.Chrome",
            "HTTPStorages/com.google.Chrome",
            "HTTPStorages/com.google.Chrome.binarycookies",
        ],
        groupContainerSuffix: nil,
        supportsChromeBookmarkPreservation: true,
        fallbackSymbolName: "globe"
    )

    public static let firefox = AppCleanRule(
        id: .firefox,
        displayName: "Mozilla Firefox",
        bundleID: "org.mozilla.firefox",
        processPattern: "(firefox|Firefox|plugin-container)",
        impactSummary: "所有本地用户配置、全部书签、已保存密码、扩展、历史、Cookie、缓存及偏好缓存",
        warningNote: "注意：Firefox 清理会连同全部本地书签一起永久删除，如需保留请先导出书签。",
        libraryRelativePaths: [
            "Application Support/Firefox",
            "Caches/Mozilla/Firefox",
            "Caches/Firefox",
            "Caches/org.mozilla.firefox",
            "Preferences/org.mozilla.firefox.plist",
            "Saved Application State/org.mozilla.firefox.savedState",
            "HTTPStorages/org.mozilla.firefox",
            "HTTPStorages/org.mozilla.firefox.binarycookies",
        ],
        groupContainerSuffix: nil,
        supportsChromeBookmarkPreservation: false,
        fallbackSymbolName: "flame.fill"
    )
}
