import Foundation

/// 这个 app 唯一会联网的地方：每 30 分钟向 Open-Meteo 问一次所选城市的天气。
/// 请求里只有城市中心的坐标；不带 Cookie、不存缓存、不带任何账号或设备信息。
/// 在菜单里把天气关掉后就完全不联网。
@MainActor
final class WeatherService {
    private let model: AppModel
    private var timer: Timer?
    private var task: Task<Void, Never>?
    private let session: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.httpCookieStorage = nil
        configuration.urlCache = nil
        configuration.timeoutIntervalForRequest = 15
        configuration.waitsForConnectivity = false
        return URLSession(configuration: configuration)
    }()

    init(model: AppModel) {
        self.model = model
    }

    func start() {
        timer = Timer.scheduledTimer(withTimeInterval: 30 * 60, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.refresh() }
        }
        timer?.tolerance = 60
        refresh()
    }

    /// 城市改了或到点了：重新问一次。
    func refresh() {
        task?.cancel()
        guard let city = WeatherCity.find(model.weatherCityID), let url = city.requestURL else {
            model.setWeather(nil)
            return
        }
        let session = session
        task = Task { [weak self] in
            let result: Weather?
            let rain: Int?
            do {
                let (data, response) = try await session.data(from: url)
                guard (response as? HTTPURLResponse)?.statusCode == 200 else { return }
                result = WeatherParser.parse(data)
                rain = WeatherParser.rainChance(data)
            } catch {
                return   // 没网或超时：保留上一次的，过期后自己消失
            }
            guard !Task.isCancelled else { return }
            self?.model.setWeather(result)
            self?.model.rainChance = rain
        }
    }
}
