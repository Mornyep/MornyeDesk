import Foundation

// 书写样本的纯逻辑：什么时候算“写完一段”、规则脱敏、残留检查、场合分类。
// 原文只在内存里经过这里；写盘的只有脱敏后的结果（见 App/StyleCollector.swift）。

/// 跟着一个输入框的内容变化，判断你什么时候“发出去/写完”了一段。
/// - 同一个框里内容突然清空或大幅变短 → 刚才那段算发出去了。
/// - 换到别的框 → 刚才那个框里的内容算写完了。
struct TypingTracker: Equatable, Sendable {
    static let minLength = 4
    static let maxLength = 2000

    private(set) var element: Int?
    private(set) var value: String = ""
    /// 最近交出去的几段：同一份笔记反复进出时不重复记。
    private(set) var recent: [String] = []

    /// 每秒喂一次当前输入框（没有输入框时 element 为 nil）。返回这次“写完”的一段，没有就 nil。
    mutating func step(element newElement: Int?, value newValue: String?) -> String? {
        let current = newValue ?? ""
        var committed: String?
        if newElement != element {
            committed = take(value)
        } else if !value.isEmpty, current.count < value.count / 2, !value.hasPrefix(current) || current.isEmpty {
            committed = take(value)
        }
        element = newElement
        value = current.count > Self.maxLength ? "" : current
        return committed
    }

    private mutating func take(_ text: String) -> String? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count >= Self.minLength, trimmed.count <= Self.maxLength,
              !recent.contains(where: { trimmed.hasPrefix($0) || $0.hasPrefix(trimmed) }) else { return nil }
        recent = Array((recent + [trimmed]).suffix(20))
        return trimmed
    }
}

