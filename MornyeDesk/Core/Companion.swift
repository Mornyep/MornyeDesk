import Foundation

/// 陪伴话语在什么场合出现。全部由本机信号（时间、会话状态、额度）触发，
/// 不读对话内容，不联网。
enum CompanionEvent: String, Sendable, Equatable, CaseIterable, Codable {
    case greeting      // 当天第一次有会话
    case longWork      // 旧的“连续干活 90 分钟”，已由久坐提醒代替，不再触发
    case lateNight     // 深夜还在用；设了睡觉时间时改为到点说晚安小结
    case waitingLong   // 等你确认超过几分钟
    case taskDone      // 一个任务跑完
    case quota80       // 额度用到 80%
    case quota95       // 额度用到 95%
    case quotaReset    // 提醒过之后额度重置了
}

/// 触发规则需要记住的东西。存在 UserDefaults 里，重启后不会重复打招呼。
struct CompanionState: Codable, Equatable, Sendable {
    var lastGreetingDay: String?
    var streakStart: Date?
    var lastActive: Date?
    var longWorkFired = false
    var lastLateNightDay: String?
    var waitingSince: Date?
    var waitingFired = false
    var lastStates: [String: String] = [:]
    var lastTaskDoneAt: Date?
    var quotaWindowKey: Double?
    var quotaLevel = 0
    var lastBubbleAt: Date?
}

struct CompanionInput: Sendable {
    var now: Date
    var mood: Mood
    var sessions: [Session]
    /// 用得最多的那个额度窗口。
    var quota: RateWindow?
    var quietHours: Bool
    /// 你正在用电脑（键盘鼠标最近有动静）。
    var userActive: Bool = false
    /// 你在设置文件里写的睡觉时间。
    var bedtime: ClockTime? = nil
}

enum CompanionEngine {

    static let longWorkAfter: TimeInterval = 90 * 60
    static let streakGap: TimeInterval = 10 * 60
    static let waitingAfter: TimeInterval = 3 * 60
    static let taskDoneMinWork: TimeInterval = 2 * 60
    static let taskDoneCooldown: TimeInterval = 10 * 60
    static let bubbleCooldown: TimeInterval = 5 * 60

    /// 打招呼按哪一天算：东京时间早上 5 点换日。前缀用来和旧版本存下的日期区分开。
    static func greetingKey(_ now: Date) -> String {
        "m5:" + DeskFormat.dayKey(now.addingTimeInterval(-5 * 3600))
    }

    /// 推进一步。返回这一步要说的话的场合；不该说话时返回 nil。
    /// 同时满足多个场合时只说最要紧的一个，其余的这次就不说了。
    static func step(state: inout CompanionState, input: CompanionInput) -> CompanionEvent? {
        let now = input.now
        let today = DeskFormat.dayKey(now)
        let hour = DeskFormat.tokyoHour(now)
        var candidates: Set<CompanionEvent> = []

        // 当天第一次见面：必须是你在用电脑（半夜自己在跑的会话不算）。一天从东京时间早上 5 点算起。
        let greetingDay = greetingKey(now)
        if input.userActive, state.lastGreetingDay != greetingDay {
            state.lastGreetingDay = greetingDay
            candidates.insert(.greeting)
        }

        // 连续干活
        let active = input.mood != .idle
        if active {
            if let last = state.lastActive, now.timeIntervalSince(last) <= streakGap, state.streakStart != nil {
                // 同一段
            } else {
                state.streakStart = now
                state.longWorkFired = false
            }
            state.lastActive = now
        }

        // 深夜：设了睡觉时间就到点说晚安小结；没设就在凌晨 1–5 点还在跑时说一句
        if let bedtime = input.bedtime {
            let offset = TimeInterval(bedtime.hour * 3600 + bedtime.minute * 60)
            let night = DeskFormat.dayKey(now.addingTimeInterval(-offset))
            if active || input.userActive, DailyBrief.isBedtime(now, bedtime: bedtime), state.lastLateNightDay != night {
                state.lastLateNightDay = night
                candidates.insert(.lateNight)
            }
        } else if active, (1..<5).contains(hour), state.lastLateNightDay != today {
            state.lastLateNightDay = today
            candidates.insert(.lateNight)
        }

        // 等你确认太久
        if input.mood == .waiting {
            if state.waitingSince == nil {
                state.waitingSince = now
                state.waitingFired = false
            }
            if let since = state.waitingSince, now.timeIntervalSince(since) >= waitingAfter, !state.waitingFired {
                state.waitingFired = true
                candidates.insert(.waitingLong)
            }
        } else {
            state.waitingSince = nil
            state.waitingFired = false
        }

        // 任务跑完
        var states: [String: String] = [:]
        for session in input.sessions {
            states[session.id] = session.state.rawValue
            let before = state.lastStates[session.id]
            let wasBusy = before == SessionState.working.rawValue || before == SessionState.waiting.rawValue
            if wasBusy, session.state == .done, (session.record.lastWorkSeconds ?? 0) >= taskDoneMinWork {
                let cooled = state.lastTaskDoneAt.map { now.timeIntervalSince($0) >= taskDoneCooldown } ?? true
                if cooled {
                    state.lastTaskDoneAt = now
                    candidates.insert(.taskDone)
                }
            }
        }
        state.lastStates = states

        // 额度
        if let window = input.quota {
            let key = window.resetsAt?.timeIntervalSince1970
            if key != state.quotaWindowKey {
                state.quotaWindowKey = key
                state.quotaLevel = 0
            }
            if window.hasReset(at: now) {
                if state.quotaLevel >= 80 {
                    state.quotaLevel = 0
                    candidates.insert(.quotaReset)
                }
            } else if window.usedPercentage >= 95, state.quotaLevel < 95 {
                state.quotaLevel = 95
                candidates.insert(.quota95)
            } else if window.usedPercentage >= 80, state.quotaLevel < 80 {
                state.quotaLevel = 80
                candidates.insert(.quota80)
            }
        }

        let priority: [CompanionEvent] = [.quota95, .waitingLong, .quota80, .quotaReset, .taskDone, .longWork, .lateNight, .greeting]
        guard let chosen = priority.first(where: candidates.contains) else { return nil }

        if input.quietHours, hour >= 23 || hour < 8 { return nil }
        let urgent = chosen == .quota95 || chosen == .waitingLong
        if !urgent, let last = state.lastBubbleAt, now.timeIntervalSince(last) < bubbleCooldown { return nil }
        state.lastBubbleAt = now
        return chosen
    }
}
