import Foundation
import Testing

@Suite("陪伴话语的触发规则")
struct CompanionTests {

    /// 2026-11-26 14:00 JST
    private let afternoon = Date(timeIntervalSince1970: 1_795_651_200 + 5 * 3600)
    /// 2026-11-27 02:00 JST
    private var lateNight: Date { afternoon.addingTimeInterval(12 * 3600) }

    private func session(_ id: String, _ state: SessionState, at date: Date, lastWork: Double? = nil) -> Session {
        Session(record: SessionRecord(id: id, source: .claudeCode, cwd: "/p/\(id)", state: state, tool: nil, detail: nil,
                                      startedAt: date, updatedAt: date, lastWorkSeconds: lastWork),
                model: nil, contextUsedPercentage: nil)
    }

    private func input(_ now: Date, _ sessions: [Session], fiveHour: RateWindow? = nil, quiet: Bool = false) -> CompanionInput {
        let mood: Mood = sessions.contains { $0.state == .waiting } ? .waiting
            : sessions.contains { $0.state == .working } ? .working : .idle
        return CompanionInput(now: now, mood: mood, sessions: sessions, quota: fiveHour, quietHours: quiet, userActive: true)
    }

    @Test("你不在电脑前时不打招呼，有会话在跑也一样")
    func silentWhenAway() {
        var state = CompanionState()
        var away = input(afternoon, [session("a", .working, at: afternoon)])
        away.userActive = false
        #expect(CompanionEngine.step(state: &state, input: away) == nil)
    }

    @Test("凌晨 1 点的会话不会用掉第二天早上的招呼")
    func lateNightDoesNotConsumeMorning() {
        var state = CompanionState()
        state.lastGreetingDay = CompanionEngine.greetingKey(afternoon)
        let oneAM = afternoon.addingTimeInterval(11 * 3600)       // 第二天 01:00
        #expect(CompanionEngine.step(state: &state, input: input(oneAM, [session("a", .working, at: oneAM)])) != .greeting)
        let eightAM = afternoon.addingTimeInterval(18 * 3600)     // 第二天 08:00
        #expect(CompanionEngine.step(state: &state, input: input(eightAM, [])) == .greeting)
    }

    @Test("旧版本存下的日期格式不会挡住新的招呼")
    func oldKeyFormat() {
        var state = CompanionState()
        state.lastGreetingDay = DeskFormat.dayKey(afternoon)
        #expect(CompanionEngine.step(state: &state, input: input(afternoon, [])) == .greeting)
    }

    @Test("当天第一次有会话打招呼，同一天只一次")
    func greetingOncePerDay() {
        var state = CompanionState()
        let sessions = [session("a", .working, at: afternoon)]
        #expect(CompanionEngine.step(state: &state, input: input(afternoon, sessions)) == .greeting)
        #expect(CompanionEngine.step(state: &state, input: input(afternoon.addingTimeInterval(3600), sessions)) == nil)
        let nextDay = afternoon.addingTimeInterval(24 * 3600)
        #expect(CompanionEngine.step(state: &state, input: input(nextDay, [session("a", .idle, at: nextDay)])) == .greeting)
    }

    @Test("旧的“连续干活 90 分钟”不再触发（由久坐提醒代替）")
    func longWorkRetired() {
        var state = CompanionState()
        state.lastGreetingDay = CompanionEngine.greetingKey(afternoon)
        for minute in stride(from: 0, through: 180, by: 5) {
            let now = afternoon.addingTimeInterval(Double(minute) * 60)
            #expect(CompanionEngine.step(state: &state, input: input(now, [session("a", .working, at: now)])) != .longWork)
        }
    }

    @Test("你开始用电脑就打招呼，不必等 Claude 有会话")
    func greetingOnUserActivity() {
        var state = CompanionState()
        var quiet = input(afternoon, [])
        quiet.userActive = false
        #expect(CompanionEngine.step(state: &state, input: quiet) == nil)
        quiet.userActive = true
        #expect(CompanionEngine.step(state: &state, input: quiet) == .greeting)
    }

