import AppKit
import Observation

enum RobotSize: String, CaseIterable {
    case small, medium, large

    var points: CGFloat {
        switch self {
        // 18 格的像素网格，每格 3 / 4 / 5 点，保证像素边缘对齐。
        case .small: return 54
        case .medium: return 72
        case .large: return 90
        }
    }

    var title: String {
        switch self {
        case .small: return "小"
        case .medium: return "中"
        case .large: return "大"
        }
    }
}

/// 系统日历里接下来的一件事（只在本机显示）。
struct UpcomingEvent: Equatable, Sendable {
    var id: String
    var title: String
    var start: Date
}

/// 界面读取的全部状态。
@MainActor
@Observable
final class AppModel {
    var usage = UsageSnapshot.empty
    var summary = DeskSummary.empty
    /// 每 30 秒或数据变化时推进，界面里和时间有关的判断都用它。
    var now = Date()

    var robotSize: RobotSize { didSet { defaults.set(robotSize.rawValue, forKey: Keys.size) } }
    var userOpacity: Double { didSet { defaults.set(userOpacity, forKey: Keys.opacity) } }
    var companionEnabled: Bool { didSet { defaults.set(companionEnabled, forKey: Keys.companion) } }
    var quietHours: Bool { didSet { defaults.set(quietHours, forKey: Keys.quiet) } }

    /// 你现在在用哪类 app（只看最前面的 app）。
    var activity: UserActivity = .none
    /// 调试用：启动参数里强制指定动作或节日，方便截图检查。
    var poseOverride: Pose?
    var festivalOverride: Festival?
    // MARK: 实时额度

    /// 是否用登录令牌查询实时额度（用户 2026-11-26 同意；菜单里可关）。
    var liveUsageEnabled: Bool { didSet { defaults.set(liveUsageEnabled, forKey: Keys.liveUsage) } }
    private(set) var liveLimits: [LiveLimit]?
    private(set) var liveFetchedAt: Date?

    /// 实时额度最近一次没取到的原因；取到了就清空。
    var liveProblem: String?

    func setLive(_ limits: [LiveLimit]?) {
        if limits != nil { liveProblem = nil }
        liveLimits = limits
        liveFetchedAt = limits == nil ? nil : Date()
    }

    /// 实时额度在 30 分钟内才算数，否则回退到状态栏脚本的数据。
    private var freshLive: [LiveLimit]? {
        guard liveUsageEnabled, let liveLimits, let liveFetchedAt,
              now.timeIntervalSince(liveFetchedAt) <= UsageSnapshot.staleAfter else { return nil }
        return liveLimits
    }

    /// 详情条里的圆环。
    var gauges: [Gauge] {
        if let live = freshLive { return Gauge.pair(live: live, now: now) }
        return Gauge.pair(usage: usage, summary: summary, now: now)
    }

    /// 用得最多的那个额度：小人身上的小圆环、表情和额度提醒都看它。
    var tightestQuota: RateWindow? { tightest?.window }

    /// 用得最多的那个额度叫什么（“本周”“Fable”……）。
    var tightestQuotaTitle: String? { tightest?.title }

    /// 用得最多的那个额度是不是某个模型单独的额度（只有实时额度里才有）。
    var tightestIsModel: Bool {
        guard let live = freshLive, let worst = live.max(by: { $0.usedPercentage < $1.usedPercentage }) else { return false }
        return !worst.isOverall
    }

    private var tightest: (title: String, window: RateWindow)? {
        if let live = freshLive, let liveFetchedAt,
           let worst = live.max(by: { $0.usedPercentage < $1.usedPercentage }) {
            return (worst.title, RateWindow(usedPercentage: worst.usedPercentage, resetsAt: worst.resetsAt, observedAt: liveFetchedAt))
        }
        guard let window = usage.tightest(at: now) else { return nil }
        let title = usage.windows.first { $0.window == window }?.kind.title ?? "本周"
        return (title, window)
    }

