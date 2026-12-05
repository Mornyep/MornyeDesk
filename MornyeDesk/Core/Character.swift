import Foundation

// 小人的样子由几层叠出来：动作 × 表情 × 天色或天气 × 季节 × 节日。
// 每一层各有几种到十几种，组合起来是上千种不同的样子。

/// 你正在做什么：只看“最前面的 app 是哪一类”，用公开的 NSWorkspace 信息判断。
/// 注意：这是“在用哪类 app”，不是“是否真的在播放”——系统的正在播放信息没有公开接口。
enum UserActivity: String, Sendable, Equatable, CaseIterable {
    case music, video, game, chat, read, draw, write, mail, photo, none

    private static let known: [String: UserActivity] = [
        "com.apple.Music": .music, "com.netease.163music": .music, "com.spotify.client": .music,
        "com.tencent.QQMusicMac": .music, "com.apple.garageband10": .music, "com.apple.podcasts": .music,
        "com.colliderli.iina": .video, "org.videolan.vlc": .video, "com.apple.TV": .video,
        "com.apple.QuickTimePlayerX": .video,
        "com.valvesoftware.steam": .game, "com.mojang.minecraftlauncher": .game,
        "jp.naver.line.mac": .chat, "com.tencent.qq": .chat, "ru.keepcoder.Telegram": .chat,
        "com.tencent.xinWeChat": .chat, "com.apple.MobileSMS": .chat,
        "com.apple.Safari": .read, "com.google.Chrome": .read, "org.mozilla.firefox": .read,
        "company.thebrowser.Browser": .read, "com.apple.iBooksX": .read, "com.apple.news": .read,
        "com.apple.Notes": .write, "com.apple.iWork.Pages": .write, "md.obsidian": .write,
        "com.apple.TextEdit": .write, "com.apple.journal": .write,
        "com.apple.mail": .mail,
        "com.apple.Photos": .photo, "com.apple.PhotoBooth": .photo,
        "com.apple.freeform": .draw,
    ]

    /// bundleID 认得就直接用；否则看 app 自己在 Info.plist 里声明的分类。
    static func classify(bundleID: String?, category: String?) -> UserActivity {
        if let bundleID, let hit = known[bundleID] { return hit }
        guard let category else { return .none }
        switch category {
        case "public.app-category.music": return .music
        case "public.app-category.video", "public.app-category.entertainment": return .video
        case "public.app-category.social-networking": return .chat
        case "public.app-category.news", "public.app-category.books", "public.app-category.reference": return .read
        case "public.app-category.graphics-design": return .draw
        case "public.app-category.photography": return .photo
        default:
            if category.hasPrefix("public.app-category.games") || category.hasSuffix("-games") { return .game }
            return .none
        }
    }
}

/// 小人的动作。
enum Pose: String, Sendable, Hashable, CaseIterable {
    case sleep      // 没有会话：闭眼打盹
    case stand      // 有会话但都停着：站着
    case raiseHand  // 有会话等你确认：举手
    case cheer      // 刚做完一件：举起双手
    case wave       // 你轻点它：挥挥手
    case think      // Claude 在想
    case search     // Claude 在读文件、搜索
    case hammer     // Claude 在跑命令
    case pencil     // Claude 在改文件
    case laptop     // Claude 在用别的工具
    case guitar     // 你在听音乐
    case movie      // 你在看视频
    case game       // 你在玩游戏
    case chat       // 你在聊天
    case read       // 你在看网页或书
    case draw       // 你在画图、做设计
    case write      // 你在写笔记
    case mail       // 你在看邮件
    case photo      // 你在看照片

    private static let searchTools: Set<String> = ["Read", "Grep", "Glob", "WebSearch", "WebFetch", "LS"]
    private static let editTools: Set<String> = ["Edit", "Write", "MultiEdit", "NotebookEdit"]

