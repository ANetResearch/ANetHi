import AVFoundation
import AVKit
import HiCore
import HiDesign
import ImageIO
import SwiftUI
import UIKit

// Mixed media in rendered Markdown (doc ux-v4/36 "markdown" 2 and 4): images, videos and link cards.
//
// Privacy (standing rule: memory stays local, nothing private goes to an outside service):
// - Remote media load only for model / agent output (`MarkdownOrigin.agent`), only over https, through one ephemeral URLSession: no
//   cookies (none sent, none stored), no URL cache, no shared credential store, no Referer, https-only redirects, a size cap.
// - Text the owner wrote (`.owner`) never fetches anything: its images show their alt text, its links stay links.
// - Local media come only from the vault's files area (relative paths, `vault:` URLs) or a `data:` image; nothing else on disk.
// - Videos: a local file shows a poster made on the device; a remote video shows its `poster` image (fetched like any image) or a quiet
//   tile, and nothing of the video is fetched until the owner taps play (AVPlayer, no cookies, full screen).
// - Link cards never fetch the page: the title is what the text gave (`[title](url)`), else the domain.

/// Who wrote the text being rendered.
nonisolated enum MarkdownOrigin: Sendable { case agent, owner }

nonisolated struct MarkdownMediaContext: Sendable {
    var origin: MarkdownOrigin = .agent
    /// The vault's files area: where relative media paths resolve. nil = no local media.
    var filesRoot: URL?
}

extension EnvironmentValues {
    @Entry var markdownMedia = MarkdownMediaContext()
}

/// What a media URL may load.
nonisolated enum MediaSource: Equatable, Sendable {
    case local(URL)
    case remote(URL)
    case data(Data)
    case blocked

    static func resolve(_ url: URL?, _ ctx: MarkdownMediaContext) -> MediaSource {
        guard let url else { return .blocked }
        switch url.scheme?.lowercased() {
        case "https":
            return ctx.origin == .agent ? .remote(url) : .blocked
        case "data":
            guard ctx.origin == .agent, let d = Self.decodeData(url.absoluteString) else { return .blocked }
            return .data(d)
        case "vault":
            return local(String(url.absoluteString.dropFirst("vault:".count)).droppingPrefix("//"), ctx)
        case "file":
            return local(url.path, ctx, absolute: true)
        case nil:
            return local(url.relativeString, ctx)
        default:
            return .blocked        // http, ftp, app schemes, javascript: never
        }
    }

    private static func local(_ path: String, _ ctx: MarkdownMediaContext, absolute: Bool = false) -> MediaSource {
        guard let root = ctx.filesRoot?.standardizedFileURL else { return .blocked }
        var rel = path.removingPercentEncoding ?? path
        if !absolute { while rel.hasPrefix("/") { rel.removeFirst() }; if rel.hasPrefix("files/") { rel.removeFirst(6) } }
        let u = (absolute ? URL(fileURLWithPath: rel) : root.appendingPathComponent(rel)).standardizedFileURL.resolvingSymlinksInPath()
        let base = root.resolvingSymlinksInPath().path
        guard u.path.hasPrefix(base.hasSuffix("/") ? base : base + "/"), FileManager.default.fileExists(atPath: u.path) else { return .blocked }
        return .local(u)
    }

    /// `data:image/png;base64,…` (images only, at most 4 MB).
    private static func decodeData(_ s: String) -> Data? {
        guard s.hasPrefix("data:image/"), let comma = s.firstIndex(of: ","), s[..<comma].hasSuffix(";base64"), s.count < 6_000_000 else { return nil }
        return Data(base64Encoded: String(s[s.index(after: comma)...]), options: .ignoreUnknownCharacters)
    }
}

// MARK: - Loading

