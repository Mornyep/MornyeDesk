import Foundation

/// 查天气用的城市。只用城市中心的坐标，不读你的实际位置。
struct WeatherCity: Sendable, Equatable, Identifiable {
    var id: String
    var name: String
    var latitude: Double
    var longitude: Double

    static let all: [WeatherCity] = [
        WeatherCity(id: "tokyo", name: "东京", latitude: 35.68, longitude: 139.76),
        WeatherCity(id: "yokohama", name: "横滨", latitude: 35.44, longitude: 139.64),
        WeatherCity(id: "osaka", name: "大阪", latitude: 34.69, longitude: 135.50),
        WeatherCity(id: "kyoto", name: "京都", latitude: 35.01, longitude: 135.77),
        WeatherCity(id: "nagoya", name: "名古屋", latitude: 35.18, longitude: 136.91),
        WeatherCity(id: "fukuoka", name: "福冈", latitude: 33.59, longitude: 130.40),
        WeatherCity(id: "sendai", name: "仙台", latitude: 38.27, longitude: 140.87),
        WeatherCity(id: "sapporo", name: "札幌", latitude: 43.06, longitude: 141.35),
    ]

    static func find(_ id: String?) -> WeatherCity? {
        all.first { $0.id == id }
    }

    /// Open-Meteo 的当前天气接口。请求里只有这个城市的坐标。
    var requestURL: URL? {
        URL(string: "https://api.open-meteo.com/v1/forecast?latitude=\(latitude)&longitude=\(longitude)&current=weather_code,wind_speed_10m&daily=precipitation_probability_max&forecast_days=1&timezone=Asia%2FTokyo")
    }
}

/// 解析 Open-Meteo 的返回：{"current": {"weather_code": 61, "wind_speed_10m": 12.3}}。
enum WeatherParser {

    static let windyAbove = 30.0   // km/h

    static func parse(_ data: Data) -> Weather? {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let current = root["current"] as? [String: Any],
              let codeNumber = current["weather_code"] as? NSNumber,
              CFGetTypeID(codeNumber) != CFBooleanGetTypeID() else { return nil }
        let wind = (current["wind_speed_10m"] as? NSNumber)?.doubleValue ?? 0
        return weather(code: codeNumber.intValue, windSpeed: wind)
    }

    /// 今天的最大降水概率（%）。
    static func rainChance(_ data: Data) -> Int? {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let daily = root["daily"] as? [String: Any],
              let values = daily["precipitation_probability_max"] as? [Any],
              let first = values.first as? NSNumber, CFGetTypeID(first) != CFBooleanGetTypeID() else { return nil }
        return min(100, max(0, first.intValue))
    }

    /// WMO 天气代码 → 小人身边画什么。
    static func weather(code: Int, windSpeed: Double) -> Weather? {
        switch code {
        case 0, 1: return windSpeed >= windyAbove ? .wind : .clear
        case 2, 3: return windSpeed >= windyAbove ? .wind : .cloudy
        case 45, 48: return .fog
        case 51...67, 80...82: return .rain
        case 71...77, 85, 86: return .snow
        case 95...99: return .thunder
        default: return nil
        }
    }
}
