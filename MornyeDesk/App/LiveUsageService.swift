import Foundation
import Security

/// 实时额度（可在菜单里关掉）。
///
/// 做的事：从钥匙串读 Claude Code 的登录令牌 → 向 api.anthropic.com 发一个只读的 GET → 解析额度。
/// 令牌只放在局部变量里：不打印、不写文件、不发给别的地址，Mornye Desk 自己也不改写凭据。
/// 凭证过期后，会在后台跑一次最小的 `claude -p`（Haiku、无工具、不读设置所以不触发 hooks、不存会话），
/// 由 Claude Code 自己去续；每次会耗极少一点额度，失败后至少隔 30 分钟才再试。
/// 第一次读钥匙串时 macOS 会弹窗，需要你本人点“始终允许”；你点“拒绝”后就不再尝试，直到在菜单里重新打开。
@MainActor
final class LiveUsageService {
    private let model: AppModel
    private var timer: Timer?
    private var inFlight = false
    private var backoff = LiveBackoff()
    private var lastRenewal: Date?
    private var denied = false
    /// 拿到新数字后调用（菜单栏、走势、提醒跟着更新）。
    var onChange: (() -> Void)?

    private let session: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.httpCookieStorage = nil
        configuration.urlCache = nil
        configuration.timeoutIntervalForRequest = 15
        return URLSession(configuration: configuration, delegate: NoRedirect(), delegateQueue: nil)
    }()

    /// 不跟随重定向：令牌只发给写死的那个地址。
    private final class NoRedirect: NSObject, URLSessionTaskDelegate {
        func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                        newRequest request: URLRequest) async -> URLRequest? { nil }
    }

    init(model: AppModel) {
        self.model = model
    }

    func start() {
        timer = Timer.scheduledTimer(withTimeInterval: LiveBackoff.normalGap, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.refresh(minimumGap: 0) }
        }
        timer?.tolerance = 30
        refresh(minimumGap: 0)
    }

    /// 菜单里重新打开时调用。
    func reset() {
        denied = false
        refresh(minimumGap: 0)
    }

    /// 会话有动静时也会来问一次，但两次之间至少隔 5 分钟；被限流时一律等退避结束。
    func refresh(minimumGap: TimeInterval) {
        guard model.liveUsageEnabled else {
            model.setLive(nil)
            return
        }
        let now = Date()
        guard !denied, !inFlight,
              backoff.canRequest(at: now, minimumGap: max(minimumGap, 60)) else { return }
        inFlight = true
        backoff.attempted(at: now)
        let session = session
        Task { [weak self] in
            var outcome = await Self.fetch(session: session)
            guard let self else { return }
            if case let .expiring(expiresAt, fallback) = outcome {
                if TokenRenewal.shouldRenew(expiresAt: expiresAt, now: Date(), lastTry: self.lastRenewal) {
                    self.lastRenewal = Date()
                    self.model.liveProblem = "正在续登录凭证…"
                    let renewed = await ClaudeRenewer.run()
                    outcome = renewed ? await Self.fetch(session: session) : fallback
                    if case .expiring(_, let again) = outcome { outcome = again }
                } else {
                    outcome = fallback
                }
            }
            self.inFlight = false
            self.apply(outcome)
        }
    }

    private func apply(_ outcome: Outcome) {
        switch outcome {
        case let .limits(limits):
            backoff.succeeded()
            model.setLive(limits)
            onChange?()
        case .denied:
            denied = true
            model.liveProblem = "钥匙串访问被拒绝"
        case let .rateLimited(retryAfter):
            backoff.rateLimited(at: Date(), retryAfter: retryAfter)
            model.liveProblem = LiveUsage.problemText(httpStatus: 429)
        case let .unavailable(reason):
            // 保留上一次的数字，过期后自动回退；原因显示在小长条里。
            model.liveProblem = reason
        case let .expiring(_, fallback):
            apply(fallback)
        }
    }

    private indirect enum Outcome: Sendable {
        case limits([LiveLimit])
        case denied
        case rateLimited(TimeInterval?)
        case unavailable(String)
        /// 凭证已过期或快过期：先试着续；续不了就按 fallback 处理（快过期但还能用时，fallback 就是这次的结果）。
        case expiring(Date, fallback: Outcome)
    }

    private nonisolated static func fetch(session: URLSession) async -> Outcome {
        // 读钥匙串可能要等你点弹窗，所以放在后台线程。
        let read: (status: OSStatus, data: Data?) = await Task.detached(priority: .utility) {
            let query: [String: Any] = [
                kSecClass as String: kSecClassGenericPassword,
                kSecAttrService as String: LiveUsage.keychainService,
                kSecReturnData as String: true,
                kSecMatchLimit as String: kSecMatchLimitOne,
            ]
            var item: CFTypeRef?
            let status = SecItemCopyMatching(query as CFDictionary, &item)
            return (status, item as? Data)
        }.value

        if read.status == errSecAuthFailed || read.status == errSecUserCanceled || read.status == errSecInteractionNotAllowed {
            return .denied
        }
        guard read.status != errSecItemNotFound else { return .unavailable("钥匙串里没有 Claude Code 的登录信息") }
        guard read.status == errSecSuccess, let credentials = read.data else {
            return .unavailable("读钥匙串失败（\(read.status)）")
        }
        let expiresAt = TokenRenewal.expiresAt(fromCredentials: credentials)
        let token: String
        switch LiveUsage.token(fromCredentials: credentials, now: Date()) {
        case let .ok(value): token = value
        case .expired:
            let fallback = Outcome.unavailable("登录凭证已过期")
            return expiresAt.map { .expiring($0, fallback: fallback) } ?? fallback
        case .missing: return .unavailable("钥匙串里没有可用的登录凭证")
        }

        var request = URLRequest(url: LiveUsage.endpoint)
        request.httpMethod = "GET"
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        request.setValue("oauth-2025-04-20", forHTTPHeaderField: "anthropic-beta")
        guard let (data, response) = try? await session.data(for: request) else { return .unavailable("连不上额度接口") }
        let http = response as? HTTPURLResponse
        let code = http?.statusCode ?? 0
        if code == 429 {
            return .rateLimited(LiveBackoff.retryAfter(http?.value(forHTTPHeaderField: "Retry-After"), now: Date()))
        }
        guard code == 200 else { return .unavailable(LiveUsage.problemText(httpStatus: code)) }
        guard let limits = LiveUsage.parse(data) else { return .unavailable("额度格式看不懂了") }
        // 调试用：只记下种类和百分比（不含令牌），方便查“为什么没有 Fable 圈”。
        UserDefaults.standard.set(limits.map { "\($0.title) \(Int($0.usedPercentage))%" }, forKey: "liveLastKinds")
        // 还能用但快过期了：这次照常显示，同时顺手续一下。
        if let expiresAt, expiresAt.timeIntervalSinceNow <= TokenRenewal.lead {
            return .expiring(expiresAt, fallback: .limits(limits))
        }
        return .limits(limits)
    }
}

