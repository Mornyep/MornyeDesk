import Foundation

// 陪伴观察的纯逻辑：隐私名单、最近 60 分钟的流水账、什么时候值得开口、晚间小结的素材。
// 这里不碰系统接口，方便测试；读窗口、调模型在 App/ObserverService.swift。

/// 某一刻最前面的窗口。
struct WindowSnapshot: Equatable, Sendable {
    var appName: String
    var bundleID: String?
    /// 窗口标题；聊天类 app 一律为 nil。
    var title: String?
}

/// 哪些东西不看、哪些只看 app 名。名单写死，不提供“放宽”的开关。
enum PrivacyFilter {
    /// 完全跳过：密码、钥匙串、系统设置、登录相关。
    static let blockedBundles: Set<String> = [
        "com.apple.keychainaccess", "com.apple.Passwords", "com.apple.systempreferences",
        "com.apple.SecurityAgent", "com.apple.loginwindow", "com.apple.LocalAuthentication.UIAgent",
        "com.1password.1password", "com.agilebits.onepassword7", "com.bitwarden.desktop",
        "com.lastpass.LastPass", "com.dashlane.dashlanephonefinal", "org.keepassxc.keepassxc",
    ]

    /// 只记“在用这个 app”，不读窗口标题（标题里常有人名）。
    static let titleHiddenBundles: Set<String> = [
        "com.tencent.xinWeChat", "jp.naver.line.mac", "com.apple.MobileSMS", "com.tencent.qq",
        "ru.keepcoder.Telegram", "com.hnc.Discord", "net.whatsapp.WhatsApp", "com.tinyspeck.slackmacgap",
        "com.apple.mail", "com.microsoft.Outlook", "com.apple.FaceTime", "us.zoom.xos",
    ]

    /// 标题里出现这些字样就当成无痕窗口，整条跳过。
    static let privateMarkers = ["无痕", "隐私浏览", "隱私瀏覽", "プライベート", "Private Browsing", "Incognito", "InPrivate"]

    static func filter(_ raw: WindowSnapshot) -> WindowSnapshot? {
        if let id = raw.bundleID, blockedBundles.contains(id) { return nil }
        var result = raw
        if let id = raw.bundleID, titleHiddenBundles.contains(id) {
            result.title = nil
            return result
        }
        if let title = raw.title {
            if privateMarkers.contains(where: { title.localizedCaseInsensitiveContains($0) }) { return nil }
            let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
            result.title = trimmed.isEmpty ? nil : String(trimmed.prefix(120))
        }
        return result
    }
}

/// 最近 60 分钟的流水账：同一个窗口连着看就合并成一段。只在内存里。
struct ObservationLog: Equatable, Sendable {
    struct Entry: Equatable, Sendable {
        var window: WindowSnapshot
        var start: Date
        var end: Date
        var duration: TimeInterval { end.timeIntervalSince(start) }
    }

    static let keep: TimeInterval = 60 * 60
    /// 两次观察之间隔得太久（比如合盖、离开），就不算“连着看”。
    static let maxGap: TimeInterval = 5 * 60

    private(set) var entries: [Entry] = []

    mutating func record(_ window: WindowSnapshot, at now: Date) {
        if var last = entries.last, last.window == window, now.timeIntervalSince(last.end) <= Self.maxGap {
            last.end = now
            entries[entries.count - 1] = last
        } else {
            entries.append(Entry(window: window, start: now, end: now))
        }
        entries.removeAll { now.timeIntervalSince($0.end) > Self.keep }
    }

    mutating func clear() { entries.removeAll() }

    /// 当前这个窗口已经连着看了多久。
    var currentDwell: TimeInterval { entries.last?.duration ?? 0 }
    var current: WindowSnapshot? { entries.last?.window }

    /// 从最近一次超过 maxGap 的空档算起，一共连着用了多久电脑。
    func continuousActive(now: Date) -> TimeInterval {
        guard var start = entries.last?.start, let lastEnd = entries.last?.end,
              now.timeIntervalSince(lastEnd) <= Self.maxGap else { return 0 }
        for entry in entries.reversed().dropFirst() {
            if start.timeIntervalSince(entry.end) > Self.maxGap { break }
            start = entry.start
        }
        return now.timeIntervalSince(start)
    }

    /// 给模型看的摘要：最近几段，每段“app · 标题 · 几分钟”。
    func digest(limit: Int = 6) -> [String] {
        entries.suffix(limit).map { entry in
            let minutes = max(1, Int(entry.duration / 60))
            if let title = entry.window.title { return "\(entry.window.appName) · \(title) · \(minutes) 分钟" }
            return "\(entry.window.appName) · \(minutes) 分钟"
        }
    }
}

/// 值得开口的情况。规则先判断，模型只负责把话说得自然、也可以选择不说。
enum ObserverTrigger: Equatable, Sendable {
    /// 同一个窗口停了很久（可能卡住了）。
    case stuck(title: String, minutes: Int)
    /// 专注中却切去看视频、玩游戏。
    case distracted(app: String)
    /// 连着用电脑太久。
    case longStretch(minutes: Int)
    /// 深夜还在用。
    case lateNight(hour: Int)
    /// 离开一阵后回来了。
    case welcomeBack(minutes: Int)

