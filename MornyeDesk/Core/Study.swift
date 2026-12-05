import Foundation

// 学习与生活相关的纯逻辑：你自己写的设置文件、单词卡、学习时长、番茄钟、各种提醒的触发条件。
// 这里只做计算，不读写文件、不弹窗；状态都能 Codable，存在 UserDefaults 里。

// MARK: - 你写的设置文件

struct MonthDay: Codable, Equatable, Hashable, Sendable {
    var month: Int
    var day: Int
}

struct ClockTime: Codable, Equatable, Sendable {
    var hour: Int
    var minute: Int
}

struct Countdown: Equatable, Sendable {
    var name: String
    var date: Date        // 东京时间那一天的 0 点
    var key: String { "\(name)|\(DeskFormat.dayKey(date))" }
}

/// config.txt 的内容。每行一条，写错的行直接跳过。
struct DeskConfig: Equatable, Sendable {
    var countdowns: [Countdown] = []
    var birthday: MonthDay?
    var bedtime: ClockTime?
    var inboxPath: String?

    static let template = """
    # Mornye Desk 设置（# 开头的行是说明，不生效）
    # 把下面的例子去掉 # 再改成你自己的。日期按东京时间。
    #
    # 倒计时：考试、截止日都写在这里，提前 30、7、3、1 天和当天各提醒一次
    # 倒计时 2027-06-14 某某考试
    # 截止 2027/1/10 某某网申
    #
    # 生日：当天小人戴蛋糕帽
    # 生日 8-21
    #
    # 睡觉时间：到点后小人说一句今天的小结
    # 睡觉 23:30
    #
    # 收件箱：长按菜单“记一笔”写到哪个文件（默认是“文稿”文件夹里的“Mornye 收件箱.md”）
    # 收件箱 /Users/你/某个文件夹/收件箱.md

    """

    /// 全角空格、全角冒号、竖线、箭头、制表符都统一掉，输入法打出来的也能认。
    static func normalize(_ line: String) -> String {
        var text = line
        for (from, to) in [("\u{3000}", " "), ("：", ":"), ("｜", "|"), ("→", "|"), ("\t", "|"), ("／", "/"), ("－", "-")] {
            text = text.replacingOccurrences(of: from, with: to)
        }
        return text.trimmingCharacters(in: .whitespaces)
    }

    static let keywords: Set<String> = ["倒计时", "考试", "截止", "deadline", "countdown", "生日", "birthday", "睡觉", "bedtime", "收件箱", "inbox"]

    static func parse(_ text: String) -> DeskConfig {
        var config = DeskConfig()
        for raw in text.components(separatedBy: .newlines) {
            let line = normalize(raw)
            guard !line.isEmpty, !line.hasPrefix("#") else { continue }
            var words = line.split(separator: " ", omittingEmptySubsequences: true).map(String.init)
            guard !words.isEmpty else { continue }
            var keyword = words.removeFirst()
            // “截止:2027/1/10” 这种关键词后面直接跟冒号的，拆开
            if let colon = keyword.firstIndex(of: ":"), keywords.contains(String(keyword[..<colon])) {
                let rest = String(keyword[keyword.index(after: colon)...])
                keyword = String(keyword[..<colon])
                if !rest.isEmpty { words.insert(rest, at: 0) }
            }
            if words.first == ":" { words.removeFirst() }
            switch keyword {
            case "倒计时", "考试", "截止", "deadline", "countdown":
                guard let index = words.firstIndex(where: { date(from: $0) != nil }), let day = date(from: words[index]) else { continue }
                words.remove(at: index)
                let name = words.joined(separator: " ")
                guard !name.isEmpty else { continue }
                config.countdowns.append(Countdown(name: name, date: day))
            case "生日", "birthday":
                if let first = words.first, let value = monthDay(from: first) { config.birthday = value }
            case "睡觉", "bedtime":
                if let first = words.first, let value = clock(from: first) { config.bedtime = value }
            case "收件箱", "inbox":
                let path = (words.joined(separator: " ") as NSString).expandingTildeInPath
                if path.hasPrefix("/") { config.inboxPath = path }
            default:
                continue
            }
        }
        config.countdowns.sort { $0.date < $1.date }
        return config
    }

