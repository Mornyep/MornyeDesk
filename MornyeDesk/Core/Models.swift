import Foundation

// Core：不依赖 AppKit / SwiftUI 的纯逻辑。以后的菜单栏和小组件直接复用这一层。

/// 一个会话当前的状态，由 hooks 脚本写入 sessions.json。
enum SessionState: String, Sendable, Equatable {
    case working
    case waiting
    case done
    case idle
}

/// 机器人整体的三种状态。
enum Mood: String, Sendable, Equatable {
    case working
    case waiting
    case idle
}

/// 数据来源。这一版只有 Claude Code；以后接别的来源时在这里加。
enum SessionSource: String, Sendable, Equatable {
    case claudeCode = "claude-code"
    /// iPhone 上的 Poki（Scripts/poki-bridge.mjs 每 2 分钟写一次 poki.json）。
    case poki
    case unknown
}

/// 一个额度窗口（5 小时或本周）。
struct RateWindow: Equatable, Sendable {
    var usedPercentage: Double
    var resetsAt: Date?
    /// 这组数字最后一次从 Claude Code 读到的时间。
    var observedAt: Date

    func hasReset(at now: Date) -> Bool {
        guard let resetsAt else { return false }
        return resetsAt <= now
    }

    /// 用于显示的百分比：窗口已过重置时间时按 0 算，并夹在 0–100。
    func displayPercentage(at now: Date) -> Double {
        if hasReset(at: now) { return 0 }
        return min(100, max(0, usedPercentage))
    }
}

/// statusLine 脚本记下的每个会话读数。
struct SessionMeter: Equatable, Sendable {
    var cwd: String?
    var model: String?
    var contextUsedPercentage: Double?
    var observedAt: Date
}

/// Claude Code 可能报告的额度窗口。套餐不同，出现的窗口也不同，所以一个都不写死。
enum WindowKind: String, Sendable, Equatable, CaseIterable {
    case sevenDay = "seven_day"
    case fiveHour = "five_hour"
    case spendLimit = "spend_limit"

    var title: String {
        switch self {
        case .sevenDay: return "本周"
        case .fiveHour: return "5 小时"
        case .spendLimit: return "花费上限"
        }
    }
}

struct UsageSnapshot: Equatable, Sendable {
    var fiveHour: RateWindow?
    var sevenDay: RateWindow?
    var spendLimit: RateWindow?
    var updatedAt: Date?
    var meters: [String: SessionMeter]

    static let empty = UsageSnapshot(fiveHour: nil, sevenDay: nil, spendLimit: nil, updatedAt: nil, meters: [:])

    /// 实际有读数的窗口，按“本周、5 小时、花费上限”的顺序。
    var windows: [(kind: WindowKind, window: RateWindow)] {
        var result: [(kind: WindowKind, window: RateWindow)] = []
        if let sevenDay { result.append((.sevenDay, sevenDay)) }
        if let fiveHour { result.append((.fiveHour, fiveHour)) }
        if let spendLimit { result.append((.spendLimit, spendLimit)) }
        return result
    }

    /// 用得最多的那个窗口：机器人身上的小圆环和额度提醒都看它。
    func tightest(at now: Date) -> RateWindow? {
        windows.map(\.window).max { $0.displayPercentage(at: now) < $1.displayPercentage(at: now) }
    }

    /// 额度数字最后一次真正被读到的时间（各窗口里最新的那个）。
    var dataDate: Date? {
        windows.map(\.window.observedAt).max()
    }

    static let staleAfter: TimeInterval = 30 * 60

    /// 超过 30 分钟没更新：数字变淡并提示“可能不是最新”。
    func isStale(at now: Date) -> Bool {
        guard let dataDate else { return false }
        return now.timeIntervalSince(dataDate) > Self.staleAfter
    }
}

/// hooks 脚本写入的一条会话记录。
struct SessionRecord: Equatable, Sendable {
    var id: String
    var source: SessionSource
    var cwd: String?
    var state: SessionState
    var tool: String?
    var detail: String?
    var startedAt: Date?
    var updatedAt: Date
    var lastWorkSeconds: Double?
    /// 这一轮从什么时候开始干活（你发出消息的时刻）；不在干活时为 nil。
    var workingSince: Date? = nil
}

/// 合并了 statusLine 读数之后的会话。
struct Session: Equatable, Sendable, Identifiable {
    var record: SessionRecord
    var model: String?
    var contextUsedPercentage: Double?

    var id: String { record.id }
    var state: SessionState { record.state }
    var cwd: String? { record.cwd }

    /// 小长条里的短说明：等你确认 / 在用 Bash / 思考中。
    var shortActivity: String {
        switch record.state {
        case .waiting: return "等你确认"
        case .working: return record.tool.map { "在用 \($0)" } ?? "思考中"
        case .done: return "已完成"
        case .idle: return "已就绪"
        }
    }

