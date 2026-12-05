import Foundation
import Testing

@Suite("实时额度的解析")
struct LiveUsageTests {

    private func data(_ json: String) -> Data { Data(json.utf8) }
    private func at(_ seconds: TimeInterval) -> Date { Date(timeIntervalSince1970: seconds) }

    /// 2026-11-26 实际返回的形状（数值照抄，无关字段删减）。
    private let real = """
    {"five_hour":null,
     "seven_day":{"utilization":68.0,"resets_at":"2026-11-27T05:59:59.958913+00:00","limit_dollars":null},
     "seven_day_opus":null,"extra_usage":{"is_enabled":false,"utilization":null},
     "limits":[
       {"kind":"weekly_all","group":"weekly","percent":68,"severity":"normal","resets_at":"2026-11-27T05:59:59.896472+00:00","scope":null,"is_active":false},
       {"kind":"weekly_scoped","group":"weekly","percent":93,"severity":"critical","resets_at":"2026-11-27T05:59:59.896643+00:00",
        "scope":{"model":{"id":null,"display_name":"Fable"},"surface":null},"is_active":true}],
     "spend":null}
    """

    @Test("本周总量 + Fable")
    func realPayload() throws {
        let limits = try #require(LiveUsage.parse(data(real)))
        #expect(limits.map(\.title) == ["本周", "Fable"])
        #expect(limits.map(\.usedPercentage) == [68, 93])
        #expect(limits[0].isOverall && !limits[1].isOverall)
        // 2026-11-27 05:59:59 UTC = 东京时间 14:59:59
        #expect(limits[1].resetsAt == at(1_795_759_199))
    }

    @Test("两个圆环显示剩余量")
    func gauges() throws {
        let limits = try #require(LiveUsage.parse(data(real)))
        let gauges = Gauge.pair(live: limits, now: at(1_795_700_000))
        #expect(gauges.map(\.title) == ["本周", "Fable"])
        #expect(gauges.map(\.remaining) == [32, 7])
        #expect(gauges.allSatisfy { !$0.hasReset })
        // 过了重置时间按满额显示
        let after = Gauge.pair(live: limits, now: at(1_795_759_200))
        #expect(after.map(\.remaining) == [100, 100])
        #expect(after.allSatisfy { $0.hasReset })
    }