    /// 2027-06-14、2027/6/14、2027.6.14、2027年6月14日
    static func date(from token: String) -> Date? {
        let cleaned = token.replacingOccurrences(of: "年", with: "-").replacingOccurrences(of: "月", with: "-")
            .replacingOccurrences(of: "日", with: "").replacingOccurrences(of: "/", with: "-").replacingOccurrences(of: ".", with: "-")
        let parts = cleaned.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3, (2000...2100).contains(parts[0]) else { return nil }
        var components = DateComponents()
        components.year = parts[0]; components.month = parts[1]; components.day = parts[2]
        let calendar = DeskFormat.tokyoCalendar
        guard components.isValidDate(in: calendar), let date = calendar.date(from: components) else { return nil }
        return date
    }

    /// 8-21、08/21、8月21日
    static func monthDay(from token: String) -> MonthDay? {
        let cleaned = token.replacingOccurrences(of: "月", with: "-").replacingOccurrences(of: "日", with: "")
            .replacingOccurrences(of: "/", with: "-")
        let parts = cleaned.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 2, (1...12).contains(parts[0]), (1...31).contains(parts[1]) else { return nil }
        return MonthDay(month: parts[0], day: parts[1])
    }

    /// 23:30、7:05
    static func clock(from token: String) -> ClockTime? {
        let parts = token.split(separator: ":").compactMap { Int($0) }
        guard parts.count == 2, (0...23).contains(parts[0]), (0...59).contains(parts[1]) else { return nil }
        return ClockTime(hour: parts[0], minute: parts[1])
    }
}

// MARK: - 单词卡

struct Flashcard: Equatable, Sendable {
    var front: String
    var back: String

    static let template = """
    # Mornye Desk 单词卡（# 开头的行是说明，不生效）
    # 一行一张：正面 | 背面。也可以用 → 或 Tab 隔开。
    # 小人每隔约 45 分钟冒泡出一张，先出正面，几秒后揭晓背面。
    #
    # 例：
    # 前面 | 背面

    """

    static func parse(_ text: String) -> [Flashcard] {
        text.components(separatedBy: .newlines).compactMap { raw in
            let line = DeskConfig.normalize(raw)
            guard !line.isEmpty, !line.hasPrefix("#") else { return nil }
            let parts = line.split(separator: "|", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }
            guard parts.count == 2, !parts[0].isEmpty, !parts[1].isEmpty else { return nil }
            return Flashcard(front: parts[0], back: parts[1])
        }
    }
}

// MARK: - 倒计时提醒

enum CountdownNotice {
    static let thresholds = [30, 7, 3, 1, 0]

    /// 东京时间按天算，还有几天（今天是 0，已过去是负数）。
    static func daysLeft(until date: Date, from now: Date) -> Int {
        let calendar = DeskFormat.tokyoCalendar
        return calendar.dateComponents([.day], from: calendar.startOfDay(for: now), to: calendar.startOfDay(for: date)).day ?? 0
    }

    /// 最近的一个还没过去的倒计时。
    static func nearest(_ countdowns: [Countdown], now: Date) -> (countdown: Countdown, days: Int)? {
        countdowns.map { ($0, daysLeft(until: $0.date, from: now)) }.filter { $0.1 >= 0 }.min { $0.1 < $1.1 }
    }

    /// 该提醒哪一个。notified 记着每个倒计时已经提醒到哪一档。
    static func due(_ countdowns: [Countdown], now: Date, notified: inout [String: Int]) -> (countdown: Countdown, days: Int)? {
        for countdown in countdowns {
            let days = daysLeft(until: countdown.date, from: now)
            guard days >= 0, let level = thresholds.filter({ days <= $0 }).min() else { continue }
            if let done = notified[countdown.key], done <= level { continue }
            notified[countdown.key] = level
            return (countdown, days)
        }
        return nil
    }

    static func text(name: String, days: Int) -> String {
        days == 0 ? "今天就是「\(name)」了，加油。" : "离「\(name)」还有 \(days) 天。"
    }
}

// MARK: - 学习时长与 Claude 小结

struct DayStats: Codable, Equatable, Sendable {
    /// 看书、网页、笔记、画图的时长（按最前面的 app 类别算，不代表一定在学习）。
    var reading: Double = 0
    var focusCount: Int = 0
    var claudeSeconds: Double = 0
    var claudeTurns: Int = 0
}

struct StudyTracker: Codable, Equatable, Sendable {
    static let studyActivities: Set<String> = [UserActivity.read.rawValue, UserActivity.write.rawValue, UserActivity.draw.rawValue]
    static let idleLimit: TimeInterval = 120
    static let maxStep: TimeInterval = 90
    static let streakThreshold: TimeInterval = 30 * 60