    /// 优先级：等你确认 → 你刚点了它 → 刚做完 → 你在做的事 → Claude 在用的工具 → 站着或打盹。
    static func resolve(mood: Mood, activity: UserActivity, tool: String? = nil,
                        justFinished: Bool = false, hasSessions: Bool = false, waving: Bool = false) -> Pose {
        if mood == .waiting { return .raiseHand }
        if waving { return .wave }
        if justFinished { return .cheer }
        switch activity {
        case .music: return .guitar
        case .video: return .movie
        case .game: return .game
        case .chat: return .chat
        case .read: return .read
        case .draw: return .draw
        case .write: return .write
        case .mail: return .mail
        case .photo: return .photo
        case .none: break
        }
        if mood == .working {
            guard let tool, !tool.isEmpty else { return .think }
            if searchTools.contains(tool) { return .search }
            if editTools.contains(tool) { return .pencil }
            if tool == "Bash" { return .hammer }
            return .laptop
        }
        return hasSessions ? .stand : .sleep
    }
}

/// 表情。
enum Expression: String, Sendable, Hashable, CaseIterable {
    case normal, happy, sleepy, worried, shy

    /// 刚做完或过节：开心；额度快没了：冒汗；电量低或东京时间凌晨：犯困。害羞只在你连点它时出现。
    static func resolve(now: Date, quotaRemaining: Double?, justFinished: Bool, festival: Festival?, batteryLow: Bool = false) -> Expression {
        if justFinished || festival != nil { return .happy }
        if let quotaRemaining, quotaRemaining <= 10 { return .worried }
        if batteryLow || DeskFormat.tokyoHour(now) < 5 { return .sleepy }
        return .normal
    }
}

/// 按成长等级解锁的小配饰。
enum Accessory: String, Sendable, Hashable, CaseIterable {
    case scarf          // 2 级：围巾
    case scarfAndBadge  // 3 级：围巾 + 星星徽章
    case cape           // 4 级：再加一件小斗篷
}

/// 天色（东京时间）。知道天气时，左上角画天气；不知道时画天色。
enum TimeOfDay: String, Sendable, Hashable, CaseIterable {
    case morning, day, evening, night

    static func at(_ date: Date) -> TimeOfDay {
        switch DeskFormat.tokyoHour(date) {
        case 5..<10: return .morning
        case 10..<17: return .day
        case 17..<21: return .evening
        default: return .night
        }
    }
}

enum Season: String, Sendable, Hashable, CaseIterable {
    case spring, summer, autumn, winter

    static func at(_ date: Date) -> Season {
        switch DeskFormat.tokyoCalendar.component(.month, from: date) {
        case 3...5: return .spring
        case 6...8: return .summer
        case 9...11: return .autumn
        default: return .winter
        }
    }
}

/// 天气。数据来自 Open-Meteo（见 WeatherSource.swift），在菜单里可以关掉。
enum Weather: String, Sendable, Hashable, CaseIterable {
    case clear, cloudy, fog, rain, thunder, snow, wind
}

/// 特殊节日的装扮。日期按东京时间算。
enum Festival: String, Sendable, Hashable, CaseIterable {
    case newYear         // 元旦 1/1–1/3
    case springFestival  // 除夕到正月初三（农历）
    case valentine       // 2/14
    case tanabata        // 7/7
    case midAutumn       // 农历八月十五
    case halloween       // 10/31
    case christmas       // 12/24–12/25
    case birthday        // 你在设置文件里写的生日

    static func on(_ date: Date, birthday: MonthDay? = nil) -> Festival? {
        let calendar = DeskFormat.tokyoCalendar
        let parts = calendar.dateComponents([.month, .day], from: date)
        guard let month = parts.month, let day = parts.day else { return nil }
        if let birthday, birthday.month == month, birthday.day == day { return .birthday }

        var lunar = Calendar(identifier: .chinese)
        lunar.timeZone = DeskFormat.tokyo
        let lunarParts = lunar.dateComponents([.month, .day, .isLeapMonth], from: date)
        let isLeap = lunarParts.isLeapMonth ?? false
        if let lunarMonth = lunarParts.month, let lunarDay = lunarParts.day, !isLeap {
            if lunarMonth == 1, (1...3).contains(lunarDay) { return .springFestival }
            if lunarMonth == 8, lunarDay == 15 { return .midAutumn }
        }
        // 除夕：第二天是正月初一
        if let tomorrow = calendar.date(byAdding: .day, value: 1, to: date) {
            let next = lunar.dateComponents([.month, .day, .isLeapMonth], from: tomorrow)
            if next.month == 1, next.day == 1, !(next.isLeapMonth ?? false) { return .springFestival }
        }

        switch (month, day) {
        case (1, 1...3): return .newYear
        case (2, 14): return .valentine
        case (7, 7): return .tanabata
        case (10, 31): return .halloween
        case (12, 24...25): return .christmas
        default: return nil
        }
    }
}

