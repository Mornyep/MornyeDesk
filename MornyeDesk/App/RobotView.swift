import SwiftUI

/// 像素小人。动作由“Claude 的状态 + 你在用哪类 app”决定，节日会换装扮。
struct RobotView: View {
    let model: AppModel

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var frame = 0
    @State private var blinking = false
    @State private var hop: CGFloat = 0

    private var mood: Mood { model.summary.mood }
    private var look: Look { model.look }
    private var pose: Pose { look.pose }

    var body: some View {
        let side = model.robotSize.points
        ZStack(alignment: .bottomTrailing) {
            SpriteCanvas(patches: Sprite.layers(look: look, frame: frame, blinking: blinking))
                .frame(width: side, height: side)
                .shadow(color: .black.opacity(0.7), radius: 0.8, y: 0.5)
                .offset(y: hop)

            QuotaDot(window: model.tightestQuota, now: model.now, stale: model.quotaIsStale)
                .frame(width: side * 0.2, height: side * 0.2)

            // 陪伴观察正在看：左上角一个小小的方块“眼睛”。
            if model.observing {
                Rectangle()
                    .fill(Color(red: 0.36, green: 0.79, blue: 0.65))
                    .frame(width: max(3, side * 0.06), height: max(3, side * 0.06))
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                    .accessibilityLabel("正在陪伴观察")
            }

            if model.summary.activeProjectCount > 0 {
                CountBadge(count: model.summary.activeProjectCount, side: side)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
            }
        }
        .frame(width: side, height: side)
        .opacity((mood == .idle ? 0.9 : 1) * model.userOpacity)
        .task(id: "\(pose.rawValue)-\(reduceMotion)") { await animate() }
        .onChange(of: mood) { _, new in
            if new == .waiting { hopOnce() }
        }
        .onChange(of: model.hopToken) { _, _ in hopOnce() }
    }

    /// 两帧像素动画，慢慢地换；在干活时偶尔眨眼。“减弱动态效果”打开时全部停掉。
    private func animate() async {
        frame = 0
        blinking = false
        guard !reduceMotion else { return }
        var tick = 0
        while !Task.isCancelled {
            try? await Task.sleep(for: .seconds(0.8))
            if Task.isCancelled { break }
            tick += 1
            frame = tick % 2
            if tick % 6 == 0, pose != .sleep, pose != .movie {
                blinking = true
                try? await Task.sleep(for: .seconds(0.14))
                blinking = false
            }
        }
    }

    /// 状态刚变成“等你确认”时轻轻跳一下，只跳一次。
    private func hopOnce() {
        guard !reduceMotion else { return }
        withAnimation(.easeOut(duration: 0.14)) { hop = -4 }
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(0.14))
            withAnimation(.spring(response: 0.3, dampingFraction: 0.55)) { hop = 0 }
        }
    }
}

/// 把像素块画出来：每个字符一个方格，不做抗锯齿，边缘保持硬朗。
struct SpriteCanvas: View {
    let patches: [SpritePatch]

    static let palette: [Character: Color] = [
        "O": Color(red: 0.855, green: 0.467, blue: 0.345),
        "L": Color(red: 0.93, green: 0.60, blue: 0.48),
        "D": Color(red: 0.784, green: 0.412, blue: 0.298),
        "K": Color(red: 0.07, green: 0.07, blue: 0.08),
        "W": Color(red: 0.97, green: 0.97, blue: 0.96),
        "G": Color(red: 0.76, green: 0.76, blue: 0.79),
        "g": Color(red: 0.27, green: 0.27, blue: 0.30),
        "P": Color(red: 0.60, green: 0.55, blue: 0.86),
        "Y": Color(red: 0.98, green: 0.82, blue: 0.45),
        "R": Color(red: 0.88, green: 0.27, blue: 0.27),
        "B": Color(red: 0.45, green: 0.70, blue: 0.98),
        "N": Color(red: 0.30, green: 0.70, blue: 0.42),
        "p": Color(red: 0.98, green: 0.70, blue: 0.80),
        "A": Color(red: 0.96, green: 0.56, blue: 0.26),
    ]

    var body: some View {
        Canvas(opaque: false, rendersAsynchronously: false) { context, size in
            let unit = size.width / CGFloat(Sprite.grid)
            for patch in patches {
                for (rowIndex, row) in patch.rows.enumerated() {
                    for (columnIndex, character) in row.enumerated() {
                        guard let color = Self.palette[character] else { continue }
                        let rect = CGRect(x: CGFloat(patch.x + columnIndex) * unit,
                                          y: CGFloat(patch.y + rowIndex) * unit,
                                          width: unit, height: unit)
                        context.fill(Path(rect), with: .color(color))
                    }
                }
            }
        }
        .accessibilityHidden(true)
    }
}

/// 右下角的小圆环：用得最多的那个额度窗口还剩多少。
private struct QuotaDot: View {
    let window: RateWindow?
    let now: Date
    let stale: Bool

    var body: some View {
        if let window {
            let remaining = (100 - window.displayPercentage(at: now)) / 100
            ZStack {
                Circle().fill(Color(red: 0.07, green: 0.07, blue: 0.08))
                Circle().stroke(Color.white.opacity(0.2), lineWidth: 2).padding(2.5)
                Circle().trim(from: 0, to: max(0.02, remaining))
                    .stroke(GaugeColor.color(remaining: remaining * 100), style: StrokeStyle(lineWidth: 2, lineCap: .butt))
                    .rotationEffect(.degrees(-90)).padding(2.5)
                    .opacity(stale ? 0.45 : 1)
            }
        }
    }
}

/// 左下角的数字：进行中的项目数。（左上角留给天色和天气。）
private struct CountBadge: View {
    let count: Int
    let side: CGFloat

    var body: some View {
        Text(count > 9 ? "9+" : "\(count)")
            .font(.system(size: side * 0.17, weight: .heavy, design: .monospaced))
            .foregroundStyle(.white)
            .padding(.horizontal, side * 0.045)
            .frame(minWidth: side * 0.24, minHeight: side * 0.24)
            .background(Rectangle().fill(Color(red: 0.07, green: 0.07, blue: 0.08)))
    }
}

enum GaugeColor {
    /// 剩得多是绿色，剩得少变琥珀，快没了变红。
    static func color(remaining: Double) -> Color {
        if remaining <= 10 { return Color(red: 0.88, green: 0.27, blue: 0.27) }
        if remaining <= 30 { return Color(red: 0.98, green: 0.72, blue: 0.18) }
        return Color(red: 0.30, green: 0.76, blue: 0.45)
    }
}
