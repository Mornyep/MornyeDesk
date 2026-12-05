import CoreGraphics
import Foundation
import Testing

@Suite("轻点、拖动、长按的判定")
struct PressClassifierTests {

    private let origin = CGPoint(x: 100, y: 100)

    @Test("没动且 0.5 秒内抬起：轻点")
    func tap() {
        var press = PressClassifier()
        press.down(at: origin, time: 10)
        #expect(press.up(at: origin, time: 10.2) == .tap)
        #expect(press.isActive == false)
    }

    @Test("轻微抖动（不超过 8 点）仍是轻点")
    func tapWithJitter() {
        var press = PressClassifier()
        press.down(at: origin, time: 10)
        #expect(press.moved(to: CGPoint(x: 105, y: 104), time: 10.1) == .none)
        #expect(press.up(at: CGPoint(x: 105, y: 104), time: 10.3) == .tap)
    }

    @Test("正好 8 点不算拖动，超过才算")
    func moveThresholdBoundary() {
        var press = PressClassifier()
        press.down(at: origin, time: 10)
        #expect(press.moved(to: CGPoint(x: 108, y: 100), time: 10.1) == .none)
        #expect(press.moved(to: CGPoint(x: 108.5, y: 100), time: 10.15) == .dragBegan)
    }

    @Test("斜向移动按直线距离算")
    func diagonalDistance() {
        var press = PressClassifier()
        press.down(at: origin, time: 10)
        // 6,6 → 距离约 8.49，超过 8
        #expect(press.moved(to: CGPoint(x: 106, y: 106), time: 10.1) == .dragBegan)
    }

    @Test("拖动：开始、跟随、结束")
    func dragSequence() {
        var press = PressClassifier()
        press.down(at: origin, time: 10)
        #expect(press.moved(to: CGPoint(x: 120, y: 100), time: 10.1) == .dragBegan)
        #expect(press.isDragging)
        #expect(press.moved(to: CGPoint(x: 150, y: 130), time: 10.2) == .dragMoved(CGPoint(x: 150, y: 130)))
        #expect(press.up(at: CGPoint(x: 160, y: 140), time: 10.9) == .dragEnded(CGPoint(x: 160, y: 140)))
        #expect(press.isActive == false)
    }

    @Test("开始拖动后按得再久也不会变成长按")
    func dragNeverBecomesLongPress() {
        var press = PressClassifier()
        press.down(at: origin, time: 10)
        #expect(press.moved(to: CGPoint(x: 130, y: 100), time: 10.1) == .dragBegan)
        #expect(press.holdElapsed(time: 10.5) == .none)
        #expect(press.moved(to: CGPoint(x: 131, y: 100), time: 12) == .dragMoved(CGPoint(x: 131, y: 100)))
    }

    @Test("没动且按满 0.5 秒：长按")
    func longPress() {
        var press = PressClassifier()
        press.down(at: origin, time: 10)
        #expect(press.holdElapsed(time: 10.49) == .none)
        #expect(press.holdElapsed(time: 10.5) == .longPress)
        // 长按之后再移动、再抬起都不再产生别的动作
        #expect(press.moved(to: CGPoint(x: 200, y: 200), time: 10.6) == .none)
        #expect(press.up(at: CGPoint(x: 200, y: 200), time: 11) == .none)
    }

    @Test("计时器迟到：抬起时已满 0.5 秒也算长按")
    func longPressOnLateRelease() {
        var press = PressClassifier()
        press.down(at: origin, time: 10)
        #expect(press.up(at: origin, time: 10.5) == .longPress)
    }

    @Test("0.5 秒之后才开始移动：算长按，不算拖动")
    func moveAfterHoldIsLongPress() {
        var press = PressClassifier()
        press.down(at: origin, time: 10)
        #expect(press.moved(to: CGPoint(x: 140, y: 100), time: 10.6) == .longPress)
        #expect(press.up(at: CGPoint(x: 140, y: 100), time: 10.7) == .none)
    }

