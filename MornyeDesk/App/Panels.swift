import AppKit
import SwiftUI

/// 机器人和提示泡用的浮窗：透明、不激活 app、不抢键盘焦点，
/// 所有桌面空间和全屏 app 旁边都看得到。
final class FloatingPanel: NSPanel {
    var allowsKey = false

    init(allowsKey: Bool) {
        self.allowsKey = allowsKey
        super.init(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        isFloatingPanel = true
        level = .statusBar
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        hidesOnDeactivate = false
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        isMovable = false
        isReleasedWhenClosed = false
        animationBehavior = .none
        isExcludedFromWindowsMenu = true
    }

    override var canBecomeKey: Bool { allowsKey }
    override var canBecomeMain: Bool { false }
}

/// 带毛玻璃圆角背景的内容容器。
@MainActor
func makeCard(cornerRadius: CGFloat) -> NSVisualEffectView {
    let effect = NSVisualEffectView()
    effect.material = .popover
    effect.blendingMode = .behindWindow
    effect.state = .active
    // 圆角用 maskImage 做：图层的 cornerRadius 裁不掉毛玻璃本身和窗口阴影，四角会露出直角。
    effect.maskImage = roundedMask(radius: cornerRadius)
    return effect
}

/// 可拉伸的圆角遮罩：四个角固定，中间随窗口大小拉伸。
private func roundedMask(radius: CGFloat) -> NSImage {
    let edge = radius * 2 + 1
    let image = NSImage(size: NSSize(width: edge, height: edge), flipped: false) { rect in
        NSColor.black.setFill()
        NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius).fill()
        return true
    }
    image.capInsets = NSEdgeInsets(top: radius, left: radius, bottom: radius, right: radius)
    image.resizingMode = .stretch
    return image
}

extension NSScreen {
    /// 用来按显示器记位置的稳定标识。
    var displayKey: String {
        let number = deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber
        let id = CGDirectDisplayID(number?.uint32Value ?? 0)
        if let uuid = CGDisplayCreateUUIDFromDisplayID(id)?.takeRetainedValue(),
           let string = CFUUIDCreateString(nil, uuid) {
            return string as String
        }
        return "display-\(id)"
    }

    /// macOS 27 的接口：这块屏幕是否支持触控。
    var supportsTouch: Bool {
        touchCapabilities.contains(.multiTouch)
    }
}

/// 把菜单项的动作写成闭包。
final class ActionMenuItem: NSMenuItem {
    private let handler: () -> Void

    init(_ title: String, checked: Bool = false, handler: @escaping () -> Void) {
        self.handler = handler
        super.init(title: title, action: #selector(run), keyEquivalent: "")
        target = self
        state = checked ? .on : .off
    }

    @available(*, unavailable)
    required init(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    @objc private func run() { handler() }
}

/// 盖在可点的气泡上，接住点击（浮窗不激活 app，所以第一下就要算数）。
final class ClickCatcher: NSView {
    var action: (() -> Void)?
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func mouseDown(with event: NSEvent) { action?() }
    override func resetCursorRects() { addCursorRect(bounds, cursor: .pointingHand) }
}
