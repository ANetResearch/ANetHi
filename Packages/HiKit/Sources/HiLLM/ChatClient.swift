import Foundation

/// OpenAI 兼容的 Chat Completions 客户端。默认 DeepSeek（我们提供的回答模型）。
public struct LLMConfig: Sendable {
    public var baseURL: URL
    public var apiKey: String
    public var fastModel: String
    public var strongModel: String

    public init(baseURL: URL, apiKey: String, fastModel: String, strongModel: String) {
        self.baseURL = baseURL; self.apiKey = apiKey; self.fastModel = fastModel; self.strongModel = strongModel
    }

    public static func deepSeek(apiKey: String) -> LLMConfig {
        LLMConfig(baseURL: URL(string: "https://api.deepseek.com")!, apiKey: apiKey,
                  fastModel: "deepseek-flash", strongModel: "deepseek-v4-pro")
    }
}

public struct ChatMessage: Codable, Sendable, Hashable {
    public var role: String
    public var content: String
    public init(role: String, content: String) { self.role = role; self.content = content }
    public static func system(_ s: String) -> Self { .init(role: "system", content: s) }
    public static func user(_ s: String) -> Self { .init(role: "user", content: s) }
}

public enum LLMError: Error, CustomStringConvertible {
    case notConfigured, http(Int, String), decode(String)
    public var description: String {
        switch self {
        case .notConfigured: "LLM 未配置"
        case .http(let c, let b): "HTTP \(c): \(b.prefix(200))"
        case .decode(let s): "解析失败: \(s)"
        }
    }
}

public struct ChatClient: Sendable {
    public let config: LLMConfig
    let session: URLSession

    public init(config: LLMConfig, session: URLSession = .shared) {
        self.config = config
        self.session = session
    }

    struct Body: Encodable {
        var model: String
        var messages: [ChatMessage]
        var temperature: Double?
        var stream: Bool
        var response_format: [String: String]?
    }

    private func request(_ body: Body) throws -> URLRequest {
        guard !config.apiKey.isEmpty else { throw LLMError.notConfigured }
        var r = URLRequest(url: config.baseURL.appendingPathComponent("chat/completions"))
        r.httpMethod = "POST"
        r.setValue("Bearer \(config.apiKey)", forHTTPHeaderField: "Authorization")
        r.setValue("application/json", forHTTPHeaderField: "Content-Type")
        r.timeoutInterval = 60
        r.httpBody = try JSONEncoder().encode(body)
        return r
    }

    /// 一次性返回。`json: true` 要求模型输出 JSON 对象。
    public func complete(_ messages: [ChatMessage], model: String? = nil, temperature: Double? = 0.2, json: Bool = false) async throws -> String {
        let req = try request(Body(model: model ?? config.fastModel, messages: messages, temperature: temperature, stream: false,
                                   response_format: json ? ["type": "json_object"] : nil))
        let (data, resp) = try await session.data(for: req)
        let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
        guard code == 200 else { throw LLMError.http(code, String(decoding: data, as: UTF8.self)) }
        struct R: Decodable { struct C: Decodable { struct M: Decodable { var content: String? }; var message: M }; var choices: [C] }
        guard let r = try? JSONDecoder().decode(R.self, from: data), let c = r.choices.first?.message.content else {
            throw LLMError.decode(String(decoding: data.prefix(300), as: UTF8.self))
        }
        return c
    }

    /// 流式返回文本增量（SSE）。
    public func stream(_ messages: [ChatMessage], model: String? = nil, temperature: Double? = 0.3) -> AsyncThrowingStream<String, Error> {
        AsyncThrowingStream { cont in
            let task = Task {
                do {
                    let req = try request(Body(model: model ?? config.fastModel, messages: messages, temperature: temperature, stream: true, response_format: nil))
                    let (bytes, resp) = try await session.bytes(for: req)
                    let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
                    guard code == 200 else {
                        var body = ""
                        for try await line in bytes.lines { body += line; if body.count > 500 { break } }
                        throw LLMError.http(code, body)
                    }
                    struct Chunk: Decodable { struct C: Decodable { struct D: Decodable { var content: String? }; var delta: D }; var choices: [C] }
                    for try await line in bytes.lines {
                        guard line.hasPrefix("data:") else { continue }
                        let payload = line.dropFirst(5).trimmingCharacters(in: .whitespaces)
                        if payload == "[DONE]" { break }
                        if let c = try? JSONDecoder().decode(Chunk.self, from: Data(payload.utf8)), let d = c.choices.first?.delta.content, !d.isEmpty {
                            cont.yield(d)
                        }
                    }
                    cont.finish()
                } catch {
                    cont.finish(throwing: error)
                }
            }
            cont.onTermination = { _ in task.cancel() }
        }
    }
}
