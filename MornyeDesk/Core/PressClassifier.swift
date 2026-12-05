import CoreGraphics
import Foundation

/// 一次按下到底是轻点、拖动还是长按。鼠标和手指走同一套判定。
///
/// - 按下后 0.5 秒内移动超过 8 点：拖动。
/// - 没动且 0.5 秒内抬起：轻点。
/// - 没动且按满 0.5 秒：长按。
struct PressClassifier: Sendable {

    enum Output: Equatable, Sendable {
        case none
        case tap
        case longPress
        case dragBegan
        case dragMoved(CGPoint)
        case dragEnded(CGPoint)
    }

    private enum Phase: Equatable, Sendable {
        case idle
        case pressed(start: CGPoint, time: TimeInterval)
        case dragging
        case longPressed
    }

    var moveThreshold: CGFloat = 8
    var holdDuration: TimeInterval = 0.5

    private var phase: Phase = .idle

    init(moveThreshold: CGFloat = 8, holdDuration: TimeInterval = 0.5) {
        self.moveThreshold = moveThreshold
        self.holdDuration = holdDuration
    }

    var isActive: Bool { phase != .idle }
    var isDragging: Bool { phase == .dragging }

    mutating func down(at point: CGPoint, time: TimeInterval) {
        phase = .pressed(start: point, time: time)
    }

    mutating func moved(to point: CGPoint, time: TimeInterval) -> Output {
        switch phase {
        case .idle, .longPressed:
            return .none
        case .dragging:
            return .dragMoved(point)
        case let .pressed(start, began):
            if time - began >= holdDuration {
                // 计时器还没来得及触发，但已经按满时长：算长按。
                phase = .longPressed
                return .longPress
            }
            let distance = hypot(point.x - start.x, point.y - start.y)
            if distance > moveThreshold {
                phase = .dragging
                return .dragBegan
            }
            return .none
        }
    }

    /// 按住计时到点时调用。
    mutating func holdElapsed(time: TimeInterval) -> Output {
        guard case let .pressed(_, began) = phase, time - began >= holdDuration else { return .none }
        phase = .longPressed
        return .longPress
    }

    mutating func up(at point: CGPoint, time: TimeInterval) -> Output {
        defer { phase = .idle }
        switch phase {
        case .idle, .longPressed:
            return .none
        case .dragging:
            return .dragEnded(point)
        case let .pressed(_, began):
            return time - began >= holdDuration ? .longPress : .tap
        }
    }

    /// 触摸被系统取消、或菜单接管了事件时调用。
    mutating func cancel(at point: CGPoint) -> Output {
        defer { phase = .idle }
        return phase == .dragging ? .dragEnded(point) : .none
    }
}