/// Loads and decodes media images off the main actor, downsampled to the screen, cached by URL in memory only.
nonisolated final class MediaLoader: @unchecked Sendable {
    static let shared = MediaLoader()
    static let maxBytes = 15 << 20

    private let cache = NSCache<NSString, UIImage>()
    private let session = URLSession(configuration: MediaLoader.configuration(), delegate: HTTPSOnlyRedirects(), delegateQueue: nil)

    /// Ephemeral, cookie-less, cache-less, no shared credentials, no identifying headers (tested in `MarkdownRendererTests`).
    static func configuration() -> URLSessionConfiguration {
        let c = URLSessionConfiguration.ephemeral
        c.httpCookieAcceptPolicy = .never
        c.httpShouldSetCookies = false
        c.httpCookieStorage = nil
        c.urlCredentialStorage = nil
        c.urlCache = nil
        c.requestCachePolicy = .reloadIgnoringLocalCacheData
        c.timeoutIntervalForRequest = 20
        c.timeoutIntervalForResource = 60
        c.httpMaximumConnectionsPerHost = 4
        c.httpAdditionalHeaders = ["Accept": "image/*"]       // no Referer, no cookies, no identifying headers
        return c
    }

    private init() { cache.totalCostLimit = 64 << 20 }

    func cached(_ source: MediaSource) -> UIImage? { key(source).flatMap { cache.object(forKey: $0) } }

    func image(_ source: MediaSource, maxPixel: CGFloat) async -> UIImage? {
        if let k = key(source), let hit = cache.object(forKey: k) { return hit }
        let data: Data?
        switch source {
        case .local(let u): data = try? Data(contentsOf: u, options: .mappedIfSafe)
        case .data(let d): data = d
        case .remote(let u): data = await fetch(u)
        case .blocked: data = nil
        }
        guard let data, let img = Self.decode(data, maxPixel: maxPixel) else { return nil }
        if let k = key(source) { cache.setObject(img, forKey: k, cost: Int(img.size.width * img.size.height * img.scale * img.scale * 4)) }
        return img
    }

    private func fetch(_ u: URL) async -> Data? {
        var req = URLRequest(url: u)
        req.httpShouldHandleCookies = false
        guard let r = try? await session.data(for: req), let http = r.1 as? HTTPURLResponse, (200..<300).contains(http.statusCode),
              r.0.count <= Self.maxBytes else { return nil }
        let data = r.0
        if let type = http.value(forHTTPHeaderField: "Content-Type")?.lowercased(), !type.hasPrefix("image/"), !type.hasPrefix("application/octet-stream") { return nil }
        return data
    }

    private func key(_ s: MediaSource) -> NSString? {
        switch s {
        case .local(let u), .remote(let u): u.absoluteString as NSString
        case .data(let d): "data:\(d.count):\(d.prefix(64).base64EncodedString())" as NSString
        case .blocked: nil
        }
    }

    static func decode(_ data: Data, maxPixel: CGFloat) -> UIImage? {
        guard let src = CGImageSourceCreateWithData(data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary) else { return nil }
        let opts: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true,
                                     kCGImageSourceShouldCacheImmediately: true, kCGImageSourceThumbnailMaxPixelSize: max(64, maxPixel)]
        guard let cg = CGImageSourceCreateThumbnailAtIndex(src, 0, opts as CFDictionary) else { return nil }
        return UIImage(cgImage: cg)
    }

    /// A poster frame of a local video, made on the device.
    func poster(video u: URL, maxPixel: CGFloat) async -> UIImage? {
        let k = ("poster:" + u.absoluteString) as NSString
        if let hit = cache.object(forKey: k) { return hit }
        let gen = AVAssetImageGenerator(asset: AVURLAsset(url: u))
        gen.appliesPreferredTrackTransform = true
        gen.maximumSize = CGSize(width: maxPixel, height: maxPixel)
        guard let r = try? await gen.image(at: CMTime(seconds: 0.5, preferredTimescale: 600)) else { return nil }
        let img = UIImage(cgImage: r.image)
        cache.setObject(img, forKey: k)
        return img
    }
}

