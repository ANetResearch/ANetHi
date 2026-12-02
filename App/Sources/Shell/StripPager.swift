import HiCore
import HiDesign
import SwiftUI
import UIKit

/// 调试 / 截图：把抽屉冻结在某个偏移（`ShellState.peelOffset`）。
private struct StripPeelKey: EnvironmentKey { static let defaultValue: CGFloat? = nil }
extension EnvironmentValues {
    var stripPeel: CGFloat? {
        get { self[StripPeelKey.self] }
        set { self[StripPeelKey.self] = newValue }
    }
}

/// 抽屉的横向翻页：便笺（整屏）+ 抽屉（160 pt，从右缘滑入盖在便笺上）。`isOpen` 双向绑定；`isLocked` 为真（录音期间）时不响应手势。
///
/// **手势实现 = UIKit 平移（规格 §6.1 / §13.7 的回退方案），不是嵌套的原生 ScrollView 分页。**
/// 理由：(1) 起手规则 `|dx| > 8 且 |dx| > 1.4 |dy|`、64 pt / 112 pt 预测提交、0.35 橡皮筋都是确定数字，原生分页只能「近似」；
/// (2) 内层竖向 `ScrollView` + 外层横向 `ScrollView` 的仲裁无法在模拟器里用脚本拖拽验证（G1 需要真机），
/// 而 UIKit 手势的起手条件是我们自己的代码，行为可预测；(3) 录音时要整体禁用，原生分页需要 `scrollDisabled` 的状态往返。
/// 平移识别器装在 `UIWindow` 上，与内层竖向滚动、`UITextField`、上下文菜单同时存在：只有在水平占优时才开始，开始后取消子视图触摸。
/// 数字全部来自 `StripTargets`（HiCore，有单测）。
struct StripPager<Note: View, Strip: View>: View {
    @Binding var isOpen: Bool
    var isLocked: Bool
    let note: Note
    let strip: Strip

    @State private var dragOffset: CGFloat?
    @Environment(\.dynamicTypeSize) private var dts
    @Environment(\.conversationReduceMotion) private var reduce
    @Environment(\.stripPeel) private var peel

    init(isOpen: Binding<Bool>, isLocked: Bool = false, @ViewBuilder note: () -> Note, @ViewBuilder strip: () -> Strip) {
        _isOpen = isOpen
        self.isLocked = isLocked
        self.note = note()
        self.strip = strip()
    }

    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width
            let stripW = dts.isAccessibilitySize ? (w * ConversationTokens.stripWidthAXFraction).rounded() : StripTargets.width
            let off = dragOffset ?? peel ?? (isOpen ? stripW : 0)
            let progress = min(1, max(0, off / stripW))
            ZStack(alignment: .topLeading) {
                note
                    .frame(width: w, height: geo.size.height)
                    // 打开时便笺停在原位、变暗到 0.40（只露出左边 w - stripW），不可交互
                    .opacity(1 - (1 - ConversationTokens.Ink.dimmedPage) * progress)
                    .allowsHitTesting(off < 0.5)
                    .accessibilityHidden(off > 0.5)
                if off > 0.5 {
                    Color.clear
                        .contentShape(Rectangle())
                        .frame(width: max(0, w - stripW), height: geo.size.height)
                        .onTapGesture { setOpen(false) }
                        .accessibilityHidden(true)
                }
                strip
                    .frame(width: stripW, height: geo.size.height)
                    .offset(x: w - off)
                    .allowsHitTesting(off > 0.5)
                    .accessibilityHidden(off < 0.5)
            }
            .frame(width: w, height: geo.size.height, alignment: .topLeading)
            .background(PagerPanInstaller(
                isEnabled: !isLocked,
                isOpen: isOpen,
                stripWidth: stripW,
                onChange: { tx in
                    let o = StripTargets.offset(startOpen: isOpen, translationX: tx, width: stripW)
                    if let last = dragOffset, StripTargets.crossedThreshold(from: (isOpen ? stripW - last : last), to: (isOpen ? stripW - o : o)) {
                        ConversationHaptics.light()
                    }
                    dragOffset = o
                },
                onEnd: { tx, vx in
                    let open = StripTargets.resolve(startOpen: isOpen, translationX: tx, velocityX: vx)
                    settle(open)
                },
                onCancel: { settle(isOpen) }))
        }
        .onChange(of: isLocked) { _, locked in if locked { settle(isOpen) } }
        .onChange(of: isOpen) { _, open in if open { resignKeyboard() } }
    }

    private func setOpen(_ open: Bool) {
        withAnimation(reduce ? Motion.smoothOut(Motion.fast) : Motion.smooth) { isOpen = open; dragOffset = nil }
        if open { ConversationHaptics.soft() }
    }

    private func settle(_ open: Bool) {
        let changed = open != isOpen
        withAnimation(reduce ? Motion.smoothOut(Motion.fast) : Motion.smooth) { isOpen = open; dragOffset = nil }
        if changed && open { ConversationHaptics.soft() }
    }

    private func resignKeyboard() {
        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
    }
}

