import SwiftUI

/// 详情条：一个小长条，里面是像倒计时钟的小圆环（有几个额度窗口就画几个，最多两个）。圆边剩多少，额度就剩多少。
/// 只有当某个会话在等你确认、或数据可能过期时，下面才多出一行小字。
struct DetailView: View {
    static let width: CGFloat = 264
    static let singleWidth: CGFloat = 150

    let model: AppModel
    var heightChanged: (CGFloat) -> Void = { _ in }

    private var stale: Bool { model.quotaIsStale }
    private var running: [ProjectRow] { model.summary.runningRows }

    /// 圆环下面有字的时候用宽版，免得一句话被截成“照这个速度，…”。
    private var hasExtraLine: Bool {
        !running.isEmpty || model.liveProblemNote != nil || model.pomodoro.endsAt != nil
            || model.projection != nil
            || (model.nextEvent.map { $0.start.timeIntervalSince(model.now) <= 3 * 3600 } ?? false)
    }

    var body: some View {
        let gauges = model.gauges
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 10) {
                ForEach(Array(gauges.enumerated()), id: \.offset) { index, gauge in
                    if index > 0 {
                        Rectangle().fill(Color.primary.opacity(0.1)).frame(width: 1, height: 26)
                    }
                    GaugeCell(gauge: gauge, dimmed: stale)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }

            // 额外的一行，同时只放一种：专注倒计时 › 3 小时内日历里的下一件事 › 本周走势
            if let endsAt = model.pomodoro.endsAt, let phase = model.pomodoro.phase {
                HStack(spacing: 6) {
                    Rectangle().fill(phase == .focus ? GaugeColor.color(remaining: 5) : GaugeColor.color(remaining: 100))
                        .frame(width: 6, height: 6)
                    Text("\(phase == .focus ? "专注中" : "休息中") · 还剩 \(Text(endsAt, style: .timer))")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
            } else if let event = model.nextEvent, event.start.timeIntervalSince(model.now) <= 3 * 3600 {
                HStack(spacing: 6) {
                    Rectangle().fill(Color.blue).frame(width: 6, height: 6)
                    Text("下一件事 \(DeskFormat.clock(event.start, relativeTo: model.now))  \(event.title)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.tail)
                }
            } else if let projection = model.projection {
                HStack(spacing: 6) {
                    TrendLine(points: model.history.normalizedPoints())
                        .stroke(GaugeColor.color(remaining: 100 - min(100, projection)), style: StrokeStyle(lineWidth: 1.5, lineJoin: .round))
                        .frame(width: 44, height: 12)
                    Text(UsageHistory.projectionText(projection))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                .accessibilityElement(children: .combine)
            }

            // 正在跑的项目，最多 3 行；数据只来自 hooks，跟着 sessions.json 实时变。
            if !running.isEmpty {
                VStack(alignment: .leading, spacing: 3) {
                    ForEach(running.prefix(3)) { row in
                        ProjectLine(row: row)
                    }
                    if running.count > 3 {
                        Text("还有 \(running.count - 3) 个项目在跑")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                }
                .padding(.top, 1)
            }
            if let problem = model.liveProblemNote {
                note(problem, color: GaugeColor.color(remaining: 20))
            } else if stale, running.isEmpty {
                note("可能不是最新", color: .secondary)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .frame(width: gauges.count > 1 || hasExtraLine ? Self.width : Self.singleWidth, alignment: .leading)
        .fixedSize(horizontal: false, vertical: true)
        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { heightChanged($0) }
        .environment(\.locale, Locale(identifier: "zh_Hans_JP"))
        .environment(\.timeZone, DeskFormat.tokyo)
    }

    private func note(_ text: String, color: Color) -> some View {
        HStack(spacing: 6) {
            Rectangle().fill(color).frame(width: 6, height: 6)
            Text(text).font(.caption).foregroundStyle(.primary).lineLimit(1).truncationMode(.middle)
        }
    }
}

/// 小长条里一个正在跑的项目：色块 · 项目名 · 在做什么 · 这一轮跑了多久。
private struct ProjectLine: View {
    let row: ProjectRow

    var body: some View {
        let waiting = row.primary.state == .waiting
        HStack(spacing: 6) {
            Rectangle()
                .fill(waiting ? GaugeColor.color(remaining: 20) : GaugeColor.color(remaining: 100))
                .frame(width: 6, height: 6)
            Text(row.name)
                .font(.caption.weight(.medium))
                .foregroundStyle(.primary)
                .lineLimit(1)
                .truncationMode(.middle)
            // 状态比项目名要紧：名字太长时让名字缩，状态完整显示。
            Text(row.primary.shortActivity)
                .font(.caption)
                .foregroundStyle(waiting ? .primary : .secondary)
                .lineLimit(1)
                .fixedSize()
            Spacer(minLength: 4)
            if let since = row.primary.record.workingSince {
                Text(since, style: .timer)
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
        }
        .accessibilityElement(children: .combine)
    }
}

private struct GaugeCell: View {
    let gauge: Gauge
    let dimmed: Bool

    var body: some View {
        HStack(spacing: 8) {
            ZStack {
                Circle().stroke(Color.primary.opacity(0.18), lineWidth: 4)
                if let remaining = gauge.remaining {
                    // 从 12 点方向顺时针画，剩多少画多少。
                    Circle().trim(from: 0, to: max(0.01, remaining / 100))
                        .stroke(GaugeColor.color(remaining: remaining), style: StrokeStyle(lineWidth: 4, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                        .opacity(dimmed ? 0.75 : 1)
                }
            }
            .frame(width: 26, height: 26)
            .padding(2)

            VStack(alignment: .leading, spacing: 1) {
                HStack(alignment: .firstTextBaseline, spacing: 4) {
                    Text(gauge.remaining.map(DeskFormat.percent) ?? "—")
                        .font(.system(size: 15, weight: .semibold, design: .rounded).monospacedDigit())
                        .foregroundStyle(.primary)
                        .opacity(dimmed ? 0.8 : 1)
                    Text(gauge.title).font(.caption.weight(.medium)).foregroundStyle(.primary)
                }
                caption
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(gauge.remaining.map { "\(gauge.title)，剩余 \(DeskFormat.percent($0))" } ?? "\(gauge.title)，还没有读数")
    }

    @ViewBuilder
    private var caption: some View {
        if gauge.remaining == nil {
            Text("还没有读数")
        } else if gauge.hasReset {
            Text("已重置")
        } else if let resets = gauge.resetsAt {
            // 倒计时用 Text 的日期样式，自己会走。
            Text("\(Text(resets, style: .relative))后重置")
        } else {
            Text("剩余")
        }
    }
}

/// 本周用量的小曲线：横轴是这一周，纵轴是用量。
private struct TrendLine: Shape {
    let points: [CGPoint]

    func path(in rect: CGRect) -> Path {
        var path = Path()
        for (index, point) in points.enumerated() {
            let p = CGPoint(x: rect.minX + point.x * rect.width, y: rect.maxY - point.y * rect.height)
            index == 0 ? path.move(to: p) : path.addLine(to: p)
        }
        return path
    }
}

/// 机器人旁边的提示泡。
struct BubbleView: View {
    let text: String

    var body: some View {
        Text(text)
            .font(.callout)
            .multilineTextAlignment(.leading)
            .padding(.horizontal, 12)
            .padding(.vertical, 9)
            .frame(maxWidth: Self.maxWidth, alignment: .leading)
            .fixedSize(horizontal: false, vertical: true)
    }

    static let maxWidth: CGFloat = 230

    /// 按最大宽度折行后的真实大小。
    /// 不能用 NSHostingView.fittingSize：它按“不限宽”量，只量出一行的高度，折行后上下会被裁掉。
    @MainActor static func fittedSize(for text: String) -> CGSize {
        let controller = NSHostingController(rootView: BubbleView(text: text))
        // 先量一行放得下时要多宽，短句就用这个宽度；再按这个宽度量折行后的高度。
        let oneLine = NSHostingView(rootView: BubbleView(text: text)).fittingSize.width
        let width = ceil(min(oneLine, maxWidth))
        let size = controller.sizeThatFits(in: CGSize(width: width, height: 10_000))
        return CGSize(width: width, height: ceil(size.height))
    }
}
