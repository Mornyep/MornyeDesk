import AppKit

/// 盖在机器人上面的透明视图：接住鼠标和手指，交给 PressClassifier 判定。
/// 鼠标和触摸走同一套规则；一次按下只认最先开始的那个来源，
/// 这样即使系统同时送来触摸事件和它合成的鼠标事件，也不会判两次。
final class InteractionView: NSView {

    /// 判定结果，附带按下点的屏幕坐标。
    var onOutput: ((PressClassifier.Output) -> Void)?
    var onPressBegan: ((CGPoint) -> Void)?
    var onSecondaryClick: (() -> Void)?
    /// 把文件夹拖到小人身上时调用。
    var onDropFolder: ((URL) -> Void)?

    private enum Source { case mouse, touch }

    private var classifier = PressClassifier()
    private var owner: Source?
    private var holdTimer: Timer?
    private var touchIdentity: (any NSObjectProtocol)?
    private var lastTouchEnd: TimeInterval = 0
    private var lastPoint: CGPoint = .zero

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        allowedTouchTypes = [.direct]
        setAccessibilityElement(true)
        setAccessibilityRole(.button)
        registerForDraggedTypes([.fileURL])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override var mouseDownCanMoveWindow: Bool { false }

    override func accessibilityPerformPress() -> Bool {
        onOutput?(.tap)
        return true
    }

    override func accessibilityPerformShowMenu() -> Bool {
        onSecondaryClick?()
        return true
    }

    private var now: TimeInterval { ProcessInfo.processInfo.systemUptime }

    // MARK: 拖放：只接受文件夹

    private func droppedFolder(_ sender: NSDraggingInfo) -> URL? {
        let options: [NSPasteboard.ReadingOptionKey: Any] = [.urlReadingFileURLsOnly: true]
        guard let urls = sender.draggingPasteboard.readObjects(forClasses: [NSURL.self], options: options) as? [URL],
              urls.count == 1, let url = urls.first,
              (try? url.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true else { return nil }
        return url
    }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        droppedFolder(sender) == nil ? [] : .link
    }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        guard let url = droppedFolder(sender) else { return false }
        onDropFolder?(url)
        return true
    }

    // MARK: 统一入口

    private func begin(_ source: Source, at point: CGPoint) {
        guard owner == nil else { return }
        owner = source
        lastPoint = point
        classifier.down(at: point, time: now)
        onPressBegan?(point)
        holdTimer?.invalidate()
        holdTimer = Timer.scheduledTimer(withTimeInterval: classifier.holdDuration, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.holdElapsed() }
        }
    }

    private func holdElapsed() {
        let output = classifier.holdElapsed(time: now)
        guard output == .longPress else { return }
        // 菜单打开后会接管后续事件，这次按下到此结束。
        finish()
        onOutput?(output)
    }

    private func move(_ source: Source, to point: CGPoint) {
        guard owner == source else { return }
        lastPoint = point
        let output = classifier.moved(to: point, time: now)
        switch output {
        case .none:
            break
        case .longPress:
            finish()
            onOutput?(output)
        case .dragBegan:
            holdTimer?.invalidate()
            onOutput?(output)
            onOutput?(.dragMoved(point))
        default:
            onOutput?(output)
        }
    }

    private func end(_ source: Source, at point: CGPoint) {
        guard owner == source else { return }
        let output = classifier.up(at: point, time: now)
        finish()
        if output != .none { onOutput?(output) }
    }

    private func cancel(_ source: Source) {
        guard owner == source else { return }
        let output = classifier.cancel(at: lastPoint)
        finish()
        if output != .none { onOutput?(output) }
    }

    private func finish() {
        holdTimer?.invalidate()
        holdTimer = nil
        if owner == .touch { lastTouchEnd = now }
        owner = nil
        touchIdentity = nil
        _ = classifier.cancel(at: lastPoint)
    }

    // MARK: 鼠标

    override func mouseDown(with event: NSEvent) {
        // 刚结束的触摸可能还会带来一串合成的鼠标事件，忽略掉。
        guard now - lastTouchEnd > 0.35 else { return }
        begin(.mouse, at: NSEvent.mouseLocation)
    }

    override func mouseDragged(with event: NSEvent) {
        move(.mouse, to: NSEvent.mouseLocation)
    }

    override func mouseUp(with event: NSEvent) {
        end(.mouse, at: NSEvent.mouseLocation)
    }

    override func rightMouseDown(with event: NSEvent) {
        guard owner == nil else { return }
        onSecondaryClick?()
    }

    // MARK: 手指（屏幕上的直接触摸）

    private func screenPoint(of touch: NSTouch) -> CGPoint? {
        guard touch.type == .direct, let window else { return nil }
        let inWindow = convert(touch.location(in: self), to: nil)
        return window.convertPoint(toScreen: inWindow)
    }

    private func trackedTouch(in event: NSEvent, phase: NSTouch.Phase) -> NSTouch? {
        guard let identity = touchIdentity else { return nil }
        return event.touches(matching: phase, in: self).first { $0.identity.isEqual(identity) }
    }

    override func touchesBegan(with event: NSEvent) {
        guard owner == nil,
              let touch = event.touches(matching: .began, in: self).first(where: { $0.type == .direct }),
              let point = screenPoint(of: touch) else { return }
        touchIdentity = touch.identity
        begin(.touch, at: point)
    }

    override func touchesMoved(with event: NSEvent) {
        guard owner == .touch, let touch = trackedTouch(in: event, phase: .moved), let point = screenPoint(of: touch) else { return }
        move(.touch, to: point)
    }

    override func touchesEnded(with event: NSEvent) {
        guard owner == .touch, let touch = trackedTouch(in: event, phase: .ended) else { return }
        end(.touch, at: screenPoint(of: touch) ?? lastPoint)
    }

    override func touchesCancelled(with event: NSEvent) {
        guard owner == .touch, trackedTouch(in: event, phase: .cancelled) != nil else { return }
        cancel(.touch)
    }
}