    /// 本周总用量（实时优先，否则状态栏数据），用来记走势。
    var overallWeekly: (used: Double, resetsAt: Date?)? {
        if let live = freshLive, let overall = live.first(where: \.isOverall) {
            return (overall.usedPercentage, overall.resetsAt)
        }
        return usage.sevenDay.map { ($0.usedPercentage, $0.resetsAt) }
    }

    // MARK: 本周走势

    private(set) var history: UsageHistory = UsageHistory()

    func recordHistory() {
        guard let weekly = overallWeekly else { return }
        var copy = history
        copy.record(used: weekly.used, resetsAt: weekly.resetsAt, at: now)
        guard copy != history else { return }
        history = copy
        if let data = try? JSONEncoder().encode(copy) { defaults.set(data, forKey: Keys.history) }
    }

    /// 只给预览图用：换一份走势，不存。
    func previewHistory(_ value: UsageHistory) { history = value }

    /// “照这个速度，重置前约用到 X%”；数据不够时为 nil。
    var projection: Double? { history.projection(at: now) }

    // MARK: 菜单栏与通知

    var menuBarEnabled: Bool { didSet { defaults.set(menuBarEnabled, forKey: Keys.menuBar) } }
    var notifyEnabled: Bool { didSet { defaults.set(notifyEnabled, forKey: Keys.notify) } }

    /// 你刚点了它：挥手、开心一下（约 1.5 秒）。
    var reacting = false

    /// 数字可能不是最新（没有实时额度，且状态栏数据超过 30 分钟）。
    /// 开着实时额度、但手上没有新鲜的实时数字时，说明原因。
    var liveProblemNote: String? {
        guard liveUsageEnabled, freshLive == nil, let liveProblem else { return nil }
        return "实时额度没取到：\(liveProblem)"
    }

    var quotaIsStale: Bool {
        freshLive == nil && usage.isStale(at: now)
    }

    /// 调试用：强制指定天气。
    var weatherOverride: Weather?
    /// 查天气用的城市；nil 表示关掉天气（完全不联网）。
    var weatherCityID: String? {
        didSet { defaults.set(weatherCityID ?? "off", forKey: Keys.weatherCity) }
    }
    private var fetchedWeather: Weather?
    private var weatherFetchedAt: Date?

    /// 超过 2 小时没更新成功的天气不再显示。
    var weather: Weather? {
        if let weatherOverride { return weatherOverride }
        guard weatherCityID != nil, let fetchedWeather, let weatherFetchedAt,
              now.timeIntervalSince(weatherFetchedAt) < 2 * 60 * 60 else { return nil }
        return fetchedWeather
    }

    func setWeather(_ weather: Weather?) {
        fetchedWeather = weather
        weatherFetchedAt = weather == nil ? nil : Date()
        defaults.set(weather?.rawValue, forKey: Keys.weatherValue)
        defaults.set(weatherFetchedAt, forKey: Keys.weatherDate)
    }

    /// 刚做完一件事（20 秒内）：小人举手庆祝一下。
    private var justFinished: Bool {
        summary.sessions.contains { $0.state == .done && now.timeIntervalSince($0.record.updatedAt) < 20
            && ($0.record.lastWorkSeconds ?? 0) >= 30 }
    }

    /// 正在干活的会话里最近更新的那个，用它的工具决定动作。
    private var currentTool: String? {
        summary.sessions.filter { $0.state == .working }.max { $0.record.updatedAt < $1.record.updatedAt }?.record.tool
    }

    var pose: Pose {
        poseOverride ?? Pose.resolve(mood: summary.mood, activity: activity, tool: currentTool,
                                     justFinished: justFinished, hasSessions: !summary.sessions.isEmpty,
                                     waving: reacting && !shy && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion)
    }

    var festival: Festival? { festivalOverride ?? Festival.on(now, birthday: config.birthday) }

    /// 小人此刻的完整样子：动作 × 表情 × 天色或天气 × 季节 × 节日 × 配饰。
    var look: Look {
        let festival = festival
        let remaining = tightestQuota.map { 100 - $0.displayPercentage(at: now) }
        let expression: Expression = shy ? .shy
            : reacting ? .happy
            : Expression.resolve(now: now, quotaRemaining: remaining, justFinished: justFinished, festival: festival, batteryLow: batteryLow)
        return Look(pose: pose, expression: expression,
                    time: TimeOfDay.at(now), season: Season.at(now), weather: weather, festival: festival,
                    accessory: Growth.accessory(level: level), headband: pomodoro.isFocusing)
    }

