import Foundation
import Testing

@Suite("天气解析")
struct WeatherTests {

    private func parse(_ json: String) -> Weather? { WeatherParser.parse(Data(json.utf8)) }

    @Test("服务实际返回的格式")
    func realPayload() {
        let json = """
        {"latitude":35.7,"longitude":139.75,"generationtime_ms":0.08,"utc_offset_seconds":0,"timezone":"GMT",
         "current_units":{"time":"iso8601","interval":"seconds","weather_code":"wmo code","wind_speed_10m":"km/h"},
         "current":{"time":"2026-11-25T19:15","interval":900,"weather_code":0,"wind_speed_10m":2.7}}
        """
        #expect(parse(json) == .clear)
    }

    @Test("天气代码对应的样子", arguments: [
        (0, Weather.clear), (1, .clear), (2, .cloudy), (3, .cloudy), (45, .fog), (48, .fog),
        (51, .rain), (61, .rain), (65, .rain), (67, .rain), (80, .rain), (82, .rain),
        (71, .snow), (75, .snow), (77, .snow), (85, .snow), (86, .snow),
        (95, .thunder), (96, .thunder), (99, .thunder),
    ])
    func codes(code: Int, expected: Weather) {
        #expect(WeatherParser.weather(code: code, windSpeed: 5) == expected)
    }

    @Test("风大（每小时 30 公里以上）且没有降水时显示刮风")
    func windy() {
        #expect(WeatherParser.weather(code: 0, windSpeed: 30) == .wind)
        #expect(WeatherParser.weather(code: 3, windSpeed: 45) == .wind)
        #expect(WeatherParser.weather(code: 3, windSpeed: 29.9) == .cloudy)
        #expect(WeatherParser.weather(code: 61, windSpeed: 60) == .rain)
    }

    @Test("字段缺失、类型不对、未知代码、坏数据都当作不知道", arguments: [
        "", "not json", "[]", "{}", #"{"current":null}"#, #"{"current":{}}"#,
        #"{"current":{"weather_code":"0"}}"#, #"{"current":{"weather_code":true}}"#,
        #"{"current":{"weather_code":1234}}"#, #"{"error":true,"reason":"bad request"}"#,
    ])
    func missing(json: String) {
        #expect(parse(json) == nil)
    }

    @Test("今天的降水概率；缺了就当不知道")
    func rainChance() {
        #expect(WeatherParser.rainChance(Data(#"{"daily":{"time":["2026-11-26"],"precipitation_probability_max":[80]}}"#.utf8)) == 80)
        #expect(WeatherParser.rainChance(Data(#"{"daily":{"precipitation_probability_max":[null]}}"#.utf8)) == nil)
        #expect(WeatherParser.rainChance(Data(#"{"current":{"weather_code":0}}"#.utf8)) == nil)
        #expect(WeatherParser.rainChance(Data("x".utf8)) == nil)
    }

    @Test("缺风速时按无风处理")
    func missingWind() {
        #expect(parse(#"{"current":{"weather_code":2}}"#) == .cloudy)
    }

    @Test("请求里只有城市坐标")
    func requestURL() throws {
        let tokyo = try #require(WeatherCity.find("tokyo"))
        #expect(tokyo.requestURL?.absoluteString
                == "https://api.open-meteo.com/v1/forecast?latitude=35.68&longitude=139.76&current=weather_code,wind_speed_10m&daily=precipitation_probability_max&forecast_days=1&timezone=Asia%2FTokyo")
        #expect(WeatherCity.find("off") == nil)
        #expect(WeatherCity.find(nil) == nil)
        #expect(Set(WeatherCity.all.map(\.id)).count == WeatherCity.all.count)
    }
}
