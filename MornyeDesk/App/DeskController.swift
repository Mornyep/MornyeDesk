import AppKit
import ServiceManagement
import SwiftUI
import UserNotifications

/// 把机器人浮窗、详情窗、提示泡和设置菜单串起来。
@MainActor
final class DeskController: NSObject, NSWindowDelegate {
    private let model = AppModel()
    private lazy var store = DataStore(model: model)
    private lazy var weatherService = WeatherService(model: model)
    private lazy var liveUsage = LiveUsageService(model: model)
    private lazy var observer = ObserverService(model: model)
    private lazy var styleCollector = StyleCollector(model: model)

    private let robotPanel = FloatingPanel(allowsKey: false)
    private let detailPanel = FloatingPanel(allowsKey: true)
    private let bubblePanel = FloatingPanel(allowsKey: false)
    private let interaction = InteractionView(frame: .zero)

    private var detailHost: NSView?
    private var pressOrigin: CGPoint = .zero
    private var frameOriginAtPress: CGPoint = .zero
    private var bubbleTimer: Timer?
    private var keyMonitor: Any?
    private var clickMonitor: Any?
    private var statusItem: NSStatusItem?
    private var lastDetailHide = Date.distantPast
    private var waitWatch = WaitWatch()
    private var reactionTask: Task<Void, Never>?

    private lazy var calendarService = CalendarService(model: model)
    private let hotKey = HotKey()
    private let capture = CapturePanel()
    private var sitWatch = ActiveWatch(interval: 50 * 60)
    private var eyeWatch = ActiveWatch(interval: 20 * 60)
    private var batteryWatch = BatteryWatch()
    private var doneWatch = DoneWatch()
    private var pomodoroTimer: Timer?
    private var tapTimes: [Date] = []
    private var configStamp: Date?
    private var cardsStamp: Date?
    private var lastTrackerSave = Date.distantPast
    private var bubbleTask: Task<Void, Never>?

    private static let configURL = DataStore.directory.appendingPathComponent("config.txt")
    private static let cardsURL = DataStore.directory.appendingPathComponent("cards.txt")

    /// 杂项记录的键。
    private enum Memo {
        static let countdowns = "countdownNotified"
        static let pace = "paceWarnedFor"
        static let weekly = "weeklyReportKey"
        static let level = "announcedLevel"
        static let card = "lastCardAt"
        static let event = "eventReminded"
    }

    /// 详情条从哪里展开：小人旁边，或菜单栏图标下方。
    private enum Anchor { case robot, statusItem }
    private var detailAnchor = Anchor.robot

    private var reduceMotion: Bool { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }

    func start() {
        buildRobotPanel()
        buildDetailPanel()
        bubblePanel.ignoresMouseEvents = true

        store.onUpdate = { [weak self] in self?.dataDidUpdate() }
        liveUsage.onChange = { [weak self] in self?.dataDidUpdate() }
        store.start()
        weatherService.start()
        liveUsage.start()
        updateStatusItem()
        setUpNotifications()
        calendarService.start()
        hotKey.action = { [weak self] in
            self?.detailAnchor = .robot
            self?.toggleDetail()
        }
        if model.hotkeyEnabled { hotKey.register() }
        capture.onSubmit = { [weak self] text in self?.saveCapture(text) }
        schedulePomodoroTimer()
        observer.say = { [weak self] text, action in
            guard let self else { return }
            self.model.lastLine = text
            if !self.detailPanel.isVisible { self.showBubble(text, action: action) }
        }
        observer.start()
        styleCollector.start()

        placeRobot(on: preferredScreen(), animated: false)
        robotPanel.orderFrontRegardless()

        // 只读“最前面的 app 是哪一类”，用来决定小人的动作。
        updateActivity(NSWorkspace.shared.frontmostApplication)
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) { [weak self] note in
            let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
            let bundleID = app?.bundleIdentifier
            let bundleURL = app?.bundleURL
            MainActor.assumeIsolated { self?.updateActivity(bundleID: bundleID, bundleURL: bundleURL) }
        }

        NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.screensChanged() }
        }
    }

    private func updateActivity(_ app: NSRunningApplication?) {
        updateActivity(bundleID: app?.bundleIdentifier, bundleURL: app?.bundleURL)
    }

    private func updateActivity(bundleID: String?, bundleURL: URL?) {
        let category = bundleURL.flatMap { Bundle(url: $0) }?.object(forInfoDictionaryKey: "LSApplicationCategoryType") as? String
        let activity = UserActivity.classify(bundleID: bundleID, category: category)
        markStudy(idle: SystemProbe.idleSeconds())   // 先把上一段时间算给上一个 app
        if model.activity != activity { model.activity = activity }
    }

    /// 调试用：强制指定动作和节日。
    func applyDebugOverrides(pose: String?, festival: String?, weather: String?) {
        model.poseOverride = pose.flatMap(Pose.init(rawValue:))
        model.festivalOverride = festival.flatMap(Festival.init(rawValue:))
        model.weatherOverride = weather.flatMap(Weather.init(rawValue:))
    }

    // MARK: 机器人浮窗

    private func buildRobotPanel() {
        let size = model.robotSize.points
        let container = NSView(frame: NSRect(x: 0, y: 0, width: size, height: size))
        let host = NSHostingView(rootView: RobotView(model: model))
        host.frame = container.bounds
        host.autoresizingMask = [.width, .height]
        interaction.frame = container.bounds
        interaction.autoresizingMask = [.width, .height]
        interaction.onPressBegan = { [weak self] point in self?.pressBegan(at: point) }
        interaction.onOutput = { [weak self] output in self?.handle(output) }
        interaction.onSecondaryClick = { [weak self] in self?.showMenu() }
        interaction.onDropFolder = { [weak self] url in self?.openNewSession(in: url) }
        container.addSubview(host)
        container.addSubview(interaction)
        robotPanel.contentView = container
        robotPanel.setContentSize(NSSize(width: size, height: size))
        updateAccessibility()
    }

    private func preferredScreen() -> NSScreen? {
        if let key = model.lastDisplayKey, let screen = NSScreen.screens.first(where: { $0.displayKey == key }) {
            return screen
        }
        return NSScreen.main ?? NSScreen.screens.first
    }

    private func placeRobot(on screen: NSScreen?, animated: Bool) {
        guard let screen else { return }
        let size = NSSize(width: model.robotSize.points, height: model.robotSize.points)
        let position = model.storedPosition(forDisplay: screen.displayKey) ?? .default
        let origin = DeskGeometry.origin(for: position, size: size, in: screen.visibleFrame)
        setRobotFrame(NSRect(origin: origin, size: size), animated: animated)
        model.touchComfort = screen.supportsTouch
    }

    private func setRobotFrame(_ frame: NSRect, animated: Bool) {
        if animated, !reduceMotion {
            NSAnimationContext.runAnimationGroup { context in
                context.duration = 0.22
                context.timingFunction = CAMediaTimingFunction(name: .easeOut)
                robotPanel.animator().setFrame(frame, display: true)
            }
        } else {
            robotPanel.setFrame(frame, display: true)
        }
    }

    private func screensChanged() {
        hideDetail()
        placeRobot(on: robotPanel.screen ?? preferredScreen(), animated: false)
    }

    private func screen(containing frame: NSRect) -> NSScreen? {
        let center = NSPoint(x: frame.midX, y: frame.midY)
        if let hit = NSScreen.screens.first(where: { $0.frame.contains(center) }) { return hit }
        // 拖到了所有屏幕之外：挑中心最近的那块。
        return NSScreen.screens.min { a, b in
            hypot(a.frame.midX - center.x, a.frame.midY - center.y) < hypot(b.frame.midX - center.x, b.frame.midY - center.y)
        }
    }

    // MARK: 手势

    private func pressBegan(at point: CGPoint) {
        pressOrigin = point
        frameOriginAtPress = robotPanel.frame.origin
    }

    private func handle(_ output: PressClassifier.Output) {
        switch output {
        case .none:
            break
        case .tap:
            noteTap()
            detailAnchor = .robot
            toggleDetail()
        case .longPress:
            showMenu()
        case .dragBegan:
            // 开始拖动时如果详情窗开着就先收起。
            hideDetail()
            hideBubble()
        case let .dragMoved(point):
            let origin = CGPoint(x: frameOriginAtPress.x + point.x - pressOrigin.x,
                                 y: frameOriginAtPress.y + point.y - pressOrigin.y)
            robotPanel.setFrameOrigin(origin)
        case .dragEnded:
            snapRobot()
        }
    }

    private func snapRobot() {
        guard let screen = screen(containing: robotPanel.frame) else { return }
        let origin = DeskGeometry.snap(robotPanel.frame, in: screen.visibleFrame)
        let frame = NSRect(origin: origin, size: robotPanel.frame.size)
        model.store(DeskGeometry.storedPosition(for: frame, in: screen.visibleFrame), forDisplay: screen.displayKey)
        model.touchComfort = screen.supportsTouch
        setRobotFrame(frame, animated: true)
    }

    // MARK: 详情窗

    private func buildDetailPanel() {
        let card = makeCard(cornerRadius: 12)
        let host = NSHostingView(rootView: DetailView(model: model, heightChanged: { [weak self] height in
            guard let self, self.detailPanel.isVisible else { return }
            if abs(height - self.detailPanel.frame.height) > 0.5 { self.layoutDetail() }
        }))
        host.translatesAutoresizingMaskIntoConstraints = false
        card.addSubview(host)
        detailHost = host
        NSLayoutConstraint.activate([
            host.leadingAnchor.constraint(equalTo: card.leadingAnchor),
            host.trailingAnchor.constraint(equalTo: card.trailingAnchor),
            host.topAnchor.constraint(equalTo: card.topAnchor),
        ])
        detailPanel.contentView = card
        detailPanel.hasShadow = true
        detailPanel.delegate = self
    }

    private func layoutDetail() {
        let statusFrame = detailAnchor == .statusItem ? statusItem?.button?.window?.frame : nil
        let anchorScreen = detailAnchor == .statusItem ? statusItem?.button?.window?.screen : robotPanel.screen
        guard let screen = anchorScreen ?? preferredScreen() else { return }
        let maxHeight = screen.visibleFrame.height - DeskGeometry.margin * 2
        // 内容自己决定高度，窗口跟着内容走。
        let wanted = detailHost?.fittingSize.height ?? 52
        let fitting = detailHost?.fittingSize.width ?? DetailView.width
        let size = CGSize(width: min(max(fitting, 120), DetailView.width), height: min(max(wanted, 44), maxHeight))
        let frame = statusFrame.map { DeskGeometry.frameBelow(anchor: $0, visible: screen.visibleFrame, size: size) }
            ?? DeskGeometry.attachedFrame(robot: robotPanel.frame, visible: screen.visibleFrame, size: size)
        detailPanel.setFrame(frame, display: true)
        detailPanel.invalidateShadow()
    }

    func openDetail() {
        if !detailPanel.isVisible { showDetail() }
    }

    private func toggleDetail() {
        detailPanel.isVisible ? hideDetail() : showDetail()
    }

    private func showDetail() {
        hideBubble()
        model.now = Date()
        layoutDetail()
        // 详情窗要能收到 Esc，所以打开时成为键盘窗口；app 本身不会被激活。
        detailPanel.makeKeyAndOrderFront(nil)
        detailPanel.makeFirstResponder(nil)
        layoutDetail()
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard event.keyCode == 53 else { return event }   // Esc
            MainActor.assumeIsolated { self?.hideDetail() }
            return nil
        }
        // 点在别的 app 里：收起。（点机器人由手势处理。）
        clickMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown]) { [weak self] _ in
            MainActor.assumeIsolated { self?.hideDetail() }
        }
    }

    private func hideDetail() {
        guard detailPanel.isVisible else { return }
        if let keyMonitor { NSEvent.removeMonitor(keyMonitor) }
        if let clickMonitor { NSEvent.removeMonitor(clickMonitor) }
        keyMonitor = nil
        clickMonitor = nil
        detailPanel.orderOut(nil)
        lastDetailHide = Date()
    }

    // MARK: 点它有反应

    /// 挥手、开心一下，约 1.5 秒。“减弱动态效果”打开时只换开心的脸，不挥手。
    private func react() {
        reactionTask?.cancel()
        model.reacting = true
        reactionTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(1.5))
            guard !Task.isCancelled else { return }
            self?.model.reacting = false
        }
    }

    /// 1.2 秒内连点三下：害羞一下（每一下照常开关小长条）。
    private func noteTap() {
        let now = Date()
        tapTimes = tapTimes.filter { now.timeIntervalSince($0) < 1.2 } + [now]
        guard tapTimes.count >= 3 else {
            react()
            return
        }
        tapTimes.removeAll()
        reactionTask?.cancel()
        model.reacting = false
        model.shy = true
        reactionTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(2))
            guard !Task.isCancelled else { return }
            self?.model.shy = false
        }
    }

    // MARK: 拖文件夹开新会话

    /// 用官方深链在 Claude 桌面 app 里开一个 Code 会话；Claude 会先让你确认这个文件夹。
    private func openNewSession(in folder: URL) {
        guard let url = DeepLink.newCodeSession(prompt: "", folder: folder.path) else { return }
        react()
        NSWorkspace.shared.open(url)
        showBubble("在 Claude 里给「\(folder.lastPathComponent)」开了个新会话，确认一下文件夹就好。")
    }

    // MARK: 菜单栏图标

    private func updateStatusItem() {
        guard model.menuBarEnabled else {
            if let statusItem { NSStatusBar.system.removeStatusItem(statusItem) }
            statusItem = nil
            return
        }
        if statusItem == nil {
            let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
            item.button?.target = self
            item.button?.action = #selector(statusItemClicked)
            statusItem = item
        }
        guard let button = statusItem?.button else { return }
        // 只放最紧的那个额度，字少一点，免得被刘海挡住。
        if let window = model.tightestQuota, let title = model.tightestQuotaTitle {
            let remaining = DeskFormat.percent(100 - window.displayPercentage(at: model.now))
            button.title = "\(title) \(remaining)"
            button.toolTip = model.gauges.map { "\($0.title) 剩 \($0.remaining.map(DeskFormat.percent) ?? "—")" }.joined(separator: " · ")
        } else {
            button.title = "Mornye"
            button.toolTip = "还没有额度读数"
        }
        button.alphaValue = model.quotaIsStale ? 0.5 : 1
    }

    @objc private func statusItemClicked() {
        if detailPanel.isVisible {
            hideDetail()
        } else if Date().timeIntervalSince(lastDetailHide) > 0.3 {
            detailAnchor = .statusItem
            showDetail()
        }
    }

    // MARK: 等你确认时的系统通知

    /// 通知里没有任何“批准 / 拒绝”按钮；点它只会打开小长条。
    private func setUpNotifications() {
        let center = UNUserNotificationCenter.current()
        center.delegate = self
        guard model.notifyEnabled else { return }
        center.requestAuthorization(options: [.alert, .sound]) { _, _ in }
    }

    /// 由计时驱动，和陪伴话语分开：关掉陪伴话语也照样通知。安静时段打开时，这段时间也不通知。
    private func checkWaitingNotification() {
        let waitingRows = model.summary.rows.filter { $0.primary.state == .waiting }
        guard waitWatch.step(isWaiting: !waitingRows.isEmpty, now: model.now), model.notifyEnabled else { return }
        let hour = DeskFormat.tokyoHour(model.now)
        if model.quietHours, hour >= 23 || hour < 8 { return }
        let content = UNMutableNotificationContent()
        content.title = "Claude 在等你确认"
        content.body = waitingRows.count > 1
            ? "\(waitingRows[0].name) 等 \(waitingRows.count) 个会话已经等了 3 分钟。"
            : "\(waitingRows[0].name) 已经等了 3 分钟。"
        content.sound = .default
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: "waiting", content: content, trigger: nil))
    }

    func windowDidResignKey(_ notification: Notification) {
        guard notification.object as? NSPanel === detailPanel else { return }
        // 菜单弹出等情况也会让窗口失去焦点；真正点到别处时由下一轮事件循环收起。
        DispatchQueue.main.async { [weak self] in
            MainActor.assumeIsolated {
                guard let self, !self.detailPanel.isKeyWindow else { return }
                self.hideDetail()
            }
        }
    }

    // MARK: 数据更新与陪伴

    private func dataDidUpdate() {
        let now = Date()
        model.now = now
        updateAccessibility()
        loadUserFiles()
        // 会话有动静时顺便更新实时额度，最多每分钟一次。
        liveUsage.refresh(minimumGap: LiveBackoff.normalGap)
        model.recordHistory()
        updateStatusItem()
        checkWaitingNotification()
        checkDoneNotifications()
        model.noteProjects(model.summary.rows.compactMap(\.cwd).reversed())
        for session in model.summary.sessions where session.state == .done {
            if let seconds = session.record.lastWorkSeconds {
                model.tracker.addClaude(sessionID: session.id, finishedAt: session.record.updatedAt, seconds: seconds)
            }
        }

        let idle = SystemProbe.idleSeconds()
        model.userActive = idle < StudyTracker.idleLimit
        markStudy(idle: idle)
        let power = SystemProbe.battery()
        model.batteryLow = BatteryWatch.isLow(percent: power.percent, charging: power.charging)
        let batteryNow = batteryWatch.step(percent: power.percent, charging: power.charging)
        let sitNow = model.sitEnabled && sitWatch.step(now: now, idleSeconds: idle)
        let eyeNow = model.eyeEnabled && eyeWatch.step(now: now, idleSeconds: idle)
        if let event = model.pomodoro.step(now: now, activity: model.activity) { handlePomodoro(event) }

        var state = model.companionState
        let input = CompanionInput(now: now, mood: model.summary.mood, sessions: model.summary.sessions,
                                   quota: model.tightestQuota, quietHours: model.quietHours,
                                   userActive: model.userActive, bedtime: model.config.bedtime)
        let event = CompanionEngine.step(state: &state, input: input)
        if state != model.companionState { model.companionState = state }
        if event == .waitingLong { model.hopToken += 1 }
        guard model.companionEnabled else { return }

        // 一次只说一句。要紧的（等你确认、额度见底、日程快到了）专注时也说；其余的专注和安静时段都不说。
        let focusing = model.pomodoro.isFocusing
        if let event, event == .waitingLong || event == .quota95 || !focusing {
            say(line(for: event))
            return
        }
        if let line = upcomingEventLine() {
            say(line)
            return
        }
        guard !focusing, !isQuietNow else { return }
        for candidate in [countdownLine, paceLine, levelLine, weeklyLine] {
            if let line = candidate() {
                say(line)
                return
            }
        }
        if batteryNow, let percent = power.percent {
            say("电量只剩 \(percent)% 了，找个插座吧。")
        } else if sitNow {
            say("已经连着用了 50 分钟电脑，站起来走两步？")
        } else if eyeNow {
            say("看看远处 20 秒，让眼睛歇一下。")
        } else if let card = dueCard() {
            showCard(card)
        }
    }

    private var isQuietNow: Bool {
        let hour = DeskFormat.tokyoHour(model.now)
        return model.quietHours && (hour >= 23 || hour < 8)
    }

    private func say(_ line: String) {
        model.lastLine = line
        if !detailPanel.isVisible { showBubble(line) }
    }

    private func line(for event: CompanionEvent) -> String {
        switch event {
        case .greeting:
            let nearest = CountdownNotice.nearest(model.config.countdowns, now: model.now)
            let weekly = model.overallWeekly.map { 100 - min(100, max(0, $0.used)) }
            return DailyBrief.morning(weather: model.weather, rainChance: model.rainChance,
                                      countdown: nearest.map { ($0.countdown.name, $0.days) },
                                      weeklyRemaining: weekly, hello: DailyBrief.hello(at: model.now))
        case .lateNight where model.config.bedtime != nil:
            return DailyBrief.night(today: model.tracker.today(model.now))
        default:
            return CompanionLines.line(for: event, quotaName: model.tightestQuotaTitle, isModel: model.tightestIsModel)
        }
    }

    // MARK: 你写的文件

    private static func modified(_ url: URL) -> Date? {
        (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
    }

    private func loadUserFiles() {
        let configDate = Self.modified(Self.configURL)
        if configDate != configStamp {
            configStamp = configDate
            let text = (try? String(contentsOf: Self.configURL, encoding: .utf8)) ?? ""
            model.config = DeskConfig.parse(text)
        }
        let cardsDate = Self.modified(Self.cardsURL)
        if cardsDate != cardsStamp {
            cardsStamp = cardsDate
            let text = (try? String(contentsOf: Self.cardsURL, encoding: .utf8)) ?? ""
            model.cards = Flashcard.parse(text)
        }
    }

    /// 打开设置文件；还没有的话先放一份只有说明的模板。
    private func openUserFile(_ url: URL, template: String) {
        if !FileManager.default.fileExists(atPath: url.path) {
            try? template.write(to: url, atomically: true, encoding: .utf8)
        }
        NSWorkspace.shared.open(url)
    }

    // MARK: 学习时长

    private func markStudy(idle: TimeInterval) {
        model.tracker.mark(now: Date(), activity: model.activity, idleSeconds: idle)
        if Date().timeIntervalSince(lastTrackerSave) > 300 {
            lastTrackerSave = Date()
            model.saveTracker()
        }
    }

    // MARK: 各种一句话提醒（返回 nil 表示这次不说）

    private func countdownLine() -> String? {
        var notified = model.stored([String: Int].self, forKey: Memo.countdowns) ?? [:]
        guard let hit = CountdownNotice.due(model.config.countdowns, now: model.now, notified: &notified) else { return nil }
        model.save(notified, forKey: Memo.countdowns)
        return CountdownNotice.text(name: hit.countdown.name, days: hit.days)
    }

    private func paceLine() -> String? {
        let warned = model.stored(Date.self, forKey: Memo.pace)
        guard PaceNotice.shouldWarn(projection: model.projection, resetsAt: model.history.resetsAt, warnedFor: warned),
              let reset = model.history.resetsAt else { return nil }
        model.save(reset, forKey: Memo.pace)
        return PaceNotice.text
    }

    private func levelLine() -> String? {
        let level = model.level
        guard let announced = model.stored(Int.self, forKey: Memo.level) else {
            model.save(level, forKey: Memo.level)   // 第一次运行：记下当前等级，不提示
            return nil
        }
        guard level > announced else { return nil }
        model.save(level, forKey: Memo.level)
        return Growth.levelUpText(level)
    }

    private func weeklyLine() -> String? {
        guard DailyBrief.isWeeklyTime(model.now) else { return nil }
        let key = DailyBrief.weekKey(model.now)
        guard model.stored(String.self, forKey: Memo.weekly) != key else { return nil }
        model.save(key, forKey: Memo.weekly)
        return DailyBrief.weekly(week: model.tracker.week(now: model.now), streak: model.tracker.streak(now: model.now))
    }

    /// 日历里的事开始前 10 分钟提醒一次。
    private func upcomingEventLine() -> String? {
        guard let event = model.nextEvent else { return nil }
        let minutes = event.start.timeIntervalSince(model.now) / 60
        guard minutes > 0, minutes <= 10, model.stored(String.self, forKey: Memo.event) != event.id else { return nil }
        model.save(event.id, forKey: Memo.event)
        return "\(Int(minutes.rounded(.up))) 分钟后：\(event.title)"
    }

    // MARK: 单词卡

    private func dueCard() -> Flashcard? {
        guard model.cardsEnabled, !model.cards.isEmpty, model.userActive else { return nil }
        guard let last = model.stored(Date.self, forKey: Memo.card) else {
            model.save(model.now, forKey: Memo.card)   // 刚装上：从现在开始计时
            return nil
        }
        guard model.now.timeIntervalSince(last) >= 45 * 60 else { return nil }
        model.save(model.now, forKey: Memo.card)
        return model.cards.randomElement()
    }

    /// 先出正面，5 秒后揭晓背面。
    private func showCard(_ card: Flashcard) {
        say("单词卡：\(card.front)　…")
        bubbleTask?.cancel()
        bubbleTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(5))
            guard !Task.isCancelled, let self else { return }
            self.say("单词卡：\(card.front) → \(card.back)")
        }
    }

    // MARK: 番茄钟

    private func startFocus() {
        model.pomodoro.start(now: Date())
        schedulePomodoroTimer()
        react()
        say("开始专注 25 分钟。这段时间我少说话。")
    }

    private func stopFocus() {
        model.pomodoro.stop()
        schedulePomodoroTimer()
        say("好，这一轮先到这里。")
    }

    /// 在到点的那一刻推进，不用等 30 秒一次的刷新。
    private func schedulePomodoroTimer() {
        pomodoroTimer?.invalidate()
        pomodoroTimer = nil
        guard let endsAt = model.pomodoro.endsAt else { return }
        let timer = Timer(fire: endsAt.addingTimeInterval(0.5), interval: 0, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                if let event = self.model.pomodoro.step(now: Date(), activity: self.model.activity) {
                    self.handlePomodoro(event)
                }
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        pomodoroTimer = timer
    }

    private func handlePomodoro(_ event: Pomodoro.Event) {
        switch event {
        case .focusEnded:
            model.tracker.addFocus(now: Date())
            model.saveTracker()
            notify(id: "pomodoro", title: "专注 25 分钟完成", body: "休息 5 分钟吧。")
            react()
            say("25 分钟到了，休息 5 分钟吧。")
        case .restEnded:
            notify(id: "pomodoro", title: "休息结束", body: "要再来一轮的话，长按小人选“开始专注”。")
            say("休息好了。要再来一轮的话，长按我选“开始专注”。")
        case .distracted:
            let left = max(1, Int((model.pomodoro.endsAt?.timeIntervalSince(Date()) ?? 0) / 60))
            say("专注中哦，还剩 \(left) 分钟。")
        }
        schedulePomodoroTimer()
    }

    // MARK: 做完了的通知

    private func checkDoneNotifications() {
        let finished = doneWatch.step(sessions: model.summary.sessions)
        guard model.doneNotifyEnabled, !isQuietNow else { return }
        for session in finished {
            let name = DeskSummary.projectName(cwd: session.cwd)
            let seconds = session.record.lastWorkSeconds ?? 0
            notify(id: "done-\(session.id)", title: "\(name) 做完了", body: "这一轮干了 \(StudyTracker.duration(seconds))。")
        }
    }

    private func notify(id: String, title: String, body: String) {
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.sound = .default
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: id, content: content, trigger: nil))
    }

    // MARK: 记一笔

    private func showCapture() {
        hideDetail()
        hideBubble()
        guard let screen = robotPanel.screen ?? preferredScreen() else { return }
        let frame = DeskGeometry.attachedFrame(robot: robotPanel.frame, visible: screen.visibleFrame, size: CGSize(width: 320, height: 44))
        capture.show(frame: frame)
    }

    private func saveCapture(_ text: String) {
        let path = model.config.inboxPath ?? CapturePanel.defaultInbox
        if CapturePanel.append(text, to: path, now: Date()) {
            react()
            say("记下了。")
        } else {
            say("没找到收件箱所在的文件夹，没写进去。可以在设置文件里用“收件箱”写一个路径。")
        }
    }

    private func updateAccessibility() {
        let count = model.summary.activeProjectCount
        let moodText: String
        switch model.summary.mood {
        case .working: moodText = "在干活"
        case .waiting: moodText = "等你确认"
        case .idle: moodText = "空闲"
        }
        var label = "Mornye Desk，\(moodText)，\(count) 个项目进行中"
        if let window = model.tightestQuota {
            label += "，额度剩余 \(DeskFormat.percent(100 - window.displayPercentage(at: model.now)))"
        }
        interaction.setAccessibilityLabel(label)
        interaction.toolTip = label
    }

    // MARK: 提示泡

    /// action 不为 nil 时气泡可以点（比如“帮我看看”）；否则点击会穿过气泡。
    private func showBubble(_ text: String, action: (() -> Void)? = nil) {
        guard let screen = robotPanel.screen ?? preferredScreen() else { return }
        let card = makeCard(cornerRadius: 12)
        let host = NSHostingView(rootView: BubbleView(text: text))
        let size = BubbleView.fittedSize(for: text)
        host.frame = NSRect(origin: .zero, size: size)
        card.addSubview(host)
        if let action {
            let click = ClickCatcher(frame: host.frame)
            click.action = { [weak self] in
                self?.hideBubble()
                action()
            }
            card.addSubview(click)
        }
        bubblePanel.ignoresMouseEvents = action == nil
        bubblePanel.contentView = card
        bubblePanel.hasShadow = true
        let frame = DeskGeometry.attachedFrame(robot: robotPanel.frame, visible: screen.visibleFrame, size: size)
        bubblePanel.setFrame(frame, display: true)
        bubblePanel.alphaValue = 1
        bubblePanel.orderFrontRegardless()
        bubblePanel.invalidateShadow()
        bubbleTimer?.invalidate()
        // 长一点的话多留一会儿；能点的气泡留久一点。
        let seconds = min(40, max(action == nil ? 7 : 20, Double(text.count) / 7))
        bubbleTimer = Timer.scheduledTimer(withTimeInterval: seconds, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.hideBubble() }
        }
    }

    private func hideBubble() {
        bubbleTask?.cancel()
        bubbleTimer?.invalidate()
        bubbleTimer = nil
        bubblePanel.orderOut(nil)
    }

    // MARK: 设置菜单（长按或右键）

    private func submenu(_ title: String, _ items: [NSMenuItem]) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        let menu = NSMenu()
        menu.autoenablesItems = false
        items.forEach(menu.addItem)
        item.submenu = menu
        return item
    }

    private func info(_ title: String) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        item.isEnabled = false
        return item
    }

    private func toggle(_ title: String, _ value: Bool, _ change: @escaping () -> Void) -> NSMenuItem {
        ActionMenuItem(title, checked: value, handler: change)
    }

    private func showMenu() {
        hideDetail()
        hideBubble()
        let menu = NSMenu()
        menu.autoenablesItems = false

        // 学习
        let today = model.tracker.today(model.now)
        var study: [NSMenuItem] = []
        if model.pomodoro.phase == nil {
            study.append(ActionMenuItem("开始专注 25 分钟") { [weak self] in self?.startFocus() })
        } else {
            study.append(ActionMenuItem(model.pomodoro.isFocusing ? "结束这轮专注" : "结束休息") { [weak self] in self?.stopFocus() })
        }
        study.append(ActionMenuItem("记一笔…") { [weak self] in self?.showCapture() })
        study.append(.separator())
        study.append(toggle("单词卡（约 45 分钟一张）", model.cardsEnabled) { [weak self] in self?.model.cardsEnabled.toggle() })
        study.append(ActionMenuItem("编辑单词卡…") { [weak self] in self?.openUserFile(Self.cardsURL, template: Flashcard.template) })
        study.append(ActionMenuItem("编辑倒计时、生日、睡觉时间…") { [weak self] in self?.openUserFile(Self.configURL, template: DeskConfig.template) })
        study.append(.separator())
        study.append(info("今天看书网页笔记 \(StudyTracker.duration(today.reading)) · 专注 \(today.focusCount) 次"))
        study.append(info("连续 \(model.tracker.streak(now: model.now)) 天 · 等级 \(model.level)"))
        if let nearest = CountdownNotice.nearest(model.config.countdowns, now: model.now) {
            study.append(info(CountdownNotice.text(name: nearest.countdown.name, days: nearest.days)))
        }
        menu.addItem(submenu("学习", study))

        // 提醒
        menu.addItem(submenu("提醒", [
            toggle("陪伴话语", model.companionEnabled) { [weak self] in self?.model.companionEnabled.toggle() },
            toggle("安静时段（23:00–8:00 不说话）", model.quietHours) { [weak self] in self?.model.quietHours.toggle() },
            .separator(),
            toggle("久坐提醒（连续 50 分钟）", model.sitEnabled) { [weak self] in self?.model.sitEnabled.toggle() },
            toggle("护眼提醒（每 20 分钟）", model.eyeEnabled) { [weak self] in self?.model.eyeEnabled.toggle() },
            toggle("日历：事情开始前 10 分钟提醒", model.calendarEnabled) { [weak self] in
                guard let self else { return }
                self.model.calendarEnabled.toggle()
                self.calendarService.enableIfNeeded()
            },
            .separator(),
            toggle("等你确认满 3 分钟时发通知", model.notifyEnabled) { [weak self] in
                guard let self else { return }
                self.model.notifyEnabled.toggle()
                if self.model.notifyEnabled { self.setUpNotifications() }
            },
            toggle("干了 5 分钟以上的活做完时发通知", model.doneNotifyEnabled) { [weak self] in
                guard let self else { return }
                self.model.doneNotifyEnabled.toggle()
                if self.model.doneNotifyEnabled { self.setUpNotifications() }
            },
        ]))

        // 显示
        let sizes = RobotSize.allCases.map { size in
            ActionMenuItem(size.title, checked: model.robotSize == size) { [weak self] in self?.setSize(size) } as NSMenuItem
        }
        let opacities = [1.0, 0.85, 0.7, 0.5].map { value in
            ActionMenuItem("\(Int(value * 100))%", checked: abs(model.userOpacity - value) < 0.01) { [weak self] in
                self?.model.userOpacity = value
            } as NSMenuItem
        }
        var weather: [NSMenuItem] = [ActionMenuItem("关（不联网）", checked: model.weatherCityID == nil) { [weak self] in self?.setWeatherCity(nil) }, .separator()]
        weather += WeatherCity.all.map { city in
            ActionMenuItem(city.name, checked: model.weatherCityID == city.id) { [weak self] in self?.setWeatherCity(city.id) } as NSMenuItem
        }
        menu.addItem(submenu("显示", [
            submenu("大小", sizes),
            submenu("透明度", opacities),
            submenu("天气", weather),
            toggle("菜单栏显示额度", model.menuBarEnabled) { [weak self] in
                guard let self else { return }
                self.model.menuBarEnabled.toggle()
                self.updateStatusItem()
            },
            toggle("实时额度（读取登录令牌）", model.liveUsageEnabled) { [weak self] in
                guard let self else { return }
                self.model.liveUsageEnabled.toggle()
                self.liveUsage.reset()
            },
        ]))

        // 本地 AI
        menu.addItem(submenu("本地 AI", localAIItems()))

        // 最近项目
        if !model.recentProjects.isEmpty {
            let projects = model.recentProjects.map { path -> NSMenuItem in
                submenu(DeskSummary.projectName(cwd: path), [
                    ActionMenuItem("在 Finder 中打开") { NSWorkspace.shared.open(URL(fileURLWithPath: path, isDirectory: true)) },
                    ActionMenuItem("在这里开新的 Code 会话") { [weak self] in self?.openNewSession(in: URL(fileURLWithPath: path, isDirectory: true)) },
                ])
            }
            menu.addItem(submenu("最近项目", projects))
        }

        // 系统
        menu.addItem(submenu("系统", [
            toggle("全局快捷键 \(HotKey.description) 开关小长条", model.hotkeyEnabled) { [weak self] in
                guard let self else { return }
                self.model.hotkeyEnabled.toggle()
                self.model.hotkeyEnabled ? self.hotKey.register() : self.hotKey.unregister()
            },
            toggle("开机自启", SMAppService.mainApp.status == .enabled) { [weak self] in self?.toggleLaunchAtLogin() },
        ]))

        menu.addItem(.separator())
        menu.addItem(ActionMenuItem("退出 Mornye Desk") { NSApp.terminate(nil) })

        menu.popUp(positioning: nil, at: NSPoint(x: interaction.bounds.midX, y: interaction.bounds.midY), in: interaction)
    }

    private func localAIItems() -> [NSMenuItem] {
        let trusted = AccessibilityReader.isTrusted
        var items: [NSMenuItem] = [
            toggle("陪伴观察（每 2 分钟看一眼最前面的窗口）", model.observerEnabled) { [weak self] in
                guard let self else { return }
                self.model.observerEnabled.toggle()
                if self.model.observerEnabled { self.askForAccessibilityIfNeeded() }
                self.observer.reset()
            },
            toggle("晚间小结（22 点后写几句）", model.summaryEnabled) { [weak self] in self?.model.summaryEnabled.toggle() },
            toggle("书写样本（本地脱敏后存下来）", model.styleEnabled) { [weak self] in
                guard let self else { return }
                self.model.styleEnabled.toggle()
                if self.model.styleEnabled { self.askForAccessibilityIfNeeded() }
                self.styleCollector.reset()
            },
            .separator(),
            ActionMenuItem("帮我看看（问 LM Studio）") { [weak self] in self?.observer.helpMeLook() },
            ActionMenuItem("现在写今天的小结") { [weak self] in self?.observer.writeSummaryNow() },
            ActionMenuItem("打开小结和书写样本文件夹") {
                try? FileManager.default.createDirectory(at: ObserverService.summaryDirectory, withIntermediateDirectories: true)
                try? FileManager.default.createDirectory(at: StyleCollector.directory, withIntermediateDirectories: true)
                NSWorkspace.shared.open(DataStore.directory)
            },
            .separator(),
            info("Apple 本机模型：\(AppleBrain.statusText)"),
            info(trusted ? "辅助功能权限：已开" : "辅助功能权限：未开"),
        ]
        if !trusted {
            items.append(ActionMenuItem("去系统设置打开辅助功能…") { AccessibilityReader.openSettings() })
        }
        if model.styleEnabled {
            items.append(info("今天书写样本：存下 \(styleCollector.savedToday) 条，丢掉 \(styleCollector.droppedToday) 条"))
            if let probe = styleCollector.lastProbe { items.append(info("最近一次：\(probe)")) }
        }
        return items
    }

    private func askForAccessibilityIfNeeded() {
        guard !AccessibilityReader.isTrusted else { return }
        AccessibilityReader.requestTrust()
        say("要在“系统设置 › 隐私与安全性 › 辅助功能”里打开 Mornye Desk，我才看得见窗口和输入框。")
    }

    private func setWeatherCity(_ id: String?) {
        model.weatherCityID = id
        weatherService.refresh()
    }

    private func setSize(_ size: RobotSize) {
        model.robotSize = size
        let screen = robotPanel.screen ?? preferredScreen()
        placeRobot(on: screen, animated: false)
    }

    private func toggleLaunchAtLogin() {
        let service = SMAppService.mainApp
        do {
            if service.status == .enabled {
                try service.unregister()
            } else {
                try service.register()
            }
        } catch {
            let alert = NSAlert()
            alert.messageText = "开机自启没有设置成功"
            alert.informativeText = "\(error.localizedDescription)\n\n可以到「系统设置 › 通用 › 登录项与扩展」里手动添加 Mornye Desk。"
            alert.addButton(withTitle: "好")
            NSApp.activate()
            alert.runModal()
        }
    }
}

extension DeskController: UNUserNotificationCenterDelegate {
    /// 小人是常驻小工具（不进程序坞），没有这一步横幅可能不弹出来。
    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter,
                                            willPresent notification: UNNotification) async -> UNNotificationPresentationOptions {
        [.banner, .sound]
    }

    /// 点通知：打开小长条，别的什么都不做。
    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter,
                                            didReceive response: UNNotificationResponse) async {
        await openDetail()
    }
}