// MARK: - UIKit 平移（装在 UIWindow 上）

private struct PagerPanInstaller: UIViewRepresentable {
    var isEnabled: Bool
    var isOpen: Bool
    var stripWidth: CGFloat
    var onChange: (CGFloat) -> Void
    var onEnd: (CGFloat, CGFloat) -> Void
    var onCancel: () -> Void

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> AnchorView {
        let v = AnchorView()
        v.isUserInteractionEnabled = false
        v.coordinator = context.coordinator
        return v
    }

    func updateUIView(_ uiView: AnchorView, context: Context) {
        let c = context.coordinator
        c.isEnabled = isEnabled
        c.isOpen = isOpen
        c.onChange = onChange; c.onEnd = onEnd; c.onCancel = onCancel
        if !isEnabled, c.pan.isEnabled { c.pan.isEnabled = false }       // 取消正在进行的拖拽
        else if isEnabled, !c.pan.isEnabled { c.pan.isEnabled = true }
    }

    static func dismantleUIView(_ uiView: AnchorView, coordinator: Coordinator) {
        coordinator.pan.view?.removeGestureRecognizer(coordinator.pan)
    }

    /// 进入窗口时把识别器装到 `UIWindow` 上。
    final class AnchorView: UIView {
        var coordinator: Coordinator?
        override func didMoveToWindow() {
            super.didMoveToWindow()
            guard let c = coordinator else { return }
            c.pan.view?.removeGestureRecognizer(c.pan)
            window?.addGestureRecognizer(c.pan)
        }
    }

    @MainActor
    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        let pan = UIPanGestureRecognizer()
        var isEnabled = true
        var isOpen = false
        var onChange: (CGFloat) -> Void = { _ in }
        var onEnd: (CGFloat, CGFloat) -> Void = { _, _ in }
        var onCancel: () -> Void = {}

        override init() {
            super.init()
            pan.maximumNumberOfTouches = 1
            pan.delegate = self
            pan.cancelsTouchesInView = true
            pan.delaysTouchesBegan = false
            pan.addTarget(self, action: #selector(handle(_:)))
        }

        func gestureRecognizerShouldBegin(_ g: UIGestureRecognizer) -> Bool {
            guard isEnabled, let p = g as? UIPanGestureRecognizer, let v = p.view else { return false }
            // sheet / 对话框在场时不翻页（§6.8）
            if let root = v.window?.rootViewController, Self.hasPresentation(root) { return false }
            let t = p.translation(in: v), vel = p.velocity(in: v)
            // 触点起在正在编辑的文字框里（移动光标 / 扩选 / 放大镜）：这是文字手势，不翻页。
            let start = CGPoint(x: p.location(in: v).x - t.x, y: p.location(in: v).y - t.y)
            if Self.touchIsInEditingText(at: start, in: v) { return false }
            // 起手：水平占优（位移够大时用位移，否则用速度）
            let horizontal = (abs(t.x) > 0.5 || abs(t.y) > 0.5)
                ? StripTargets.beginsHorizontally(dx: t.x, dy: t.y) || (abs(t.x) > 3 && abs(vel.x) > StripTargets.beginRatio * abs(vel.y) && abs(t.x) > 1.4 * abs(t.y))
                : abs(vel.x) > StripTargets.beginRatio * abs(vel.y)
            guard horizontal else { return false }
            // 关闭状态只响应左滑；打开状态两个方向都响应（右滑关闭，左滑橡皮筋）
            let dir = abs(t.x) > 0.5 ? t.x : vel.x
            if !isOpen && dir > 0 { return false }
            return true
        }

        /// 任一层（含子控制器）有 sheet / 弹层在场。
        static func hasPresentation(_ vc: UIViewController) -> Bool {
            if vc.presentedViewController != nil { return true }
            return vc.children.contains { hasPresentation($0) }
        }

        static func touchIsInEditingText(at point: CGPoint, in view: UIView) -> Bool {
            var cur: UIView? = view.hitTest(point, with: nil)
            while let c = cur {
                if (c is UITextView || c is UITextField), c.isFirstResponder { return true }
                cur = c.superview
            }
            return false
        }

        func gestureRecognizer(_ a: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith b: UIGestureRecognizer) -> Bool { true }

        @objc func handle(_ g: UIPanGestureRecognizer) {
            guard let v = g.view else { return }
            let t = g.translation(in: v).x
            switch g.state {
            case .changed: onChange(t)
            case .ended: onEnd(t, g.velocity(in: v).x)
            case .cancelled, .failed: onCancel()
            default: break
            }
        }
    }
}