/// 第一层脱敏：规则硬删。结果里用【】占位。
enum StyleRedactor {
    private static let rules: [(pattern: String, replacement: String)] = [
        (#"[A-Za-z0-9._%+\-]+@[A-Za-z0-9.\-]+\.[A-Za-z]{2,}"#, "【邮箱】"),
        (#"(?i)\b(?:https?://|www\.)\S+"#, "【网址】"),
        (#"(?i)\b[a-z0-9][a-z0-9\-]*(?:\.[a-z0-9\-]+)*\.(?:com|net|org|io|dev|app|jp|cn|co|me|ai|edu|gov|info|xyz|tv)\b(?:/\S*)?"#, "【网址】"),
        (#"(?<![A-Za-z0-9])@[A-Za-z0-9_\.]{2,}"#, "【账号】"),
        (#"(?i)\b(?:sk|pk|ghp|gho|xox[abp]|AKIA)[-_A-Za-z0-9]{8,}"#, "【密钥】"),
        (#"[A-Za-z0-9+/=_\-]{32,}"#, "【长串】"),
        (#"\+?\d[\d\- ]{6,}\d"#, "【号码】"),
        (#"\d{4,}"#, "【数字】"),
        (#"〒\s*【数字】|〒\s*\d{3}-?\d{4}"#, "【邮编】"),
    ]

    static func scrub(_ text: String) -> String {
        var result = text
        for rule in rules {
            result = result.replacingOccurrences(of: rule.pattern, with: rule.replacement, options: .regularExpression)
        }
        return result
    }

    /// 最后一道检查：还有这些痕迹就整条丢掉。
    static func looksSensitive(_ text: String) -> Bool {
        let patterns = [
            #"\d{4,}"#, #"[A-Za-z0-9._%+\-]+@[A-Za-z0-9.\-]+\.[A-Za-z]{2,}"#, #"(?i)https?://"#,
            #"(?i)password|passwd|密码|パスワード|暗証"#, #"[A-Za-z0-9+/=_\-]{32,}"#,
            #"(?i)\b[a-z0-9\-]+\.(?:com|net|org|io|dev|app|jp|cn|co|me|ai)\b"#,
        ]
        return patterns.contains { text.range(of: $0, options: .regularExpression) != nil }
    }

    /// 把模型指出的片段换成占位符：只换原文里真有的、至少 2 个字的片段，长的先换。
    static func replace(in text: String, spans groups: [([String], String)]) -> String {
        var pairs: [(String, String)] = []
        for (spans, tag) in groups {
            for span in spans {
                let trimmed = span.trimmingCharacters(in: .whitespacesAndNewlines)
                guard trimmed.count >= 2, !trimmed.contains("【"), text.contains(trimmed) else { continue }
                pairs.append((trimmed, tag))
            }
        }
        var result = text
        for (span, tag) in pairs.sorted(by: { $0.0.count > $1.0.count }) {
            result = result.replacingOccurrences(of: span, with: tag)
        }
        return result
    }

    /// 模型改写后要和原文差不多长，太短说明它改写或删掉了内容，不可信。
    static func plausible(original: String, redacted: String) -> Bool {
        let a = original.count, b = redacted.count
        guard a > 0, b > 0 else { return false }
        return Double(b) >= Double(a) * 0.6 && Double(b) <= Double(a) * 1.8
    }
}

/// 样本的场合，按在哪个 app 里写的来分。
enum StyleScene: String, Sendable, CaseIterable {
    case chat = "聊天"
    case mail = "邮件"
    case ai = "给 AI"
    case note = "笔记"
    case other = "其他"

    static func of(bundleID: String?) -> StyleScene {
        guard let id = bundleID else { return .other }
        if PrivacyFilter.titleHiddenBundles.contains(id), !["com.apple.mail", "com.microsoft.Outlook"].contains(id) { return .chat }
        if ["com.apple.mail", "com.microsoft.Outlook"].contains(id) { return .mail }
        if ["com.anthropic.claudefordesktop", "com.openai.chat", "com.openai.codex"].contains(id) { return .ai }
        if ["com.apple.Notes", "md.obsidian", "com.apple.TextEdit", "com.apple.iWork.Pages", "com.apple.journal"].contains(id) { return .note }
        return .other
    }

    /// 不采集的 app：
    /// - 终端和代码编辑器：读到的是整屏或整份代码，不是你写的话；
    /// - 笔记和文档：输入框就是整篇文档（含粘贴进来的别人的文字），第一版先不采；
    /// - 启动器：输进去的是搜索词。
    static let skippedBundles: Set<String> = [
        "com.apple.Notes", "md.obsidian", "com.apple.TextEdit", "com.apple.iWork.Pages", "com.apple.journal",
        "com.microsoft.Word", "com.apple.Spotlight", "com.raycast.macos", "com.runningwithcrayons.Alfred",
        "com.apple.Terminal", "com.googlecode.iterm2", "com.mitchellh.ghostty", "dev.warp.Warp-Stable",
        "com.apple.dt.Xcode", "com.microsoft.VSCode", "com.todesktop.230313mzl4w4u92", "dev.zed.Zed",
        "com.jetbrains.intellij", "com.sublimetext.4",
    ]

    static func shouldCollect(bundleID: String?) -> Bool {
        guard let id = bundleID else { return false }
        if PrivacyFilter.blockedBundles.contains(id) || skippedBundles.contains(id) { return false }
        return id != Bundle.main.bundleIdentifier
    }
}

/// 一条样本写到文件里的样子：`- [聊天·zh] 文字`，换行压成空格。
enum StyleSampleFormat {
    static func line(scene: StyleScene, language: String, text: String) -> String {
        let flat = text.replacingOccurrences(of: "\r\n", with: "\n")
            .split(separator: "\n", omittingEmptySubsequences: true).joined(separator: " ⏎ ")
        return "- [\(scene.rawValue)·\(language)] \(flat)\n"
    }

    static let header = """
    # 书写样本（已脱敏）

    Mornye Desk 自动记录、本地脱敏后的书写片段，用来让 Claude 学你的写法。
    原文没有存；人名、地点等被换成【】占位。不想用的行直接删掉即可。


    """
}
