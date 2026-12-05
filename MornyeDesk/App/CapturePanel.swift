import AppKit

/// “记一笔”：一个小输入框，回车追加到收件箱文件末尾，Esc 关掉。
/// 只追加、不改动已有内容；文件不存在时新建，但不会替你新建笔记库文件夹。
@MainActor
final class CapturePanel: NSObject, NSTextFieldDelegate, NSWindowDelegate {
    private let panel = FloatingPanel(allowsKey: true)
    private let field = NSTextField()
    var onSubmit: (String) -> Void = { _ in }

    override init() {
        super.init()
        let card = makeCard(cornerRadius: 12)
        field.placeholderString = "记一笔，回车保存，Esc 取消"
        field.isBordered = false
        field.drawsBackground = false
        field.focusRingType = .none
        field.font = .systemFont(ofSize: 14)
        field.delegate = self
        field.translatesAutoresizingMaskIntoConstraints = false
        card.addSubview(field)
        NSLayoutConstraint.activate([
            field.leadingAnchor.constraint(equalTo: card.leadingAnchor, constant: 14),
            field.trailingAnchor.constraint(equalTo: card.trailingAnchor, constant: -14),
            field.centerYAnchor.constraint(equalTo: card.centerYAnchor),
        ])
        panel.contentView = card
        panel.hasShadow = true
        panel.delegate = self
    }

    /// 点到别处就收起，不留一个悬空的输入框。
    func windowDidResignKey(_ notification: Notification) {
        hide()
    }

    var isVisible: Bool { panel.isVisible }

    func show(frame: NSRect) {
        field.stringValue = ""
        panel.setFrame(frame, display: true)
        panel.makeKeyAndOrderFront(nil)
        panel.invalidateShadow()
        panel.makeFirstResponder(field)
    }

    func hide() {
        panel.orderOut(nil)
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        if selector == #selector(NSResponder.insertNewline(_:)) {
            // 输入法还在选字时，回车交给输入法
            if textView.hasMarkedText() { return false }
            let text = field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
            hide()
            if !text.isEmpty { onSubmit(text) }
            return true
        }
        if selector == #selector(NSResponder.cancelOperation(_:)) {
            hide()
            return true
        }
        return false
    }

    /// 把一行追加到文件末尾。文件夹不存在时返回 false（不替你建）。
    static func append(_ text: String, to path: String, now: Date) -> Bool {
        let url = URL(fileURLWithPath: path)
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: url.deletingLastPathComponent().path, isDirectory: &isDirectory),
              isDirectory.boolValue else { return false }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = DeskFormat.tokyo
        formatter.dateFormat = "yyyy-MM-dd HH:mm"
        let line = "- \(formatter.string(from: now)) \(text.replacingOccurrences(of: "\n", with: " "))\n"
        guard let data = line.data(using: .utf8) else { return false }
        if !FileManager.default.fileExists(atPath: path) {
            return FileManager.default.createFile(atPath: path, contents: Data("# Mornye 收件箱\n\n".utf8) + data)
        }
        guard let handle = try? FileHandle(forWritingTo: url) else { return false }
        defer { try? handle.close() }
        do {
            try handle.seekToEnd()
            try handle.write(contentsOf: data)
            return true
        } catch {
            return false
        }
    }

    static let defaultInbox = (NSHomeDirectory() as NSString)
        .appendingPathComponent("Documents/Mornye 收件箱.md")
}