    var days: [String: DayStats] = [:]
    var lastMark: Date?
    var lastActivity: String?
    var seenStops: [String] = []

    /// 记一笔：把上一次标记到现在的时间算给上一次的 app 类别。
    /// 离开电脑（键盘鼠标 2 分钟没动）时不算；单次最多算 90 秒，睡眠唤醒后不会补一大段。
    mutating func mark(now: Date, activity: UserActivity, idleSeconds: TimeInterval) {
        defer {
            lastMark = now
            lastActivity = activity.rawValue
        }
        guard let lastMark, let lastActivity, Self.studyActivities.contains(lastActivity),
              idleSeconds < Self.idleLimit else { return }
        let delta = min(Self.maxStep, max(0, now.timeIntervalSince(lastMark)))
        days[DeskFormat.dayKey(now), default: DayStats()].reading += delta
        prune(now: now)
    }

    mutating func addFocus(now: Date) {
        days[DeskFormat.dayKey(now), default: DayStats()].focusCount += 1
    }

    /// Claude 每做完一轮记一次；同一个会话同一次结束只记一次。
    mutating func addClaude(sessionID: String, finishedAt: Date, seconds: Double) {
        let key = "\(sessionID)|\(Int(finishedAt.timeIntervalSince1970))"
        guard seconds > 0, !seenStops.contains(key) else { return }
        seenStops.append(key)
        if seenStops.count > 300 { seenStops.removeFirst(seenStops.count - 300) }
        days[DeskFormat.dayKey(finishedAt), default: DayStats()].claudeSeconds += seconds
        days[DeskFormat.dayKey(finishedAt), default: DayStats()].claudeTurns += 1
    }

    func today(_ now: Date) -> DayStats { days[DeskFormat.dayKey(now)] ?? DayStats() }

    /// 连续几天“看书网页笔记”满 30 分钟。今天还没满不算断，从昨天往前数。
    func streak(now: Date) -> Int {
        let calendar = DeskFormat.tokyoCalendar
        var day = calendar.startOfDay(for: now)
        if (days[DeskFormat.dayKey(day)]?.reading ?? 0) < Self.streakThreshold {
            guard let yesterday = calendar.date(byAdding: .day, value: -1, to: day) else { return 0 }
            day = yesterday
        }
        var count = 0
        while (days[DeskFormat.dayKey(day)]?.reading ?? 0) >= Self.streakThreshold {
            count += 1
            guard let previous = calendar.date(byAdding: .day, value: -1, to: day) else { break }
            day = previous
        }
        return count
    }

    /// 这一周（周一到今天）的合计。
    func week(now: Date) -> DayStats {
        var calendar = DeskFormat.tokyoCalendar
        calendar.firstWeekday = 2
        guard let start = calendar.dateInterval(of: .weekOfYear, for: now)?.start else { return DayStats() }
        var total = DayStats()
        var day = start
        while day <= now {
            if let stats = days[DeskFormat.dayKey(day)] {
                total.reading += stats.reading
                total.focusCount += stats.focusCount
                total.claudeSeconds += stats.claudeSeconds
                total.claudeTurns += stats.claudeTurns
            }
            guard let next = calendar.date(byAdding: .day, value: 1, to: day) else { break }
            day = next
        }
        return total
    }

    /// 一共有几天满 30 分钟（升级用）。
    var studyDays: Int { days.values.filter { $0.reading >= Self.streakThreshold }.count }
    var totalFocus: Int { days.values.reduce(0) { $0 + $1.focusCount } }

    private mutating func prune(now: Date) {
        guard days.count > 70 else { return }
        let cutoff = DeskFormat.dayKey(now.addingTimeInterval(-60 * 86400))
        days = days.filter { $0.key >= cutoff }
    }

    static func duration(_ seconds: Double) -> String {
        let minutes = Int(seconds / 60)
        if minutes < 60 { return "\(minutes) 分钟" }
        return minutes % 60 == 0 ? "\(minutes / 60) 小时" : "\(minutes / 60) 小时 \(minutes % 60) 分"
    }
}

// MARK: - 番茄钟

struct Pomodoro: Codable, Equatable, Sendable {
    enum Phase: String, Codable, Sendable { case focus, rest }
    enum Event: Equatable, Sendable { case focusEnded, restEnded, distracted }

