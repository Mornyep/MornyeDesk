import Foundation
import Testing

private func at(_ seconds: TimeInterval) -> Date { Date(timeIntervalSince1970: seconds) }

private func tokyo(_ year: Int, _ month: Int, _ day: Int, hour: Int = 12) -> Date {
    var components = DateComponents()
    components.year = year; components.month = month; components.day = day; components.hour = hour
    return DeskFormat.tokyoCalendar.date(from: components)!
}

@Suite("动作：跟着 Claude 的状态和你在做的事")
struct PoseTests {

    @Test("等你确认最优先，不管你在做什么", arguments: UserActivity.allCases)
    func waitingWins(activity: UserActivity) {
        #expect(Pose.resolve(mood: .waiting, activity: activity, tool: "Bash", justFinished: true, hasSessions: true) == .raiseHand)
    }

    @Test("刚做完一件：庆祝，优先于你在做的事")
    func cheer() {
        #expect(Pose.resolve(mood: .idle, activity: .music, justFinished: true, hasSessions: true) == .cheer)
    }

    @Test("你在做的事各有动作")
    func activities() {
        let expected: [UserActivity: Pose] = [.music: .guitar, .video: .movie, .game: .game, .chat: .chat, .read: .read,
                                              .draw: .draw, .write: .write, .mail: .mail, .photo: .photo]
        for (activity, pose) in expected {
            #expect(Pose.resolve(mood: .working, activity: activity, tool: "Bash", hasSessions: true) == pose)
            #expect(Pose.resolve(mood: .idle, activity: activity) == pose)
        }
    }

    @Test("没有特别的活动时看 Claude 在用什么工具")
    func tools() {
        #expect(Pose.resolve(mood: .working, activity: .none, tool: nil, hasSessions: true) == .think)
        #expect(Pose.resolve(mood: .working, activity: .none, tool: "Grep", hasSessions: true) == .search)
        #expect(Pose.resolve(mood: .working, activity: .none, tool: "Read", hasSessions: true) == .search)
        #expect(Pose.resolve(mood: .working, activity: .none, tool: "Bash", hasSessions: true) == .hammer)
        #expect(Pose.resolve(mood: .working, activity: .none, tool: "Edit", hasSessions: true) == .pencil)
        #expect(Pose.resolve(mood: .working, activity: .none, tool: "mcp__x__y", hasSessions: true) == .laptop)
    }

    @Test("空闲：有会话就站着，没有会话就打盹")
    func idle() {
        #expect(Pose.resolve(mood: .idle, activity: .none, hasSessions: true) == .stand)
        #expect(Pose.resolve(mood: .idle, activity: .none, hasSessions: false) == .sleep)
    }

    @Test("按 bundleID 或 app 自己声明的分类识别")
    func classify() {
        #expect(UserActivity.classify(bundleID: "com.apple.Music", category: nil) == .music)
        #expect(UserActivity.classify(bundleID: "com.netease.163music", category: "public.app-category.utilities") == .music)
        #expect(UserActivity.classify(bundleID: "com.example.player", category: "public.app-category.music") == .music)
        #expect(UserActivity.classify(bundleID: "com.example.tv", category: "public.app-category.video") == .video)
        #expect(UserActivity.classify(bundleID: "com.example.rpg", category: "public.app-category.role-playing-games") == .game)
        #expect(UserActivity.classify(bundleID: "jp.naver.line.mac", category: nil) == .chat)
        #expect(UserActivity.classify(bundleID: "com.apple.Safari", category: nil) == .read)
        #expect(UserActivity.classify(bundleID: "md.obsidian", category: nil) == .write)
        #expect(UserActivity.classify(bundleID: "com.example.paint", category: "public.app-category.graphics-design") == .draw)
        #expect(UserActivity.classify(bundleID: "com.apple.mail", category: nil) == .mail)
        // 开发工具和终端不算“你的活动”，让 Claude 自己的状态显示出来
        #expect(UserActivity.classify(bundleID: "com.apple.dt.Xcode", category: "public.app-category.developer-tools") == .none)
        #expect(UserActivity.classify(bundleID: "com.apple.Terminal", category: "public.app-category.utilities") == .none)
        #expect(UserActivity.classify(bundleID: nil, category: nil) == .none)
    }
}

@Suite("表情、天色、季节")
struct EnvironmentTests {

    @Test("表情")
    func expression() {
        let noon = tokyo(2026, 11, 26, hour: 12)
        #expect(Expression.resolve(now: noon, quotaRemaining: 50, justFinished: false, festival: nil) == .normal)
        #expect(Expression.resolve(now: noon, quotaRemaining: 50, justFinished: true, festival: nil) == .happy)
        #expect(Expression.resolve(now: noon, quotaRemaining: 5, justFinished: false, festival: .christmas) == .happy)
        #expect(Expression.resolve(now: noon, quotaRemaining: 10, justFinished: false, festival: nil) == .worried)
        #expect(Expression.resolve(now: noon, quotaRemaining: nil, justFinished: false, festival: nil) == .normal)
        #expect(Expression.resolve(now: tokyo(2026, 11, 26, hour: 3), quotaRemaining: 50, justFinished: false, festival: nil) == .sleepy)
    }

