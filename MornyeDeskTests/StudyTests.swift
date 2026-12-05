import Foundation
import Testing

private func tokyo(_ year: Int, _ month: Int, _ day: Int, _ hour: Int = 12, _ minute: Int = 0) -> Date {
    var components = DateComponents()
    components.year = year; components.month = month; components.day = day
    components.hour = hour; components.minute = minute
    return DeskFormat.tokyoCalendar.date(from: components)!
}

@Suite("你写的设置文件")
struct ConfigTests {

    @Test("各种写法都能认，写错的行跳过")
    func parse() {
        let text = """
        # 说明
        倒计时 2027-06-14 第一次考试
        截止：2027/1/10　网申　材料
        考试 第二次考试 2027年11月8日
        倒计时 2027-02-30 不存在的日子
        倒计时 明天 没有日期
        倒计时 2027-03-01
        生日　8月21日
        睡觉 23：30
        收件箱 ~/Notes/收件箱.md
        乱写的一行
        """
        let config = DeskConfig.parse(text)
        #expect(config.countdowns.map(\.name) == ["网申 材料", "第一次考试", "第二次考试"])
        #expect(config.countdowns.first?.date == tokyo(2027, 1, 10, 0))
        #expect(config.birthday == MonthDay(month: 8, day: 21))
        #expect(config.bedtime == ClockTime(hour: 23, minute: 30))
        #expect(config.inboxPath == (NSHomeDirectory() as NSString).appendingPathComponent("Notes/收件箱.md"))
    }

    @Test("模板里全是注释，读出来什么都没有")
    func template() {
        #expect(DeskConfig.parse(DeskConfig.template) == DeskConfig())
        #expect(Flashcard.parse(Flashcard.template).isEmpty)
    }

    @Test("日期、月日、时刻的边界", arguments: ["2027-13-01", "1999-01-01", "2027-1", "abc", ""])
    func badDates(token: String) {
        #expect(DeskConfig.date(from: token) == nil)
    }

    @Test("月日和时刻")
    func smallValues() {
        #expect(DeskConfig.monthDay(from: "08/21") == MonthDay(month: 8, day: 21))
        #expect(DeskConfig.monthDay(from: "13-1") == nil)
        #expect(DeskConfig.clock(from: "7:05") == ClockTime(hour: 7, minute: 5))
        #expect(DeskConfig.clock(from: "24:00") == nil)
        #expect(DeskConfig.parse("收件箱 相对/路径.md").inboxPath == nil)
    }
}

@Suite("单词卡")
struct FlashcardTests {

    @Test("竖线、箭头、Tab、全角竖线都能分开；缺一面的跳过")
    func parse() {
        let cards = Flashcard.parse("食べる | 吃\n見る → 看\n行く\t去\n来る｜来\n只有正面\n | 只有背面\n# 注释 | 不算")
        #expect(cards == [Flashcard(front: "食べる", back: "吃"), Flashcard(front: "見る", back: "看"),
                          Flashcard(front: "行く", back: "去"), Flashcard(front: "来る", back: "来")])
    }

    @Test("背面里可以再有竖线")
    func extraSeparator() {
        #expect(Flashcard.parse("A | B | C") == [Flashcard(front: "A", back: "B | C")])
    }
}

@Suite("倒计时提醒")
struct CountdownTests {
    private let exam = Countdown(name: "考试", date: tokyo(2027, 6, 14, 0))

    @Test("按东京时间算天数")
    func days() {
        #expect(CountdownNotice.daysLeft(until: exam.date, from: tokyo(2027, 6, 13, 23, 59)) == 1)
        #expect(CountdownNotice.daysLeft(until: exam.date, from: tokyo(2027, 6, 14, 0, 1)) == 0)
        #expect(CountdownNotice.daysLeft(until: exam.date, from: tokyo(2027, 6, 15)) == -1)
    }

    @Test("30、7、3、1 天和当天各提醒一次，不重复")
    func thresholds() {
        var notified: [String: Int] = [:]
        var said: [Int] = []
        var day = tokyo(2027, 4, 1)
        while day <= tokyo(2027, 6, 16) {
            if let hit = CountdownNotice.due([exam], now: day, notified: &notified) { said.append(hit.days) }
            if let again = CountdownNotice.due([exam], now: day, notified: &notified) { said.append(-100 - again.days) }
            day = day.addingTimeInterval(86400)
        }
        #expect(said == [30, 7, 3, 1, 0])
    }

    @Test("第一次装上时离考试 5 天：先提醒一次 5 天，之后接 3、1、0")
    func lateStart() {
        var notified: [String: Int] = [:]
        #expect(CountdownNotice.due([exam], now: tokyo(2027, 6, 9), notified: &notified)?.days == 5)
        #expect(CountdownNotice.due([exam], now: tokyo(2027, 6, 10), notified: &notified) == nil)
        #expect(CountdownNotice.due([exam], now: tokyo(2027, 6, 11), notified: &notified)?.days == 3)
    }

