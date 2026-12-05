import Foundation

// 实时额度：用 Claude Code 存在钥匙串里的登录令牌，向 Anthropic 查询账号额度。
// 这不是官方公开的接口（用户 2026-11-26 明确同意使用），返回格式可能随时变化，
// 所以解析一律宽松：认不出的就跳过，整份认不出就回退到状态栏脚本的数据。

/// 一条实时额度。
struct LiveLimit: Equatable, Sendable {
    var title: String
    var usedPercentage: Double
    var resetsAt: Date?
    /// 是否是整个账号的本周总量（否则是某个模型的单独额度）。
    var isOverall: Bool
}

enum LiveUsage {

    static let endpoint = URL(string: "https://api.anthropic.com/api/oauth/usage")!
    static let keychainService = "Claude Code-credentials"

    /// 从钥匙串条目的内容里取出访问令牌。已过期的不用（等 Claude Code 自己刷新），绝不改写凭据。
    static func accessToken(fromCredentials data: Data, now: Date) -> String? {
        if case let .ok(token) = token(fromCredentials: data, now: now) { return token }
        return nil
    }

    enum TokenStatus: Equatable {
        case ok(String)
        case expired
        case missing
    }

    /// 和 accessToken 一样，但分得清“过期了”和“根本没有”。
    static func token(fromCredentials data: Data, now: Date) -> TokenStatus {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let oauth = root["claudeAiOauth"] as? [String: Any],
              let token = oauth["accessToken"] as? String, !token.isEmpty else { return .missing }
        if let expires = oauth["expiresAt"] as? NSNumber {
            // 毫秒时间戳
            if Date(timeIntervalSince1970: expires.doubleValue / 1000) <= now { return .expired }
        }
        return .ok(token)
    }

    /// 实时额度取不到时，给人看的一句原因。
    static func problemText(httpStatus: Int) -> String {
        switch httpStatus {
        case 401, 403: "登录凭证失效"
        case 429: "请求太频繁，稍后再试"
        default: "额度接口返回 \(httpStatus)"
        }
    }

    /// 解析额度返回。先看 limits 列表；没有的话退回 seven_day.utilization。
    static func parse(_ data: Data) -> [LiveLimit]? {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        var result: [LiveLimit] = []

        if let limits = root["limits"] as? [Any] {
            for case let item as [String: Any] in limits {
                guard let percent = number(item["percent"]) else { continue }
                let resets = date(item["resets_at"])
                let scope = item["scope"] as? [String: Any]
                let model = (scope?["model"] as? [String: Any])?["display_name"] as? String
                switch item["kind"] as? String {
                case "weekly_all":
                    result.append(LiveLimit(title: "本周", usedPercentage: percent, resetsAt: resets, isOverall: true))
                case "weekly_scoped":
                    guard let model, !model.isEmpty else { continue }
                    result.append(LiveLimit(title: model, usedPercentage: percent, resetsAt: resets, isOverall: false))
                default:
                    continue
                }
            }
        }

        if !result.contains(where: \.isOverall),
           let week = root["seven_day"] as? [String: Any], let used = number(week["utilization"]) {
            result.insert(LiveLimit(title: "本周", usedPercentage: used, resetsAt: date(week["resets_at"]), isOverall: true), at: 0)
        }

        // 总量排前面，其余按用得多的在前。
        let sorted = result.filter(\.isOverall) + result.filter { !$0.isOverall }.sorted { $0.usedPercentage > $1.usedPercentage }
        return sorted.isEmpty ? nil : sorted
    }

    private static func number(_ any: Any?) -> Double? {
        guard let value = any as? NSNumber, CFGetTypeID(value) != CFBooleanGetTypeID() else { return nil }
        return value.doubleValue.isFinite ? value.doubleValue : nil
    }

    /// 形如 2026-11-27T05:59:59.958913+00:00；小数位数不固定，先去掉再解析。
    static func date(_ any: Any?) -> Date? {
        guard var text = any as? String else { return nil }
        if let dot = text.firstIndex(of: ".") {
            let tail = text[dot...].dropFirst()
            let rest = tail.drop { $0.isNumber }
            text = String(text[..<dot]) + rest
        }
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        return formatter.date(from: text)
    }
}

