import AppKit

// Mornye Desk：常驻桌面最上层的小机器人。
// 不出现在程序坞和 Cmd+Tab 里（Info.plist 的 LSUIElement + accessory 策略）。

if let index = CommandLine.arguments.firstIndex(of: "--render-sheet"), index + 1 < CommandLine.arguments.count {
    exit(DebugSheet.render(to: CommandLine.arguments[index + 1]) ? 0 : 1)
}

if let index = CommandLine.arguments.firstIndex(of: "--render-strip"), index + 1 < CommandLine.arguments.count {
    exit(DebugSheet.renderStrip(to: CommandLine.arguments[index + 1]) ? 0 : 1)
}

if let index = CommandLine.arguments.firstIndex(of: "--render-bubble"), index + 2 < CommandLine.arguments.count {
    exit(MainActor.assumeIsolated { DebugSheet.renderBubble(CommandLine.arguments[index + 2], to: CommandLine.arguments[index + 1]) } ? 0 : 1)
}

let application = NSApplication.shared
application.setActivationPolicy(.accessory)

let controller = DeskController()
controller.start()

// 调试用启动参数：--show-detail 直接打开详情条；--pose guitar、--festival christmas、--weather rain 强制动作、装扮和天气。
let arguments = CommandLine.arguments
func value(after flag: String) -> String? {
    guard let index = arguments.firstIndex(of: flag), index + 1 < arguments.count else { return nil }
    return arguments[index + 1]
}
controller.applyDebugOverrides(pose: value(after: "--pose"), festival: value(after: "--festival"), weather: value(after: "--weather"))
if arguments.contains("--show-detail") {
    // 等启动时的激活切换过去再打开，否则刚打开就会因为失去焦点被收起。
    DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { controller.openDetail() }
}

application.run()
