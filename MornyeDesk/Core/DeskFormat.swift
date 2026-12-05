import Foundation

/// 文字格式：时间一律按东京时间、24 小时制。
enum DeskFormat {

    static let tokyo = TimeZone(identifier: "Asia/Tokyo") ?? .gmt

    static var tokyoCalendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = tokyo
        return calendar
    }

    private static func formatter(_ format: String) -> DateFormatter {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = tokyo
        formatter.dateFormat = format
        return formatter
    }

    /// “18:00”；不在今天时带上日期：“11月28日 18:00”。
    static func clock(_ date: Date, relativeTo now: Date) -> String {
        if tokyoCalendar.isDate(date, inSameDayAs: now) {
            return formatter("HH:mm").string(from: date)
        }
        return formatter("M月d日 HH:mm").string(from: date)
    }

    /// 东京时间的日期键，例如 “2026-11-26”。
    static func dayKey(_ date: Date) -> String {
        formatter("yyyy-MM-dd").string(from: date)
    }

    static func tokyoHour(_ date: Date) -> Int {
        tokyoCalendar.component(.hour, from: date)
    }

    /// “刚刚 / 3 分钟前 / 2 小时前 / 3 天前”。
    static func ago(from date: Date, to now: Date) -> String {
        let seconds = max(0, now.timeIntervalSince(date))
        if seconds < 60 { return "刚刚" }
        if seconds < 3600 { return "\(Int(seconds / 60)) 分钟前" }
        if seconds < 86400 { return "\(Int(seconds / 3600)) 小时前" }
        return "\(Int(seconds / 86400)) 天前"
    }

    static func percent(_ value: Double) -> String {
        "\(Int(value.rounded()))%"
    }
}
