import SwiftUI

/// The tone of a dot (ia-spec 3.10). Red is not a status colour: states, counts and unread dots are neutral.
public enum ShDotTone: Sendable, Equatable {
    /// The strong neutral (`Color.sh.foreground`): unread, waiting and ready dots (rule U6 of ia-spec 4.3).
    case neutral
    /// The brand red: the recording dot only (with the logo, the only red of the app).
    case recording
}

/// A dot: unread, waiting and ready dots (`.neutral`, the default), and the recording dot (`.recording`, the only red component besides
/// the logo; spec 2.6, A10, ia-spec 3.10). Callers add `.accessibilityLabel`. `pulsing`: Skeleton pulse 14 (1000 ms, lowest 0.5, looped
/// only while recording).
public struct ShDot: View {
    @Environment(\.accessibilityReduceMotion) private var reduce
    var size: CGFloat
    var pulsing: Bool
    var tone: ShDotTone
    @State private var dim = false
    @State private var popped = false
    public init(size: CGFloat = 8, pulsing: Bool = false, tone: ShDotTone = .neutral) { self.size = size; self.pulsing = pulsing; self.tone = tone }

    /// The fill of a tone.
    public static func fill(_ tone: ShDotTone) -> Color {
        switch tone {
        case .neutral: Color.sh.foreground
        case .recording: Color.sh.brand
        }
    }

    public var body: some View {
        Circle().fill(Self.fill(tone))
            .frame(width: size, height: size)
            .opacity(pulsing && dim && !reduce ? 0.5 : 1)
            .scaleEffect(popped || reduce ? 1 : 0.2)                       // Notification badge 03：pop-in
            .onAppear {
                withAnimation(reduce ? nil : Motion.td.bounce(Motion.td.verySlow)) { popped = true }
                if pulsing && !reduce { withAnimation(.easeInOut(duration: 1).repeatForever(autoreverses: true)) { dim = true } } // lint-ui:allow continuous loop
            }
    }
}