    /// “在做什么”一栏的文字。
    var activityText: String {
        switch record.state {
        case .waiting:
            return "等你确认"
        case .done:
            return "已完成"
        case .idle:
            return "已就绪"
        case .working:
            guard let tool = record.tool, !tool.isEmpty else { return "思考中" }
            if let detail = record.detail, !detail.isEmpty {
                return "在用 \(tool)：\(String(detail.prefix(40)))"
            }
            return "在用 \(tool)"
        }
    }
}

/// 详情窗里的一行：一个项目（按 cwd 去重）。
struct ProjectRow: Equatable, Sendable, Identifiable {
    var id: String
    var name: String
    var cwd: String?
    /// 这一行展示的会话：等确认优先，其次在干活，再按更新时间。
    var primary: Session
    var sessionCount: Int
}

extension DeskSummary {
    /// 正在跑的项目（在干活或等你确认），等确认的排前面。
    var runningRows: [ProjectRow] {
        rows.filter { $0.primary.state == .working || $0.primary.state == .waiting }
    }
}

struct DeskSummary: Equatable, Sendable {
    var mood: Mood
    /// 角标：正在进行（在干活或等确认）的项目数，按 cwd 去重。
    var activeProjectCount: Int
    var rows: [ProjectRow]
    var sessions: [Session]

    static let empty = DeskSummary(mood: .idle, activeProjectCount: 0, rows: [], sessions: [])

    static let sessionTimeout: TimeInterval = 2 * 60 * 60

    static func make(records: [SessionRecord], meters: [String: SessionMeter], now: Date) -> DeskSummary {
        let live = records.filter { now.timeIntervalSince($0.updatedAt) <= sessionTimeout }
        let sessions = live.map { record -> Session in
            let meter = meters[record.id]
            return Session(record: record, model: meter?.model, contextUsedPercentage: meter?.contextUsedPercentage)
        }

        let mood: Mood
        if sessions.contains(where: { $0.state == .waiting }) {
            mood = .waiting
        } else if sessions.contains(where: { $0.state == .working }) {
            mood = .working
        } else {
            mood = .idle
        }

        var groups: [String: [Session]] = [:]
        for session in sessions {
            groups[projectKey(for: session), default: []].append(session)
        }

        var rows: [ProjectRow] = []
        for (key, members) in groups {
            let sorted = members.sorted(by: outranks)
            guard let primary = sorted.first else { continue }
            rows.append(ProjectRow(id: key,
                                   name: projectName(cwd: primary.cwd),
                                   cwd: primary.cwd.map(normalize),
                                   primary: primary,
                                   sessionCount: members.count))
        }
        rows.sort { a, b in
            if outranks(a.primary, b.primary) { return true }
            if outranks(b.primary, a.primary) { return false }
            return a.id < b.id
        }

        let active = rows.filter { row in
            groups[row.id]?.contains { $0.state == .working || $0.state == .waiting } ?? false
        }.count

        return DeskSummary(mood: mood, activeProjectCount: active, rows: rows, sessions: sessions)
    }

    static func normalize(_ cwd: String) -> String {
        var path = cwd
        while path.count > 1, path.hasSuffix("/") { path.removeLast() }
        return path
    }

    static func projectKey(for session: Session) -> String {
        if let cwd = session.cwd, !cwd.isEmpty { return normalize(cwd) }
        return "session:\(session.id)"
    }

    static func projectName(cwd: String?) -> String {
        guard let cwd, !cwd.isEmpty else { return "未知项目" }
        let path = normalize(cwd)
        if path == "/" { return "/" }
        return path.split(separator: "/").last.map(String.init) ?? path
    }

    private static func rank(_ state: SessionState) -> Int {
        switch state {
        case .waiting: return 0
        case .working: return 1
        case .done: return 2
        case .idle: return 3
        }
    }

    /// a 是否应该排在 b 前面。
    private static func outranks(_ a: Session, _ b: Session) -> Bool {
        let ra = rank(a.state), rb = rank(b.state)
        if ra != rb { return ra < rb }
        if a.record.updatedAt != b.record.updatedAt { return a.record.updatedAt > b.record.updatedAt }
        return a.id < b.id
    }
}

/// 详情框里的一个圆环：像倒计时钟一样，圆边剩多少就是额度剩多少。
struct Gauge: Equatable, Sendable {
    var title: String
    /// 剩余百分比 0–100；没有读数时为 nil。
    var remaining: Double?
    var resetsAt: Date?
    var hasReset: Bool

    /// 有读数的额度窗口各一个圆环，最多两个；一个读数都没有时给一个空的“本周”。
    /// 不拿别的东西（比如上下文）来凑数。
    static func pair(usage: UsageSnapshot, summary: DeskSummary, now: Date) -> [Gauge] {
        var gauges = usage.windows.prefix(2).map { entry in
            Gauge(title: entry.kind.title,
                  remaining: 100 - entry.window.displayPercentage(at: now),
                  resetsAt: entry.window.resetsAt,
                  hasReset: entry.window.hasReset(at: now))
        }
        if gauges.isEmpty { gauges.append(Gauge(title: "本周", remaining: nil, resetsAt: nil, hasReset: false)) }
        return gauges
    }
}