    @Test("最近的倒计时跳过已经过去的")
    func nearest() {
        let past = Countdown(name: "过去", date: tokyo(2027, 1, 1, 0))
        #expect(CountdownNotice.nearest([past, exam], now: tokyo(2027, 6, 1))?.countdown.name == "考试")
        #expect(CountdownNotice.nearest([past], now: tokyo(2027, 6, 1)) == nil)
        #expect(CountdownNotice.text(name: "考试", days: 0) == "今天就是「考试」了，加油。")
    }
}

@Suite("学习时长与小结")
struct StudyTrackerTests {

    @Test("看书网页笔记的时间算进去；游戏、离开电脑、睡眠唤醒都不算或只算一小段")
    func marking() {
        var tracker = StudyTracker()
        let start = tokyo(2026, 11, 26, 10)
        tracker.mark(now: start, activity: .read, idleSeconds: 0)
        tracker.mark(now: start.addingTimeInterval(60), activity: .read, idleSeconds: 0)        // +60
        tracker.mark(now: start.addingTimeInterval(120), activity: .game, idleSeconds: 0)       // +60（上一段是 read）
        tracker.mark(now: start.addingTimeInterval(180), activity: .read, idleSeconds: 0)       // 上一段是 game，不算
        tracker.mark(now: start.addingTimeInterval(240), activity: .read, idleSeconds: 300)     // 离开电脑，不算
        tracker.mark(now: start.addingTimeInterval(4000), activity: .write, idleSeconds: 0)     // 很久没标记，只算 90 秒
        #expect(tracker.today(start).reading == 210)
    }

    @Test("连续天数：今天没满不算断")
    func streak() {
        var tracker = StudyTracker()
        for offset in 1...3 {
            tracker.days[DeskFormat.dayKey(tokyo(2026, 11, 26).addingTimeInterval(Double(-offset) * 86400))] = DayStats(reading: 1800)
        }
        #expect(tracker.streak(now: tokyo(2026, 11, 26)) == 3)
        tracker.days[DeskFormat.dayKey(tokyo(2026, 11, 26))] = DayStats(reading: 2000)
        #expect(tracker.streak(now: tokyo(2026, 11, 26)) == 4)
        tracker.days[DeskFormat.dayKey(tokyo(2026, 11, 24))] = DayStats(reading: 100)
        #expect(tracker.streak(now: tokyo(2026, 11, 26)) == 2)
        #expect(tracker.studyDays == 3)
    }

    @Test("Claude 每轮只记一次")
    func claude() {
        var tracker = StudyTracker()
        let done = tokyo(2026, 11, 26, 15)
        tracker.addClaude(sessionID: "a", finishedAt: done, seconds: 600)
        tracker.addClaude(sessionID: "a", finishedAt: done, seconds: 600)
        tracker.addClaude(sessionID: "a", finishedAt: done.addingTimeInterval(900), seconds: 300)
        tracker.addClaude(sessionID: "b", finishedAt: done, seconds: 0)
        #expect(tracker.today(done).claudeSeconds == 900)
        #expect(tracker.today(done).claudeTurns == 2)
    }

    @Test("这一周从周一算起")
    func week() {
        var tracker = StudyTracker()
        // 2026-11-23 是周一，11-22 是周日
        tracker.days[DeskFormat.dayKey(tokyo(2026, 11, 22))] = DayStats(reading: 1000, focusCount: 9)
        tracker.days[DeskFormat.dayKey(tokyo(2026, 11, 23))] = DayStats(reading: 600, focusCount: 1)
        tracker.days[DeskFormat.dayKey(tokyo(2026, 11, 26))] = DayStats(reading: 1200, focusCount: 2)
        let week = tracker.week(now: tokyo(2026, 11, 26, 20))
        #expect(week.reading == 1800)
        #expect(week.focusCount == 3)
    }

    @Test("时长的说法")
    func duration() {
        #expect(StudyTracker.duration(59) == "0 分钟")
        #expect(StudyTracker.duration(45 * 60) == "45 分钟")
        #expect(StudyTracker.duration(2 * 3600) == "2 小时")
        #expect(StudyTracker.duration(130 * 60) == "2 小时 10 分")
    }

    @Test("可以存取")
    func codable() throws {
        var tracker = StudyTracker()
        tracker.addFocus(now: tokyo(2026, 11, 26))
        tracker.addClaude(sessionID: "a", finishedAt: tokyo(2026, 11, 26), seconds: 60)
        #expect(try JSONDecoder().decode(StudyTracker.self, from: JSONEncoder().encode(tracker)) == tracker)
    }
}

