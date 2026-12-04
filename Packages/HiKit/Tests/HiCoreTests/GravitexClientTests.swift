import Foundation
import Testing
import HiCore

@Suite struct GravitexClientTests {
    @Test func urlNormalisation() throws {
        for raw in ["https://h", "https://h/", "https://h/v1", "https://h/v1/", " https://h "] {
            let c = try #require(GravitexClient(baseURL: raw, model: nil))
            #expect(c.endpoint.absoluteString == "https://h/v1/images/generations", "\(raw)")
        }
        #expect(GravitexClient(baseURL: "https://h/api/v1", model: nil)?.endpoint.absoluteString == "https://h/api/v1/images/generations")
        #expect(GravitexClient(baseURL: "", model: nil) == nil)
        #expect(GravitexClient(baseURL: "$(GRAVITEX_URL)", model: nil) == nil)
        #expect(GravitexClient(baseURL: "ftp://h", model: nil) == nil)
    }

    @Test func headersAndBody() throws {
        let c = try #require(GravitexClient(baseURL: "https://h", model: nil))
        let key = "test-key-not-real"
        let r = c.request(key: key)
        #expect(r.httpMethod == "POST")
        #expect(r.value(forHTTPHeaderField: "Authorization") == "Bearer " + key)
        #expect(r.value(forHTTPHeaderField: "Content-Type") == "application/json")
        #expect(r.httpBody == nil, "the body goes up from a file")
        let body = try #require(try JSONSerialization.jsonObject(with: c.body(scene: "a paper boat on a still puddle", palette: .harbor)) as? [String: Any])
        #expect(Set(body.keys) == ["model", "prompt", "size", "n"])
        #expect(body["model"] as? String == "gpt-image-2.6-sunburst")
        #expect(body["size"] as? String == "1024x1024")
        #expect(body["n"] as? Int == 1)
        #expect(body["prompt"] as? String == CardStyle.prompt(scene: "a paper boat on a still puddle", palette: .harbor))
        #expect(body["response_format"] == nil)
        // The key is never in the body.
        #expect(!String(decoding: c.body(scene: "a paper boat on a still puddle", palette: .harbor), as: UTF8.self).contains(key))
        #expect(GravitexClient(baseURL: "https://h", model: "other-model")?.model == "other-model")
        #expect(GravitexClient(baseURL: "https://h", model: "$(GRAVITEX_IMAGE_MODEL)")?.model == GravitexClient.defaultModel)
    }

    @Test func bodyRebuiltFromRowIsIdentical() throws {
        let c = try #require(GravitexClient(baseURL: "https://h/v1", model: nil))
        let row = CardVault.Row(id: "card_x", itemID: "mem_x", title: "Early start", kind: .remind, palette: .dawn, scene: "an alarm clock on a sunny sill",
                                lang: "en", createdAt: Date())
        let original = c.body(scene: "an alarm clock on a sunny sill", palette: .dawn)
        #expect(c.body(scene: row.scene, palette: row.palette) == original)
        #expect(c.body(scene: row.scene, palette: row.palette) == c.body(scene: row.scene, palette: row.palette))
    }

    @Test func parseB64AndURL() {
        let png = Data([0x89, 0x50, 0x4E, 0x47, 1, 2, 3])
        let b64 = #"{"data":[{"b64_json":"\#(png.base64EncodedString())"}]}"#
        #expect(GravitexClient.parse(status: 200, body: Data(b64.utf8)) == .image(png))
        let url = #"{"data":[{"url":"https://cdn.example/x.png"}]}"#
        #expect(GravitexClient.parse(status: 200, body: Data(url.utf8)) == .url(URL(string: "https://cdn.example/x.png")!))
        #expect(GravitexClient.parse(status: 200, body: Data("{}".utf8)) == .failure(.decode, retryAfter: nil))
        #expect(GravitexClient.parse(status: 200, body: Data("not json".utf8)) == .failure(.decode, retryAfter: nil))
        #expect(GravitexClient.parse(status: 200, body: Data(#"{"data":[{"b64_json":"%%%"}]}"#.utf8)) == .failure(.decode, retryAfter: nil))
    }

    @Test func statusMapping() {
        #expect(GravitexClient.parse(status: 400, body: Data()) == .failure(.refused, retryAfter: nil))
        #expect(GravitexClient.parse(status: 401, body: Data()) == .failure(.key, retryAfter: nil))
        #expect(GravitexClient.parse(status: 403, body: Data()) == .failure(.key, retryAfter: nil))
        #expect(GravitexClient.parse(status: 429, headers: ["Retry-After": "120"], body: Data()) == .failure(.rateLimited, retryAfter: 120))
        #expect(GravitexClient.parse(status: 429, headers: ["retry-after": "5"], body: Data()) == .failure(.rateLimited, retryAfter: 30))
        #expect(GravitexClient.parse(status: 429, body: Data()) == .failure(.rateLimited, retryAfter: 30))
        #expect(GravitexClient.parse(status: 500, body: Data()) == .failure(.server, retryAfter: nil))
        #expect(GravitexClient.parse(status: 503, body: Data()) == .failure(.server, retryAfter: nil))
        #expect(GravitexClient.failure(for: URLError(.timedOut)) == .timeout)
        #expect(GravitexClient.failure(for: URLError(.notConnectedToInternet)) == .offline)
        #expect(GravitexClient.failure(for: URLError(.networkConnectionLost)) == .offline)
        #expect(GravitexClient.failure(for: URLError(.cancelled)) == .cancelled)
    }

    @Test func retryAfterHTTPDate() {
        let now = Date(timeIntervalSince1970: 1_796_000_000)
        let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX"); f.timeZone = TimeZone(identifier: "GMT"); f.dateFormat = "EEE, dd MMM yyyy HH:mm:ss zzz"
        let later = f.string(from: now.addingTimeInterval(300))
        #expect(abs(GravitexClient.retryAfter(["Retry-After": later], now: now) - 300) < 1)
    }

    @Test func retryDelays() {
        #expect(GravitexClient.nextDelay(after: .timeout, retriesDone: 0) == 20)
        #expect(GravitexClient.nextDelay(after: .server, retriesDone: 1) == 90)
        #expect(GravitexClient.nextDelay(after: .offline, retriesDone: 2) == nil, "at most 2 retries")
        #expect(GravitexClient.nextDelay(after: .rateLimited, retriesDone: 0, retryAfter: 120) == 120)
        #expect(GravitexClient.nextDelay(after: .rateLimited, retriesDone: 1, retryAfter: 5) == 30)
        for f in [CardFailure.refused, .key, .decode, .cancelled] { #expect(GravitexClient.nextDelay(after: f, retriesDone: 0) == nil, "\(f)") }
    }

    @Test func downloadAuthorizationOnlyForTheServiceHost() throws {
        let c = try #require(GravitexClient(baseURL: "https://h.example", model: nil))
        #expect(c.downloadRequest(URL(string: "https://h.example/files/x.png")!, key: "k").value(forHTTPHeaderField: "Authorization") == "Bearer k")
        #expect(c.downloadRequest(URL(string: "https://cdn.other/x.png")!, key: "k").value(forHTTPHeaderField: "Authorization") == nil)
    }
}