    @Test("刚好在 0.5 秒前抬起仍是轻点")
    func tapJustBeforeHold() {
        var press = PressClassifier()
        press.down(at: origin, time: 10)
        #expect(press.up(at: origin, time: 10.499) == .tap)
    }

    @Test("没有按下时的事件都被忽略")
    func idleIgnoresEvents() {
        var press = PressClassifier()
        #expect(press.moved(to: origin, time: 1) == .none)
        #expect(press.holdElapsed(time: 1) == .none)
        #expect(press.up(at: origin, time: 1) == .none)
    }

    @Test("拖动中被取消：按结束处理；其他情况无动作")
    func cancel() {
        var press = PressClassifier()
        press.down(at: origin, time: 10)
        #expect(press.cancel(at: origin) == .none)
        press.down(at: origin, time: 20)
        _ = press.moved(to: CGPoint(x: 130, y: 100), time: 20.1)
        #expect(press.cancel(at: CGPoint(x: 130, y: 100)) == .dragEnded(CGPoint(x: 130, y: 100)))
    }

    @Test("连续两次按下互不影响")
    func sequentialPresses() {
        var press = PressClassifier()
        press.down(at: origin, time: 10)
        #expect(press.up(at: origin, time: 10.1) == .tap)
        press.down(at: origin, time: 11)
        #expect(press.holdElapsed(time: 11.5) == .longPress)
        _ = press.up(at: origin, time: 11.6)
        press.down(at: origin, time: 12)
        #expect(press.up(at: origin, time: 12.1) == .tap)
    }
}

@Suite("吸附与详情窗位置")
struct GeometryTests {

    // 14 寸 MacBook Pro 默认缩放下的可见区域（大致）
    private let visible = CGRect(x: 0, y: 70, width: 1512, height: 878)
    private let robot = CGSize(width: 72, height: 72)

    @Test("吸附到最近的边", arguments: [
        (CGPoint(x: 100, y: 500), ScreenEdge.left),
        (CGPoint(x: 1300, y: 500), ScreenEdge.right),
        (CGPoint(x: 700, y: 100), ScreenEdge.bottom),
        (CGPoint(x: 700, y: 850), ScreenEdge.top),
    ])
    func snapToNearest(start: CGPoint, edge: ScreenEdge) {
        let snapped = DeskGeometry.snap(CGRect(origin: start, size: robot), in: visible)
        let frame = CGRect(origin: snapped, size: robot)
        #expect(DeskGeometry.nearestEdge(of: frame, in: visible) == edge)
        switch edge {
        case .left: #expect(frame.minX == visible.minX + 8)
        case .right: #expect(frame.maxX == visible.maxX - 8)
        case .bottom: #expect(frame.minY == visible.minY + 8)
        case .top: #expect(frame.maxY == visible.maxY - 8)
        }
        #expect(visible.contains(frame))
    }

    @Test("拖到屏幕外也会被拉回可见区域")
    func snapFromOutside() {
        let snapped = DeskGeometry.snap(CGRect(origin: CGPoint(x: 3000, y: -500), size: robot), in: visible)
        #expect(visible.contains(CGRect(origin: snapped, size: robot)))
    }

    @Test("位置存取往返一致")
    func storedPositionRoundTrip() {
        for start in [CGPoint(x: 1300, y: 300), CGPoint(x: 20, y: 800), CGPoint(x: 600, y: 80), CGPoint(x: 900, y: 900)] {
            let snapped = DeskGeometry.snap(CGRect(origin: start, size: robot), in: visible)
            let stored = DeskGeometry.storedPosition(for: CGRect(origin: snapped, size: robot), in: visible)
            let restored = DeskGeometry.origin(for: stored, size: robot, in: visible)
            #expect(abs(restored.x - snapped.x) < 0.5)
            #expect(abs(restored.y - snapped.y) < 0.5)
        }
    }

    @Test("换一块分辨率不同的屏幕后仍在可见区域内、仍贴同一条边")
    func restoreOnDifferentScreen() {
        let other = CGRect(x: 1512, y: 0, width: 2560, height: 1415)
        let stored = StoredPosition(edge: .right, fraction: 0.3)
        let origin = DeskGeometry.origin(for: stored, size: robot, in: other)
        let frame = CGRect(origin: origin, size: robot)
        #expect(other.contains(frame))
        #expect(frame.maxX == other.maxX - 8)
    }