/// 小人此刻的完整样子。
struct Look: Sendable, Hashable {
    var pose: Pose
    var expression: Expression
    var time: TimeOfDay
    var season: Season
    var weather: Weather?
    var festival: Festival?
    /// 成长等级解锁的配饰。
    var accessory: Accessory? = nil
    /// 番茄钟专注中：头上绑一条头巾。
    var headband = false
}

/// 一小块像素：左上角在网格里的位置，加上若干行字符。字符对应调色板里的颜色，"." 是透明。
struct SpritePatch: Hashable, Sendable {
    var x: Int
    var y: Int
    var rows: [String]

    init(_ x: Int, _ y: Int, _ rows: [String]) {
        self.x = x
        self.y = y
        self.rows = rows
    }

    func shifted(dy: Int) -> SpritePatch {
        SpritePatch(x, y + dy, rows)
    }
}

/// 像素小人。18×18 的网格，全部是这里手写的像素，没有用任何现成图片。
/// 分区：左上角是天色或天气，头顶是节日装扮，右手边和身前是动作道具，最下面两行是季节。
/// 动画第二帧时，腿以上的部分整体下沉 1 格，像在呼吸；打盹时不动。
enum Sprite {
    static let grid = 18

    /// 调色板字符：O 橙、L 亮橙、D 深橙、K 黑、W 白、G 浅灰、g 深灰、P 紫、Y 黄、R 红、B 蓝、N 绿、p 粉、A 橘红。
    static let paletteKeys: Set<Character> = ["O", "L", "D", "K", "W", "G", "g", "P", "Y", "R", "B", "N", "p", "A"]

    private typealias S = SpritePatch

    /// 上半身：头顶一排高光，左边小耳朵，左下一条阴影。
    static let upperBody: [SpritePatch] = [
        S(1, 5, [
            ".LLLLLLLLLLLL",
            "OOOOOOOOOOOOO",
            "OOOOOOOOOOOOO",
            ".OOOOOOOOOOOO",
            ".OOOOOOOOOOOO",
            ".OOOOOOOOOOOO",
            ".OOOOOOOOOOOO",
            ".OOOOOOOOOOOO",
            ".OOOOOOOOOOOO",
        ]),
        S(2, 10, ["D", "D", "D", "D"]),
    ]

    /// 四条短腿，不跟着呼吸动。
    static let legs: [SpritePatch] = [S(2, 14, ["DO.OO..OO.OO", "DO.OO..OO.OO"])]

    /// 视线：干活时看向右手边的道具，看书、写字、打游戏时低头，思考时往右上看。
    static func gaze(for pose: Pose) -> (dx: Int, dy: Int) {
        switch pose {
        case .search, .hammer, .pencil, .laptop, .mail, .photo, .draw, .chat: return (1, 0)
        case .read, .write, .game: return (0, 1)
        case .think: return (1, -1)
        default: return (0, 0)
        }
    }

