import CoreGraphics
import Foundation

// MARK: - 额度提醒的说法

/// 额度提醒要说哪个额度：本周总量还是某个模型（例如 Fable）。
/// 模型额度快没了时，顺带提一句可以换模型——一句话说完，不会和总量提醒叠成两句。
enum QuotaNotice {
    /// isModel：这个额度是不是某个模型单独的额度（只有实时额度里才有）。只有这时才建议换模型。
    static func text(for event: CompanionEvent, name: String?, isModel: Bool = false) -> String? {
        let label = name ?? "本周"
        switch event {
        case .quota80:
            return isModel ? "\(label) 额度用到八成了，心里有个数。" : "\(label)额度用到八成了，心里有个数。"
        case .quota95:
            return isModel ? "\(label) 快用完了。重要的先做，也可以在 Claude Code 里用 /model 换成 Opus。"
                           : "\(label)额度快见底了，重要的先做。"
        case .quotaReset:
            return isModel ? "\(label) 额度重置了，可以放开手脚。" : "\(label)额度重置了，可以放开手脚。"
        default:
            return nil
        }
    }
}

// MARK: - 本周走势

/// 本周总用量的记录。存在 UserDefaults 里（不放进被监听的数据目录，免得自己写自己触发刷新）。
struct UsageHistory: Codable, Equatable, Sendable {
    struct Point: Codable, Equatable, Sendable {
        var time: Date
        var used: Double
    }

    static let window: TimeInterval = 7 * 24 * 3600
    static let minimumGap: TimeInterval = 10 * 60
    static let minimumElapsed: TimeInterval = 12 * 3600

    var resetsAt: Date?
    var points: [Point] = []

    /// 记一笔。换了一个新的一周就清空重来；10 分钟内只记一次（数字变了 1% 以上除外）。
    mutating func record(used: Double, resetsAt: Date?, at now: Date) {
        guard used.isFinite else { return }
        if let resetsAt, let current = self.resetsAt, abs(resetsAt.timeIntervalSince(current)) > 60 {
            points.removeAll()
        }
        if let resetsAt { self.resetsAt = resetsAt }
        // 同一周里用量只增不减。读数变小说明来源过期（比如状态栏脚本还停在旧数字），不记。
        if let peak = points.map(\.used).max(), used < peak - 0.5 { return }
        if let last = points.last {
            let quiet = now.timeIntervalSince(last.time) < Self.minimumGap
            if quiet && abs(used - last.used) < 1 { return }
            if now < last.time { return }
        }
        points.append(Point(time: now, used: min(100, max(0, used))))
        if let start = windowStart {
            points.removeAll { $0.time < start }
        }
        if points.count > 2000 { points.removeFirst(points.count - 2000) }
    }

    var windowStart: Date? { resetsAt.map { $0.addingTimeInterval(-Self.window) } }

    /// 照这一周到现在的平均速度，到重置时大约会用到多少（可能超过 100）。
    /// 这一周刚开始不到 12 小时、或记录少于 2 笔时不预测。
    func projection(at now: Date) -> Double? {
        guard let resetsAt, let start = windowStart, now < resetsAt, points.count >= 2,
              let latest = points.last else { return nil }
        let elapsed = now.timeIntervalSince(start)
        guard elapsed >= Self.minimumElapsed else { return nil }
        return latest.used / elapsed * Self.window
    }

    /// 画小曲线用：横轴是这一周的时间（0–1），纵轴是用量（0–1）。
    func normalizedPoints() -> [CGPoint] {
        guard let start = windowStart else { return [] }
        return points.map { point in
            CGPoint(x: min(1, max(0, point.time.timeIntervalSince(start) / Self.window)), y: point.used / 100)
        }
    }

    static func projectionText(_ value: Double) -> String {
        value > 100 ? "照这个速度，重置前会用完" : "照这个速度，重置前约用到 \(Int(value.rounded()))%"
    }
}

// MARK: - 等你确认的系统通知

/// 有会话等你确认满 3 分钟时，发一次系统通知；确认之后重新计时。
struct WaitWatch: Equatable, Sendable {
    static let after: TimeInterval = 3 * 60

    var since: Date?
    var fired = false

    mutating func step(isWaiting: Bool, now: Date) -> Bool {
        guard isWaiting else {
            since = nil
            fired = false
            return false
        }
        if since == nil { since = now }
        guard let since, !fired, now.timeIntervalSince(since) >= Self.after else { return false }
        fired = true
        return true
    }
}

// MARK: - 拖文件夹开新会话

/// 交给 Claude 桌面 app 的官方深链（claude://）。只负责拼链接，打开由系统完成；
/// 文字只预填、不自动发送，带文件夹时 Claude 会先让你确认。
enum DeepLink {

    static let maxPromptLength = 14_000

    private static let allowed: CharacterSet = {
        var set = CharacterSet.alphanumerics
        set.insert(charactersIn: "-._~")
        return set
    }()

    static func encode(_ text: String) -> String {
        text.addingPercentEncoding(withAllowedCharacters: allowed) ?? ""
    }

    static func newCodeSession(prompt: String, folder: String?) -> URL? {
        var items: [String] = []
        let text = prompt.trimmingCharacters(in: .whitespacesAndNewlines)
        if !text.isEmpty { items.append("q=" + encode(String(text.prefix(maxPromptLength)))) }
        if let folder, !folder.isEmpty { items.append("folder=" + encode(folder)) }
        return URL(string: items.isEmpty ? "claude://code/new" : "claude://code/new?" + items.joined(separator: "&"))
    }
}

// MARK: - 菜单栏下方的位置

extension DeskGeometry {
    /// 从菜单栏图标往下展开：水平居中对齐图标，夹在可见区域内。
    static func frameBelow(anchor: CGRect, visible: CGRect, size: CGSize, gap: CGFloat = 6, margin: CGFloat = margin) -> CGRect {
        let origin = CGPoint(x: anchor.midX - size.width / 2, y: min(anchor.minY, visible.maxY) - gap - size.height)
        return CGRect(origin: clamp(origin, size: size, in: visible, margin: margin), size: size)
    }
}