    static let focusMinutes = 25.0
    static let restMinutes = 5.0
    static let distractAfter: TimeInterval = 120

    var phase: Phase?
    var endsAt: Date?
    var distractedSince: Date?
    var nudged = false

    var isFocusing: Bool { phase == .focus }

    mutating func start(now: Date, minutes: Double = Pomodoro.focusMinutes) {
        phase = .focus
        endsAt = now.addingTimeInterval(minutes * 60)
        distractedSince = nil
        nudged = false
    }

    mutating func stop() {
        self = Pomodoro()
    }

    /// 推进一步：到点了就切换阶段；专注时在游戏或视频里待了 2 分钟以上，提醒一次。
    mutating func step(now: Date, activity: UserActivity) -> Event? {
        guard let phase, let endsAt else { return nil }
        if now >= endsAt {
            switch phase {
            case .focus:
                self.phase = .rest
                self.endsAt = now.addingTimeInterval(Self.restMinutes * 60)
                distractedSince = nil
                return .focusEnded
            case .rest:
                stop()
                return .restEnded
            }
        }
        guard phase == .focus else { return nil }
        if activity == .game || activity == .video {
            if distractedSince == nil { distractedSince = now }
            if let since = distractedSince, !nudged, now.timeIntervalSince(since) >= Self.distractAfter {
                nudged = true
                return .distracted
            }
        } else {
            distractedSince = nil
        }
        return nil
    }
}

// MARK: - 久坐与护眼

/// 连续用电脑一段时间提醒一次；离开 5 分钟以上算休息过，重新计时。
struct ActiveWatch: Codable, Equatable, Sendable {
    static let breakAfterIdle: TimeInterval = 5 * 60

    var interval: TimeInterval
    var activeSince: Date?

    init(interval: TimeInterval) {
        self.interval = interval
    }

    mutating func step(now: Date, idleSeconds: TimeInterval) -> Bool {
        if idleSeconds >= Self.breakAfterIdle {
            activeSince = nil
            return false
        }
        guard let since = activeSince else {
            activeSince = now
            return false
        }
        guard now.timeIntervalSince(since) >= interval else { return false }
        activeSince = now
        return true
    }
}

// MARK: - 电量

struct BatteryWatch: Equatable, Sendable {
    static let low = 20

    var warned = false

    /// 没插电且电量 ≤ 20% 时提醒一次；插上电后才会再提醒。
    mutating func step(percent: Int?, charging: Bool) -> Bool {
        guard let percent else { return false }
        if charging {
            warned = false
            return false
        }
        guard percent <= Self.low, !warned else { return false }
        warned = true
        return true
    }

    static func isLow(percent: Int?, charging: Bool) -> Bool {
        guard let percent else { return false }
        return !charging && percent <= low
    }
}

// MARK: - 做完了的通知

/// 某个会话连续干了 5 分钟以上并做完时通知一次。
struct DoneWatch: Equatable, Sendable {
    static let minimumWork: TimeInterval = 5 * 60

    var lastStates: [String: SessionState] = [:]

    mutating func step(sessions: [Session]) -> [Session] {
        var finished: [Session] = []
        var states: [String: SessionState] = [:]
        for session in sessions {
            states[session.id] = session.state
            let before = lastStates[session.id]
            if before == .working || before == .waiting, session.state == .done,
               (session.record.lastWorkSeconds ?? 0) >= Self.minimumWork {
                finished.append(session)
            }
        }
        lastStates = states
        return finished
    }
}

// MARK: - 额度节奏

enum PaceNotice {
    /// 照现在速度会在重置前用完：每一周只提醒一次。
    static func shouldWarn(projection: Double?, resetsAt: Date?, warnedFor: Date?) -> Bool {
        guard let projection, projection > 100, let resetsAt else { return false }
        if let warnedFor, abs(warnedFor.timeIntervalSince(resetsAt)) < 60 { return false }
        return true
    }

    static let text = "照这周的速度，额度会在重置前用完。不急的活可以先放一放。"
}

// MARK: - 早安和晚安

enum DailyBrief {
    static func weatherWord(_ weather: Weather?) -> String? {
        switch weather {
        case .clear: return "晴"
        case .cloudy: return "多云"
        case .fog: return "有雾"
        case .rain: return "下雨"
        case .thunder: return "打雷"
        case .snow: return "下雪"
        case .wind: return "风大"
        case nil: return nil
        }
    }