    /// 眼睛、眉毛、嘴巴和腮红。表情主要靠这几格像素。
    static func face(pose: Pose, expression: Expression, blinking: Bool) -> [SpritePatch] {
        if pose == .sleep {
            // 打盹：眼睛闭着、往下耷拉一格，嘴巴放松
            return [S(4, 10, ["KK....KK"]), S(7, 12, ["DD"])]
        }
        let (dx, dy) = pose == .movie ? (0, 0) : gaze(for: pose)
        var patches: [SpritePatch] = []

        if pose == .movie {
            patches.append(S(3, 8, ["KRRKKKKBBK", ".RR....BB."]))   // 3D 眼镜
        } else if blinking {
            patches.append(S(4 + dx, 9 + dy, ["KK....KK"]))
        } else {
            switch expression {
            case .normal:
                // 眼睛里一格白色高光；举手时睁大一点
                patches.append(pose == .raiseHand
                    ? S(4 + dx, 7 + dy, ["KW....KW", "KK....KK", "KK....KK"])
                    : S(4 + dx, 8 + dy, ["KW....KW", "KK....KK"]))
            case .happy:
                patches.append(S(3 + dx, 8 + dy, [".K......K.", "K.K....K.K"]))   // ^ ^
                patches.append(S(3, 10 + dy, ["p........p"]))                    // 腮红
            case .sleepy:
                patches.append(S(4 + dx, 8 + dy, ["DD....DD", "KK....KK"]))       // 眼皮耷拉一半
            case .worried:
                patches.append(S(4 + dx, 6 + dy, [".K....K.", "K......K"]))       // 八字眉
                patches.append(S(4 + dx, 8 + dy, ["KW....KW", "KK....KK"]))
                patches.append(S(13, 6 + dy, ["B", "B"]))                         // 一滴汗
            case .shy:
                patches.append(S(4 + dx, 9 + dy, ["KK....KK"]))                   // 不好意思看你
                patches.append(S(2, 10 + dy, ["pp........pp"]))                  // 大片腮红
            }
        }

        switch expression {
        case .normal: patches.append(S(7 + dx, 11 + dy, ["DD"]))
        case .happy: patches.append(S(6 + dx, 11 + dy, ["K..K", ".KK."]))
        case .sleepy: patches.append(S(7 + dx, 11 + dy, ["KK", "KK"]))           // 打哈欠
        case .worried: patches.append(S(6 + dx, 11 + dy, [".KK.", "K..K"]))
        case .shy: patches.append(S(7 + dx, 11 + dy, ["KK"]))
        }
        return patches
    }

    /// 每个动作两帧，交替播放；“减弱动态效果”打开时只用第一帧。道具都由手拿着，不悬空。
    static func props(for pose: Pose, frame: Int) -> [SpritePatch] {
        let b = frame % 2 == 1
        let leftArm = S(1, 10, ["O", "O"])
        switch pose {
        case .sleep:
            return [b ? S(15, 0, ["WWW", "..W", ".W.", "WWW"]) : S(14, 1, ["WWW", "..W", ".W.", "WWW"])]
        case .stand:
            return [leftArm, b ? S(14, 9, ["O", "O"]) : S(14, 10, ["O", "O"])]
        case .raiseHand:
            return [leftArm] + (b
                ? [S(14, 5, ["..OO", "..OO", ".O..", "OO..", "O..."]), S(17, 0, ["Y", "Y", ".", "Y"])]
                : [S(14, 5, [".OO", ".OO", ".O.", "OO.", "O.."]), S(17, 0, ["Y", "Y", "Y", ".", "Y"])])
        case .cheer:
            return b
                ? [S(0, 1, ["OO", "O.", "O.", "O.", "O."]), S(14, 1, [".OO", ".O.", ".O.", "O..", "O.."]),
                   S(17, 4, ["Y"]), S(5, 0, ["W"]), S(11, 2, ["Y"])]
                : [S(0, 2, ["OO", "O.", "O.", "O."]), S(14, 2, [".OO", ".O.", "O..", "O.."]),
                   S(16, 0, ["Y"]), S(4, 1, ["Y"]), S(12, 0, ["W"])]
        case .wave:
            return [leftArm] + (b
                ? [S(14, 4, ["..O", "..O", ".O.", "O.."]), S(15, 0, ["p.p", "ppp", ".p."])]
                : [S(14, 5, ["..O", ".O.", "O.."]), S(15, 1, ["p.p", "ppp", ".p."])])
        case .think:
            return [leftArm, S(14, 10, ["O"]), S(14, 6, ["W"]), S(15, 3, ["WW", "WW"])]
                + (b ? [S(15, 0, ["WWW", "WWW"])] : [])
        case .search:
            return [leftArm, b ? S(14, 5, [".gg.", "gBBg", "gWBg", ".gg.", ".g..", "O..."])
                               : S(14, 4, [".gg.", "gBWg", "gBBg", ".gg.", ".g..", "O..."])]
        case .hammer:
            return [leftArm] + (b
                ? [S(14, 9, ["...G", "OggG", "...G"]), S(15, 12, ["Y.Y"])]
                : [S(14, 3, ["GGG", "GGG", ".g.", ".g.", ".g.", "O.."])])
        case .pencil:
            let paper = S(14, 12, ["WWWW", "WWWW"])
            return [leftArm, paper] + (b
                ? [S(16, 8, ["P", "Y", "Y", "g"]), S(14, 10, ["OO"]), S(14, 12, ["g"])]
                : [S(15, 8, ["P", "Y", "Y", "g"]), S(14, 10, ["O"])])
        case .laptop:
            return [leftArm, S(16, 7, ["gg", b ? "Wg" : "Bg", "Bg", "Bg", "gg"]), S(13, 12, ["GGGGG"]),
                    b ? S(14, 11, ["OO"]) : S(14, 11, ["O"])]
        case .guitar:
            return [
                S(8, 10, ["..PP..", ".PgPP.", "PPPgPP", ".PPPP."]),
                S(13, 6, ["...W", "..g.", ".g..", "g..."]),
                S(14, 8, [".O", "O."]),
                b ? S(11, 11, ["O"]) : S(11, 12, ["O"]),
                b ? S(15, 3, ["YYY", "Y.."]) : S(14, 1, ["..Y", "YYY"]),
            ]
        case .movie:
            return [leftArm, S(14, 9, ["YWY", "RWR", "RWR", "RWR"])]
                + (b ? [S(15, 6, ["Y"]), S(16, 7, ["W"])] : [S(16, 8, ["W"])])
        case .game:
            return [S(5, 12, ["O"]), S(12, 12, ["O"]), S(6, 11, ["gggggg", b ? "gWggYg" : "gWggRg", "gggggg"])]
        case .chat:
            return [leftArm, S(15, 8, ["gg", "gB", "gB", "gg"]), S(14, 10, ["O"]),
                    S(13, 1, ["WWWWW", b ? "WWgWW" : "WgWgW", "WWWWW", "W...."])]
        case .read:
            return [S(4, 12, ["O"]), S(12, 12, ["O"]),
                    S(5, 11, ["WWWgWWW", b ? "WGWgWWW" : "WWWgWGW", "GGGgGGG"])] + (b ? [S(9, 10, ["WW"])] : [])
        case .draw:
            return [S(3, 11, [".GGGG.", "GRYBGG", ".GGGG."]),
                    S(14, 7, [b ? "...B" : "...R", "..g.", ".g..", "O..."])] + (b ? [S(16, 11, ["B"])] : [])
        case .write:
            return [S(5, 11, ["WWWWWW", b ? "WgggWW" : "WggWWW", "WWWWWW"]),
                    b ? S(9, 9, ["...P", "..Y.", ".Y..", "g..."]) : S(10, 9, ["...P", "..Y.", ".Y..", "g..."]),
                    S(14, 10, ["O"])]
        case .mail:
            return [leftArm, b ? S(14, 7, ["GWWG", "WRRW", "WWWW"]) : S(14, 8, ["GWWG", "WGGW", "WWWW"]),
                    S(14, b ? 10 : 11, ["O"])]
        case .photo:
            return [leftArm, S(14, 8, [".gg.", "gggg", "gBWg", "gggg"]), S(14, 12, ["O"])]
                + (b ? [S(15, 5, ["W.W", ".W."])] : [])
        }
    }

