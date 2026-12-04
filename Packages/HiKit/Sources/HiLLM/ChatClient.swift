import Foundation
import HiCore

/// 模型接口的两大系：OpenAI Chat Completions 兼容（DeepSeek、Qwen、Kimi、vLLM、Ollama…）与 Anthropic Messages 兼容。
public enum LLMFlavor: String, Codable, Sendable, CaseIterable {
    case openAI = "openai"
    case anthropic
}

public struct LLMConfig: Codable, Sendable, Hashable {
    public var flavor: LLMFlavor
    public var baseURL: URL
    public var apiKey: String
    public var fastModel: String
    public var strongModel: String

    public init(flavor: LLMFlavor = .openAI, baseURL: URL, apiKey: String, fastModel: String, strongModel: String) {
        self.flavor = flavor; self.baseURL = baseURL; self.apiKey = apiKey; self.fastModel = fastModel; self.strongModel = strongModel
    }

    /// 我们提供的默认模型。
    public static func deepSeek(apiKey: String) -> LLMConfig {
        LLMConfig(flavor: .openAI, baseURL: URL(string: "https://api.deepseek.com")!, apiKey: apiKey,
                  fastModel: "deepseek-flash", strongModel: "deepseek-v4-pro")
    }
}

public struct ChatMessage: Codable, Sendable, Hashable {
    public var role: String
    public var content: String
    public init(role: String, content: String) { self.role = role; self.content = content }
    public static func system(_ s: String) -> Self { .init(role: "system", content: s) }
    public static func user(_ s: String) -> Self { .init(role: "user", content: s) }
    public static func assistant(_ s: String) -> Self { .init(role: "assistant", content: s) }
}

public enum LLMError: Error, CustomStringConvertible {
    case notConfigured, http(Int, String), decode(String)
    public var description: String {
        switch self {
        case .notConfigured: String(localized: "Model not configured", bundle: Bundle.module.hi, locale: .hi, comment: "Error: no LLM API key/config set")
        case .http(let c, let b): String(localized: "HTTP \(c): \(String(b.prefix(200)))", bundle: Bundle.module.hi, locale: .hi, comment: "Error: model server returned an HTTP error. First argument is the status code, second is the response body excerpt.")
        case .decode(let s): String(localized: "Parse failed: \(String(s.prefix(200)))", bundle: Bundle.module.hi, locale: .hi, comment: "Error: could not parse the model response. Argument is a response excerpt.")
        }
    }
}

/// 统一客户端：按 flavor 走不同的线协议，对上层暴露同一套 complete / stream。
public struct ChatClient: Sendable {
    public let config: LLMConfig
    let session: URLSession

    public init(config: LLMConfig, session: URLSession = NoStoreSession.shared) {
        self.config = config
        self.session = session
    }

    /// 一次性返回。`json: true` 要求输出一个 JSON 对象（Anthropic 无原生 JSON 模式，靠提示 + 提取）。
    public func complete(_ messages: [ChatMessage], model: String? = nil, temperature: Double? = 0.2, json: Bool = false) async throws -> String {
        let req = try makeRequest(messages, model: model ?? config.fastModel, temperature: temperature, stream: false, json: json)
        let (data, resp) = try await session.data(for: req)
        let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
        guard code == 200 else { throw LLMError.http(code, String(decoding: data, as: UTF8.self)) }
        let text: String?
        switch config.flavor {
        case .openAI:
            struct R: Decodable { struct C: Decodable { struct M: Decodable { var content: String? }; var message: M }; var choices: [C] }
            text = (try? JSONDecoder().decode(R.self, from: data))?.choices.first?.message.content
        case .anthropic:
            struct R: Decodable { struct B: Decodable { var type: String; var text: String? }; var content: [B] }
            text = (try? JSONDecoder().decode(R.self, from: data))?.content.filter { $0.type == "text" }.compactMap(\.text).joined()
        }
        guard let text else { throw LLMError.decode(String(decoding: data.prefix(300), as: UTF8.self)) }
        return json ? Self.extractJSONObject(text) : text
    }