    // MARK: 学习与生活

    /// 你写的设置文件（倒计时、生日、睡觉时间、收件箱）和单词卡。
    var config = DeskConfig()
    var cards: [Flashcard] = []

    var pomodoro: Pomodoro { didSet { save(pomodoro, forKey: Keys.pomodoro) } }
    /// 学习时长和 Claude 小结。改动频繁，由控制器按需保存。
    var tracker: StudyTracker
    func saveTracker() { save(tracker, forKey: Keys.tracker) }

    var level: Int { Growth.level(studyDays: tracker.studyDays, focusCount: tracker.totalFocus) }

    /// 你连点它三下：害羞一下。
    var shy = false
    var batteryLow = false
    /// 今天的最大降水概率（%）。
    var rainChance: Int?
    /// 系统日历里接下来的一件事。
    var nextEvent: UpcomingEvent?
    /// 键盘鼠标最近 2 分钟有动静。
    var userActive = false

    var cardsEnabled: Bool { didSet { defaults.set(cardsEnabled, forKey: Keys.cards) } }
    var sitEnabled: Bool { didSet { defaults.set(sitEnabled, forKey: Keys.sit) } }
    var eyeEnabled: Bool { didSet { defaults.set(eyeEnabled, forKey: Keys.eye) } }
    var doneNotifyEnabled: Bool { didSet { defaults.set(doneNotifyEnabled, forKey: Keys.doneNotify) } }
    var calendarEnabled: Bool { didSet { defaults.set(calendarEnabled, forKey: Keys.calendar) } }
    var hotkeyEnabled: Bool { didSet { defaults.set(hotkeyEnabled, forKey: Keys.hotkey) } }

    // MARK: 本地 AI（默认全关，你在菜单里打开）

    /// 陪伴观察：每 2 分钟看一眼最前面的窗口。
    var observerEnabled: Bool { didSet { defaults.set(observerEnabled, forKey: Keys.observer) } }
    /// 晚上 22 点后写一段当天小结（需要陪伴观察开着）。
    var summaryEnabled: Bool { didSet { defaults.set(summaryEnabled, forKey: Keys.summary) } }
    /// 书写样本：读你在输入框里写完的文字，本地脱敏后存下来。
    var styleEnabled: Bool { didSet { defaults.set(styleEnabled, forKey: Keys.style) } }
    /// 此刻真的在看（开着、有权限、你没离开）：小人头上亮一个小点。
    var observing = false

    /// 最近用过的项目文件夹（新的在前，最多 8 个）。
    private(set) var recentProjects: [String]

    func noteProjects(_ paths: [String]) {
        var list = recentProjects
        for path in paths where !path.isEmpty {
            list.removeAll { $0 == path }
            list.insert(path, at: 0)
        }
        list = Array(list.prefix(8))
        guard list != recentProjects else { return }
        recentProjects = list
        defaults.set(list, forKey: Keys.recent)
    }

    /// 杂项记录（倒计时提醒到哪一档、周报、升级提示、单词卡时间等）。
    func stored<T: Decodable>(_ type: T.Type, forKey key: String) -> T? {
        defaults.data(forKey: key).flatMap { try? JSONDecoder().decode(T.self, from: $0) }
    }

    func save<T: Encodable>(_ value: T, forKey key: String) {
        if let data = try? JSONEncoder().encode(value) { defaults.set(data, forKey: key) }
    }

    /// 机器人所在的屏幕支持触控时为 true：间距再放大一点。
    var touchComfort = false
    /// 最近一句陪伴话语，详情窗顶部也会显示。
    var lastLine: String?
    /// 每加一次，机器人轻跳一下。
    var hopToken = 0

    @ObservationIgnored private let defaults = UserDefaults.standard