    /// 左上角：知道天气画天气，否则画天色。
    static func sky(time: TimeOfDay, weather: Weather?) -> [SpritePatch] {
        guard let weather else {
            switch time {
            case .morning: return [S(0, 2, [".Y.", "YYY"])]
            case .day: return []
            case .evening: return [S(0, 2, [".A.", "AAA"])]
            case .night: return [S(0, 0, [".WW", "WW.", "WW.", ".WW"])]
            }
        }
        switch weather {
        case .clear:
            return time == .night ? [S(0, 0, [".WW", "WW.", "WW.", ".WW"]), S(3, 0, ["Y"])]
                                  : [S(0, 0, [".YY.", "YYYY", "YYYY", ".YY."])]
        case .cloudy:
            return [S(0, 1, [".WW.", "WWWW"])]
        case .fog:
            return [S(0, 0, ["GGGG", "....", "GGG.", "....", "GG.."]), S(14, 13, ["GGGG", "....", ".GGG"])]
        case .rain:
            return [S(0, 0, [".GG.", "GGGG"]), S(0, 3, ["B..", "..B"]), S(14, 13, ["B...", "..B.", "....", ".B.B"])]
        case .thunder:
            return [S(0, 0, [".gg.", "gggg", "..Y.", ".Y..", "Y..."]), S(14, 13, ["B...", "..B.", "....", ".B.B"])]
        case .snow:
            return [S(0, 0, [".WW.", "WWWW"]), S(0, 3, ["W..", "..W"]), S(14, 13, ["W...", "..W.", "....", ".W.W"])]
        case .wind:
            return [S(0, 0, ["GGG.", "...G", "GGG."]), S(14, 14, ["GG..", "...G", ".GG."])]
        }
    }

