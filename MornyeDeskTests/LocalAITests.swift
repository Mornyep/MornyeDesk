import Foundation
import Testing

private let t0 = Date(timeIntervalSince1970: 1_800_000_000)
private func win(_ title: String?, app: String = "Preview", bundle: String? = "com.apple.Preview") -> WindowSnapshot {
    WindowSnapshot(appName: app, bundleID: bundle, title: title)
}

struct PrivacyFilterTests {
    @Test func blocksPasswordAppsAndPrivateWindows() {
        #expect(PrivacyFilter.filter(win("登录项", app: "钥匙串访问", bundle: "com.apple.keychainaccess")) == nil)
        #expect(PrivacyFilter.filter(win("Vault", app: "1Password", bundle: "com.1password.1password")) == nil)
        #expect(PrivacyFilter.filter(win("新标签页 — 无痕浏览", app: "Safari", bundle: "com.apple.Safari")) == nil)
        #expect(PrivacyFilter.filter(win("New Tab - Incognito", app: "Chrome", bundle: "com.google.Chrome")) == nil)
    }

    @Test func chatAppsKeepOnlyAppName() {
        let result = PrivacyFilter.filter(win("张三", app: "微信", bundle: "com.tencent.xinWeChat"))
        #expect(result?.appName == "微信")
        #expect(result?.title == nil)
    }

    @Test func normalWindowsKeepTrimmedTitle() {
        let result = PrivacyFilter.filter(win("  EJU 数学.pdf  "))
        #expect(result?.title == "EJU 数学.pdf")
        #expect(PrivacyFilter.filter(win(String(repeating: "长", count: 300)))?.title?.count == 120)
    }
}

struct ObservationLogTests {
    @Test func mergesSameWindowAndTracksDwell() {
        var log = ObservationLog()
        log.record(win("a.pdf"), at: t0)
        log.record(win("a.pdf"), at: t0.addingTimeInterval(120))
        log.record(win("a.pdf"), at: t0.addingTimeInterval(240))
        #expect(log.entries.count == 1)
        #expect(log.currentDwell == 240)
        log.record(win("b.pdf"), at: t0.addingTimeInterval(360))
        #expect(log.entries.count == 2)
        #expect(log.currentDwell == 0)
    }

    @Test func gapBreaksDwellAndOldEntriesExpire() {
        var log = ObservationLog()
        log.record(win("a.pdf"), at: t0)
        log.record(win("a.pdf"), at: t0.addingTimeInterval(20 * 60))   // 中间离开了 20 分钟
        #expect(log.entries.count == 2)
        log.record(win("b"), at: t0.addingTimeInterval(90 * 60))
        #expect(log.entries.allSatisfy { t0.addingTimeInterval(90 * 60).timeIntervalSince($0.end) <= ObservationLog.keep })
    }

    @Test func continuousActiveStopsAtGap() {
        var log = ObservationLog()
        log.record(win("x"), at: t0)
        log.record(win("y"), at: t0.addingTimeInterval(20 * 60))      // 空档 > 5 分钟
        log.record(win("y"), at: t0.addingTimeInterval(22 * 60))
        log.record(win("z"), at: t0.addingTimeInterval(24 * 60))
        #expect(log.continuousActive(now: t0.addingTimeInterval(24 * 60)) == 4 * 60)
    }

    @Test func digestNeverShowsHiddenTitles() {
        var log = ObservationLog()
        log.record(PrivacyFilter.filter(win("张三", app: "微信", bundle: "com.tencent.xinWeChat"))!, at: t0)
        #expect(log.digest().allSatisfy { !$0.contains("张三") })
    }
}

struct ObserverRulesTests {
    private func stuckLog(minutes: Int) -> ObservationLog {
        var log = ObservationLog()
        for step in stride(from: 0, through: minutes, by: 2) {
            log.record(win("难题.pdf"), at: t0.addingTimeInterval(Double(step) * 60))
        }
        return log
    }

    @Test func stuckAfterTwentyMinutesOnce() {
        var rules = ObserverRules()
        let now = t0.addingTimeInterval(20 * 60)
        let first = rules.pick(log: stuckLog(minutes: 20), now: now, hour: 15, focusing: false, activity: .read, awayFor: nil)
        #expect(first == .stuck(title: "难题.pdf", minutes: 20))
        #expect(first?.offersHelp == true)
        // 同一件事 30 分钟内不再说。
        let again = rules.pick(log: stuckLog(minutes: 22), now: now.addingTimeInterval(120), hour: 15, focusing: false, activity: .read, awayFor: nil)
        #expect(again == nil)
        let later = rules.pick(log: stuckLog(minutes: 52), now: now.addingTimeInterval(31 * 60), hour: 15, focusing: false, activity: .read, awayFor: nil)
        #expect(later == .stuck(title: "难题.pdf", minutes: 52))
    }