    @Test("设了睡觉时间：到点说一次晚安，跨过午夜也只说一次")
    func bedtime() {
        var state = CompanionState()
        // afternoon 是 14:00 JST；睡觉时间 23:30
        let bed = ClockTime(hour: 23, minute: 30)
        func step(_ hours: Double, active: Bool = true) -> CompanionEvent? {
            var value = input(afternoon.addingTimeInterval(hours * 3600), [])
            value.userActive = active
            value.bedtime = bed
            return CompanionEngine.step(state: &state, input: value)
        }
        state.lastGreetingDay = CompanionEngine.greetingKey(afternoon)
        #expect(step(9) == nil)                 // 23:00
        #expect(step(9.6) == .lateNight)        // 23:36
        state.lastGreetingDay = CompanionEngine.greetingKey(afternoon.addingTimeInterval(11 * 3600))
        #expect(step(11) == nil)                // 01:00 已经说过
        #expect(step(33.6) == .lateNight)       // 第二天 23:36
    }

    @Test("设了睡觉时间但没在用电脑：不说")
    func bedtimeIdle() {
        var state = CompanionState()
        state.lastGreetingDay = CompanionEngine.greetingKey(afternoon)
        var value = input(afternoon.addingTimeInterval(9.6 * 3600), [])
        value.bedtime = ClockTime(hour: 23, minute: 30)
        value.userActive = false
        #expect(CompanionEngine.step(state: &state, input: value) == nil)
    }

    @Test("深夜还在跑：每晚一次")
    func lateNightOnce() {
        var state = CompanionState()
        state.lastGreetingDay = CompanionEngine.greetingKey(lateNight)
        let sessions = [session("a", .working, at: lateNight)]
        #expect(CompanionEngine.step(state: &state, input: input(lateNight, sessions)) == .lateNight)
        #expect(CompanionEngine.step(state: &state, input: input(lateNight.addingTimeInterval(1800), sessions)) == nil)
    }

    @Test("深夜但没有在干活时不说")
    func lateNightIdle() {
        var state = CompanionState()
        state.lastGreetingDay = CompanionEngine.greetingKey(lateNight)
        #expect(CompanionEngine.step(state: &state, input: input(lateNight, [session("a", .done, at: lateNight)])) == nil)
    }

    @Test("等确认满 3 分钟提醒一次；确认后重新计")
    func waitingLong() {
        var state = CompanionState()
        state.lastGreetingDay = CompanionEngine.greetingKey(afternoon)
        func step(_ offset: TimeInterval, _ sessionState: SessionState) -> CompanionEvent? {
            let now = afternoon.addingTimeInterval(offset)
            return CompanionEngine.step(state: &state, input: input(now, [session("a", sessionState, at: now)]))
        }
        #expect(step(0, .waiting) == nil)
        #expect(step(179, .waiting) == nil)
        #expect(step(180, .waiting) == .waitingLong)
        #expect(step(400, .waiting) == nil)
        #expect(step(410, .working) == nil)
        #expect(step(420, .waiting) == nil)
        // 第二次等待不受 5 分钟冷却限制
        #expect(step(600, .waiting) == .waitingLong)
    }

    @Test("任务跑完：干了至少 2 分钟才庆祝")
    func taskDone() {
        var state = CompanionState()
        state.lastGreetingDay = CompanionEngine.greetingKey(afternoon)
        _ = CompanionEngine.step(state: &state, input: input(afternoon, [session("a", .working, at: afternoon)]))
        let later = afternoon.addingTimeInterval(200)
        #expect(CompanionEngine.step(state: &state, input: input(later, [session("a", .done, at: later, lastWork: 200)])) == .taskDone)
        // 状态没变就不重复
        #expect(CompanionEngine.step(state: &state, input: input(later.addingTimeInterval(700), [session("a", .done, at: later, lastWork: 200)])) == nil)
    }

    @Test("很短的一轮不庆祝")
    func shortTaskSilent() {
        var state = CompanionState()
        state.lastGreetingDay = CompanionEngine.greetingKey(afternoon)
        _ = CompanionEngine.step(state: &state, input: input(afternoon, [session("a", .working, at: afternoon)]))
        let later = afternoon.addingTimeInterval(30)
        #expect(CompanionEngine.step(state: &state, input: input(later, [session("a", .done, at: later, lastWork: 30)])) == nil)
    }

