import AppKit

/// 陪伴观察：每 2 分钟看一眼最前面的窗口 → 规则判断值不值得说 → Apple 本机模型把话说自然。
/// 看到的东西只在内存里；唯一会写盘的是晚间小结（几句话）。
@MainActor
final class ObserverService {
    static let summaryDirectory = DataStore.directory.appendingPathComponent("summaries", isDirectory: true)

    private let model: AppModel
    private var timer: Timer?
    private var log = ObservationLog()
    private var rules = ObserverRules()
    private var tally = DayTally()
    private var awaySince: Date?
    private var busy = false

    /// 让小人说一句；第二个参数是“点气泡帮我看看”时要做的事。
    var say: ((String, (() -> Void)?) -> Void)?

    init(model: AppModel) {
        self.model = model
    }

    func start() {
        timer = Timer.scheduledTimer(withTimeInterval: ObserverRules.interval, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
        timer?.tolerance = 10
        tick()
    }

    /// 菜单里关掉时：清空内存里的记录。
    func reset() {
        log.clear()
        rules = ObserverRules()
        awaySince = nil
        model.observing = false
        if model.observerEnabled { tick() }
    }

    private func tick() {
        guard model.observerEnabled, AccessibilityReader.isTrusted else {
            model.observing = false
            return
        }
        let now = Date()
        let idle = SystemProbe.idleSeconds()
        if idle >= ObserverRules.idleLimit {
            if awaySince == nil { awaySince = now.addingTimeInterval(-idle) }
            model.observing = false
            return
        }
        let awayFor = awaySince.map { now.timeIntervalSince($0) }
        awaySince = nil
        model.observing = true
        guard !busy else { return }
        busy = true
        Task { [weak self] in
            defer { self?.busy = false }
            guard let raw = await AccessibilityReader.frontWindow(), let self else { return }
            // 自己的窗口不算。
            guard raw.bundleID != Bundle.main.bundleIdentifier, let window = PrivacyFilter.filter(raw) else { return }
            self.log.record(window, at: now)
            self.tally.add(window, minutes: ObserverRules.interval / 60, day: DeskFormat.dayKey(now))
            await self.maybeSpeak(now: now, awayFor: awayFor)
            await self.maybeWriteSummary(now: now)
        }
    }

    /// 这些时候不开口（照样记录）：安静时段、日程进行中、全屏。
    private func shouldStayQuiet(now: Date) async -> Bool {
        let hour = DeskFormat.tokyoHour(now)
        if model.quietHours, hour >= 23 || hour < 8 { return true }
        if let event = model.nextEvent, event.start <= now, now.timeIntervalSince(event.start) < 60 * 60 { return true }
        return await AccessibilityReader.frontWindowIsFullScreen()
    }

    private func maybeSpeak(now: Date, awayFor: TimeInterval?) async {
        guard !(await shouldStayQuiet(now: now)) else { return }
        let hour = DeskFormat.tokyoHour(now)
        guard let trigger = rules.pick(log: log, now: now, hour: hour, focusing: model.pomodoro.isFocusing,
                                       activity: model.activity, awayFor: awayFor) else { return }
        var extra = ""
        if model.pomodoro.isFocusing { extra += "用户正在番茄钟专注中。" }
        if let event = model.nextEvent, event.start.timeIntervalSince(now) < 3600 {
            extra += "一小时内有日程：\(event.title)。"
        }
        guard let line = await AppleBrain.remark(for: trigger, recent: log.digest(), extra: extra) else { return }
        let help: (() -> Void)? = trigger.offersHelp ? { [weak self] in self?.helpMeLook() } : nil
        say?(help == nil ? line : line + "\n点我，帮你看看 ›", help)
    }

    // MARK: 帮我看看（LM Studio）

    func helpMeLook() {
        Task { [weak self] in
            guard let self else { return }
            let selected = await AccessibilityReader.selectedText()
            let window = self.log.current
            self.say?(selected == nil
                      ? "我看看…（小提示：先选中卡住的那段字再点我，能看得更准）"
                      : "我看看…（第一次要先把模型叫醒，可能要半分钟）", nil)
            var question = "我在用 \(window?.appName ?? "电脑")"
            if let title = window?.title { question += "，窗口是「\(title)」" }
            question += "，已经停了 \(Int(self.log.currentDwell / 60)) 分钟。"
            if let selected {
                question += "\n我选中的内容：\n\(selected)\n请针对这段内容帮我：如果是外语就解释意思和难点，如果是报错就说可能的原因和下一步，如果是题目就给思路（先不要直接给答案）。"
            } else {
                question += "我可能卡住了。根据窗口标题猜猜我在做什么，给一个具体的小建议。"
            }
            do {
                let answer = try await LMStudio.ask(
                    system: "你是用户桌面上的小助手。用简体中文回答，150 字以内，具体、直接，不寒暄。",
                    user: question)
                self.say?(String(answer.prefix(400)), nil)
            } catch LMStudio.Failure.notRunning {
                self.say?("LM Studio 没开起来。打开 LM Studio 再点我一次试试。", nil)
            } catch {
                self.say?("本地模型这次没答上来，等一下再试试。", nil)
            }
        }
    }

    // MARK: 晚间小结

    private func maybeWriteSummary(now: Date) async {
        guard model.summaryEnabled, DeskFormat.tokyoHour(now) >= 22, tally.totalMinutes >= 30 else { return }
        let day = DeskFormat.dayKey(now)
        guard UserDefaults.standard.string(forKey: "summaryWrittenDay") != day else { return }
        UserDefaults.standard.set(day, forKey: "summaryWrittenDay")
        await writeSummary(now: now, announce: true)
    }

    /// 菜单里“现在写今天的小结”也走这里。
    func writeSummaryNow() {
        Task { [weak self] in await self?.writeSummary(now: Date(), announce: true) }
    }

    private func writeSummary(now: Date, announce: Bool) async {
        guard !tally.isEmpty else {
            say?("今天还没看到多少记录，等用一会儿电脑再写小结吧。", nil)
            return
        }
        let today = model.tracker.today(now)
        let material = tally.digest() + "\n专注番茄钟 \(today.focusCount) 次。"
        guard let text = await AppleBrain.eveningSummary(material: material) else {
            say?("Apple 本机模型现在用不了，今天的小结没写成。", nil)
            return
        }
        let day = DeskFormat.dayKey(now)
        let url = Self.summaryDirectory.appendingPathComponent("\(day).md")
        try? FileManager.default.createDirectory(at: Self.summaryDirectory, withIntermediateDirectories: true)
        let body = "# \(day) 小结\n\n\(text)\n"
        try? body.write(to: url, atomically: true, encoding: .utf8)
        if announce { say?(text, nil) }
    }
}
