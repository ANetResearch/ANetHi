import HiCore
import HiDesign
import OSLog
import SwiftUI
import UIKit

/// 菜单拖动：装在 `UIWindow` 上的 UIKit 平移识别器（规格 7.2，沿用 v3 `PagerPanInstaller` 的做法，方向取反）。
/// 不用 SwiftUI `DragGesture`：起手条件、排除区、禁用矩阵都需要确定的 UIKit 行为，而且要能取消子视图的触摸。
/// 所有数字都在 `MenuPanTargets`（HiCore，有单测）；这里只负责「读触点、读状态、调数字、写进度」。
struct MenuPanInstaller: UIViewRepresentable {
    let session: NoteSession
    /// 录音 / Show & Tell 期间为真；作为输入让 SwiftUI 在它变化时调用 `updateUIView`，好取消进行中的拖动。
    var locked = false

    func makeCoordinator() -> Coordinator { Coordinator(session: session) }

    func makeUIView(context: Context) -> AnchorView {
        let v = AnchorView()
        v.isUserInteractionEnabled = false
        v.coordinator = context.coordinator
        return v
    }

    func updateUIView(_ uiView: AnchorView, context: Context) {
        context.coordinator.session = session
        context.coordinator.syncEnabled()
    }

    static func dismantleUIView(_ uiView: AnchorView, coordinator: Coordinator) {
        coordinator.tearDown()
    }

    /// 进入窗口时把识别器装到 `UIWindow` 上。
    final class AnchorView: UIView {
        var coordinator: Coordinator?
        override func didMoveToWindow() {
            super.didMoveToWindow()
            guard let c = coordinator else { return }
            c.uninstall()
            window?.addGestureRecognizer(c.pan)
            c.syncEnabled()
        }
    }

    @MainActor
    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        var session: NoteSession
        let pan = UIPanGestureRecognizer()
        private var keyboardVisible = false
        private var observers: [NSObjectProtocol] = []
        // 一次拖动的状态
        private var openAtStart = false
        private var lastProgress: CGFloat = 0
        /// The drag has travelled `slop` in the menu's direction (`MenuPanTargets.commitment`): only then does it write progress, put
        /// the keyboard away and cancel the touch targets under the finger. Before that it is undecided and has no effect at all.
        private var committed = false
        private let tick = UISelectionFeedbackGenerator()