    @Test("天色按东京时间分四段")
    func timeOfDay() {
        #expect(TimeOfDay.at(tokyo(2026, 11, 26, hour: 4)) == .night)
        #expect(TimeOfDay.at(tokyo(2026, 11, 26, hour: 5)) == .morning)
        #expect(TimeOfDay.at(tokyo(2026, 11, 26, hour: 10)) == .day)
        #expect(TimeOfDay.at(tokyo(2026, 11, 26, hour: 17)) == .evening)
        #expect(TimeOfDay.at(tokyo(2026, 11, 26, hour: 21)) == .night)
    }

    @Test("季节")
    func season() {
        #expect(Season.at(tokyo(2026, 3, 1)) == .spring)
        #expect(Season.at(tokyo(2026, 8, 31)) == .summer)
        #expect(Season.at(tokyo(2026, 11, 26)) == .autumn)
        #expect(Season.at(tokyo(2026, 12, 1)) == .winter)
        #expect(Season.at(tokyo(2027, 2, 28)) == .winter)
    }
}

@Suite("节日装扮")
struct FestivalTests {

    @Test("公历节日")
    func gregorian() {
        #expect(Festival.on(tokyo(2027, 1, 1)) == .newYear)
        #expect(Festival.on(tokyo(2027, 1, 3)) == .newYear)
        #expect(Festival.on(tokyo(2027, 1, 4)) == nil)
        #expect(Festival.on(tokyo(2027, 2, 14)) == .valentine)
        #expect(Festival.on(tokyo(2027, 7, 7)) == .tanabata)
        #expect(Festival.on(tokyo(2026, 10, 31)) == .halloween)
        #expect(Festival.on(tokyo(2026, 12, 24)) == .christmas)
        #expect(Festival.on(tokyo(2026, 12, 25)) == .christmas)
        #expect(Festival.on(tokyo(2026, 12, 26)) == nil)
    }

    @Test("农历节日：2027 年春节是 2 月 6 日，2026 年中秋是 9 月 25 日")
    func lunar() {
        #expect(Festival.on(tokyo(2027, 2, 5)) == .springFestival)   // 除夕
        #expect(Festival.on(tokyo(2027, 2, 6)) == .springFestival)   // 初一
        #expect(Festival.on(tokyo(2027, 2, 8)) == .springFestival)   // 初三
        #expect(Festival.on(tokyo(2027, 2, 9)) == nil)
        #expect(Festival.on(tokyo(2026, 9, 25)) == .midAutumn)
        #expect(Festival.on(tokyo(2026, 9, 26)) == nil)
    }

    @Test("平常日子没有装扮")
    func ordinaryDay() {
        #expect(Festival.on(tokyo(2026, 11, 26)) == nil)
    }

    @Test("按东京时间换日：东京 12 月 24 日 0 点整就是圣诞装扮")
    func tokyoBoundary() {
        #expect(Festival.on(tokyo(2026, 12, 23, hour: 23)) == nil)
        #expect(Festival.on(tokyo(2026, 12, 24, hour: 0)) == .christmas)
    }
}

@Suite("像素小人的数据")
struct SpriteTests {

    @Test("所有像素块（含呼吸下沉的第二帧）都在 18×18 网格内，且只用调色板里的字符")
    func patchesAreValid() {
        var all = Set<SpritePatch>()
        for look in Sprite.allLooks(includeWeather: true, includeFestival: true) {
            for frame in 0...1 {
                all.formUnion(Sprite.layers(look: look, frame: frame, blinking: false))
                all.formUnion(Sprite.layers(look: look, frame: frame, blinking: true))
            }
        }
        #expect(all.count > 60)
        for patch in all {
            #expect(patch.x >= 0 && patch.y >= 0, "越界 \(patch)")
            #expect(patch.y + patch.rows.count <= Sprite.grid, "越界 \(patch)")
            for row in patch.rows {
                #expect(patch.x + row.count <= Sprite.grid, "越界 \(patch)")
                for character in row where character != "." {
                    #expect(Sprite.paletteKeys.contains(character), "未知字符 \(character)")
                }
            }
        }
    }

    @Test("不算天气和节日，画出来互不相同的样子也超过 1000 种")
    func moreThanAThousandLooksWithoutWeather() {
        let pictures = Set(Sprite.allLooks(includeWeather: false, includeFestival: false)
            .map { Sprite.layers(look: $0, frame: 0, blinking: false) })
        #expect(pictures.count >= 1000, "实际 \(pictures.count) 种")
    }

    @Test("加上天气和节日后超过两万种")
    func totalLooks() {
        let pictures = Set(Sprite.allLooks(includeWeather: true, includeFestival: true)
            .map { Sprite.layers(look: $0, frame: 0, blinking: false) })
        #expect(pictures.count >= 20_000, "实际 \(pictures.count) 种")
    }

    @Test("每个动作的两帧都不一样", arguments: Pose.allCases)
    func framesDiffer(pose: Pose) {
        let look = Look(pose: pose, expression: .normal, time: .day, season: .autumn, weather: nil, festival: nil)
        #expect(Sprite.layers(look: look, frame: 0, blinking: false) != Sprite.layers(look: look, frame: 1, blinking: false))
    }

