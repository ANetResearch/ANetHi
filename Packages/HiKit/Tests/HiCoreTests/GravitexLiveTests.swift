import Foundation
import Testing
@testable import HiCore

/// Opt-in only: `HI_LIVE_GRAVITEX=1` with `GRAVITEX_API_KEY` / `GRAVITEX_URL` (and optionally `GRAVITEX_IMAGE_MODEL`) in the environment.
/// One image. Prints duration and output bytes only (never the key, never a header). Writes the 512 px output as PNG to
/// `artifacts/cards/live-<date>.png` (gitignored) for `scripts/check-red.py`.
@Suite struct GravitexLiveTests {
    static var enabled: Bool { ProcessInfo.processInfo.environment["HI_LIVE_GRAVITEX"] == "1" }

    @Test(.enabled(if: GravitexLiveTests.enabled), .timeLimit(.minutes(4)))
    func oneLiveImage() async throws {
        let env = ProcessInfo.processInfo.environment
        let key = try #require(env["GRAVITEX_API_KEY"].flatMap { $0.isEmpty ? nil : $0 })
        let client = try #require(GravitexClient(baseURL: env["GRAVITEX_URL"] ?? "", model: env["GRAVITEX_IMAGE_MODEL"]))
        var req = client.request(key: key)
        req.httpBody = client.body(scene: "a paper boat on a still puddle", palette: .harbor)
        req.timeoutInterval = 200
        let start = Date()
        let (data, resp) = try await URLSession.shared.data(for: req)
        let status = (resp as? HTTPURLResponse)?.statusCode ?? 0
        var png: Data
        switch GravitexClient.parse(status: status, body: data) {
        case .image(let d): png = d
        case .url(let u):
            let (d, _) = try await URLSession.shared.data(for: client.downloadRequest(u, key: key))
            png = d
        case .failure(let f, _):
            Issue.record("live call failed: \(f.rawValue) status \(status)"); return
        }
        let out = try CardImage.process(png)
        let secs = Date().timeIntervalSince(start)
        print("GRAVITEX live: \(Int(secs)) s, input \(png.count) bytes, output \(out.data.count) bytes \(out.fileExtension) \(out.pixelSide) px")
        #expect(out.pixelSide == 512)
        #expect(out.data.count <= 100_000)
        // PNG of the stored picture for check-red.py.
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../../../artifacts/cards").standardized
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let day = ISO8601DateFormatter.string(from: Date(), timeZone: .current, formatOptions: [.withFullDate])
        let pngOut = try CardImage.pngForCheck(out.data)
        try pngOut.write(to: root.appendingPathComponent("live-\(day).png"))
        try out.data.write(to: root.appendingPathComponent("live-\(day).\(out.fileExtension)"))
    }
}