    /// 早上第一次见面：天气、带不带伞、最近的倒计时、本周额度，一句话说完。
    static func morning(weather: Weather?, rainChance: Int?, countdown: (name: String, days: Int)?, weeklyRemaining: Double?,
                        hello: String = "早。") -> String {
        var parts: [String] = []
        if let word = weatherWord(weather) {
            parts.append("今天\(word)")
        }
        if let rainChance, rainChance >= 50 {
            parts.append("降水概率 \(rainChance)%，记得带伞")
        }
        if let countdown {
            parts.append(countdown.days == 0 ? "今天是「\(countdown.name)」" : "离「\(countdown.name)」还有 \(countdown.days) 天")
        }
        if let weeklyRemaining {
            parts.append("本周额度还剩 \(Int(weeklyRemaining.rounded()))%")
        }
        return parts.isEmpty ? hello + "今天也一起慢慢来。" : hello + parts.joined(separator: "，") + "。"
    }

    /// 按东京时间的钟点打招呼。
    static func hello(at now: Date) -> String {
        switch DeskFormat.tokyoHour(now) {
        case 4..<11: return "早。"
        case 11..<18: return "下午好。"
        default: return "晚上好。"
        }
    }

    /// 到睡觉时间：今天的小结。
    static func night(today: DayStats) -> String {
        var parts: [String] = []
        if today.reading >= 60 { parts.append("看书网页笔记 \(StudyTracker.duration(today.reading))") }
        if today.focusCount > 0 { parts.append("专注 \(today.focusCount) 次") }
        if today.claudeSeconds >= 60 { parts.append("Claude 干了 \(StudyTracker.duration(today.claudeSeconds))") }
        return parts.isEmpty ? "到睡觉时间了。今天辛苦了，晚安。" : "到睡觉时间了。今天" + parts.joined(separator: "，") + "。晚安。"
    }

    /// 周日晚上：这一周的小结。
    static func weekly(week: DayStats, streak: Int) -> String {
        var parts = ["看书网页笔记 \(StudyTracker.duration(week.reading))", "专注 \(week.focusCount) 次"]
        if week.claudeSeconds >= 60 { parts.append("Claude 干了 \(StudyTracker.duration(week.claudeSeconds))") }
        if streak >= 2 { parts.append("已经连续 \(streak) 天") }
        return "这周" + parts.joined(separator: "，") + "。"
    }

    /// 周日 20 点以后，每周一次。
    static func isWeeklyTime(_ now: Date) -> Bool {
        let calendar = DeskFormat.tokyoCalendar
        return calendar.component(.weekday, from: now) == 1 && calendar.component(.hour, from: now) >= 20
    }

    /// 到了睡觉时间之后 3 小时内（可以跨过午夜）。
    static func isBedtime(_ now: Date, bedtime: ClockTime) -> Bool {
        let calendar = DeskFormat.tokyoCalendar
        let minutes = calendar.component(.hour, from: now) * 60 + calendar.component(.minute, from: now)
        let start = bedtime.hour * 60 + bedtime.minute
        let diff = (minutes - start + 24 * 60) % (24 * 60)
        return diff < 180
    }

    static func weekKey(_ now: Date) -> String {
        let calendar = DeskFormat.tokyoCalendar
        let parts = calendar.dateComponents([.yearForWeekOfYear, .weekOfYear], from: now)
        return "\(parts.yearForWeekOfYear ?? 0)-W\(parts.weekOfYear ?? 0)"
    }
}

// MARK: - 成长等级

enum Growth {
    /// 积分 = 满 30 分钟的天数 + 专注次数。
    static let thresholds = [0, 3, 10, 25]

    static func level(studyDays: Int, focusCount: Int) -> Int {
        let points = studyDays + focusCount
        return thresholds.lastIndex { points >= $0 }.map { $0 + 1 } ?? 1
    }

    static func accessory(level: Int) -> Accessory? {
        switch level {
        case ..<2: return nil
        case 2: return .scarf
        case 3: return .scarfAndBadge
        default: return .cape
        }
    }

    static func levelUpText(_ level: Int) -> String {
        switch level {
        case 2: return "升到 2 级了，换上围巾。"
        case 3: return "升到 3 级了，别上一枚星星徽章。"
        default: return "升到 \(level) 级了，披上小斗篷。"
        }
    }
}
