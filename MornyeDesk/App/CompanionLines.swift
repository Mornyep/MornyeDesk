import Foundation

/// 陪伴话语。想改说法就改这个文件，每个场合随机挑一句。
/// 这些是按本机信号触发的预写短句，机器人并不知道你在做什么内容。
enum CompanionLines {

    static let lines: [CompanionEvent: [String]] = [
        .greeting: [
            "来了。今天想先做哪件？",
            "我在这儿，开工吧。",
            "今天也一起慢慢来。",
        ],
        .longWork: [
            "已经连着做了一个半小时，进展不小。",
            "这一段挺长的，我一直看着呢。",
            "一个半小时了。要不要歇一下，你定。",
        ],
        .lateNight: [
            "夜深了，我还在。",
            "这么晚还在做，辛苦了。",
            "外面应该很安静了吧。",
        ],
        .waitingLong: [
            "有个会话在等你点头。",
            "那边停着等你确认，别忘了它。",
        ],
        .taskDone: [
            "做完一件。",
            "这件收工了，去看看结果？",
            "好了，交给你验收。",
        ],
        .quota80: [
            "额度用到八成了，心里有个数。",
        ],
        .quota95: [
            "额度快见底了，重要的先做。",
        ],
        .quotaReset: [
            "额度重置了，可以放开手脚。",
        ],
    ]

    /// 额度提醒会说清是哪个额度（本周还是 Fable 之类的模型）。
    static func line(for event: CompanionEvent, quotaName: String? = nil, isModel: Bool = false) -> String {
        QuotaNotice.text(for: event, name: quotaName, isModel: isModel) ?? lines[event]?.randomElement() ?? ""
    }
}