    /// 流式返回文本增量（SSE）。
    public func stream(_ messages: [ChatMessage], model: String? = nil, temperature: Double? = 0.3) -> AsyncThrowingStream<String, Error> {
        AsyncThrowingStream { cont in
            let task = Task {
                do {
                    let req = try makeRequest(messages, model: model ?? config.fastModel, temperature: temperature, stream: true, json: false)
                    let (bytes, resp) = try await session.bytes(for: req)
                    let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
                    guard code == 200 else {
                        var body = ""
                        for try await line in bytes.lines { body += line; if body.count > 500 { break } }
                        throw LLMError.http(code, body)
                    }
                    for try await line in bytes.lines {
                        guard line.hasPrefix("data:") else { continue }
                        let payload = line.dropFirst(5).trimmingCharacters(in: .whitespaces)
                        if payload == "[DONE]" { break }
                        if let d = Self.delta(payload, flavor: config.flavor), !d.isEmpty { cont.yield(d) }
                    }
                    cont.finish()
                } catch {
                    cont.finish(throwing: error)
                }
            }
            cont.onTermination = { _ in task.cancel() }
        }
    }

    /// 测试连接：发一句最小请求。
    public func ping() async throws -> String {
        try await complete([.user("只回复：OK")], temperature: 0)
    }

    // MARK: wire

    static func delta(_ payload: String, flavor: LLMFlavor) -> String? {
        let data = Data(payload.utf8)
        switch flavor {
        case .openAI:
            struct Chunk: Decodable { struct C: Decodable { struct D: Decodable { var content: String? }; var delta: D }; var choices: [C] }
            return (try? JSONDecoder().decode(Chunk.self, from: data))?.choices.first?.delta.content
        case .anthropic:
            // event: content_block_delta  data: {"type":"content_block_delta","delta":{"type":"text_delta","text":"…"}}
            struct E: Decodable { struct D: Decodable { var type: String?; var text: String? }; var type: String; var delta: D? }
            guard let e = try? JSONDecoder().decode(E.self, from: data), e.type == "content_block_delta", e.delta?.type == "text_delta" else { return nil }
            return e.delta?.text
        }
    }

    func makeRequest(_ messages: [ChatMessage], model: String, temperature: Double?, stream: Bool, json: Bool) throws -> URLRequest {
        guard !config.apiKey.isEmpty else { throw LLMError.notConfigured }
        var r: URLRequest
        var body: [String: Any] = ["model": model, "stream": stream]
        if let temperature { body["temperature"] = temperature }
        switch config.flavor {
        case .openAI:
            r = URLRequest(url: Self.endpoint(config.baseURL, "chat/completions"))
            r.setValue("Bearer \(config.apiKey)", forHTTPHeaderField: "Authorization")
            body["messages"] = messages.map { ["role": $0.role, "content": $0.content] }
            if json { body["response_format"] = ["type": "json_object"] }
        case .anthropic:
            let hasV1 = config.baseURL.path.split(separator: "/").contains("v1")
            r = URLRequest(url: Self.endpoint(config.baseURL, hasV1 ? "messages" : "v1/messages"))
            r.setValue(config.apiKey, forHTTPHeaderField: "x-api-key")
            r.setValue("2023-06-01", forHTTPHeaderField: "anthropic-version")
            var system = messages.filter { $0.role == "system" }.map(\.content).joined(separator: "\n\n")
            if json { system += "\n\n只输出一个 JSON 对象，不要任何其他文字。" }
            if !system.isEmpty { body["system"] = system }
            body["messages"] = messages.filter { $0.role != "system" }.map { ["role": $0.role, "content": $0.content] }
            body["max_tokens"] = 4096
        }
        r.httpMethod = "POST"
        r.setValue("application/json", forHTTPHeaderField: "Content-Type")
        r.timeoutInterval = 90
        r.httpBody = try JSONSerialization.data(withJSONObject: body)
        return r
    }

    /// 允许用户填 `https://host`、`https://host/v1` 两种写法。
    public static func endpoint(_ base: URL, _ path: String) -> URL {
        let s = base.absoluteString.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        if s.hasSuffix("/" + path) { return URL(string: s)! }
        return URL(string: s + "/" + path)!
    }

    /// 从模型输出里取出第一个完整 JSON 对象（容忍 ```json 包裹与前后废话）。
    static func extractJSONObject(_ s: String) -> String {
        guard let start = s.firstIndex(of: "{") else { return s }
        var depth = 0
        var inString = false
        var escaped = false
        for i in s[start...].indices {
            let c = s[i]
            if inString {
                if escaped { escaped = false } else if c == "\\" { escaped = true } else if c == "\"" { inString = false }
                continue
            }
            if c == "\"" { inString = true } else if c == "{" { depth += 1 } else if c == "}" {
                depth -= 1
                if depth == 0 { return String(s[start...i]) }
            }
        }
        return s
    }
}
