import AppKit
import CoreGraphics
import IOKit.ps

/// 读几样系统状态：多久没碰键盘鼠标、电量。都是公开接口，不需要额外权限。
enum SystemProbe {

    /// 距离上一次键盘或鼠标操作过了多少秒。
    static func idleSeconds() -> TimeInterval {
        guard let any = CGEventType(rawValue: ~0) else { return 0 }
        return CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: any)
    }

    /// 电量百分比和是否插着电；台式机或读不到时返回 (nil, true)。
    static func battery() -> (percent: Int?, charging: Bool) {
        guard let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let list = IOPSCopyPowerSourcesList(info)?.takeRetainedValue() as? [CFTypeRef] else { return (nil, true) }
        for source in list {
            guard let description = IOPSGetPowerSourceDescription(info, source)?.takeUnretainedValue() as? [String: Any],
                  let current = description[kIOPSCurrentCapacityKey] as? Int,
                  let maximum = description[kIOPSMaxCapacityKey] as? Int, maximum > 0 else { continue }
            let onAC = (description[kIOPSPowerSourceStateKey] as? String) == kIOPSACPowerValue
            return (current * 100 / maximum, onAC)
        }
        return (nil, true)
    }
}
