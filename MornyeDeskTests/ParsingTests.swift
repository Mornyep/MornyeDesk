import Foundation
import Testing

private func data(_ json: String) -> Data { Data(json.utf8) }
private func at(_ seconds: TimeInterval) -> Date { Date(timeIntervalSince1970: seconds) }

@Suite("usage.json 解析")
struct UsageParsingTests {

    @Test("字段齐全")
    func full() throws {
        let snapshot = try #require(StoreParser.usage(from: data("""
        {"version":1,"updated_at":2000,
         "five_hour":{"used_percentage":23.5,"resets_at":1738425600,"observed_at":2000},
         "seven_day":{"used_percentage":41.2,"resets_at":1738857600,"observed_at":1900},
         "sessions":{"a":{"cwd":"/p/alpha","model":"Opus","context_used_percentage":8,"observed_at":2000}}}
        """)))
        #expect(snapshot.fiveHour == RateWindow(usedPercentage: 23.5, resetsAt: at(1738425600), observedAt: at(2000)))
        #expect(snapshot.sevenDay?.usedPercentage == 41.2)
        #expect(snapshot.updatedAt == at(2000))
        #expect(snapshot.meters["a"] == SessionMeter(cwd: "/p/alpha", model: "Opus", contextUsedPercentage: 8, observedAt: at(2000)))
        #expect(snapshot.dataDate == at(2000))
    }

    @Test("两个窗口都缺失（会话刚开始）")
    func missingWindows() throws {
        let snapshot = try #require(StoreParser.usage(from: data(#"{"version":1,"updated_at":2000,"sessions":{}}"#)))
        #expect(snapshot.fiveHour == nil)
        #expect(snapshot.sevenDay == nil)
        #expect(snapshot.dataDate == nil)
        #expect(snapshot.isStale(at: at(999_999)) == false)
    }

    @Test("只有一个窗口，另一个是 null")
    func oneWindowNull() throws {
        let snapshot = try #require(StoreParser.usage(from: data("""
        {"updated_at":2000,"five_hour":null,"seven_day":{"used_percentage":10,"resets_at":5000,"observed_at":1500}}
        """)))
        #expect(snapshot.fiveHour == nil)
        #expect(snapshot.sevenDay?.observedAt == at(1500))
    }

    @Test("resets_at 缺失时仍保留百分比")
    func missingResetsAt() throws {
        let snapshot = try #require(StoreParser.usage(from: data(#"{"five_hour":{"used_percentage":50,"observed_at":100}}"#)))
        #expect(snapshot.fiveHour?.usedPercentage == 50)
        #expect(snapshot.fiveHour?.resetsAt == nil)
        #expect(snapshot.fiveHour?.hasReset(at: at(1_000_000)) == false)
    }

    @Test("类型不对的字段当作没有", arguments: [
        #"{"five_hour":{"used_percentage":"23","observed_at":100}}"#,
        #"{"five_hour":{"used_percentage":true,"observed_at":100}}"#,
        #"{"five_hour":{"used_percentage":23}}"#,
        #"{"five_hour":"oops"}"#,
        #"{"five_hour":[1,2,3]}"#,
    ])
    func wrongTypes(json: String) throws {
        let snapshot = try #require(StoreParser.usage(from: data(json)))
        #expect(snapshot.fiveHour == nil)
    }

    @Test("会话读数里缺字段")
    func meterMissingFields() throws {
        let snapshot = try #require(StoreParser.usage(from: data("""
        {"sessions":{"a":{"observed_at":100},"b":{"model":"Opus"},"c":"oops",
                     "d":{"observed_at":100,"context_used_percentage":null,"model":""}}}
        """)))
        #expect(snapshot.meters["a"] == SessionMeter(cwd: nil, model: nil, contextUsedPercentage: nil, observedAt: at(100)))
        #expect(snapshot.meters["b"] == nil)
        #expect(snapshot.meters["c"] == nil)
        #expect(snapshot.meters["d"]?.model == nil)
        #expect(snapshot.meters["d"]?.contextUsedPercentage == nil)
    }

    @Test("坏数据返回 nil，由调用方保留旧值", arguments: ["", "not json", "[1,2]", "42", "{\"a\":"])
    func garbage(json: String) {
        #expect(StoreParser.usage(from: data(json)) == nil)
        #expect(StoreParser.sessions(from: data(json)) == nil)
    }

    @Test("窗口过了重置时间按 0% 显示")
    func resetWindow() {
        let window = RateWindow(usedPercentage: 80, resetsAt: at(1000), observedAt: at(500))
        #expect(window.hasReset(at: at(999)) == false)
        #expect(window.displayPercentage(at: at(999)) == 80)
        #expect(window.hasReset(at: at(1000)))
        #expect(window.displayPercentage(at: at(1000)) == 0)
    }

    @Test("百分比夹在 0–100")
    func clampPercentage() {
        #expect(RateWindow(usedPercentage: 140, resetsAt: nil, observedAt: at(1)).displayPercentage(at: at(2)) == 100)
        #expect(RateWindow(usedPercentage: -3, resetsAt: nil, observedAt: at(1)).displayPercentage(at: at(2)) == 0)
    }

    @Test("超过 30 分钟算过期，以较新的窗口为准")
    func staleness() {
        var snapshot = UsageSnapshot.empty
        snapshot.fiveHour = RateWindow(usedPercentage: 1, resetsAt: nil, observedAt: at(1000))
        snapshot.sevenDay = RateWindow(usedPercentage: 1, resetsAt: nil, observedAt: at(400))
        #expect(snapshot.dataDate == at(1000))
        #expect(snapshot.isStale(at: at(1000 + 1800)) == false)
        #expect(snapshot.isStale(at: at(1000 + 1801)))
    }
}

@Suite("sessions.json 解析")
struct SessionParsingTests {

    @Test("字段齐全")
    func full() throws {
        let records = try #require(StoreParser.sessions(from: data("""
        {"version":1,"updated_at":1100,"sessions":{"a":{"session_id":"a","source":"claude-code","cwd":"/p/alpha",
          "started_at":1000,"state":"working","tool":"Edit","detail":"main.swift","working_since":1010,"updated_at":1020}}}
        """)))
        #expect(records == [SessionRecord(id: "a", source: .claudeCode, cwd: "/p/alpha", state: .working, tool: "Edit",
                                          detail: "main.swift", startedAt: at(1000), updatedAt: at(1020), lastWorkSeconds: nil,
                                          workingSince: at(1010))])
    }

    @Test("可选字段缺失或为 null")
    func optionalMissing() throws {
        let records = try #require(StoreParser.sessions(from: data("""
        {"sessions":{"a":{"state":"done","updated_at":50,"tool":null,"detail":null,"cwd":null,"last_work_seconds":90}}}
        """)))
        #expect(records.count == 1)
        #expect(records[0].cwd == nil)
        #expect(records[0].tool == nil)
        #expect(records[0].startedAt == nil)
        #expect(records[0].source == .unknown)
        #expect(records[0].lastWorkSeconds == 90)
    }

    @Test("缺状态、缺时间或状态未知的会话被跳过")
    func invalidEntriesSkipped() throws {
        let records = try #require(StoreParser.sessions(from: data("""
        {"sessions":{"a":{"state":"working"},"b":{"updated_at":10},"c":{"state":"dancing","updated_at":10},
                     "d":"oops","e":{"state":"idle","updated_at":10}}}
        """)))
        #expect(records.map(\.id) == ["e"])
    }

    @Test("没有 sessions 键时是空列表")
    func noSessionsKey() {
        #expect(StoreParser.sessions(from: data("{}")) == [])
        #expect(StoreParser.sessions(from: data(#"{"sessions":null}"#)) == [])
    }
}

@Suite("会话汇总")
struct SummaryTests {

    private func record(_ id: String, _ cwd: String?, _ state: SessionState, updated: TimeInterval,
                        tool: String? = nil, detail: String? = nil) -> SessionRecord {
        SessionRecord(id: id, source: .claudeCode, cwd: cwd, state: state, tool: tool, detail: detail,
                      startedAt: at(1), updatedAt: at(updated), lastWorkSeconds: nil)
    }

    @Test("没有会话时空闲")
    func empty() {
        let summary = DeskSummary.make(records: [], meters: [:], now: at(100))
        #expect(summary.mood == .idle)
        #expect(summary.activeProjectCount == 0)
        #expect(summary.rows.isEmpty)
    }

    @Test("任何一个在等确认就显示等确认")
    func waitingWins() {
        let summary = DeskSummary.make(records: [
            record("a", "/p/a", .working, updated: 90),
            record("b", "/p/b", .waiting, updated: 80),
            record("c", "/p/c", .done, updated: 95),
        ], meters: [:], now: at(100))
        #expect(summary.mood == .waiting)
        #expect(summary.rows.map(\.name) == ["b", "a", "c"])
    }

    @Test("没有等确认、有在干活的就显示在干活")
    func workingSecond() {
        let summary = DeskSummary.make(records: [
            record("a", "/p/a", .working, updated: 90), record("c", "/p/c", .done, updated: 95),
        ], meters: [:], now: at(100))
        #expect(summary.mood == .working)
    }

    @Test("只剩已完成或已就绪时空闲")
    func doneIsIdle() {
        let summary = DeskSummary.make(records: [
            record("a", "/p/a", .done, updated: 90), record("b", "/p/b", .idle, updated: 95),
        ], meters: [:], now: at(100))
        #expect(summary.mood == .idle)
        #expect(summary.activeProjectCount == 0)
        #expect(summary.rows.count == 2)
    }

    @Test("角标按 cwd 去重，只算进行中的项目")
    func dedupeByCwd() {
        let summary = DeskSummary.make(records: [
            record("a1", "/p/a", .working, updated: 90),
            record("a2", "/p/a/", .waiting, updated: 91),
            record("b", "/p/b", .working, updated: 92),
            record("c", "/p/c", .done, updated: 93),
        ], meters: [:], now: at(100))
        #expect(summary.activeProjectCount == 2)
        #expect(summary.rows.count == 3)
        let rowA = summary.rows.first { $0.name == "a" }
        #expect(rowA?.sessionCount == 2)
        #expect(rowA?.primary.id == "a2")
        #expect(rowA?.cwd == "/p/a")
    }

    @Test("超过 2 小时没更新的当作结束")
    func timeout() {
        let now = at(10_000)
        let summary = DeskSummary.make(records: [
            record("old", "/p/old", .waiting, updated: 10_000 - 7201),
            record("edge", "/p/edge", .working, updated: 10_000 - 7200),
        ], meters: [:], now: now)
        #expect(summary.sessions.map(\.id) == ["edge"])
        #expect(summary.mood == .working)
    }

    @Test("没有 cwd 的会话各占一行")
    func missingCwd() {
        let summary = DeskSummary.make(records: [
            record("x", nil, .working, updated: 90), record("y", nil, .working, updated: 91),
        ], meters: [:], now: at(100))
        #expect(summary.rows.count == 2)
        #expect(summary.rows.allSatisfy { $0.name == "未知项目" })
    }

    @Test("合并 statusLine 读数")
    func mergeMeters() {
        let summary = DeskSummary.make(
            records: [record("a", "/p/a", .working, updated: 90)],
            meters: ["a": SessionMeter(cwd: "/p/a", model: "Opus", contextUsedPercentage: 12, observedAt: at(80)),
                     "zzz": SessionMeter(cwd: nil, model: "Haiku", contextUsedPercentage: 1, observedAt: at(80))],
            now: at(100))
        #expect(summary.sessions.first?.model == "Opus")
        #expect(summary.sessions.first?.contextUsedPercentage == 12)
        #expect(summary.sessions.count == 1)
    }

    @Test("“在做什么”的文字")
    func activityText() {
        func text(_ state: SessionState, tool: String? = nil, detail: String? = nil) -> String {
            Session(record: record("a", "/p/a", state, updated: 1, tool: tool, detail: detail), model: nil,
                    contextUsedPercentage: nil).activityText
        }
        #expect(text(.working) == "思考中")
        #expect(text(.working, tool: "Edit", detail: "main.swift") == "在用 Edit：main.swift")
        #expect(text(.working, tool: "Bash") == "在用 Bash")
        #expect(text(.waiting, tool: "Bash", detail: "rm -rf") == "等你确认")
        #expect(text(.done) == "已完成")
        let long = String(repeating: "x", count: 60)
        #expect(text(.working, tool: "Bash", detail: long) == "在用 Bash：" + String(repeating: "x", count: 40))
    }

    @Test("项目名取 cwd 的文件夹名")
    func projectName() {
        #expect(DeskSummary.projectName(cwd: "/Users/me/Developer/home-hub") == "home-hub")
        #expect(DeskSummary.projectName(cwd: "/Users/me/Developer/home-hub/") == "home-hub")
        #expect(DeskSummary.projectName(cwd: "/") == "/")
        #expect(DeskSummary.projectName(cwd: nil) == "未知项目")
        #expect(DeskSummary.projectName(cwd: "") == "未知项目")
    }
}
