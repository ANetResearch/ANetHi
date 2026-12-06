import SwiftUI

/// 章（§2.4）。默认态不留章：`saved` 是瞬态（`fadeAfter` 1.2s 后淡出），常驻的章只表示非默认状态。
public enum HiStampKind: Sendable, Equatable {
    case saved, done, waiting, allowed, denied, queued, draft, running, live, retry, notSaved, failed, expired, dup, local
    case custom(String)

    public var label: String {
        switch self {
        case .saved: hiL("SAVED")
        case .done: hiL("DONE")
        case .waiting: hiL("WAITING")
        case .allowed: hiL("ALLOWED")
        case .denied: hiL("DENIED")
        case .queued: hiL("QUEUED")
        case .draft: hiL("DRAFT")
        case .running: hiL("RUNNING")
        case .live: hiL("LIVE")
        case .retry: hiL("RETRY")
        case .notSaved: hiL("NOT SAVED")
        case .failed: hiL("FAILED")
        case .expired: hiL("EXPIRED")
        case .dup: hiL("DUP")
        case .local: hiL("LOCAL")
        case .custom(let s): s
        }
    }

    /// VoiceOver 读法（章读作文字；LIVE 读「正在录音」）。
    public var spoken: String {
        switch self {
        case .live: hiL("Recording")
        case .saved: hiL("Item saved")
        default: label
        }
    }

    /// 反相章：`WAITING` 是全流唯一实心块。
    var inverted: Bool { self == .waiting }
    /// 两档颜色之「次要」档。
    var secondary: Bool {
        switch self {
        case .saved, .dup, .local, .expired, .denied, .draft: true
        default: false
        }
    }
}

public struct HiStamp: View {
    @Environment(\.accessibilityReduceMotion) private var reduce
    @Environment(\.dynamicTypeSize) private var dts
    @Environment(\.colorSchemeContrast) private var contrast
    let kind: HiStampKind
    let fadeAfter: Double?
    @State private var landed: Bool
    @State private var faded = false

    /// - Parameters:
    ///   - animate: 落下动画（scale 1.15→1 + 淡入，120ms；减弱动效仅淡入）。
    ///   - fadeAfter: 落下后多少秒淡出为 0（`SAVED` 用 1.2）；nil = 常驻。
    public init(_ kind: HiStampKind, animate: Bool = true, fadeAfter: Double? = nil) {
        self.kind = kind
        self.fadeAfter = fadeAfter
        _landed = State(initialValue: !animate)
    }

    private var ink: Color { kind.secondary ? HiNote.inactiveStamp : Color.sh.foreground }

    public var body: some View {
        Group {
            if dts.isAccessibilitySize {
                // AX：去掉描边框，变为前置文字 `[待批]`。
                HStack(spacing: 4) {
                    if kind == .live { PulseDot(size: 8) }
                    Text(verbatim: "[\(kind.label)]").hiType(.caption, strong: true, script: .of(kind.label)).foregroundStyle(ink)
                }
            } else {
                HStack(spacing: 4) {
                    if kind == .live { PulseDot(size: 6) }
                    Text(verbatim: kind.label).hiType(.caption, strong: true, script: .of(kind.label))
                        .foregroundStyle(kind.inverted ? Color.sh.background : ink)
                }
                .padding(.horizontal, 5).padding(.vertical, 2)
                .background { if kind.inverted { Rectangle().fill(Color.sh.foreground) } }
                .overlay {
                    if !kind.inverted {
                        Rectangle().strokeBorder(ink, lineWidth: contrast == .increased ? 1.5 : 1)
                    }
                }
            }
        }
        .lineLimit(1)
        .fixedSize()
        .opacity(landed && !faded ? 1 : 0)
        .scaleEffect(landed || reduce ? 1 : 1.15)
        .onAppear {
            if !landed { withAnimation(reduce ? Motion.td.smoothOut(Motion.td.micro) : Motion.td.smoothOut(Motion.td.quick)) { landed = true } }
        }
        .task(id: fadeAfter) {
            guard let fadeAfter else { return }
            try? await Task.sleep(for: .seconds(fadeAfter))
            if !Task.isCancelled { withAnimation(Motion.td.smoothOut(Motion.td.fast)) { faded = true } }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(kind.spoken)
    }
}