@Suite("番茄钟")
struct PomodoroTests {
    private let start = tokyo(2026, 11, 26, 10)

    @Test("25 分钟专注 → 5 分钟休息 → 结束")
    func cycle() {
        var pomodoro = Pomodoro()
        pomodoro.start(now: start)
        #expect(pomodoro.isFocusing)
        #expect(pomodoro.step(now: start.addingTimeInterval(24 * 60), activity: .none) == nil)
        #expect(pomodoro.step(now: start.addingTimeInterval(25 * 60), activity: .none) == .focusEnded)
        #expect(pomodoro.phase == .rest)
        #expect(pomodoro.step(now: start.addingTimeInterval(30 * 60), activity: .none) == .restEnded)
        #expect(pomodoro == Pomodoro())
    }

    @Test("专注时看视频或打游戏满 2 分钟提醒一次")
    func distracted() {
        var pomodoro = Pomodoro()
        pomodoro.start(now: start)
        #expect(pomodoro.step(now: start.addingTimeInterval(60), activity: .video) == nil)
        #expect(pomodoro.step(now: start.addingTimeInterval(179), activity: .video) == nil)
        #expect(pomodoro.step(now: start.addingTimeInterval(180), activity: .video) == .distracted)
        #expect(pomodoro.step(now: start.addingTimeInterval(400), activity: .game) == nil)
        // 切回来再切走也不再提醒
        #expect(pomodoro.step(now: start.addingTimeInterval(500), activity: .read) == nil)
        #expect(pomodoro.step(now: start.addingTimeInterval(800), activity: .game) == nil)
    }

    @Test("可以存取（重启后接着计时）")
    func codable() throws {
        var pomodoro = Pomodoro()
        pomodoro.start(now: start)
        #expect(try JSONDecoder().decode(Pomodoro.self, from: JSONEncoder().encode(pomodoro)) == pomodoro)
    }
}

@Suite("久坐、护眼、电量、做完通知、额度节奏")
struct WatchTests {
    private let start = tokyo(2026, 11, 26, 10)

    @Test("连续用 50 分钟提醒；中间离开 5 分钟算休息")
    func sitting() {
        var watch = ActiveWatch(interval: 50 * 60)
        var fired: [Int] = []
        for minute in 0...120 {
            let idle: TimeInterval = (60...65).contains(minute) ? 400 : 0
            if watch.step(now: start.addingTimeInterval(Double(minute) * 60), idleSeconds: idle) { fired.append(minute) }
        }
        #expect(fired == [50, 116])
    }

    @Test("电量：没插电 ≤20% 提醒一次，插电后重置")
    func battery() {
        var watch = BatteryWatch()
        #expect(watch.step(percent: 30, charging: false) == false)
        #expect(watch.step(percent: 20, charging: false) == true)
        #expect(watch.step(percent: 15, charging: false) == false)
        #expect(watch.step(percent: 15, charging: true) == false)
        #expect(watch.step(percent: 19, charging: false) == true)
        #expect(watch.step(percent: nil, charging: false) == false)
        #expect(BatteryWatch.isLow(percent: 10, charging: false))
        #expect(!BatteryWatch.isLow(percent: 10, charging: true))
    }

    private func session(_ id: String, _ state: SessionState, work: Double?) -> Session {
        Session(record: SessionRecord(id: id, source: .claudeCode, cwd: "/p/\(id)", state: state, tool: nil, detail: nil,
                                      startedAt: start, updatedAt: start, lastWorkSeconds: work), model: nil, contextUsedPercentage: nil)
    }

    @Test("做完通知：干了 5 分钟以上才通知，只通知一次")
    func done() {
        var watch = DoneWatch()
        #expect(watch.step(sessions: [session("a", .working, work: nil), session("b", .working, work: nil)]).isEmpty)
        let finished = watch.step(sessions: [session("a", .done, work: 600), session("b", .done, work: 60)])
        #expect(finished.map(\.id) == ["a"])
        #expect(watch.step(sessions: [session("a", .done, work: 600)]).isEmpty)
    }

    @Test("额度节奏：会超出才提醒，每周一次")
    func pace() {
        let reset = start.addingTimeInterval(86400)
        #expect(PaceNotice.shouldWarn(projection: 120, resetsAt: reset, warnedFor: nil))
        #expect(!PaceNotice.shouldWarn(projection: 120, resetsAt: reset, warnedFor: reset))
        #expect(!PaceNotice.shouldWarn(projection: 95, resetsAt: reset, warnedFor: nil))
        #expect(!PaceNotice.shouldWarn(projection: nil, resetsAt: reset, warnedFor: nil))
        #expect(PaceNotice.shouldWarn(projection: 120, resetsAt: reset.addingTimeInterval(7 * 86400), warnedFor: reset))
    }
}