    @Test func nothingToSayWhenShortDwell() {
        var rules = ObserverRules()
        #expect(rules.pick(log: stuckLog(minutes: 10), now: t0.addingTimeInterval(600), hour: 15, focusing: false, activity: .read, awayFor: nil) == nil)
    }

    @Test func distractedOnlyWhileFocusing() {
        var log = ObservationLog()
        log.record(win("视频", app: "IINA", bundle: "com.colliderli.iina"), at: t0)
        var rules = ObserverRules()
        #expect(rules.pick(log: log, now: t0, hour: 15, focusing: false, activity: .video, awayFor: nil) == nil)
        #expect(rules.pick(log: log, now: t0, hour: 15, focusing: true, activity: .video, awayFor: nil) == .distracted(app: "IINA"))
    }

    @Test func videoSiteInBrowserCountsAsDistraction() {
        var log = ObservationLog()
        log.record(win("【学习区】某视频_哔哩哔哩_bilibili", app: "Safari", bundle: "com.apple.Safari"), at: t0)
        var rules = ObserverRules()
        #expect(rules.pick(log: log, now: t0, hour: 15, focusing: true, activity: .read, awayFor: nil) == .distracted(app: "Safari"))
        var reading = ObservationLog()
        reading.record(win("EJU 过去问 - Google 搜索", app: "Safari", bundle: "com.apple.Safari"), at: t0)
        var calm = ObserverRules()
        #expect(calm.pick(log: reading, now: t0, hour: 15, focusing: true, activity: .read, awayFor: nil) == nil)
    }

    @Test func welcomeBackAndLateNight() {
        var log = ObservationLog()
        log.record(win("x"), at: t0)
        var rules = ObserverRules()
        #expect(rules.pick(log: log, now: t0, hour: 15, focusing: false, activity: .none, awayFor: 20 * 60) == .welcomeBack(minutes: 20))
        #expect(rules.pick(log: log, now: t0, hour: 2, focusing: false, activity: .none, awayFor: nil) == .lateNight(hour: 2))
        #expect(rules.pick(log: log, now: t0, hour: 2, focusing: false, activity: .none, awayFor: nil) == nil)
    }
}

struct DayTallyTests {
    @Test func resetsOnNewDayAndHidesChatTitles() {
        var tally = DayTally()
        tally.add(win("a.pdf"), minutes: 2, day: "2026-11-27")
        tally.add(win(nil, app: "微信", bundle: "com.tencent.xinWeChat"), minutes: 2, day: "2026-11-27")
        #expect(tally.totalMinutes == 4)
        #expect(tally.digest().contains("Preview · a.pdf"))
        tally.add(win("b.pdf"), minutes: 2, day: "2026-11-28")
        #expect(tally.totalMinutes == 2)
        #expect(!tally.digest().contains("a.pdf"))
    }
}

struct TypingTrackerTests {
    @Test func commitsWhenFieldClearsAfterSend() {
        var tracker = TypingTracker()
        #expect(tracker.step(element: 1, value: "话说") == nil)
        #expect(tracker.step(element: 1, value: "话说明天几点") == nil)
        #expect(tracker.step(element: 1, value: "") == "话说明天几点")
    }

    @Test func commitsWhenLeavingField() {
        var tracker = TypingTracker()
        _ = tracker.step(element: 1, value: "今日はありがとうございました")
        #expect(tracker.step(element: 2, value: "") == "今日はありがとうございました")
        #expect(tracker.step(element: nil, value: nil) == nil)
    }

    @Test func ignoresShortTextAndRepeats() {
        var tracker = TypingTracker()
        _ = tracker.step(element: 1, value: "好的")
        #expect(tracker.step(element: 1, value: "") == nil)
        _ = tracker.step(element: 1, value: "这段笔记写好了")
        #expect(tracker.step(element: 2, value: nil) == "这段笔记写好了")
        _ = tracker.step(element: 1, value: "这段笔记写好了")
        #expect(tracker.step(element: 2, value: nil) == nil)
    }

    @Test func typingMoreNeverCommits() {
        var tracker = TypingTracker()
        var text = ""
        for character in "一个字一个字地打出来" {
            text.append(character)
            #expect(tracker.step(element: 1, value: text) == nil)
        }
    }