/// 让 Claude Code 自己续登录凭证：后台跑一次最小的 `claude -p`。
/// （实测 `claude auth status` 不会续，只有真的发一次请求才会。）
/// 没有终端、输入输出全丢弃、60 秒超时；不会跑别的 claude 命令。
enum ClaudeRenewer {
    static func executable() -> URL? {
        let home = FileManager.default.homeDirectoryForCurrentUser
        let candidates = [
            home.appendingPathComponent(".local/bin/claude"),
            home.appendingPathComponent(".claude/local/claude"),
            URL(fileURLWithPath: "/opt/homebrew/bin/claude"),
            URL(fileURLWithPath: "/usr/local/bin/claude"),
        ]
        return candidates.first { FileManager.default.isExecutableFile(atPath: $0.path) }
    }


    /// 跑完（不管成没成）返回 true；找不到 claude 或超时返回 false。
    static func run() async -> Bool {
        guard let url = executable() else { return false }
        return await Task.detached(priority: .utility) { () -> Bool in
            let process = Process()
            process.executableURL = url
            process.arguments = TokenRenewal.renewArguments
            // 在临时目录里跑，不读任何项目的 CLAUDE.md。
            process.currentDirectoryURL = FileManager.default.temporaryDirectory
            process.standardInput = FileHandle.nullDevice
            process.standardOutput = FileHandle.nullDevice
            process.standardError = FileHandle.nullDevice
            var environment = ProcessInfo.processInfo.environment
            environment["MORNYE_RENEW"] = "1"
            process.environment = environment
            do { try process.run() } catch { return false }
            let deadline = Date().addingTimeInterval(60)
            while process.isRunning, Date() < deadline { try? await Task.sleep(for: .milliseconds(200)) }
            if process.isRunning { process.terminate(); return false }
            return true
        }.value
    }
}

