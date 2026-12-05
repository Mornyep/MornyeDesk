import Foundation
import FoundationModels

/// Apple 本机模型（系统自带，不联网、不额外占内存）：决定说不说、说什么；脱敏；写晚间小结。
enum AppleBrain {
    static var isAvailable: Bool { SystemLanguageModel.default.isAvailable }

    static var statusText: String {
        switch SystemLanguageModel.default.availability {
        case .available: return "可用"
        case .unavailable(.appleIntelligenceNotEnabled): return "没开 Apple 智能"
        case .unavailable(.modelNotReady): return "模型还在准备"
        case .unavailable(.deviceNotEligible): return "这台机器不支持"
        case .unavailable: return "不可用"
        }
    }

    @Generable
    struct Remark {
        @Guide(description: "这时候说一句话对用户有没有帮助；拿不准就选 false")
        var shouldSpeak: Bool
        @Guide(description: "要说的一句话，简体中文，口语，30 个字以内，不说教、不用感叹号堆砌")
        var line: String
    }

    private static let persona = """
    你是桌面上的小像素机器人 Mornye，陪用户在 Mac 前学习和写代码。你能看到的只有用户最近在用的 app 和窗口标题。
    说话像熟悉的朋友：简短、具体、轻松，偶尔调侃但不贬低；不说教，不编造你没看到的事。
    """

    /// 规则选出了一件值得说的事，让模型把话说自然；模型可以选择不说。
    static func remark(for trigger: ObserverTrigger, recent: [String], extra: String) async -> String? {
        guard isAvailable else { return trigger.fallbackLine }
        let situation: String
        switch trigger {
        case let .stuck(title, minutes): situation = "用户在「\(title)」这个窗口已经停了 \(minutes) 分钟，可能卡住了。可以问问要不要帮忙看看。"
        case let .distracted(app): situation = "用户正在番茄钟的专注时间里，却切到了 \(app)。轻轻提醒一下。"
        case let .longStretch(minutes): situation = "用户已经连续用电脑 \(minutes) 分钟了。提醒休息一下。"
        case let .lateNight(hour): situation = "现在是凌晨 \(hour) 点，用户还在用电脑。"
        case let .welcomeBack(minutes): situation = "用户离开了 \(minutes) 分钟，刚回来。打个招呼。"
        }
        let prompt = """
        情况：\(situation)
        \(extra)
        最近在用：
        \(recent.joined(separator: "\n"))
        """
        do {
            let session = LanguageModelSession(instructions: persona)
            let response = try await session.respond(to: prompt, generating: Remark.self)
            let line = response.content.line.trimmingCharacters(in: .whitespacesAndNewlines)
            guard response.content.shouldSpeak, !line.isEmpty else { return nil }
            return String(line.prefix(60))
        } catch {
            return trigger.fallbackLine
        }
    }

    @Generable
    struct Spans {
        @Guide(description: "原文里出现的人名或称呼里的姓名（如 小林、陈明、田中），逐字照抄原文片段；没有就空")
        var people: [String]
        @Guide(description: "原文里出现的具体地名、车站、街区、建筑、地址（如 新宿、渋谷），逐字照抄；没有就空")
        var places: [String]
        @Guide(description: "原文里出现的学校、公司、机构名（如 早稻田大学），逐字照抄；没有就空")
        var organizations: [String]
    }

    /// 第二层脱敏：让模型只“指出”要遮的片段，替换由代码做，原文别的字一个不动。
    /// （实测让模型直接改写全文会顺手改用字，日语还会乱写，所以不这么做。）
    /// 失败、被系统拦下或模型不可用时返回 nil（调用方会丢掉这条）。
    static func redact(_ text: String) async -> String? {
        guard isAvailable else { return nil }
        do {
            let session = LanguageModelSession(instructions: """
            你从一段文字里找出需要隐藏的专有名词。只摘出原文里真实出现的片段，不要改写、不要猜。普通词不算。
            """)
            let spans = try await session.respond(to: "原文：\n\(text)", generating: Spans.self).content
            return StyleRedactor.replace(in: text, spans: [
                (spans.people, "【人名】"), (spans.places, "【地点】"), (spans.organizations, "【机构】"),
            ])
        } catch {
            return nil
        }
    }

    /// 晚间小结：两三句话。
    static func eveningSummary(material: String) async -> String? {
        guard isAvailable else { return nil }
        do {
            let session = LanguageModelSession(instructions: persona + "\n现在是晚上，帮用户回顾今天。")
            let response = try await session.respond(to: """
            根据下面今天的用电脑记录，用简体中文写两三句话的小结：今天主要在做什么、花得最多的是什么，最后一句轻松地收尾。
            不要列清单，不要编造记录里没有的事，不要提具体的分钟数以外的数字。

            \(material)
            """)
            return response.content.trimmingCharacters(in: .whitespacesAndNewlines)
        } catch {
            return nil
        }
    }
}

/// LM Studio 本地服务（只连 127.0.0.1:1234）：你点“帮我看看”时才叫醒 35B 模型。
enum LMStudio {
    static let base = URL(string: "http://127.0.0.1:1234")!
    static let modelID = "qwen3.6-35b-a3b-mlx"

    private static let session: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 180
        configuration.urlCache = nil
        configuration.httpCookieStorage = nil
        return URLSession(configuration: configuration)
    }()

    static func isUp() async -> Bool {
        var request = URLRequest(url: base.appendingPathComponent("v1/models"))
        request.timeoutInterval = 2
        guard let (_, response) = try? await session.data(for: request) else { return false }
        return (response as? HTTPURLResponse)?.statusCode == 200
    }

    /// 服务没开时跑一次 `lms server start`，最多等 20 秒。
    static func ensureUp() async -> Bool {
        if await isUp() { return true }
        let lms = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".lmstudio/bin/lms")
        guard FileManager.default.isExecutableFile(atPath: lms.path) else { return false }
        let process = Process()
        process.executableURL = lms
        process.arguments = ["server", "start"]
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        guard (try? process.run()) != nil else { return false }
        for _ in 0..<40 {
            try? await Task.sleep(for: .milliseconds(500))
            if await isUp() { return true }
        }
        return false
    }

    enum Failure: Error { case notRunning, badResponse(Int), empty }

    static func ask(system: String, user: String) async throws -> String {
        guard await ensureUp() else { throw Failure.notRunning }
        var request = URLRequest(url: base.appendingPathComponent("v1/chat/completions"))
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        let body: [String: Any] = [
            "model": modelID,
            "messages": [["role": "system", "content": system], ["role": "user", "content": user]],
            "temperature": 0.6,
            // 实测 LM Studio 的接口关不掉 35B 的思考（enable_thinking / reasoning_effort 都无效），
            // 每次先想 1000 个左右 token、约 10–15 秒；上限放宽，免得想完就没位置写答案。
            "max_tokens": 6000,
            "stream": false,
        ]
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        let (data, response) = try await session.data(for: request)
        let code = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard code == 200 else { throw Failure.badResponse(code) }
        guard let root = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let choices = root["choices"] as? [[String: Any]],
              let message = choices.first?["message"] as? [String: Any],
              let content = message["content"] as? String else { throw Failure.badResponse(code) }
        let answer = stripThinking(content)
        guard !answer.isEmpty else { throw Failure.empty }
        return answer
    }

    /// 去掉 <think>…</think>（有的设置下思考过程会混在正文里）。
    static func stripThinking(_ text: String) -> String {
        text.replacingOccurrences(of: #"(?s)<think>.*?</think>"#, with: "", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