// MARK: - Image

/// An image in the text: a calm placeholder while it loads (lazily, when it comes on screen), then the image at its own aspect ratio,
/// rounded like the other blocks; tap to view full screen with zoom. Its alt text is the caption and the VoiceOver label.
struct MDImageView: View {
    let media: MDMedia
    @Environment(\.markdownMedia) private var ctx
    @Environment(\.displayScale) private var scale
    @State private var image: UIImage?
    @State private var failed = false

    private var caption: String? { [media.title ?? "", media.alt].first { !$0.isEmpty } }

    var body: some View {
        let source = MediaSource.resolve(media.url, ctx)
        VStack(alignment: .leading, spacing: MarkdownStyle.mediaGap) {
            Group {
                if let image {
                    Button { MediaViewer.presentImage(image, label: caption) } label: {
                        Image(uiImage: image)
                            .resizable()
                            .aspectRatio(image.size, contentMode: .fit)
                            .frame(maxWidth: min(image.size.width, 2000), alignment: .leading)
                            .clipShape(.rect(cornerRadius: ShRadius.md))
                            .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(.isImage)
                    .accessibilityIdentifier("md.image")
                } else {
                    MDMediaTile(icon: .image, label: failed || source == .blocked ? (caption ?? media.url?.host() ?? "") : nil)
                        .accessibilityIdentifier("md.image.placeholder")
                }
            }
            .accessibilityLabel(caption ?? V4.docs("a11y.image"))
            if let caption, image != nil { MDCaption(text: caption) }
        }
        .task(id: media.url) {
            if let hit = MediaLoader.shared.cached(source) { image = hit; return }
            guard source != .blocked else { failed = true; return }
            let img = await MediaLoader.shared.image(source, maxPixel: 1600 * min(scale, 2) / 2)
            if let img { withAnimation(Motion.td.smoothOut(Motion.td.fast)) { image = img } } else { failed = true }
        }
    }
}

/// The placeholder for an image or a video: a muted tile at 16:9 with one quiet icon, and the alt text or domain when it cannot load.
struct MDMediaTile: View {
    let icon: LucideIcon
    var label: String?
    var body: some View {
        Color.sh.muted
            .aspectRatio(16 / 9, contentMode: .fit)
            .frame(maxWidth: .infinity)
            .clipShape(.rect(cornerRadius: ShRadius.md))
            .overlay {
                VStack(spacing: 8) {
                    Icon(icon, size: 20).foregroundStyle(Color.sh.mutedForeground)
                    if let label, !label.isEmpty {
                        Text(verbatim: label).font(MarkdownStyle.style(.caption).font).foregroundStyle(Color.sh.mutedForeground)
                            .lineLimit(2).multilineTextAlignment(.center).padding(.horizontal, 16)
                    }
                }
            }
    }
}

struct MDCaption: View {
    let text: String
    var body: some View {
        let st = MarkdownStyle.style(.caption)
        Text(verbatim: text).font(st.font).lineSpacing(st.lineSpacing).foregroundStyle(st.ink)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .textSelection(.enabled)
    }
}

// MARK: - Video

/// A video in the text: its poster (a frame of a local file, or the `poster` image of a remote one) with a play button; tap to play full
/// screen. A remote video is not touched until then.
struct MDVideoView: View {
    let media: MDMedia
    @Environment(\.markdownMedia) private var ctx
    @State private var poster: UIImage?

    private var caption: String? { [media.title ?? "", media.alt].first { !$0.isEmpty } }