    @Test func passwordFieldValuesAreNeverSeen() {
        // 密码框由读取层传入 nil；从密码框离开时没有任何东西被交出去。
        var tracker = TypingTracker()
        #expect(tracker.step(element: 9, value: nil) == nil)
        #expect(tracker.step(element: 1, value: "") == nil)
    }
}

struct StyleRedactorTests {
    @Test func scrubsContactsNumbersAndSecrets() {
        let text = "发到 me@example.com 或打 090-1234-5678，网址 https://x.com/a?b=1，@snow_dev，学号 20261127，key sk-abcdefghijklmnop"
        let out = StyleRedactor.scrub(text)
        #expect(!out.contains("example.com"))
        #expect(!out.contains("5678"))
        #expect(!out.contains("https"))
        #expect(!out.contains("snow_dev"))
        #expect(!out.contains("20261127"))
        #expect(!out.contains("abcdefghijklmnop"))
        #expect(!StyleRedactor.looksSensitive(out))
        #expect(out.hasPrefix("发到 "))
    }

    @Test func scrubsSchemelessURLs() {
        let out = StyleRedactor.scrub("看下 github.com/snow/repo 和 example.co.jp")
        #expect(!out.contains("github"))
        #expect(!out.contains("example"))
        #expect(!StyleRedactor.looksSensitive(out))
        #expect(StyleRedactor.looksSensitive("去 abc.dev 看看"))
    }

    @Test func notesLaunchersAreSkipped() {
        #expect(!StyleScene.shouldCollect(bundleID: "com.apple.Notes"))
        #expect(!StyleScene.shouldCollect(bundleID: "md.obsidian"))
        #expect(!StyleScene.shouldCollect(bundleID: "com.raycast.macos"))
        #expect(!StyleScene.shouldCollect(bundleID: "com.apple.Spotlight"))
    }

    @Test func keepsOrdinaryWriting() {
        let text = "额 估计明天去不了 下周吧"
        #expect(StyleRedactor.scrub(text) == text)
        #expect(!StyleRedactor.looksSensitive(text))
    }

    @Test func flagsPasswordsAndRejectsRewrites() {
        #expect(StyleRedactor.looksSensitive("我的密码是 hunter"))
        #expect(StyleRedactor.plausible(original: "话说明天几点集合", redacted: "话说明天几点集合"))
        #expect(!StyleRedactor.plausible(original: "话说明天几点在【地点】集合然后一起去吃饭", redacted: "集合"))
    }

    @Test func replacesOnlySpansThatExist() {
        let text = "话说明天和小林去新宿吃拉面吧"
        let out = StyleRedactor.replace(in: text, spans: [(["小林", "不存在", "王"], "【人名】"), (["新宿"], "【地点】")])
        #expect(out == "话说明天和【人名】去【地点】吃拉面吧")
        // 长的先换：不会把“早稻田大学”换成“早稻田【机构】”。
        let org = StyleRedactor.replace(in: "早稻田大学的课", spans: [(["大学", "早稻田大学"], "【机构】")])
        #expect(org == "【机构】的课")
    }

    @Test func sceneAndCollectRules() {
        #expect(StyleScene.of(bundleID: "com.tencent.xinWeChat") == .chat)
        #expect(StyleScene.of(bundleID: "com.apple.mail") == .mail)
        #expect(StyleScene.of(bundleID: "com.anthropic.claudefordesktop") == .ai)
        #expect(!StyleScene.shouldCollect(bundleID: "com.apple.Terminal"))
        #expect(!StyleScene.shouldCollect(bundleID: "com.apple.keychainaccess"))
        #expect(StyleScene.shouldCollect(bundleID: "jp.naver.line.mac"))
    }

    @Test func sampleLineIsOneLine() {
        let line = StyleSampleFormat.line(scene: .chat, language: "zh", text: "第一行\n第二行")
        #expect(line == "- [聊天·zh] 第一行 ⏎ 第二行\n")
    }
}

struct RunningProjectTests {
    @Test func parsesWorkingSinceAndListsRunning() {
        let json = #"{"sessions":{"a":{"state":"working","tool":"Bash","cwd":"/p/alpha","updated_at":1800000000,"working_since":1799999000},"b":{"state":"done","cwd":"/p/beta","updated_at":1800000000}}}"#
        let records = StoreParser.sessions(from: Data(json.utf8)) ?? []
        #expect(records.first { $0.id == "a" }?.workingSince == Date(timeIntervalSince1970: 1_799_999_000))
        let summary = DeskSummary.make(records: records, meters: [:], now: Date(timeIntervalSince1970: 1_800_000_000))
        #expect(summary.runningRows.map(\.name) == ["alpha"])
        #expect(summary.runningRows.first?.primary.shortActivity == "在用 Bash")
    }
}