    private enum Keys {
        static let size = "robotSize"
        static let opacity = "robotOpacity"
        static let companion = "companionEnabled"
        static let quiet = "quietHours"
        static let positions = "positions"
        static let lastDisplay = "lastDisplay"
        static let companionState = "companionState"
        static let weatherCity = "weatherCity"
        static let liveUsage = "liveUsageEnabled"
        static let history = "usageHistory"
        static let menuBar = "menuBarEnabled"
        static let notify = "notifyWhenWaiting"
        static let weatherValue = "weatherValue"
        static let weatherDate = "weatherDate"
        static let pomodoro = "pomodoro"
        static let tracker = "studyTracker"
        static let cards = "cardsEnabled"
        static let sit = "sitReminder"
        static let eye = "eyeReminder"
        static let doneNotify = "notifyWhenDone"
        static let calendar = "calendarEnabled"
        static let hotkey = "hotkeyEnabled"
        static let recent = "recentProjects"
        static let observer = "observerEnabled"
        static let summary = "eveningSummaryEnabled"
        static let style = "styleSamplesEnabled"
    }

    init() {
        robotSize = defaults.string(forKey: Keys.size).flatMap(RobotSize.init(rawValue:)) ?? .medium
        let opacity = defaults.object(forKey: Keys.opacity) as? Double ?? 1
        userOpacity = min(1, max(0.3, opacity))
        companionEnabled = defaults.object(forKey: Keys.companion) as? Bool ?? true
        quietHours = defaults.bool(forKey: Keys.quiet)
        // 要读 Claude Code 的登录令牌、调未公开接口，所以默认关，由你在菜单里打开。
        liveUsageEnabled = defaults.object(forKey: Keys.liveUsage) as? Bool ?? false
        menuBarEnabled = defaults.object(forKey: Keys.menuBar) as? Bool ?? true
        notifyEnabled = defaults.object(forKey: Keys.notify) as? Bool ?? true
        if let data = defaults.data(forKey: Keys.history), let saved = try? JSONDecoder().decode(UsageHistory.self, from: data) {
            history = saved
        }
        pomodoro = defaults.data(forKey: Keys.pomodoro).flatMap { try? JSONDecoder().decode(Pomodoro.self, from: $0) } ?? Pomodoro()
        tracker = defaults.data(forKey: Keys.tracker).flatMap { try? JSONDecoder().decode(StudyTracker.self, from: $0) } ?? StudyTracker()
        cardsEnabled = defaults.object(forKey: Keys.cards) as? Bool ?? true
        sitEnabled = defaults.object(forKey: Keys.sit) as? Bool ?? true
        eyeEnabled = defaults.object(forKey: Keys.eye) as? Bool ?? false
        doneNotifyEnabled = defaults.object(forKey: Keys.doneNotify) as? Bool ?? true
        calendarEnabled = defaults.object(forKey: Keys.calendar) as? Bool ?? true
        hotkeyEnabled = defaults.object(forKey: Keys.hotkey) as? Bool ?? false
        recentProjects = defaults.stringArray(forKey: Keys.recent) ?? []
        observerEnabled = defaults.bool(forKey: Keys.observer)
        summaryEnabled = defaults.object(forKey: Keys.summary) as? Bool ?? true
        styleEnabled = defaults.bool(forKey: Keys.style)
        let city = defaults.string(forKey: Keys.weatherCity) ?? "tokyo"
        weatherCityID = WeatherCity.find(city)?.id
        fetchedWeather = defaults.string(forKey: Keys.weatherValue).flatMap(Weather.init(rawValue:))
        weatherFetchedAt = defaults.object(forKey: Keys.weatherDate) as? Date
    }

    // MARK: 布局尺寸（触屏时放大）

    var rowMinHeight: CGFloat { touchComfort ? 52 : 44 }
    var spacing: CGFloat { touchComfort ? 14 : 10 }
    var controlMinHeight: CGFloat { touchComfort ? 48 : 44 }

    // MARK: 位置记忆（按显示器）

