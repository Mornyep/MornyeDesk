import AppKit
import SwiftUI

/// 调试用：把各层的样子画成一张对照图存成 PNG。
/// 用法：MornyeDesk --render-sheet /path/to/sheet.png
@MainActor
enum DebugSheet {
    private static let base = Look(pose: .stand, expression: .normal, time: .day, season: .autumn, weather: nil, festival: nil)

    private struct Cell: View {
        let title: String
        let look: Look
        var frame = 0
        var side: CGFloat = 72

        var body: some View {
            VStack(spacing: 3) {
                SpriteCanvas(patches: Sprite.layers(look: look, frame: frame, blinking: false))
                    .frame(width: side, height: side)
                    .frame(width: 72, height: 72)
                    .shadow(color: .black.opacity(0.7), radius: 0.8, y: 0.5)
                Text(title).font(.system(size: 9)).foregroundStyle(.white.opacity(0.85))
            }
            .frame(width: 92)
            .padding(.vertical, 8)
        }
    }

    private struct Row<Content: View>: View {
        let title: String
        @ViewBuilder var content: Content

        var body: some View {
            VStack(alignment: .leading, spacing: 0) {
                Text(title).font(.system(size: 11, weight: .semibold)).foregroundStyle(.white.opacity(0.6))
                    .padding(.leading, 10).padding(.top, 8)
                HStack(spacing: 0) { content }
            }
        }
    }

    private struct Sheet: View {
        private func look(_ change: (inout Look) -> Void) -> Look {
            var copy = DebugSheet.base
            change(&copy)
            return copy
        }

        var body: some View {
            let poses = Pose.allCases
            VStack(alignment: .leading, spacing: 0) {
                Row(title: "动作（Claude 的状态）") {
                    ForEach(poses.prefix(10), id: \.self) { pose in Cell(title: pose.rawValue, look: look { $0.pose = pose }) }
                }
                Row(title: "动作（你在做的事）") {
                    ForEach(poses.dropFirst(10), id: \.self) { pose in Cell(title: pose.rawValue, look: look { $0.pose = pose }) }
                }
                Row(title: "第二帧") {
                    ForEach(poses.prefix(10), id: \.self) { pose in Cell(title: pose.rawValue, look: look { $0.pose = pose }, frame: 1) }
                }
                Row(title: "表情 · 天色 · 季节") {
                    ForEach(Expression.allCases, id: \.self) { item in Cell(title: item.rawValue, look: look { $0.expression = item }) }
                    ForEach([TimeOfDay.morning, .evening, .night], id: \.self) { item in Cell(title: item.rawValue, look: look { $0.time = item }) }
                    ForEach([Season.spring, .summer], id: \.self) { item in Cell(title: item.rawValue, look: look { $0.season = item }) }
                }
                Row(title: "天气 · 冬") {
                    ForEach(Weather.allCases, id: \.self) { item in Cell(title: item.rawValue, look: look { $0.weather = item }) }
                    Cell(title: "clear night", look: look { $0.weather = .clear; $0.time = .night })
                    Cell(title: "winter", look: look { $0.season = .winter })
                }
                Row(title: "节日") {
                    ForEach(Festival.allCases, id: \.self) { item in Cell(title: item.rawValue, look: look { $0.festival = item; $0.expression = .happy }) }
                }
                Row(title: "成长配饰 · 专注头巾") {
                    ForEach(Accessory.allCases, id: \.self) { item in Cell(title: item.rawValue, look: look { $0.accessory = item }) }
                    Cell(title: "头巾", look: look { $0.headband = true })
                    Cell(title: "专注看书", look: look { $0.headband = true; $0.pose = .read; $0.accessory = .scarf })
                    Cell(title: "专注改文件", look: look { $0.headband = true; $0.pose = .pencil; $0.accessory = .cape })
                }
                Row(title: "小号（54 点）") {
                    ForEach([Pose.raiseHand, .hammer, .search, .guitar, .read], id: \.self) { pose in
                        Cell(title: pose.rawValue, look: look { $0.pose = pose }, side: 54)
                    }
                    ForEach(Expression.allCases, id: \.self) { item in
                        Cell(title: item.rawValue, look: look { $0.expression = item }, side: 54)
                    }
                }
                Row(title: "叠在一起的例子") {
                    Cell(title: "雨夜改文件", look: Look(pose: .pencil, expression: .sleepy, time: .night, season: .summer, weather: .rain, festival: nil))
                    Cell(title: "雪天听歌", look: Look(pose: .guitar, expression: .normal, time: .evening, season: .winter, weather: .snow, festival: nil))
                    Cell(title: "圣诞做完", look: Look(pose: .cheer, expression: .happy, time: .night, season: .winter, weather: .snow, festival: .christmas))
                    Cell(title: "春天早上", look: Look(pose: .read, expression: .normal, time: .morning, season: .spring, weather: nil, festival: nil))
                    Cell(title: "额度见底", look: Look(pose: .hammer, expression: .worried, time: .day, season: .autumn, weather: .wind, festival: nil))
                    Cell(title: "万圣节等你", look: Look(pose: .raiseHand, expression: .happy, time: .night, season: .autumn, weather: .fog, festival: .halloween))
                }
            }
            .frame(width: 92 * 10, alignment: .leading)
            .padding(.bottom, 8)
            .background(Color(white: 0.11))
        }
    }

