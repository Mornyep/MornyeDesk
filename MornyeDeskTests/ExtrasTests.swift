import CoreGraphics
import Foundation
import Testing

private func at(_ seconds: TimeInterval) -> Date { Date(timeIntervalSince1970: seconds) }

@Suite("额度提醒的说法")
struct QuotaNoticeTests {

    @Test("模型额度快没了：一句话里带上换模型的建议")
    func model() {
        #expect(QuotaNotice.text(for: .quota95, name: "Fable", isModel: true)?.contains("/model") == true)
        #expect(QuotaNotice.text(for: .quota95, name: "Fable", isModel: true)?.hasPrefix("Fable") == true)
        #expect(QuotaNotice.text(for: .quota80, name: "Fable", isModel: true)?.hasPrefix("Fable") == true)
    }

    @Test("本周、5 小时、花费上限这类总量额度：说出名字，但不建议换模型")
    func overall() {
        #expect(QuotaNotice.text(for: .quota95, name: "本周")?.contains("/model") == false)
        #expect(QuotaNotice.text(for: .quota95, name: "5 小时")?.contains("/model") == false)
        #expect(QuotaNotice.text(for: .quota95, name: "5 小时")?.hasPrefix("5 小时") == true)
        #expect(QuotaNotice.text(for: .quota80, name: nil)?.hasPrefix("本周") == true)
        #expect(QuotaNotice.text(for: .greeting, name: "Fable", isModel: true) == nil)
    }
}

@Suite("本周走势")
struct UsageHistoryTests {
    private let reset = at(1_000_000)
    private var start: Date { reset.addingTimeInterval(-UsageHistory.window) }

    @Test("10 分钟内只记一次，数字变了 1% 以上照记")
    func dedupe() {
        var history = UsageHistory()
        history.record(used: 10, resetsAt: reset, at: start.addingTimeInterval(3600))
        history.record(used: 10.5, resetsAt: reset, at: start.addingTimeInterval(3600 + 60))
        #expect(history.points.count == 1)
        history.record(used: 12, resetsAt: reset, at: start.addingTimeInterval(3600 + 120))
        #expect(history.points.count == 2)
        history.record(used: 12, resetsAt: reset, at: start.addingTimeInterval(3600 + 120 + 600))
        #expect(history.points.count == 3)
    }

    @Test("新的一周开始就清空")
    func newWindowClears() {
        var history = UsageHistory()
        history.record(used: 60, resetsAt: reset, at: start.addingTimeInterval(86400))
        history.record(used: 70, resetsAt: reset, at: start.addingTimeInterval(2 * 86400))
        let next = reset.addingTimeInterval(UsageHistory.window)
        history.record(used: 2, resetsAt: next, at: reset.addingTimeInterval(600))
        #expect(history.points.map(\.used) == [2])
        #expect(history.resetsAt == next)
    }

    @Test("预测：按到现在的平均速度推到重置时")
    func projection() throws {
        var history = UsageHistory()
        history.record(used: 20, resetsAt: reset, at: start.addingTimeInterval(86400))
        history.record(used: 50, resetsAt: reset, at: start.addingTimeInterval(3.5 * 86400))
        let value = try #require(history.projection(at: start.addingTimeInterval(3.5 * 86400)))
        #expect(abs(value - 100) < 0.001)
        #expect(UsageHistory.projectionText(85.4) == "照这个速度，重置前约用到 85%")
        #expect(UsageHistory.projectionText(130) == "照这个速度，重置前会用完")
    }

    @Test("这一周刚开始、记录太少、或已经过了重置时间时不预测")
    func noProjection() {
        var history = UsageHistory()
        history.record(used: 5, resetsAt: reset, at: start.addingTimeInterval(3600))
        history.record(used: 8, resetsAt: reset, at: start.addingTimeInterval(4 * 3600))
        #expect(history.projection(at: start.addingTimeInterval(5 * 3600)) == nil)

        var single = UsageHistory()
        single.record(used: 50, resetsAt: reset, at: start.addingTimeInterval(3 * 86400))
        #expect(single.projection(at: start.addingTimeInterval(3 * 86400)) == nil)

        var late = UsageHistory()
        late.record(used: 50, resetsAt: reset, at: start.addingTimeInterval(3 * 86400))
        late.record(used: 60, resetsAt: reset, at: start.addingTimeInterval(4 * 86400))
        #expect(late.projection(at: reset.addingTimeInterval(1)) == nil)
    }