    @Test("同一个动作下，四种表情画出来各不相同", arguments: Pose.allCases.filter { $0 != .sleep })
    func expressionsDiffer(pose: Pose) {
        let faces = Set(Expression.allCases.map { expression in
            Sprite.layers(look: Look(pose: pose, expression: expression, time: .day, season: .autumn, weather: nil, festival: nil),
                          frame: 0, blinking: false)
        })
        #expect(faces.count == Expression.allCases.count)
    }

    @Test("打盹不呼吸也不分表情；看视频戴眼镜；眨眼时闭眼")
    func faces() {
        #expect(Sprite.face(pose: .sleep, expression: .happy, blinking: false) == Sprite.face(pose: .sleep, expression: .worried, blinking: false))
        let sleep = Look(pose: .sleep, expression: .normal, time: .day, season: .autumn, weather: nil, festival: nil)
        #expect(Sprite.layers(look: sleep, frame: 1, blinking: false).contains(Sprite.upperBody[0]))
        #expect(Sprite.face(pose: .movie, expression: .normal, blinking: false).contains(SpritePatch(3, 8, ["KRRKKKKBBK", ".RR....BB."])))
        #expect(Sprite.face(pose: .stand, expression: .normal, blinking: true).first == SpritePatch(4, 9, ["KK....KK"]))
    }

    @Test("腿和季节不跟着呼吸动")
    func breathingKeepsFeet() {
        let look = Look(pose: .stand, expression: .normal, time: .day, season: .winter, weather: nil, festival: nil)
        let second = Sprite.layers(look: look, frame: 1, blinking: false)
        #expect(second.contains(Sprite.legs[0]))
        #expect(second.contains(Sprite.ground(for: .winter)[0]))
        #expect(!second.contains(Sprite.upperBody[0]))
        #expect(second.contains(Sprite.upperBody[0].shifted(dy: 1)))
    }
}

@Suite("两个圆环显示什么")
struct GaugeTests {

    private func window(_ used: Double, resets: TimeInterval = 9000) -> RateWindow {
        RateWindow(usedPercentage: used, resetsAt: at(resets), observedAt: at(100))
    }

    private func summary(context: Double?) -> DeskSummary {
        let record = SessionRecord(id: "a", source: .claudeCode, cwd: "/p/a", state: .working, tool: nil, detail: nil,
                                   startedAt: at(1), updatedAt: at(100), lastWorkSeconds: nil)
        let meters = context.map { ["a": SessionMeter(cwd: "/p/a", model: "Opus", contextUsedPercentage: $0, observedAt: at(100))] } ?? [:]
        return DeskSummary.make(records: [record], meters: meters, now: at(200))
    }

    @Test("只有本周一个窗口的套餐：只画一个圆环，不拿上下文凑数")
    func weeklyOnly() {
        var usage = UsageSnapshot.empty
        usage.sevenDay = window(41)
        let gauges = Gauge.pair(usage: usage, summary: summary(context: 30), now: at(200))
        #expect(gauges.map(\.title) == ["本周"])
        #expect(gauges[0].remaining == 59)
    }

    @Test("有两个额度窗口时就显示这两个")
    func twoWindows() {
        var usage = UsageSnapshot.empty
        usage.sevenDay = window(41)
        usage.fiveHour = window(10)
        usage.spendLimit = window(62)
        let gauges = Gauge.pair(usage: usage, summary: summary(context: 30), now: at(200))
        #expect(gauges.map(\.title) == ["本周", "5 小时"])
    }

    @Test("本周 + 花费上限")
    func weeklyAndSpend() {
        var usage = UsageSnapshot.empty
        usage.sevenDay = window(41)
        usage.spendLimit = window(62.8)
        let gauges = Gauge.pair(usage: usage, summary: .empty, now: at(200))
        #expect(gauges.map(\.title) == ["本周", "花费上限"])
        #expect(abs((gauges[1].remaining ?? 0) - 37.2) < 0.001)
    }

    @Test("什么读数都没有时是一个空圆环")
    func empty() {
        let gauges = Gauge.pair(usage: .empty, summary: .empty, now: at(200))
        #expect(gauges.count == 1)
        #expect(gauges[0].remaining == nil)
    }

    @Test("窗口已过重置时间：显示满额并标记已重置")
    func resetWindow() {
        var usage = UsageSnapshot.empty
        usage.sevenDay = window(90, resets: 150)
        let gauges = Gauge.pair(usage: usage, summary: .empty, now: at(200))
        #expect(gauges[0].remaining == 100)
        #expect(gauges[0].hasReset)
    }

    @Test("小圆环和额度提醒看用得最多的那个窗口")
    func tightest() {
        var usage = UsageSnapshot.empty
        usage.sevenDay = window(41)
        usage.spendLimit = window(80)
        #expect(usage.tightest(at: at(200))?.usedPercentage == 80)
        #expect(UsageSnapshot.empty.tightest(at: at(200)) == nil)
    }
}
