import Foundation
import HiAgentCore
import HiCore
import HiLLM

/// Where the endpoint and key come from, read per request so a changed setting applies at once. The key is never logged.
public typealias GatewayAuth = @Sendable () async throws -> LLMConfig

/// One HTTP exchange: status, headers and the response body as lines. Injectable so tests never touch the network.
public struct HTTPExchange: Sendable {
    public var status: Int
    public var retryAfter: String?
    public var lines: AsyncThrowingStream<String, any Error>
    public init(status: Int, retryAfter: String? = nil, lines: AsyncThrowingStream<String, any Error>) { self.status = status; self.retryAfter = retryAfter; self.lines = lines }
}
public typealias HTTPTransport = @Sendable (URLRequest) async throws -> HTTPExchange

/// The only place in the harness that talks to a model server (Doc12 s9). It accepts a `RedactedTranscript` and nothing else, and it runs
/// `verifyOutbound` on the exact serialized body before any byte leaves the device.
public final class DeepSeekProvider: Sendable {
    let auth: GatewayAuth
    let transport: HTTPTransport
    let retry: ProviderRetryPolicy
    let sleep: @Sendable (TimeInterval) async -> Void

    public init(auth: @escaping GatewayAuth, transport: @escaping HTTPTransport = DeepSeekProvider.urlSessionTransport(), retry: ProviderRetryPolicy = .init(),
                sleep: @escaping @Sendable (TimeInterval) async -> Void = { try? await Task.sleep(for: .seconds($0)) }) {
        self.auth = auth; self.transport = transport; self.retry = retry; self.sleep = sleep
    }

    public static func urlSessionTransport(_ session: URLSession = NoStoreSession.shared) -> HTTPTransport {
        { req in
            let (bytes, resp) = try await session.bytes(for: req)
            let http = resp as? HTTPURLResponse
            let lines = AsyncThrowingStream<String, any Error> { c in
                let t = Task { do { for try await l in bytes.lines { c.yield(l) }; c.finish() } catch { c.finish(throwing: error) } }
                c.onTermination = { _ in t.cancel() }
            }
            return HTTPExchange(status: http?.statusCode ?? 0, retryAfter: http?.value(forHTTPHeaderField: "Retry-After"), lines: lines)
        }
    }

    public func stream(model: ModelInfo, transcript: RedactedTranscript, options: StreamOptions) async -> AssistantMessageEventStream {
        AsyncStream { cont in
            let task = Task { await self.run(model: model, transcript: transcript, options: options, cont: cont); cont.finish() }
            cont.onTermination = { _ in task.cancel() }
        }
    }

    private func fail(_ model: ModelInfo, _ reason: String, _ cont: AsyncStream<AssistantMessageEvent>.Continuation, aborted: Bool = false) {
        let m = AssistantMessage(provider: model.provider, model: model.id, stopReason: aborted ? .aborted : .error, errorMessage: reason)
        cont.yield(.error(aborted ? .aborted : .error, m))
    }

    private func run(model: ModelInfo, transcript: RedactedTranscript, options: StreamOptions, cont: AsyncStream<AssistantMessageEvent>.Continuation) async {
        let config: LLMConfig
        do { config = try await auth() } catch { return fail(model, "auth_failed", cont) }
        let body: Data
        do {
            body = try DeepSeekWire.body(model: model, messages: transcript.messages, tools: transcript.tools, options: options)
            // The last check before the network: the serialized request, byte for byte.
            try transcript.verifyBody(String(decoding: body, as: UTF8.self))
        } catch is OutboundBlocked { return fail(model, "outbound_blocked", cont) }
        catch { return fail(model, "request_encoding_failed", cont) }

        var req = URLRequest(url: ChatClient.endpoint(config.baseURL, "chat/completions"))
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue("text/event-stream", forHTTPHeaderField: "Accept")
        req.setValue("Bearer " + config.apiKey, forHTTPHeaderField: "Authorization")
        req.timeoutInterval = 90
        req.httpBody = body

        var attempt = 0
        while true {
            attempt += 1
            if Task.isCancelled { return fail(model, "aborted", cont, aborted: true) }
            do {
                let ex = try await transport(req)
                if ex.status == 401 || ex.status == 403 { return fail(model, "auth_failed", cont) }
                if ex.status != 200 {
                    if ProviderRetryPolicy.shouldRetry(status: ex.status), attempt < retry.maxTries {
                        await sleep(retry.delay(afterAttempt: attempt, retryAfter: ProviderRetryPolicy.retryAfter(ex.retryAfter))); continue
                    }
                    return fail(model, "HTTP \(ex.status)", cont)
                }
                var parser = DeepSeekStreamParser(model: model)
                var sawDone = false
                do {
                    for try await line in ex.lines {
                        if Task.isCancelled { return fail(model, "aborted", cont, aborted: true) }
                        switch SSE.parse(line: line) {
                        case .data(let p)?: for e in parser.feed(p) { cont.yield(e) }
                        case .done?: sawDone = true
                        case nil: break
                        }
                        if sawDone { break }
                    }
                } catch {
                    if Task.isCancelled { return fail(model, "aborted", cont, aborted: true) }
                    return fail(model, ProviderRetryPolicy.isOffline(error) ? "offline" : "network error", cont)     // mid-stream: no silent retry, the request may have run
                }
                for e in parser.end() { cont.yield(e) }
                return
            } catch {
                if Task.isCancelled || (error as? URLError)?.code == .cancelled { return fail(model, "aborted", cont, aborted: true) }
                if ProviderRetryPolicy.isOffline(error) {
                    if attempt < retry.maxTries { await sleep(retry.delay(afterAttempt: attempt, retryAfter: nil)); continue }
                    return fail(model, "offline", cont)
                }
                return fail(model, "network error", cont)
            }
        }
    }
}