    @Test("曲线的点落在 0–1 之间；没有重置时间时没有曲线")
    func normalized() {
        var history = UsageHistory()
        history.record(used: 50, resetsAt: reset, at: start.addingTimeInterval(UsageHistory.window / 2))
        #expect(history.normalizedPoints() == [CGPoint(x: 0.5, y: 0.5)])
        #expect(UsageHistory().normalizedPoints().isEmpty)
    }

    @Test("可以存取；坏数字不记")
    func codable() throws {
        var history = UsageHistory()
        history.record(used: .nan, resetsAt: reset, at: start)
        #expect(history.points.isEmpty)
        history.record(used: 40, resetsAt: reset, at: start.addingTimeInterval(100))
        let decoded = try JSONDecoder().decode(UsageHistory.self, from: JSONEncoder().encode(history))
        #expect(decoded == history)
    }
}

@Suite("等你确认的系统通知")
struct WaitWatchTests {

    @Test("满 3 分钟发一次；确认后重新计时")
    func fires() {
        var watch = WaitWatch()
        #expect(watch.step(isWaiting: true, now: at(0)) == false)
        #expect(watch.step(isWaiting: true, now: at(179)) == false)
        #expect(watch.step(isWaiting: true, now: at(180)) == true)
        #expect(watch.step(isWaiting: true, now: at(400)) == false)
        #expect(watch.step(isWaiting: false, now: at(410)) == false)
        #expect(watch.step(isWaiting: true, now: at(420)) == false)
        #expect(watch.step(isWaiting: true, now: at(600)) == true)
    }

    @Test("没在等时永远不发")
    func idle() {
        var watch = WaitWatch()
        for t in stride(from: 0.0, through: 3600, by: 60) {
            #expect(watch.step(isWaiting: false, now: at(t)) == false)
        }
    }
}

@Suite("拖文件夹开新会话的链接")
struct DeepLinkTests {

    @Test("只带文件夹")
    func folderOnly() {
        #expect(DeepLink.newCodeSession(prompt: "", folder: "/Users/me/repo")?.absoluteString
                == "claude://code/new?folder=%2FUsers%2Fme%2Frepo")
        #expect(DeepLink.newCodeSession(prompt: "", folder: "/a b/中文")?.absoluteString
                == "claude://code/new?folder=%2Fa%20b%2F%E4%B8%AD%E6%96%87")
    }

    @Test("文字和文件夹")
    func both() {
        #expect(DeepLink.newCodeSession(prompt: "Fix the failing test", folder: "/Users/me/repo")?.absoluteString
                == "claude://code/new?q=Fix%20the%20failing%20test&folder=%2FUsers%2Fme%2Frepo")
        #expect(DeepLink.newCodeSession(prompt: "  ", folder: nil)?.absoluteString == "claude://code/new")
    }
}

@Suite("菜单栏下方的位置")
struct StatusAnchorTests {

    @Test("在图标正下方，夹在屏幕内")
    func below() {
        let visible = CGRect(x: 0, y: 70, width: 1512, height: 878)
        let anchor = CGRect(x: 1300, y: 948, width: 60, height: 34)
        let frame = DeskGeometry.frameBelow(anchor: anchor, visible: visible, size: CGSize(width: 264, height: 46))
        #expect(frame.maxY <= anchor.minY)
        #expect(visible.contains(frame))
        #expect(abs(frame.midX - anchor.midX) < 0.5)

        let edge = CGRect(x: 1490, y: 948, width: 22, height: 34)
        #expect(visible.contains(DeskGeometry.frameBelow(anchor: edge, visible: visible, size: CGSize(width: 264, height: 46))))
    }
}

@Suite("挥手")
struct WaveTests {

    @Test("你点了它就挥手，但等你确认时照样举手")
    func priority() {
        #expect(Pose.resolve(mood: .idle, activity: .music, waving: true) == .wave)
        #expect(Pose.resolve(mood: .working, activity: .none, tool: "Bash", justFinished: true, hasSessions: true, waving: true) == .wave)
        #expect(Pose.resolve(mood: .waiting, activity: .none, waving: true) == .raiseHand)
    }
}
