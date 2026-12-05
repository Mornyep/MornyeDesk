import AppKit
import ApplicationServices

/// 用“辅助功能”权限读三样东西：最前面窗口的标题、当前输入框里的文字、选中的文字。
/// 只读不写，不模拟按键，不点任何东西。密码框一律不读。
enum AccessibilityReader {
    /// 一次读取的结果（都是普通值，可以跨线程传）。
    struct FocusedField: Sendable {
        var element: Int
        var value: String?
        var isSecure: Bool
    }

    static var isTrusted: Bool { AXIsProcessTrusted() }

    /// 弹出系统的授权提示（只在你在菜单里打开功能时调用）。
    static func requestTrust() {
        // kAXTrustedCheckOptionPrompt 的值就是这个字符串（直接引用那个全局变量过不了 Swift 6 的并发检查）。
        let key = "AXTrustedCheckOptionPrompt"
        _ = AXIsProcessTrustedWithOptions([key: true] as CFDictionary)
    }

    static func openSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }
    }

    /// 最前面的 app 和它的窗口标题。
    static func frontWindow() async -> WindowSnapshot? {
        guard isTrusted, let app = NSWorkspace.shared.frontmostApplication else { return nil }
        let pid = app.processIdentifier
        let name = app.localizedName ?? app.bundleIdentifier ?? "未知 app"
        let bundleID = app.bundleIdentifier
        let title: String? = await Task.detached(priority: .utility) {
            let element = AXUIElementCreateApplication(pid)
            AXUIElementSetMessagingTimeout(element, 0.5)
            guard let window = copy(element, kAXFocusedWindowAttribute) else { return nil }
            return copy(window as! AXUIElement, kAXTitleAttribute) as? String
        }.value
        return WindowSnapshot(appName: name, bundleID: bundleID, title: title)
    }

    /// Electron 应用（如 Claude 桌面版）和 Chrome 类浏览器默认不对外开放网页里的输入框，
    /// 要辅助工具先“打招呼”才会开放。这一步只打开可读取，不改任何内容。每个进程只做一次。
    @MainActor private static var greeted: Set<pid_t> = []
    private static let chromiumBrowsers: Set<String> = [
        "com.google.Chrome", "com.brave.Browser", "com.microsoft.edgemac", "company.thebrowser.Browser",
    ]

    @MainActor static func greetIfNeeded(_ app: NSRunningApplication) {
        let pid = app.processIdentifier
        guard !greeted.contains(pid), let url = app.bundleURL else { return }
        greeted.insert(pid)
        let element = AXUIElementCreateApplication(pid)
        let electron = url.appendingPathComponent("Contents/Frameworks/Electron Framework.framework")
        if FileManager.default.fileExists(atPath: electron.path) {
            AXUIElementSetAttributeValue(element, "AXManualAccessibility" as CFString, kCFBooleanTrue)
        } else if let id = app.bundleIdentifier, chromiumBrowsers.contains(id) {
            AXUIElementSetAttributeValue(element, "AXEnhancedUserInterface" as CFString, kCFBooleanTrue)
        }
    }

    /// 当前获得焦点的输入框。不是文本框时返回 nil；密码框只报“是密码框”，不读内容。
    static func focusedField(pid: pid_t) async -> FocusedField? {
        await Task.detached(priority: .utility) { () -> FocusedField? in
            let app = AXUIElementCreateApplication(pid)
            AXUIElementSetMessagingTimeout(app, 0.25)
            guard let any = copy(app, kAXFocusedUIElementAttribute) else { return nil }
            let element = any as! AXUIElement
            let role = copy(element, kAXRoleAttribute) as? String
            let subrole = copy(element, kAXSubroleAttribute) as? String
            let id = Int(CFHash(element))
            if subrole == (kAXSecureTextFieldSubrole as String) || role == "AXSecureTextField" {
                return FocusedField(element: id, value: nil, isSecure: true)
            }
            guard let role, [kAXTextFieldRole as String, kAXTextAreaRole as String, kAXComboBoxRole as String].contains(role) else {
                return nil
            }
            // 搜索框、浏览器地址栏（在工具栏里）输进去的是搜索词和网址，不是你写的话。
            if subrole == (kAXSearchFieldSubrole as String) || isInToolbar(element) { return nil }
            return FocusedField(element: id, value: copy(element, kAXValueAttribute) as? String, isSecure: false)
        }.value
    }

    /// 最前面 app 里选中的文字（你点“帮我看看”时读一次）。
    static func selectedText() async -> String? {
        guard isTrusted, let pid = NSWorkspace.shared.frontmostApplication?.processIdentifier else { return nil }
        return await Task.detached(priority: .userInitiated) { () -> String? in
            let app = AXUIElementCreateApplication(pid)
            AXUIElementSetMessagingTimeout(app, 0.5)
            guard let any = copy(app, kAXFocusedUIElementAttribute) else { return nil }
            let element = any as! AXUIElement
            if (copy(element, kAXSubroleAttribute) as? String) == (kAXSecureTextFieldSubrole as String) { return nil }
            let text = copy(element, kAXSelectedTextAttribute) as? String
            return text.flatMap { $0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : String($0.prefix(3000)) }
        }.value
    }

    /// 往上找几层，看是不是在工具栏里（浏览器地址栏就在这里）。
    private nonisolated static func isInToolbar(_ element: AXUIElement) -> Bool {
        var current = element
        for _ in 0..<6 {
            guard let parent = copy(current, kAXParentAttribute) else { return false }
            current = parent as! AXUIElement
            let role = copy(current, kAXRoleAttribute) as? String
            if role == (kAXToolbarRole as String) { return true }
            if role == (kAXWindowRole as String) || role == "AXWebArea" { return false }
        }
        return false
    }

    /// 最前面的窗口是不是全屏（演示、看视频时不打扰）。
    static func frontWindowIsFullScreen() async -> Bool {
        guard isTrusted, let pid = NSWorkspace.shared.frontmostApplication?.processIdentifier else { return false }
        return await Task.detached(priority: .utility) { () -> Bool in
            let app = AXUIElementCreateApplication(pid)
            AXUIElementSetMessagingTimeout(app, 0.5)
            guard let window = copy(app, kAXFocusedWindowAttribute) else { return false }
            return (copy(window as! AXUIElement, "AXFullScreen") as? Bool) ?? false
        }.value
    }

    private nonisolated static func copy(_ element: AXUIElement, _ attribute: String) -> CFTypeRef? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attribute as CFString, &value) == .success else { return nil }
        return value
    }
}
