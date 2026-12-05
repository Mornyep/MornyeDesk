import CoreGraphics
import Foundation

enum ScreenEdge: String, Sendable, Equatable, CaseIterable {
    case left, right, bottom, top
}

/// 记住的位置：贴在哪条边、沿着这条边的比例（0–1）。按显示器分别保存。
struct StoredPosition: Equatable, Sendable {
    var edge: ScreenEdge
    var fraction: Double

    static let `default` = StoredPosition(edge: .right, fraction: 0.3)
}

/// 窗口摆放的几何计算。坐标系与 AppKit 一致（原点在左下）。
enum DeskGeometry {

    static let margin: CGFloat = 8

    /// 把一个矩形夹进可见区域。
    static func clamp(_ origin: CGPoint, size: CGSize, in visible: CGRect, margin: CGFloat = margin) -> CGPoint {
        let minX = visible.minX + margin
        let maxX = max(minX, visible.maxX - size.width - margin)
        let minY = visible.minY + margin
        let maxY = max(minY, visible.maxY - size.height - margin)
        return CGPoint(x: min(max(origin.x, minX), maxX), y: min(max(origin.y, minY), maxY))
    }

    /// 离哪条边最近。
    static func nearestEdge(of frame: CGRect, in visible: CGRect) -> ScreenEdge {
        let distances: [(ScreenEdge, CGFloat)] = [
            (.left, frame.minX - visible.minX),
            (.right, visible.maxX - frame.maxX),
            (.bottom, frame.minY - visible.minY),
            (.top, visible.maxY - frame.maxY),
        ]
        var best = distances[0]
        for candidate in distances.dropFirst() where candidate.1 < best.1 {
            best = candidate
        }
        return best.0
    }

    /// 松手后吸附到最近的屏幕边，返回新的原点。
    static func snap(_ frame: CGRect, in visible: CGRect, margin: CGFloat = margin) -> CGPoint {
        let edge = nearestEdge(of: frame, in: visible)
        var origin = clamp(frame.origin, size: frame.size, in: visible, margin: margin)
        switch edge {
        case .left: origin.x = visible.minX + margin
        case .right: origin.x = visible.maxX - frame.width - margin
        case .bottom: origin.y = visible.minY + margin
        case .top: origin.y = visible.maxY - frame.height - margin
        }
        return clamp(origin, size: frame.size, in: visible, margin: margin)
    }

    /// 把已吸附的位置换算成“哪条边 + 比例”。
    static func storedPosition(for frame: CGRect, in visible: CGRect, margin: CGFloat = margin) -> StoredPosition {
        let edge = nearestEdge(of: frame, in: visible)
        let fraction: CGFloat
        switch edge {
        case .left, .right:
            let travel = visible.height - frame.height - margin * 2
            fraction = travel > 0 ? (frame.minY - visible.minY - margin) / travel : 0.5
        case .bottom, .top:
            let travel = visible.width - frame.width - margin * 2
            fraction = travel > 0 ? (frame.minX - visible.minX - margin) / travel : 0.5
        }
        return StoredPosition(edge: edge, fraction: Double(min(1, max(0, fraction))))
    }

    /// 从“哪条边 + 比例”还原原点（换了分辨率或机器人大小也能用）。
    static func origin(for position: StoredPosition, size: CGSize, in visible: CGRect, margin: CGFloat = margin) -> CGPoint {
        let t = CGFloat(min(1, max(0, position.fraction)))
        var origin = CGPoint.zero
        switch position.edge {
        case .left, .right:
            let travel = max(0, visible.height - size.height - margin * 2)
            origin.y = visible.minY + margin + travel * t
            origin.x = position.edge == .left ? visible.minX + margin : visible.maxX - size.width - margin
        case .bottom, .top:
            let travel = max(0, visible.width - size.width - margin * 2)
            origin.x = visible.minX + margin + travel * t
            origin.y = position.edge == .bottom ? visible.minY + margin : visible.maxY - size.height - margin
        }
        return clamp(origin, size: size, in: visible, margin: margin)
    }

    /// 详情窗（或提示泡）放哪：往屏幕空间大的那一侧展开，顶边与机器人对齐。
    /// 左右都放不下时改为上下展开。
    static func attachedFrame(robot: CGRect, visible: CGRect, size: CGSize, gap: CGFloat = 8, margin: CGFloat = margin) -> CGRect {
        let spaceRight = visible.maxX - robot.maxX
        let spaceLeft = robot.minX - visible.minX
        var origin = CGPoint.zero

        if max(spaceRight, spaceLeft) >= size.width + gap + margin {
            origin.x = spaceRight >= spaceLeft ? robot.maxX + gap : robot.minX - gap - size.width
            origin.y = robot.maxY - size.height
        } else {
            let spaceAbove = visible.maxY - robot.maxY
            let spaceBelow = robot.minY - visible.minY
            origin.y = spaceBelow >= spaceAbove ? robot.minY - gap - size.height : robot.maxY + gap
            origin.x = robot.midX - size.width / 2
        }
        return CGRect(origin: clamp(origin, size: size, in: visible, margin: margin), size: size)
    }
}