@Suite("早安、晚安、周报")
struct BriefTests {

    @Test("早安一句话")
    func morning() {
        #expect(DailyBrief.morning(weather: .rain, rainChance: 80, countdown: ("考试", 12), weeklyRemaining: 32.4)
                == "早。今天下雨，降水概率 80%，记得带伞，离「考试」还有 12 天，本周额度还剩 32%。")
        #expect(DailyBrief.morning(weather: .clear, rainChance: 10, countdown: nil, weeklyRemaining: nil) == "早。今天晴。")
        #expect(DailyBrief.morning(weather: nil, rainChance: nil, countdown: nil, weeklyRemaining: nil) == "早。今天也一起慢慢来。")
    }

    @Test("晚安小结")
    func night() {
        #expect(DailyBrief.night(today: DayStats(reading: 5400, focusCount: 2, claudeSeconds: 3600, claudeTurns: 5))
                == "到睡觉时间了。今天看书网页笔记 1 小时 30 分，专注 2 次，Claude 干了 1 小时。晚安。")
        #expect(DailyBrief.night(today: DayStats()) == "到睡觉时间了。今天辛苦了，晚安。")
    }

    @Test("周报时间：周日 20 点以后")
    func weeklyTime() {
        #expect(DailyBrief.isWeeklyTime(tokyo(2026, 11, 29, 20)))
        #expect(!DailyBrief.isWeeklyTime(tokyo(2026, 11, 29, 19, 59)))
        #expect(!DailyBrief.isWeeklyTime(tokyo(2026, 11, 28, 21)))
        #expect(DailyBrief.weekly(week: DayStats(reading: 7200, focusCount: 3), streak: 4) == "这周看书网页笔记 2 小时，专注 3 次，已经连续 4 天。")
    }

    @Test("睡觉时间窗口可以跨过午夜")
    func bedtimeWindow() {
        let bed = ClockTime(hour: 23, minute: 30)
        #expect(DailyBrief.isBedtime(tokyo(2026, 11, 26, 23, 30), bedtime: bed))
        #expect(DailyBrief.isBedtime(tokyo(2026, 11, 27, 2, 29), bedtime: bed))
        #expect(!DailyBrief.isBedtime(tokyo(2026, 11, 27, 2, 30), bedtime: bed))
        #expect(!DailyBrief.isBedtime(tokyo(2026, 11, 26, 23, 0), bedtime: bed))
    }
}

@Suite("成长等级与配饰")
struct GrowthTests {

    @Test("积分对应等级和配饰")
    func levels() {
        #expect(Growth.level(studyDays: 0, focusCount: 0) == 1)
        #expect(Growth.level(studyDays: 1, focusCount: 2) == 2)
        #expect(Growth.level(studyDays: 5, focusCount: 5) == 3)
        #expect(Growth.level(studyDays: 20, focusCount: 10) == 4)
        #expect(Growth.accessory(level: 1) == nil)
        #expect(Growth.accessory(level: 2) == .scarf)
        #expect(Growth.accessory(level: 3) == .scarfAndBadge)
        #expect(Growth.accessory(level: 4) == .cape)
    }

    @Test("配饰、头巾、生日帽都在网格内，所有动作两帧都不越界")
    func bounds() {
        for pose in Pose.allCases {
            for accessory in [Accessory?.none] + Accessory.allCases.map(Optional.some) {
                for frame in 0...1 {
                    let look = Look(pose: pose, expression: .normal, time: .day, season: .autumn, weather: nil,
                                    festival: .birthday, accessory: accessory, headband: true)
                    for patch in Sprite.layers(look: look, frame: frame, blinking: false) {
                        #expect(patch.x >= 0 && patch.y >= 0 && patch.y + patch.rows.count <= Sprite.grid)
                        #expect(patch.rows.allSatisfy { patch.x + $0.count <= Sprite.grid })
                    }
                }
            }
        }
    }

    @Test("生日优先于其他节日；没写生日时照旧")
    func birthday() {
        let christmas = tokyo(2026, 12, 25)
        #expect(Festival.on(christmas, birthday: MonthDay(month: 12, day: 25)) == .birthday)
        #expect(Festival.on(christmas) == .christmas)
        #expect(Festival.on(tokyo(2026, 8, 21), birthday: MonthDay(month: 8, day: 21)) == .birthday)
    }

    @Test("电量低时犯困；害羞只靠手动")
    func expressions() {
        let noon = tokyo(2026, 11, 26, 12)
        #expect(Expression.resolve(now: noon, quotaRemaining: 50, justFinished: false, festival: nil, batteryLow: true) == .sleepy)
        #expect(Expression.allCases.contains(.shy))
    }
}
