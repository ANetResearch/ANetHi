import HiCore
import SwiftUI

/// A square watercolor card picture (doc 31, 1.3). One component for Home and Moments; the title is drawn by the caller.
///
/// | State | Look |
/// |---|---|
/// | `ready` | the picture, aspect fill, hairline border; Dark Mode dims the picture only (`brightness -0.06`), never recolours it |
/// | `painting` | blank paper (`Color.sh.card`) + two soft washes in the palette (`ShPaintingWash`); an earlier picture (Paint again) shows under the wash at 40 % |
/// | `failed` | blank paper + hairline, nothing else (no wash, no icon, no red) |
///
/// No spinner, no progress, no countdown: the wash is the whole signal. Pictures load through `CardImageLoader`.
/// Reveal (14 Skeleton reveal, 400 ms) only when `reveals` is true, i.e. the caller saw this card painting while the app stayed active;
/// a picture that finished while the app was away is simply there (A8).
public struct ShPictureCard: View {
    let state: CardState
    let imageURL: URL?
    let palette: CardPalette
    let seed: String
    let side: CGFloat
    let radius: CGFloat
    let reveals: Bool
    let animates: Bool
    let washPause: Double?

    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduce
    @State private var image: CGImage?
    /// The URL `image` was decoded from.
    @State private var imageFrom: URL?
    /// 0...1 while a seen-happening reveal runs (picture opacity, blur 2 -> 0); 1 otherwise.
    @State private var revealT: Double = 1
    /// Keeps the wash on screen while it fades out under the reveal.
    @State private var fadingWash = false
    @State private var pendingReveal = false

    public init(state: CardState, imageURL: URL?, palette: CardPalette, seed: String, side: CGFloat, radius: CGFloat = ShRadius.xl,
                reveals: Bool = false, animates: Bool = true, washPause: Double? = nil) {
        self.state = state; self.imageURL = imageURL; self.palette = palette; self.seed = seed; self.side = side; self.radius = radius
        self.reveals = reveals; self.animates = animates; self.washPause = washPause
        let hit = imageURL.flatMap { CardImageLoader.shared.cached($0, side: side) }
        _image = State(initialValue: hit)
        _imageFrom = State(initialValue: hit == nil ? nil : imageURL)
    }

    public var body: some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        ZStack {
            Color.sh.card
            if let image, state != .failed {
                Image(decorative: image, scale: 1)
                    .resizable()
                    .interpolation(.high)
                    .scaledToFill()
                    .frame(width: side, height: side)
                    .clipped()
                    .brightness(scheme == .dark ? -0.06 : 0)
                    .opacity(state == .painting ? 0.4 : revealT)
                    .blur(radius: reduce ? 0 : (1 - revealT) * Motion.td.blur2)
            }
            if state == .painting || fadingWash {
                ShPaintingWash(palette: palette, seed: seed, animates: animates && state == .painting, pause: washPause)
                    .opacity(state == .painting ? 1 : 1 - revealT)
            }
        }
        .frame(width: side, height: side)
        .clipShape(shape)
        .overlay(shape.strokeBorder(Color.sh.border, lineWidth: 1))
        .task(id: imageURL) { await load() }
        .onChange(of: state) { old, new in
            if old == .painting { WashClock.forget(seed) }
            guard old == .painting, new == .ready, reveals else { return }
            pendingReveal = true
            fadingWash = true
            revealT = 0
            if imageFrom == imageURL, image != nil { runReveal() }
        }
    }

    private func load() async {
        guard let url = imageURL else { return }
        if imageFrom == url, image != nil { return }
        guard let img = await CardImageLoader.shared.image(url, side: side), !Task.isCancelled else { return }
        image = img
        imageFrom = url
        if pendingReveal { runReveal() }
    }

    /// 14 Skeleton reveal: picture opacity 0 -> 1 and blur 2 -> 0 over 400 ms while the wash fades out. Reduce Motion: 150 ms crossfade.
    private func runReveal() {
        pendingReveal = false
        let a = reduce ? Motion.td.easeInOut(Motion.td.quick) : Motion.td.easeInOut(Motion.td.slow)
        withAnimation(a) { revealT = 1 } completion: { fadingWash = false }
    }
}

/// Press feedback for a card (doc 31, 1.4 "Press"): scale 0.97, `Motion.td.smoothOut(Motion.td.fast)`; none with Reduce Motion.
public struct ShPictureCardPressStyle: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var reduce
    public init() {}
    public func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed && !reduce ? Motion.td.scale97 : 1)
            .animation(reduce ? nil : Motion.td.smoothOut(Motion.td.fast), value: configuration.isPressed)
            .contentShape(.rect)
    }
}
