import AppKit
import NaturalLanguage

/// 书写样本：每秒看一眼当前输入框；你发出去或写完一段时，
/// 规则脱敏 → Apple 本机模型脱敏 → 再查一遍 → 只把脱敏后的结果追加到本地文件。
/// 原文只在内存里，从不写盘、从不联网；Mornye 不上传，Claude 只有在你让它“更新写作风格”时才会读这些文件。
@MainActor
final class StyleCollector {
    static let directory = DataStore.directory.appendingPathComponent("style", isDirectory: true)

    private let model: AppModel
    private var timer: Timer?
    private var tracker = TypingTracker()
    private var trackerBundle: String?
    private var reading = false
    private var queue: [(text: String, bundle: String?)] = []
    private var processing = false
    /// 今天存下 / 丢掉了几条（菜单里显示）。
    private(set) var savedToday = 0
    private(set) var droppedToday = 0
    private var countDay = ""
    /// 诊断：最近一次读输入框的结果（菜单里显示，方便看哪个 app 读不到）。
    private(set) var lastProbe: String?

    init(model: AppModel) {
        self.model = model
    }

    func start() {
        timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
        timer?.tolerance = 0.3
    }

    /// 菜单里关掉时：丢掉内存里还没处理的文字。
    func reset() {
        tracker = TypingTracker()
        trackerBundle = nil
        queue.removeAll()
    }

    private func tick() {
        guard model.styleEnabled, AccessibilityReader.isTrusted, !reading,
              let app = NSWorkspace.shared.frontmostApplication else { return }
        let bundle = app.bundleIdentifier
        guard StyleScene.shouldCollect(bundleID: bundle) else {
            // 切到不采集的 app：上一个框里的内容照常算写完，然后不再往下读。
            feed(element: nil, value: nil, bundle: bundle)
            return
        }
        reading = true
        AccessibilityReader.greetIfNeeded(app)
        let name = app.localizedName ?? bundle ?? "这个 app"
        let pid = app.processIdentifier
        Task { [weak self] in
            let field = await AccessibilityReader.focusedField(pid: pid)
            guard let self else { return }
            self.reading = false
            switch field {
            case nil: self.lastProbe = "\(name)：没读到输入框"
            case let field? where field.isSecure: self.lastProbe = "\(name)：密码框，不读"
            case let field?: self.lastProbe = "\(name)：读到输入框（\(field.value?.count ?? 0) 字）"
            }
            self.feed(element: field.map { $0.element ^ Int(pid) }, value: field?.isSecure == true ? nil : field?.value, bundle: bundle)
        }
    }

    private func feed(element: Int?, value: String?, bundle: String?) {
        let previousBundle = trackerBundle
        if let committed = tracker.step(element: element, value: value) {
            enqueue(committed, bundle: previousBundle)
        }
        trackerBundle = bundle
    }

    private func enqueue(_ text: String, bundle: String?) {
        guard queue.count < 20 else { return }
        queue.append((text, bundle))
        processNext()
    }

    private func processNext() {
        guard !processing, !queue.isEmpty else { return }
        processing = true
        let item = queue.removeFirst()
        Task { [weak self] in
            let line = await Self.redactedLine(item.text, bundle: item.bundle)
            guard let self else { return }
            self.count(saved: line != nil)
            if let line { Self.append(line) }
            self.processing = false
            self.processNext()
        }
    }

    private func count(saved: Bool) {
        let day = DeskFormat.dayKey(Date())
        if day != countDay {
            countDay = day
            savedToday = 0
            droppedToday = 0
        }
        if saved { savedToday += 1 } else { droppedToday += 1 }
    }

    /// 两层脱敏 + 复查；任何一步不放心就返回 nil，整条丢掉。
    private static func redactedLine(_ text: String, bundle: String?) async -> String? {
        let first = StyleRedactor.scrub(text)
        guard let second = await AppleBrain.redact(first) else { return nil }
        let final = StyleRedactor.scrub(second)
        guard !StyleRedactor.looksSensitive(final), StyleRedactor.plausible(original: first, redacted: final) else { return nil }
        return StyleSampleFormat.line(scene: StyleScene.of(bundleID: bundle), language: language(of: text), text: final)
    }

    private static func language(of text: String) -> String {
        let recognizer = NLLanguageRecognizer()
        recognizer.languageConstraints = [.simplifiedChinese, .traditionalChinese, .japanese, .english]
        recognizer.processString(text)
        switch recognizer.dominantLanguage {
        case .japanese: return "ja"
        case .english: return "en"
        case .simplifiedChinese, .traditionalChinese: return "zh"
        default: return "?"
        }
    }

    private static func append(_ line: String) {
        let url = directory.appendingPathComponent("\(DeskFormat.dayKey(Date())).md")
        let fm = FileManager.default
        try? fm.createDirectory(at: directory, withIntermediateDirectories: true)
        if !fm.fileExists(atPath: url.path) {
            try? StyleSampleFormat.header.write(to: url, atomically: true, encoding: .utf8)
        }
        guard let handle = try? FileHandle(forWritingTo: url) else { return }
        defer { try? handle.close() }
        _ = try? handle.seekToEnd()
        try? handle.write(contentsOf: Data(line.utf8))
    }
}