    func storedPosition(forDisplay key: String) -> StoredPosition? {
        guard let all = defaults.dictionary(forKey: Keys.positions),
              let entry = all[key] as? [String: Any],
              let edge = (entry["edge"] as? String).flatMap(ScreenEdge.init(rawValue:)),
              let fraction = entry["fraction"] as? Double else { return nil }
        return StoredPosition(edge: edge, fraction: fraction)
    }

    func store(_ position: StoredPosition, forDisplay key: String) {
        var all = defaults.dictionary(forKey: Keys.positions) ?? [:]
        all[key] = ["edge": position.edge.rawValue, "fraction": position.fraction]
        defaults.set(all, forKey: Keys.positions)
        defaults.set(key, forKey: Keys.lastDisplay)
    }

    var lastDisplayKey: String? { defaults.string(forKey: Keys.lastDisplay) }

    // MARK: 陪伴状态

    var companionState: CompanionState {
        get {
            guard let data = defaults.data(forKey: Keys.companionState),
                  let state = try? JSONDecoder().decode(CompanionState.self, from: data) else { return CompanionState() }
            return state
        }
        set {
            if let data = try? JSONEncoder().encode(newValue) {
                defaults.set(data, forKey: Keys.companionState)
            }
        }
    }
}

/// 读 ~/Library/Application Support/MornyeDesk/ 里的两个文件，并监听目录变化。
/// 只读本机文件，不联网。
@MainActor
final class DataStore {
    static let directory: URL = FileManager.default
        .urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("MornyeDesk", isDirectory: true)

    private let model: AppModel
    private var source: DispatchSourceFileSystemObject?
    private var timer: Timer?
    private var pendingReload = false
    private var records: [SessionRecord] = []
    /// 每次数据或时间推进后调用。
    var onUpdate: (() -> Void)?

    init(model: AppModel) {
        self.model = model
    }

    func start() {
        try? FileManager.default.createDirectory(at: Self.directory, withIntermediateDirectories: true)
        reload()
        watch()
        // 每 30 秒推进一次：清掉超时会话、让陪伴规则按时间走。
        timer = Timer.scheduledTimer(withTimeInterval: 30, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.refresh() }
        }
        timer?.tolerance = 5
    }

    private func watch() {
        let descriptor = open(Self.directory.path, O_EVTONLY)
        guard descriptor >= 0 else { return }
        let source = DispatchSource.makeFileSystemObjectSource(fileDescriptor: descriptor, eventMask: [.write, .rename, .delete], queue: .main)
        source.setEventHandler { [weak self] in
            MainActor.assumeIsolated { self?.scheduleReload() }
        }
        source.setCancelHandler { close(descriptor) }
        source.resume()
        self.source = source
    }

    /// 脚本是“写临时文件再改名”，一次更新会连着触发几次事件，合并成一次读取。
    private func scheduleReload() {
        guard !pendingReload else { return }
        pendingReload = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) { [weak self] in
            MainActor.assumeIsolated {
                self?.pendingReload = false
                self?.reload()
            }
        }
    }

    func reload() {
        let fm = FileManager.default
        // 解析失败（文件不存在或写坏了）时保留上一次的值。
        if let data = fm.contents(atPath: Self.directory.appendingPathComponent("usage.json").path),
           let usage = StoreParser.usage(from: data) {
            if model.usage != usage { model.usage = usage }
        }
        if let data = fm.contents(atPath: Self.directory.appendingPathComponent("sessions.json").path),
           let parsed = StoreParser.sessions(from: data) {
            records = parsed.filter { $0.source != .poki }
        }
        // iPhone 上的 Poki：和 sessions.json 同一种格式，在干活或等你时出现；超过 5 分钟没更新就不算。
        if let data = fm.contents(atPath: Self.directory.appendingPathComponent("poki.json").path),
           let poki = StoreParser.sessions(from: data) {
            records = records.filter { $0.source != .poki }
                + poki.filter { Date().timeIntervalSince($0.updatedAt) < 300 }
        }
        refresh()
    }

    private func refresh() {
        let summary = DeskSummary.make(records: records, meters: model.usage.meters, now: Date())
        if model.summary != summary { model.summary = summary }
        onUpdate?()
    }
}