    var body: some View {
        let source = MediaSource.resolve(media.url, ctx)
        let playable = source != .blocked
        VStack(alignment: .leading, spacing: MarkdownStyle.mediaGap) {
            Button { if case .local(let u) = source { MediaViewer.playVideo(u) } else if case .remote(let u) = source { MediaViewer.playVideo(u) } } label: {
                ZStack {
                    if let poster {
                        Image(uiImage: poster).resizable().aspectRatio(poster.size, contentMode: .fit)
                            .clipShape(.rect(cornerRadius: ShRadius.md))
                    } else {
                        MDMediaTile(icon: .video, label: playable ? nil : (caption ?? media.url?.host() ?? ""))
                    }
                    if playable {
                        // The look of a secondary icon button; the whole poster is the control.
                        ShButton(icon: .play, variant: .secondary, size: .iconLg, shape: .pill) {}
                            .allowsHitTesting(false)
                            .accessibilityHidden(true)
                    }
                }
                .frame(maxWidth: .infinity)
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .disabled(!playable)
            .accessibilityLabel(V4.docs("a11y.video") + (caption.map { ", " + $0 } ?? ""))
            .accessibilityHint(playable ? V4.docs("a11y.video.play") : "")
            .accessibilityIdentifier("md.video")
            if let caption { MDCaption(text: caption) }
        }
        .task(id: media.url) {
            switch source {
            case .local(let u): poster = await MediaLoader.shared.poster(video: u, maxPixel: 1200)
            case .remote:
                let p = MediaSource.resolve(media.poster, ctx)
                if p != .blocked { poster = await MediaLoader.shared.image(p, maxPixel: 1200) }
            default: break
            }
        }
    }
}

// MARK: - Link card

/// A bare URL on its own line: a quiet bordered row with the title (or the domain) and the address. Tap opens the Safari view.
struct MDLinkCardView: View {
    let card: MDLinkCard

    private var domain: String {
        let h = card.url.host() ?? card.url.absoluteString
        return h.hasPrefix("www.") ? String(h.dropFirst(4)) : h
    }
    private var address: String {
        let path = card.url.path().trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        return path.isEmpty ? domain : domain + "/" + path
    }

    var body: some View {
        let title = MarkdownStyle.style(.cardTitle), cap = MarkdownStyle.style(.caption)
        ShItem(variant: .outline, size: .sm, action: { DocumentActions.open(card.url) }) {
            ShItemMedia(.icon(.link))
            ShItemContent {
                Text(verbatim: card.title ?? domain).font(title.font).foregroundStyle(title.ink).lineLimit(2)
                Text(verbatim: card.title == nil && address == domain ? card.url.absoluteString : address)
                    .font(cap.font).foregroundStyle(cap.ink).lineLimit(1).truncationMode(.middle)
            }
            ShItemActions { Icon(.arrowUpRight, size: 16).foregroundStyle(Color.sh.mutedForeground) }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(V4.docs("a11y.link", card.title ?? domain))
        .accessibilityAddTraits(.isLink)
        .accessibilityIdentifier("md.linkcard")
    }
}

// MARK: - Full screen

@MainActor
enum MediaViewer {
    static func presentImage(_ image: UIImage, label: String?) {
        guard let top = DocumentActions.topViewController() else { return }
        let vc = ImageZoomController(image: image, label: label)
        vc.modalPresentationStyle = .overFullScreen
        vc.modalTransitionStyle = .crossDissolve
        top.present(vc, animated: true)
    }

    /// Full-screen AVPlayer. Remote: streamed by AVFoundation with no cookies; only ever started by the owner's tap.
    static func playVideo(_ url: URL) {
        guard let top = DocumentActions.topViewController() else { return }
        let asset = url.isFileURL ? AVURLAsset(url: url) : AVURLAsset(url: url, options: [AVURLAssetHTTPCookiesKey: [HTTPCookie]()])
        let player = AVPlayer(playerItem: AVPlayerItem(asset: asset))
        let vc = AVPlayerViewController()
        vc.player = player
        vc.allowsPictureInPicturePlayback = false
        vc.modalPresentationStyle = .fullScreen
        vc.view.accessibilityIdentifier = "media.player"
        top.present(vc, animated: true) { player.play() }
    }
}

/// An image full screen: pinch and double-tap zoom, drag down or Close to dismiss. Background follows the app (light / dark).
final class ImageZoomController: UIViewController, UIScrollViewDelegate {
    private let image: UIImage
    private let label: String?
    private let scroll = UIScrollView()
    private let imageView = UIImageView()