    /// 把详情条按当前数据画成 PNG（不依赖屏幕截图）。小人放在右边，方便对比大小。
    /// 调试：按真机气泡的尺寸裁切后渲染，检查折行的字有没有被切掉。
    static func renderBubble(_ text: String, to path: String) -> Bool {
        let old = NSHostingView(rootView: BubbleView(text: text)).fittingSize
        let size = BubbleView.fittedSize(for: text)
        print("旧量法 \(old)  新量法 \(size)")
        let view = BubbleView(text: text)
            .frame(width: size.width, height: size.height, alignment: .topLeading)
            .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color(white: 0.95)))
            .clipped()
            .padding(16)
            .background(Color(white: 0.75))
        let renderer = ImageRenderer(content: view)
        renderer.scale = 2
        guard let image = renderer.nsImage, let tiff = image.tiffRepresentation,
              let png = NSBitmapImageRep(data: tiff)?.representation(using: .png, properties: [:]) else { return false }
        return (try? png.write(to: URL(fileURLWithPath: path))) != nil
    }

    static func renderStrip(to path: String) -> Bool {
        let model = AppModel()
        let store = DataStore(model: model)
        store.reload()
        if let path = ProcessInfo.processInfo.environment["MORNYE_LIVE_SAMPLE"],
           let data = FileManager.default.contents(atPath: path), let limits = LiveUsage.parse(data) {
            model.setLive(limits)   // 只用于渲染预览图：从样例文件读，不碰钥匙串
        }
        model.now = Date()
        // 预览用的走势：按实时数据倒推一周里的几个点，只放在内存里，不写进设置。
        if let weekly = model.overallWeekly, let reset = weekly.resetsAt {
            var demo = UsageHistory()
            let start = reset.addingTimeInterval(-UsageHistory.window)
            let elapsed = model.now.timeIntervalSince(start)
            for step in 1...8 {
                let fraction = Double(step) / 8
                let wobble = step % 3 == 0 ? 4.0 : 0
                demo.record(used: max(0, weekly.used * fraction - wobble), resetsAt: reset,
                            at: start.addingTimeInterval(elapsed * fraction))
            }
            model.previewHistory(demo)
        }
        model.now = Date()
        model.observing = ProcessInfo.processInfo.environment["MORNYE_PREVIEW_OBSERVING"] != nil
        let view = HStack(spacing: 8) {
            DetailView(model: model)
                .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color(white: 0.93)))
                .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(Color.black.opacity(0.15), lineWidth: 0.5))
            RobotView(model: model)
        }
        .padding(16)
        .background(Color(white: 0.75))
        .environment(\.colorScheme, .light)
        let renderer = ImageRenderer(content: view)
        renderer.scale = 2
        guard let image = renderer.nsImage, let tiff = image.tiffRepresentation,
              let png = NSBitmapImageRep(data: tiff)?.representation(using: .png, properties: [:]) else { return false }
        return (try? png.write(to: URL(fileURLWithPath: path))) != nil
    }

    static func render(to path: String) -> Bool {
        let renderer = ImageRenderer(content: Sheet())
        renderer.scale = 2
        guard let image = renderer.nsImage, let tiff = image.tiffRepresentation,
              let png = NSBitmapImageRep(data: tiff)?.representation(using: .png, properties: [:]) else { return false }
        return (try? png.write(to: URL(fileURLWithPath: path))) != nil
    }
}