    @Test("详情窗往空间大的一侧展开")
    func detailSide() {
        let size = CGSize(width: 360, height: 420)
        let onRight = CGRect(x: visible.maxX - 80, y: 500, width: 72, height: 72)
        let frameA = DeskGeometry.attachedFrame(robot: onRight, visible: visible, size: size)
        #expect(frameA.maxX <= onRight.minX)
        #expect(frameA.maxY == onRight.maxY)

        let onLeft = CGRect(x: 8, y: 500, width: 72, height: 72)
        let frameB = DeskGeometry.attachedFrame(robot: onLeft, visible: visible, size: size)
        #expect(frameB.minX >= onLeft.maxX)
        #expect(visible.contains(frameB))
    }

    @Test("机器人在底边时详情窗不超出屏幕，也不盖住机器人")
    func detailNearBottom() {
        let size = CGSize(width: 360, height: 420)
        let bottom = CGRect(x: 700, y: visible.minY + 8, width: 72, height: 72)
        let frame = DeskGeometry.attachedFrame(robot: bottom, visible: visible, size: size)
        #expect(visible.contains(frame))
        #expect(frame.intersects(bottom) == false)
    }

    @Test("屏幕太窄左右放不下时改为上下展开")
    func detailOnNarrowScreen() {
        let narrow = CGRect(x: 0, y: 0, width: 420, height: 900)
        let size = CGSize(width: 360, height: 300)
        let robotFrame = CGRect(x: 340, y: 700, width: 72, height: 72)
        let frame = DeskGeometry.attachedFrame(robot: robotFrame, visible: narrow, size: size)
        #expect(narrow.contains(frame))
        #expect(frame.maxY <= robotFrame.minY)
    }
}

@Suite("时间与文字格式")
struct FormatTests {

    private func tokyo(_ year: Int, _ month: Int, _ day: Int, _ hour: Int, _ minute: Int) -> Date {
        var components = DateComponents()
        components.year = year; components.month = month; components.day = day
        components.hour = hour; components.minute = minute
        return DeskFormat.tokyoCalendar.date(from: components)!
    }

    @Test("重置时间：24 小时制、东京时间")
    func clock() {
        let now = tokyo(2026, 11, 26, 14, 0)
        #expect(DeskFormat.clock(tokyo(2026, 11, 26, 18, 5), relativeTo: now) == "18:05")
        #expect(DeskFormat.clock(tokyo(2026, 11, 26, 0, 30), relativeTo: now) == "00:30")
        #expect(DeskFormat.clock(tokyo(2026, 12, 1, 9, 0), relativeTo: now) == "12月1日 09:00")
    }

    @Test("东京时间与 UTC 差 9 小时")
    func tokyoOffset() {
        // 2026-11-26 00:00 UTC == 09:00 JST
        let date = Date(timeIntervalSince1970: 1_795_651_200)
        #expect(DeskFormat.tokyoHour(date) == 9)
        #expect(DeskFormat.dayKey(date) == "2026-11-26")
    }

    @Test("多久前")
    func ago() {
        let now = Date(timeIntervalSince1970: 100_000)
        #expect(DeskFormat.ago(from: now.addingTimeInterval(-30), to: now) == "刚刚")
        #expect(DeskFormat.ago(from: now.addingTimeInterval(-185), to: now) == "3 分钟前")
        #expect(DeskFormat.ago(from: now.addingTimeInterval(-7300), to: now) == "2 小时前")
        #expect(DeskFormat.ago(from: now.addingTimeInterval(-200_000), to: now) == "2 天前")
        #expect(DeskFormat.ago(from: now.addingTimeInterval(50), to: now) == "刚刚")
    }

    @Test("百分比四舍五入")
    func percent() {
        #expect(DeskFormat.percent(23.5) == "24%")
        #expect(DeskFormat.percent(0) == "0%")
    }
}