    init(image: UIImage, label: String?) {
        self.image = image; self.label = label
        super.init(nibName: nil, bundle: nil)
    }
    required init?(coder: NSCoder) { fatalError() }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .systemBackground
        view.accessibilityIdentifier = "media.viewer"
        scroll.delegate = self
        scroll.minimumZoomScale = 1
        scroll.maximumZoomScale = 5
        scroll.showsVerticalScrollIndicator = false
        scroll.showsHorizontalScrollIndicator = false
        scroll.contentInsetAdjustmentBehavior = .never
        scroll.frame = view.bounds
        scroll.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        view.addSubview(scroll)
        imageView.image = image
        imageView.contentMode = .scaleAspectFit
        imageView.isAccessibilityElement = true
        imageView.accessibilityLabel = label
        imageView.accessibilityTraits = .image
        scroll.addSubview(imageView)

        let close = UIHostingController(rootView: ShButton(icon: .x, variant: .ghost, size: .icon) { [weak self] in self?.dismiss(animated: true) }
            .accessibilityLabel(V4.docs("close")).accessibilityIdentifier("media.close"))
        close.view.backgroundColor = .clear
        addChild(close)
        view.addSubview(close.view)
        close.view.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            close.view.leadingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.leadingAnchor, constant: 8),
            close.view.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor, constant: 8),
        ])
        close.didMove(toParent: self)

        let dbl = UITapGestureRecognizer(target: self, action: #selector(doubleTap(_:)))
        dbl.numberOfTapsRequired = 2
        scroll.addGestureRecognizer(dbl)
        let pan = UIPanGestureRecognizer(target: self, action: #selector(pan(_:)))
        pan.delegate = nil
        view.addGestureRecognizer(pan)
    }

    override func accessibilityPerformEscape() -> Bool { dismiss(animated: true); return true }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        guard scroll.zoomScale == 1 else { return }
        imageView.frame = scroll.bounds
        scroll.contentSize = scroll.bounds.size
    }

    func viewForZooming(in scrollView: UIScrollView) -> UIView? { imageView }

    @objc private func doubleTap(_ g: UITapGestureRecognizer) {
        if scroll.zoomScale > 1 { scroll.setZoomScale(1, animated: true); return }
        let p = g.location(in: imageView)
        let w = scroll.bounds.width / 2.5, h = scroll.bounds.height / 2.5
        scroll.zoom(to: CGRect(x: p.x - w / 2, y: p.y - h / 2, width: w, height: h), animated: true)
    }

    @objc private func pan(_ g: UIPanGestureRecognizer) {
        guard scroll.zoomScale == 1 else { return }
        let dy = max(0, g.translation(in: view).y)
        switch g.state {
        case .changed:
            scroll.transform = CGAffineTransform(translationX: 0, y: dy)
        case .ended, .cancelled:
            if dy > 120 || g.velocity(in: view).y > 900 { dismiss(animated: true) }
            else { UIView.animate(withDuration: 0.25) { self.scroll.transform = .identity } }
        default: break
        }
    }
}

/// Redirects stay on https and carry no Referer or Cookie.
nonisolated final class HTTPSOnlyRedirects: NSObject, URLSessionTaskDelegate, Sendable {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping @Sendable (URLRequest?) -> Void) {
        guard request.url?.scheme?.lowercased() == "https" else { completionHandler(nil); return }
        var r = request
        r.setValue(nil, forHTTPHeaderField: "Referer")
        r.setValue(nil, forHTTPHeaderField: "Cookie")
        completionHandler(r)
    }
}

private extension String {
    nonisolated func droppingPrefix(_ p: String) -> String { hasPrefix(p) ? String(dropFirst(p.count)) : self }
}