        init(session: NoteSession) {
            self.session = session
            super.init()
            pan.maximumNumberOfTouches = 1
            pan.delegate = self
            pan.cancelsTouchesInView = true
            pan.delaysTouchesBegan = false
            pan.addTarget(self, action: #selector(handle(_:)))
            let nc = NotificationCenter.default
            observers.append(nc.addObserver(forName: UIResponder.keyboardWillShowNotification, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.keyboardVisible = true }
            })
            observers.append(nc.addObserver(forName: UIResponder.keyboardWillHideNotification, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.keyboardVisible = false }
            })
        }

        func uninstall() { pan.view?.removeGestureRecognizer(pan) }

        /// 视图拆除时调用：移除键盘观察者。
        func tearDown() {
            uninstall()
            observers.forEach { NotificationCenter.default.removeObserver($0) }
            observers.removeAll()
        }

        /// 录音 / 按住批准开始时，正在进行的拖动被取消（`isEnabled = false` -> `.cancelled` -> 回到起点）。
        func syncEnabled() {
            let blocked = session.isPagerLocked && !session.menu.isOpen
            if blocked, pan.isEnabled { pan.isEnabled = false }
            else if !blocked, !pan.isEnabled { pan.isEnabled = true }
        }

        // MARK: 起手判断

        private func conditions(in window: UIWindow) -> MenuPanTargets.Conditions {
            MenuPanTargets.Conditions(
                composerFocused: session.isComposerFocused,
                keyboardVisible: keyboardVisible,
                textSelecting: Self.isSelectingText(in: window),
                composing: session.isComposing,
                recording: session.isPagerLocked,
                holdingApprove: session.menu.holdingApprove || session.stage.isHolding,
                overlayPresented: ShOverlayRegistry.shared.isAnyPresented || Self.hasPresentation(window.rootViewController))
        }

        /// 首页上可以右滑开菜单的区域：整个窗口（round 5, owner: "swipe right anywhere on Home"，含顶栏、Stage、卡片、Trace 行）；
        /// 录音与审批占用 Stage 时只剩边缘。输入区自己登记 `.menuPanExclusion()`（真实 frame，随多行 / 大字号变化），横向滚动的子视图由
        /// `startsInHorizontalScroller` 排除。
        private func stageZone(in w: UIWindow) -> CGRect? {
            switch session.stage.occupant {
            case .recording, .approval: return nil
            default: break
            }
            return w.bounds
        }

        func gestureRecognizerShouldBegin(_ g: UIGestureRecognizer) -> Bool {
            guard let p = g as? UIPanGestureRecognizer, let w = p.view as? UIWindow ?? p.view?.window else { return false }
            let menu = session.menu
            var t = p.translation(in: w)
            let vel = p.velocity(in: w)
            if abs(t.x) < 0.5 && abs(t.y) < 0.5 {
                // 还没位移：用速度方向估一个满足 slop 的位移
                guard abs(vel.x) > MenuPanTargets.angleRatio * abs(vel.y), vel.x != 0 else { return false }
                t = CGSize(width: vel.x > 0 ? MenuPanTargets.slop : -MenuPanTargets.slop, height: 0).asPoint
            }
            let loc = p.location(in: w)
            let start = CGPoint(x: loc.x - t.x, y: loc.y - t.y)
            if Self.touchIsInEditingText(at: start, in: w) { return false }
            let zone = stageZone(in: w)
            #if DEBUG
            defer {
                let c = conditions(in: w)
                MenuPanLog.log("shouldBegin start=\(Int(start.x)),\(Int(start.y)) t=\(Int(t.x)),\(Int(t.y)) open=\(menu.isOpen) cond=\(c) excl=\(MenuPanExclusions.shared.contains(start))")
            }
            #endif
            // A child that scrolls sideways (a wide table, a shelf that overflows) claims a sideways drag first; the edge still opens.
            let excluded = MenuPanExclusions.shared.contains(start) || (!menu.isOpen && Self.startsInHorizontalScroller(at: start, in: w))
            return MenuPanTargets.shouldBegin(
                startX: start.x, translation: CGSize(width: t.x, height: t.y), isOpen: menu.isOpen,
                onHome: menu.destination == .home, inStageZone: zone?.contains(start) ?? false,
                inExclusion: excluded, conditions: conditions(in: w))
        }

        func gestureRecognizer(_ a: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith b: UIGestureRecognizer) -> Bool { true }

        // MARK: 跟手 / 松手

        @objc func handle(_ g: UIPanGestureRecognizer) {
            guard let v = g.view else { return }
            let menu = session.menu
            switch g.state {
            case .began:
                #if DEBUG
                MenuPanLog.log("began open=\(menu.isOpen)")
                #endif
                openAtStart = menu.isOpen
                lastProgress = menu.progress
                committed = false
                advance(g, in: v)
            case .changed:
                advance(g, in: v)
            case .ended:
                guard committed else { return }
                committed = false
                let tx = g.translation(in: v).x
                let p = MenuPanTargets.progress(translation: tx, isOpen: openAtStart)
                settle(open: MenuPanTargets.settlesOpen(progress: p, velocityX: g.velocity(in: v).x), velocityX: g.velocity(in: v).x)
            case .cancelled, .failed:
                // An undecided or rejected drag wrote nothing, so there is nothing to put back.
                guard committed else { return }
                committed = false
                settle(open: openAtStart, velocityX: 0)
            default: break
            }
        }

        /// Undecided until `slop`; then commit (side effects, then follow the finger 1:1) or reject (cancel with no side effects).
        /// `shouldBegin` only read a direction from UIKit's first ~2 pt sample: a vertical scroll of a long answer that starts with a 2,1 pt
        /// drift begins this recognizer, and it must not peek the panel, drop the keyboard or cancel the scroll's row taps (round 5 review).
        private func advance(_ g: UIPanGestureRecognizer, in v: UIView) {
            let t = g.translation(in: v)
            if !committed {
                switch MenuPanTargets.commitment(translation: CGSize(width: t.x, height: t.y), isOpen: openAtStart) {
                case .undecided:
                    return
                case .reject:
                    #if DEBUG
                    MenuPanLog.log("reject t=\(Int(t.x)),\(Int(t.y))")
                    #endif
                    g.isEnabled = false      // -> .cancelled, ignored above: nothing was written
                    g.isEnabled = true
                    return
                case .commit:
                    #if DEBUG
                    MenuPanLog.log("commit t=\(Int(t.x)),\(Int(t.y))")
                    #endif
                    committed = true
                    tick.prepare()
                    Self.resignKeyboard()
                    Self.cancelTouchTargets(under: g, in: v)
                }
            }
            let menu = session.menu
            let vis = MenuPanTargets.visibleWidth(translation: t.x, isOpen: openAtStart)
            let p = vis / MenuPanTargets.panelWidth
            if MenuPanTargets.crossedThreshold(from: lastProgress, to: p) { tick.selectionChanged() }
            lastProgress = p
            var tr = Transaction(); tr.disablesAnimations = true
            withTransaction(tr) { menu.progress = p }
        }

        /// 松手：`snappy` 弹簧（k420 c30）带着松手速度；减弱动效 = 150 ms 淡入淡出。
        private func settle(open: Bool, velocityX: CGFloat) {
            let menu = session.menu
            let target: CGFloat = open ? 1 : 0
            let reduce = UIAccessibility.isReduceMotionEnabled
            let remaining = target - menu.progress
            let v = abs(remaining) > 0.01 ? max(-8, min(8, (velocityX / MenuPanTargets.panelWidth) / remaining)) : 0
            let anim: Animation = reduce ? .easeOut(duration: 0.15) : .interpolatingSpring(mass: 1, stiffness: 420, damping: 30, initialVelocity: v)
            withAnimation(anim) { menu.progress = target }
            if menu.isOpen != open { menu.isOpen = open }
        }

        // MARK: 辅助

        static func resignKeyboard() {
            UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
        }

        static func hasPresentation(_ vc: UIViewController?) -> Bool {
            guard let vc else { return false }
            if vc.presentedViewController != nil { return true }
            return vc.children.contains { hasPresentation($0) }
        }

        /// 触点起在正在编辑的文字框里（移动光标 / 扩选 / 放大镜）：这是文字手势。
        static func touchIsInEditingText(at point: CGPoint, in view: UIView) -> Bool {
            var cur: UIView? = view.hitTest(point, with: nil)
            while let c = cur {
                if (c is UITextView || c is UITextField), c.isFirstResponder { return true }
                cur = c.superview
            }
            return false
        }

        /// Once the menu drag has committed (`slop` in the menu direction), the finger belongs to the menu: cancel whatever else was
        /// tracking it (a SwiftUI button under the start point would otherwise still fire on lift, because this recognizer runs
        /// simultaneously with everything: a left swipe that began and ended on a menu row closed the menu AND opened that page; a right
        /// swipe along the Trace row opened its Peek).
        /// Scroll views keep their pan (and pinch). Toggling `isEnabled` is UIKit's way to cancel a recognizer in flight; the one that
        /// matters in a scroll view is its delayed-touches recognizer, which still delivered the row's touch (measured with a log).
        static func cancelTouchTargets(under pan: UIPanGestureRecognizer, in view: UIView) {
            let loc = pan.location(in: view), t = pan.translation(in: view)
            let start = CGPoint(x: loc.x - t.x, y: loc.y - t.y)
            var cur: UIView? = view.hitTest(start, with: nil)
            // Stop below the window: its own recognizers are system gates (home affordance, system gestures), never ours to reset.
            while let c = cur, !(c is UIWindow) {
                let sv = c as? UIScrollView
                for r in c.gestureRecognizers ?? [] where r !== pan && r !== sv?.panGestureRecognizer && r !== sv?.pinchGestureRecognizer
                    && r.isEnabled && (r.state == .possible || r.state == .began || r.state == .changed) {
                    r.isEnabled = false
                    r.isEnabled = true
                }
                cur = c.superview
            }
        }

        /// The touch starts inside a scroll view that can scroll horizontally (content wider than its bounds).
        static func startsInHorizontalScroller(at point: CGPoint, in view: UIView) -> Bool {
            var cur: UIView? = view.hitTest(point, with: nil)
            while let c = cur {
                if let sv = c as? UIScrollView, sv.isScrollEnabled,
                   sv.contentSize.width + sv.adjustedContentInset.left + sv.adjustedContentInset.right > sv.bounds.width + 1 { return true }
                cur = c.superview
            }
            return false
        }

        /// 有文字被选中（选区长度 > 0 或选择菜单在场）。
        static func isSelectingText(in root: UIView) -> Bool {
            for s in root.subviews {
                if let tv = s as? UITextView, tv.isFirstResponder, tv.selectedRange.length > 0 { return true }
                if let tf = s as? UITextField, tf.isFirstResponder, let r = tf.selectedTextRange, !r.isEmpty { return true }
                if isSelectingText(in: s) { return true }
            }
            return false
        }
    }
}

#if DEBUG
/// Debug log of every begin decision (`log stream --predicate 'category == "menupan"'`): why a swipe did or did not open the menu.
enum MenuPanLog {
    static let logger = Logger(subsystem: "chat.anet.hi", category: "menupan")
    static func log(_ m: String) { logger.notice("\(m, privacy: .public)") }
}
#endif

private extension CGSize {
    var asPoint: CGPoint { CGPoint(x: width, y: height) }
}
