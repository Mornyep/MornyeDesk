import Foundation

/// 解析脚本写出的 usage.json 和 sessions.json。
/// 字段缺失、为 null 或类型不对时一律当作“没有”，不抛错；整份不是 JSON 对象时返回 nil，
/// 调用方据此保留上一次的数据。
enum StoreParser {

    static func usage(from data: Data) -> UsageSnapshot? {
        guard let root = object(from: data) else { return nil }
        var meters: [String: SessionMeter] = [:]
        if let raw = root["sessions"] as? [String: Any] {
            for (id, value) in raw {
                guard let dict = value as? [String: Any], let observed = date(dict["observed_at"]) else { continue }
                meters[id] = SessionMeter(cwd: string(dict["cwd"]),
                                          model: string(dict["model"]),
                                          contextUsedPercentage: number(dict["context_used_percentage"]),
                                          observedAt: observed)
            }
        }
        return UsageSnapshot(fiveHour: window(root["five_hour"]),
                             sevenDay: window(root["seven_day"]),
                             spendLimit: window(root["spend_limit"]),
                             updatedAt: date(root["updated_at"]),
                             meters: meters)
    }

    static func sessions(from data: Data) -> [SessionRecord]? {
        guard let root = object(from: data) else { return nil }
        guard let raw = root["sessions"] as? [String: Any] else { return [] }
        var records: [SessionRecord] = []
        for (id, value) in raw {
            guard let dict = value as? [String: Any],
                  let updated = date(dict["updated_at"]),
                  let state = string(dict["state"]).flatMap(SessionState.init(rawValue:)) else { continue }
            let source = string(dict["source"]).flatMap(SessionSource.init(rawValue:)) ?? .unknown
            records.append(SessionRecord(id: id,
                                         source: source,
                                         cwd: string(dict["cwd"]),
                                         state: state,
                                         tool: string(dict["tool"]),
                                         detail: string(dict["detail"]),
                                         startedAt: date(dict["started_at"]),
                                         updatedAt: updated,
                                         lastWorkSeconds: number(dict["last_work_seconds"]),
                                         workingSince: date(dict["working_since"])))
        }
        return records.sorted { $0.id < $1.id }
    }

    // MARK: - 小工具

    private static func object(from data: Data) -> [String: Any]? {
        guard !data.isEmpty, let any = try? JSONSerialization.jsonObject(with: data) else { return nil }
        return any as? [String: Any]
    }

    private static func window(_ any: Any?) -> RateWindow? {
        guard let dict = any as? [String: Any],
              let used = number(dict["used_percentage"]),
              let observed = date(dict["observed_at"]) else { return nil }
        return RateWindow(usedPercentage: used, resetsAt: date(dict["resets_at"]), observedAt: observed)
    }

    /// 只接受真正的数字；布尔值和字符串不算。
    private static func number(_ any: Any?) -> Double? {
        guard let value = any as? NSNumber else { return nil }
        if CFGetTypeID(value) == CFBooleanGetTypeID() { return nil }
        let double = value.doubleValue
        return double.isFinite ? double : nil
    }

    private static func date(_ any: Any?) -> Date? {
        guard let seconds = number(any), seconds > 0 else { return nil }
        return Date(timeIntervalSince1970: seconds)
    }

    private static func string(_ any: Any?) -> String? {
        guard let value = any as? String, !value.isEmpty else { return nil }
        return value
    }
}