    @Test("多个模型额度时，本周在前，其余用得多的在前，圆环只取前两个")
    func ordering() throws {
        let limits = try #require(LiveUsage.parse(data("""
        {"limits":[{"kind":"weekly_scoped","percent":20,"scope":{"model":{"display_name":"Opus"}}},
                   {"kind":"weekly_scoped","percent":90,"scope":{"model":{"display_name":"Fable"}}},
                   {"kind":"weekly_all","percent":50}]}
        """)))
        #expect(limits.map(\.title) == ["本周", "Fable", "Opus"])
        #expect(Gauge.pair(live: limits, now: at(0)).map(\.title) == ["本周", "Fable"])
    }

    @Test("没有 limits 列表时退回 seven_day.utilization")
    func fallback() throws {
        let limits = try #require(LiveUsage.parse(data(#"{"seven_day":{"utilization":41.5,"resets_at":"2026-11-27T05:59:59+00:00"}}"#)))
        #expect(limits == [LiveLimit(title: "本周", usedPercentage: 41.5, resetsAt: at(1_795_759_199), isOverall: true)])
    }

    @Test("认不出的条目跳过")
    func unknownEntries() throws {
        let limits = try #require(LiveUsage.parse(data("""
        {"limits":[{"kind":"something_new","percent":10},
                   {"kind":"weekly_scoped","percent":10,"scope":null},
                   {"kind":"weekly_scoped","percent":"93","scope":{"model":{"display_name":"Fable"}}},
                   {"kind":"weekly_all","percent":true},
                   "oops",
                   {"kind":"weekly_all","percent":12,"resets_at":"not a date"}]}
        """)))
        #expect(limits == [LiveLimit(title: "本周", usedPercentage: 12, resetsAt: nil, isOverall: true)])
    }

    @Test("整份认不出时返回 nil，由 app 回退到状态栏数据", arguments: [
        "", "not json", "[]", "{}", #"{"limits":[]}"#, #"{"limits":"x","seven_day":null}"#,
        #"{"type":"error","error":{"type":"authentication_error","message":"invalid"}}"#,
    ])
    func garbage(json: String) {
        #expect(LiveUsage.parse(data(json)) == nil)
    }

    @Test("重置时间的几种写法")
    func dates() {
        #expect(LiveUsage.date("2026-11-27T05:59:59.958913+00:00") == at(1_795_759_199))
        #expect(LiveUsage.date("2026-11-27T05:59:59+00:00") == at(1_795_759_199))
        #expect(LiveUsage.date("2026-11-27T05:59:59.5Z") == at(1_795_759_199))
        #expect(LiveUsage.date("2026-11-27T14:59:59.123+09:00") == at(1_795_759_199))
        #expect(LiveUsage.date("tomorrow") == nil)
        #expect(LiveUsage.date(12345) == nil)
    }

    @Test("从凭据里取访问令牌：过期的不用，格式不对的不用")
    func credentials() {
        let now = at(1_000_000)
        let future = Int64((1_000_000 + 3600) * 1000), past = Int64((1_000_000 - 1) * 1000)
        #expect(LiveUsage.accessToken(fromCredentials: data(#"{"claudeAiOauth":{"accessToken":"fake-token","expiresAt":\#(future)}}"#), now: now) == "fake-token")
        #expect(LiveUsage.accessToken(fromCredentials: data(#"{"claudeAiOauth":{"accessToken":"fake-token","expiresAt":\#(past)}}"#), now: now) == nil)
        #expect(LiveUsage.accessToken(fromCredentials: data(#"{"claudeAiOauth":{"accessToken":"fake-token"}}"#), now: now) == "fake-token")
        #expect(LiveUsage.accessToken(fromCredentials: data(#"{"claudeAiOauth":{"accessToken":""}}"#), now: now) == nil)
        #expect(LiveUsage.accessToken(fromCredentials: data(#"{"claudeAiOauth":{"refreshToken":"x"}}"#), now: now) == nil)
        #expect(LiveUsage.accessToken(fromCredentials: data("garbage"), now: now) == nil)
    }

    @Test("令牌只会发给写死的地址")
    func endpoint() {
        #expect(LiveUsage.endpoint.absoluteString == "https://api.anthropic.com/api/oauth/usage")
        #expect(LiveUsage.endpoint.scheme == "https")
    }
}

@Suite struct LiveTokenStatusTests {
    private func creds(_ token: String?, expires: Double?) -> Data {
        var oauth: [String: Any] = [:]
        if let token { oauth["accessToken"] = token }
        if let expires { oauth["expiresAt"] = expires }
        return try! JSONSerialization.data(withJSONObject: ["claudeAiOauth": oauth])
    }

    @Test func tellsExpiredFromMissing() {
        let now = Date(timeIntervalSince1970: 2_000_000)
        #expect(LiveUsage.token(fromCredentials: creds("t", expires: 1_000_000), now: now) == .expired)
        #expect(LiveUsage.token(fromCredentials: creds(nil, expires: nil), now: now) == .missing)
        #expect(LiveUsage.token(fromCredentials: Data("x".utf8), now: now) == .missing)
        #expect(LiveUsage.token(fromCredentials: creds("t", expires: 3_000_000_000), now: now) == .ok("t"))
        #expect(LiveUsage.accessToken(fromCredentials: creds("t", expires: 1_000_000), now: now) == nil)
    }

    @Test func httpProblemText() {
        #expect(LiveUsage.problemText(httpStatus: 401) == "登录凭证失效")
        #expect(LiveUsage.problemText(httpStatus: 500) == "额度接口返回 500")
    }
}

@Suite struct LiveBackoffTests {
    let t0 = Date(timeIntervalSince1970: 1_000_000)

    @Test func normalGapAndBackoffDoubling() {
        var b = LiveBackoff()
        #expect(b.canRequest(at: t0, minimumGap: 300))
        b.attempted(at: t0)
        #expect(b.canRequest(at: t0.addingTimeInterval(200), minimumGap: 300) == false)
        #expect(b.canRequest(at: t0.addingTimeInterval(301), minimumGap: 300))
        b.rateLimited(at: t0, retryAfter: nil)
        #expect(b.canRequest(at: t0.addingTimeInterval(299), minimumGap: 0) == false)
        #expect(b.canRequest(at: t0.addingTimeInterval(301), minimumGap: 0))
        b.rateLimited(at: t0, retryAfter: nil)
        #expect(b.currentBackoff == 600)
        for _ in 0..<10 { b.rateLimited(at: t0, retryAfter: nil) }
        #expect(b.currentBackoff == 3600)
        b.succeeded()
        #expect(b.canRequest(at: t0.addingTimeInterval(1), minimumGap: 0))
    }

    @Test func retryAfterHeader() {
        var b = LiveBackoff()
        b.rateLimited(at: t0, retryAfter: 120)
        #expect(b.canRequest(at: t0.addingTimeInterval(119), minimumGap: 0) == false)
        #expect(b.canRequest(at: t0.addingTimeInterval(121), minimumGap: 0))
        #expect(LiveBackoff.retryAfter("90", now: t0) == 90)
        #expect(LiveBackoff.retryAfter(nil, now: t0) == nil)
        #expect(LiveBackoff.retryAfter("Thu, 01 Jan 1970 00:00:00 GMT", now: Date(timeIntervalSince1970: 10)) == 0)
    }

    @Test func renewalRules() {
        let exp = t0.addingTimeInterval(-60)
        #expect(TokenRenewal.shouldRenew(expiresAt: exp, now: t0, lastTry: nil))
        // 还没过期就不续（提前跑不会刷新，只会白耗额度）。
        #expect(TokenRenewal.shouldRenew(expiresAt: t0.addingTimeInterval(5 * 60), now: t0, lastTry: nil) == false)
        #expect(TokenRenewal.shouldRenew(expiresAt: t0.addingTimeInterval(3600), now: t0, lastTry: nil) == false)
        #expect(TokenRenewal.shouldRenew(expiresAt: exp, now: t0, lastTry: t0.addingTimeInterval(-600)) == false)
        #expect(TokenRenewal.shouldRenew(expiresAt: exp, now: t0, lastTry: t0.addingTimeInterval(-3600)))
        #expect(TokenRenewal.shouldRenew(expiresAt: nil, now: t0, lastTry: nil) == false)
        let data = try! JSONSerialization.data(withJSONObject: ["claudeAiOauth": ["expiresAt": 2_000_000_000]])
        #expect(TokenRenewal.expiresAt(fromCredentials: data) == Date(timeIntervalSince1970: 2_000_000))
    }
}

@Suite struct HistoryMonotonicTests {
    @Test func ignoresStaleLowerReading() {
        let reset = Date(timeIntervalSince1970: 2_000_000)
        var h = UsageHistory()
        let t = reset.addingTimeInterval(-3 * 86400)
        h.record(used: 74, resetsAt: reset, at: t)
        h.record(used: 67, resetsAt: reset, at: t.addingTimeInterval(700))
        h.record(used: 75, resetsAt: reset, at: t.addingTimeInterval(1400))
        #expect(h.points.map(\.used) == [74, 75])
        // 新的一周：可以从低处重新开始
        let next = reset.addingTimeInterval(7 * 86400)
        h.record(used: 2, resetsAt: next, at: reset.addingTimeInterval(100))
        #expect(h.points.map(\.used) == [2])
    }

    @Test func renewerCommandIsMinimal() {
        let args = TokenRenewal.renewArguments
        #expect(args.first == "-p")
        // 不带任何工具、不读任何设置（所以不触发 hooks）、不存会话、用最便宜的模型、限额。
        #expect(args.contains("--tools") && args[args.firstIndex(of: "--tools")! + 1] == "")
        #expect(args.contains("--setting-sources") && args[args.firstIndex(of: "--setting-sources")! + 1] == "")
        #expect(args.contains("--strict-mcp-config"))
        #expect(args.contains("--no-session-persistence"))
        #expect(args[args.firstIndex(of: "--model")! + 1] == "haiku")
        #expect(args.contains("--max-budget-usd"))
    }
}