    /// 配饰画在身体上、道具下面（手里的东西会挡住它）。
    static func accessory(_ accessory: Accessory) -> [SpritePatch] {
        let scarf = [S(2, 12, ["RRRRRRRRRRRR"]), S(4, 13, ["R", "R"])]
        let badge = [S(11, 9, [".Y.", "YYY", ".Y."])]
        switch accessory {
        case .scarf: return scarf
        case .scarfAndBadge: return scarf + badge
        case .cape: return [S(1, 8, ["P", "P", "P", "P", "P", "P"])] + scarf + badge
        }
    }

    /// 专注时的头巾：白布、正中一个红点，右边露出结。
    static let headband: [SpritePatch] = [S(2, 6, ["WWWWWRWWWWWW"]), S(14, 6, ["W", ".W"])]

    /// 最下面两行：季节。
    static func ground(for season: Season) -> [SpritePatch] {
        switch season {
        case .spring: return [S(3, 16, ["p...p....p", "..p....p.."])]
        case .summer: return [S(2, 16, ["N.N....N.N.N", "NNN.NN.NNNNN"])]
        case .autumn: return [S(3, 16, ["A....Y....", "..Y....A.."])]
        case .winter: return [S(1, 16, [".W..WW...W..W", "WWWWWWWWWWWWW"])]
        }
    }

    /// 节日装扮都戴在头顶，不挡动作道具。
    static func outfit(for festival: Festival) -> [SpritePatch] {
        switch festival {
        case .christmas:
            return [S(3, 1, [".....RRRRW", "...RRRRRR.", ".RRRRRRRR.", "WWWWWWWWWW"])]
        case .halloween:
            return [S(2, 0, [".....PP.....", "....PPPP....", "...PPPPPP...", "...YYYYYY...", "PPPPPPPPPPPP"])]
        case .springFestival:
            return [S(7, 0, [".Y.", "RRR", "RYR", "RRR", ".Y."])]
        case .newYear:
            return [S(5, 1, ["...N..", "..YY..", ".WWWW.", "WWWWWW"])]
        case .valentine:
            return [S(7, 1, ["R.R", "RRR", ".R."])]
        case .tanabata:
            return [S(7, 1, [".Y.", "YYY", ".Y."])]
        case .midAutumn:
            return [S(4, 1, ["WW....WW", "WW....WW", "WW....WW", "WW....WW"])]
        case .birthday:
            return [S(5, 0, ["..Y...", "..R...", ".WWWW.", "pRpRpR", "WWWWWW"])]
        }
    }

    /// 从下到上叠起来的全部像素块。
    static func layers(look: Look, frame: Int, blinking: Bool) -> [SpritePatch] {
        let breath = look.pose != .sleep && frame % 2 == 1 ? 1 : 0
        let upper = upperBody
            + face(pose: look.pose, expression: look.expression, blinking: blinking)
            + (look.accessory.map(accessory) ?? [])
            + (look.headband ? headband : [])
            + props(for: look.pose, frame: frame)
            + (look.festival.map(outfit(for:)) ?? [])
        return ground(for: look.season)
            + sky(time: look.time, weather: look.weather)
            + legs
            + upper.map { $0.shifted(dy: breath) }
    }

    /// 所有可能的样子（用于统计和测试）。
    static func allLooks(includeWeather: Bool, includeFestival: Bool) -> [Look] {
        let weathers: [Weather?] = includeWeather ? [nil] + Weather.allCases.map { Optional($0) } : [nil]
        let festivals: [Festival?] = includeFestival ? [nil] + Festival.allCases.map { Optional($0) } : [nil]
        var looks: [Look] = []
        for pose in Pose.allCases {
            for expression in Expression.allCases {
                for time in TimeOfDay.allCases {
                    for season in Season.allCases {
                        for weather in weathers {
                            for festival in festivals {
                                looks.append(Look(pose: pose, expression: expression, time: time, season: season,
                                                  weather: weather, festival: festival))
                            }
                        }
                    }
                }
            }
        }
        return looks
    }
}