extension Gauge {
    /// 用实时额度生成圆环：本周总量 + 用得最多的那个模型额度（例如 Fable）。
    static func pair(live: [LiveLimit], now: Date) -> [Gauge] {
        live.prefix(2).map { limit in
            let reset = limit.resetsAt.map { $0 <= now } ?? false
            let used = reset ? 0 : min(100, max(0, limit.usedPercentage))
            return Gauge(title: limit.title, remaining: 100 - used, resetsAt: limit.resetsAt, hasReset: reset)
        }
    }
}


/// 实时额度接口的请求节奏：平时最多 5 分钟一次；被限流（429）后退避，
/// 有 Retry-After 就照它，没有就从 5 分钟开始翻倍，最长 60 分钟。成功一次就恢复。
struct LiveBackoff: Equatable {
    static let normalGap: TimeInterval = 5 * 60
    static let firstBackoff: TimeInterval = 5 * 60
    static let maxBackoff: TimeInterval = 60 * 60

    private(set) var lastAttempt: Date?
    private(set) var blockedUntil: Date?
    private(set) var currentBackoff: TimeInterval = 0

    /// 现在能不能发请求。minimumGap 用于“会话有动静时顺便问一次”这类不急的请求。
    func canRequest(at now: Date, minimumGap: TimeInterval) -> Bool {
        if let blockedUntil, now < blockedUntil { return false }
        if let lastAttempt, now.timeIntervalSince(lastAttempt) < minimumGap { return false }
        return true
    }

    mutating func attempted(at now: Date) { lastAttempt = now }

    mutating func succeeded() {
        blockedUntil = nil
        currentBackoff = 0
    }

    mutating func rateLimited(at now: Date, retryAfter: TimeInterval?) {
        currentBackoff = currentBackoff == 0 ? Self.firstBackoff : min(Self.maxBackoff, currentBackoff * 2)
        let wait = retryAfter.map { min(Self.maxBackoff, max(60, $0)) } ?? currentBackoff
        blockedUntil = now.addingTimeInterval(wait)
    }

    /// Retry-After 头：秒数，或 HTTP 日期。
    static func retryAfter(_ value: String?, now: Date) -> TimeInterval? {
        guard let value = value?.trimmingCharacters(in: .whitespaces), !value.isEmpty else { return nil }
        if let seconds = TimeInterval(value) { return max(0, seconds) }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: "GMT")
        formatter.dateFormat = "EEE, dd MMM yyyy HH:mm:ss zzz"
        return formatter.date(from: value).map { max(0, $0.timeIntervalSince(now)) }
    }
}

/// 什么时候该让 Claude Code 自己续一下登录凭证。
enum TokenRenewal {
    /// 过期后才续：Claude Code 只在凭证到期时才去刷新，提前跑只会白耗一次额度。
    static let lead: TimeInterval = 0
    /// 续过一次没成功，至少隔这么久再试，绝不连环重试。
    static let retryGap: TimeInterval = 30 * 60
    /// 续期时跑的 claude 参数：Haiku、无工具、不读任何设置（所以不触发 hooks）、不存会话、最多花 0.05 美元。
    static let renewArguments = [
        "-p", "只回复 ok",
        "--model", "haiku",
        "--tools", "",
        "--setting-sources", "",
        "--strict-mcp-config",
        "--no-session-persistence",
        "--max-budget-usd", "0.05",
    ]

    static func expiresAt(fromCredentials data: Data) -> Date? {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let oauth = root["claudeAiOauth"] as? [String: Any],
              let expires = oauth["expiresAt"] as? NSNumber else { return nil }
        return Date(timeIntervalSince1970: expires.doubleValue / 1000)
    }

    /// 不看有没有 claude 进程在跑：桌面 app 自带的 claude 一直在跑，却不续这份凭证。
    /// 续期交给 Claude Code 自己（一次最小的 claude -p），多个实例之间的协调由它负责。
    static func shouldRenew(expiresAt: Date?, now: Date, lastTry: Date?) -> Bool {
        guard let expiresAt, expiresAt.timeIntervalSince(now) <= lead else { return false }
        if let lastTry, now.timeIntervalSince(lastTry) < retryGap { return false }
        return true
    }
}