    @Test("额度 80% 和 95% 各提醒一次，重置后再说一声")
    func quota() {
        var state = CompanionState()
        state.lastGreetingDay = CompanionEngine.greetingKey(afternoon)
        let resets = afternoon.addingTimeInterval(3 * 3600)
        func step(_ offset: TimeInterval, _ used: Double) -> CompanionEvent? {
            let now = afternoon.addingTimeInterval(offset)
            let window = RateWindow(usedPercentage: used, resetsAt: resets, observedAt: now)
            return CompanionEngine.step(state: &state, input: input(now, [], fiveHour: window))
        }
        #expect(step(0, 50) == nil)
        #expect(step(60, 81) == .quota80)
        #expect(step(120, 85) == nil)
        // 95% 不受冷却限制
        #expect(step(180, 96) == .quota95)
        #expect(step(240, 99) == nil)
        #expect(step(3 * 3600 + 400, 99) == .quotaReset)
        #expect(step(3 * 3600 + 800, 99) == nil)
    }

    @Test("没提醒过的窗口重置时不说话")
    func quotaResetSilentWithoutWarning() {
        var state = CompanionState()
        state.lastGreetingDay = CompanionEngine.greetingKey(afternoon)
        let window = RateWindow(usedPercentage: 40, resetsAt: afternoon.addingTimeInterval(-10), observedAt: afternoon.addingTimeInterval(-600))
        #expect(CompanionEngine.step(state: &state, input: input(afternoon, [], fiveHour: window)) == nil)
    }

    @Test("新窗口开始后重新计提醒")
    func quotaNewWindow() {
        var state = CompanionState()
        let first = RateWindow(usedPercentage: 90, resetsAt: afternoon.addingTimeInterval(600), observedAt: afternoon)
        #expect(CompanionEngine.step(state: &state, input: input(afternoon, [], fiveHour: first)) == .quota80)
        let later = afternoon.addingTimeInterval(7200)
        let second = RateWindow(usedPercentage: 82, resetsAt: later.addingTimeInterval(5 * 3600), observedAt: later)
        #expect(CompanionEngine.step(state: &state, input: input(later, [], fiveHour: second)) == .quota80)
    }

    @Test("5 分钟内不连着说两句（不紧急的场合）")
    func cooldown() {
        var state = CompanionState()
        #expect(CompanionEngine.step(state: &state, input: input(afternoon, [session("a", .working, at: afternoon)])) == .greeting)
        let soon = afternoon.addingTimeInterval(120)
        let window = RateWindow(usedPercentage: 82, resetsAt: afternoon.addingTimeInterval(9000), observedAt: soon)
        #expect(CompanionEngine.step(state: &state, input: input(soon, [session("a", .working, at: soon)], fiveHour: window)) == nil)
    }

    @Test("安静时段（23:00–8:00）不说话")
    func quietHours() {
        var state = CompanionState()
        let sessions = [session("a", .working, at: lateNight)]
        #expect(CompanionEngine.step(state: &state, input: input(lateNight, sessions, quiet: true)) == nil)
        // 白天照常
        var dayState = CompanionState()
        #expect(CompanionEngine.step(state: &dayState, input: input(afternoon, [session("a", .working, at: afternoon)], quiet: true)) == .greeting)
    }

    @Test("同时满足多个场合时只说最要紧的")
    func priority() {
        var state = CompanionState()
        let window = RateWindow(usedPercentage: 97, resetsAt: afternoon.addingTimeInterval(9000), observedAt: afternoon)
        #expect(CompanionEngine.step(state: &state, input: input(afternoon, [session("a", .working, at: afternoon)], fiveHour: window)) == .quota95)
    }

    @Test("状态可以存取")
    func stateCodable() throws {
        var state = CompanionState()
        _ = CompanionEngine.step(state: &state, input: input(afternoon, [session("a", .working, at: afternoon)]))
        let decoded = try JSONDecoder().decode(CompanionState.self, from: JSONEncoder().encode(state))
        #expect(decoded == state)
    }
}