    /// 去重用：同一个 key 30 分钟内只说一次。
    var key: String {
        switch self {
        case let .stuck(title, _): return "stuck:\(title)"
        case let .distracted(app): return "distracted:\(app)"
        case .longStretch: return "long"
        case .lateNight: return "late"
        case .welcomeBack: return "back"
        }
    }

    /// 模型不可用时的备用说法。
    var fallbackLine: String {
        switch self {
        case let .stuck(_, minutes): return "这一页已经看了 \(minutes) 分钟，卡住了吗？"
        case .distracted: return "还在专注时间里哦，先回来把这轮做完？"
        case let .longStretch(minutes): return "已经连着 \(minutes / 60) 小时多了，起来喝口水吧。"
        case .lateNight: return "很晚了，今天先到这里？"
        case .welcomeBack: return "回来啦。"
        }
    }

    /// 适合附“帮我看看”的情况。
    var offersHelp: Bool {
        if case .stuck = self { return true }
        return false
    }
}

/// 浏览器里看视频的网站：标题里出现这些，就当在看视频（专注时会被提醒）。
enum VideoSites {
    static let markers = ["bilibili", "哔哩哔哩", "YouTube", "ニコニコ", "niconico", "Netflix", "爱奇艺", "優酷", "优酷",
                          "腾讯视频", "TVer", "ABEMA", "Twitch", "抖音", "TikTok", "Prime Video", "Disney+"]

    static func matches(_ title: String?) -> Bool {
        guard let title else { return false }
        return markers.contains { title.localizedCaseInsensitiveContains($0) }
    }
}

struct ObserverRules {
    static let interval: TimeInterval = 2 * 60
    static let stuckAfter: TimeInterval = 20 * 60
    static let longStretchAfter: TimeInterval = 90 * 60
    static let repeatGap: TimeInterval = 30 * 60
    /// 离开超过这么久不再观察。
    static let idleLimit: TimeInterval = 5 * 60
    static let welcomeBackAfter: TimeInterval = 15 * 60

    /// 最近说过的 key 和时间。
    var spoken: [String: Date] = [:]

    /// 选出这次最值得说的一件事；没有就 nil。不限一小时几次，但同一件事 30 分钟内不重复。
    mutating func pick(log: ObservationLog, now: Date, hour: Int, focusing: Bool,
                       activity: UserActivity, awayFor: TimeInterval?) -> ObserverTrigger? {
        spoken = spoken.filter { now.timeIntervalSince($0.value) < Self.repeatGap }
        var candidates: [ObserverTrigger] = []
        if let awayFor, awayFor >= Self.welcomeBackAfter {
            candidates.append(.welcomeBack(minutes: Int(awayFor / 60)))
        }
        let watching = activity == .video || activity == .game || VideoSites.matches(log.current?.title)
        if focusing, watching, let app = log.current?.appName {
            candidates.append(.distracted(app: app))
        }
        if let title = log.current?.title, log.currentDwell >= Self.stuckAfter {
            candidates.append(.stuck(title: title, minutes: Int(log.currentDwell / 60)))
        }
        if hour >= 1, hour < 5 {
            candidates.append(.lateNight(hour: hour))
        }
        let active = log.continuousActive(now: now)
        if active >= Self.longStretchAfter {
            candidates.append(.longStretch(minutes: Int(active / 60)))
        }
        guard let chosen = candidates.first(where: { spoken[$0.key] == nil }) else { return nil }
        spoken[chosen.key] = now
        return chosen
    }
}

/// 今天的用时统计（只在内存里），晚间小结用。聊天类 app 只有 app 名。
struct DayTally: Equatable, Sendable {
    var day: String = ""
    private(set) var appMinutes: [String: Double] = [:]
    private(set) var titleMinutes: [String: Double] = [:]

    mutating func add(_ window: WindowSnapshot, minutes: Double, day: String) {
        if day != self.day {
            self = DayTally(day: day)
        }
        appMinutes[window.appName, default: 0] += minutes
        if let title = window.title { titleMinutes["\(window.appName) · \(title)", default: 0] += minutes }
    }

    var totalMinutes: Double { appMinutes.values.reduce(0, +) }

    /// 给模型的素材：用得最多的 app 和窗口。
    func digest(apps: Int = 6, titles: Int = 8) -> String {
        let topApps = appMinutes.sorted { $0.value > $1.value }.prefix(apps)
            .map { "\($0.key) \(Int($0.value)) 分钟" }
        let topTitles = titleMinutes.sorted { $0.value > $1.value }.prefix(titles)
            .map { "\($0.key)（\(Int($0.value)) 分钟）" }
        return "今天用电脑约 \(Int(totalMinutes)) 分钟。\n按 app：\(topApps.joined(separator: "，"))\n主要窗口：\n- " + topTitles.joined(separator: "\n- ")
    }

    var isEmpty: Bool { appMinutes.isEmpty }
}
