import HiCore
import HiDesign
import SwiftUI

/// 信任档位内联选择（§5.13 / §11.2）：4 档 `只看 / 每步询问 / 本任务可信 / 自动(限范围)`。
/// 降档零摩擦；升 T2 确认一次；升 T3 = Face ID + 范围 + 到期（≤24h），无永久 T3。
struct TrustPickerView: View {
    enum Step: Equatable { case list, confirmT2, configT3 }

    let hub: CommandHub
    let taskID: String
    @Binding var level: Int
    let onDone: () -> Void
    @State var step: Step = .list
    @State private var categories: Set<ActionCategory> = [.send]
    @State private var duration: TimeInterval = 3600
    @State private var failed = false
    @State private var unavailable = false
    @State private var busy = false

    init(hub: CommandHub, taskID: String, level: Binding<Int>, initialStep: Step = .list, onDone: @escaping () -> Void) {
        self.hub = hub; self.taskID = taskID; _level = level; self.onDone = onDone
        _step = State(initialValue: initialStep)
    }

    private var current: TrustLevel { TrustLevel(clamping: level) }

    var body: some View {
        CKPanel {
            switch step {
            case .list: list
            case .confirmT2: confirmT2
            case .configT3: configT3
            }
        }
        .transition(.opacity)
    }

    // MARK: 列表

    @ViewBuilder private var list: some View {
        ForEach(TrustLevel.allCases, id: \.self) { l in
            Button { select(l) } label: {
                HStack(spacing: 8) {
                    HiTrustMeter(level: l.rawValue)
                    Spacer(minLength: 4)
                    if l == current { Icon(.check, size: 14).foregroundStyle(Color.sh.foreground) }
                }
                .frame(minHeight: 28)
                .hiHitArea(vertical: 8)
            }
            .buttonStyle(.plain)
            .accessibilityAddTraits(l == current ? .isSelected : [])
        }
        Text(cL("Sending original text, payments and deletes always need you."))
            .ckMargin()
            .fixedSize(horizontal: false, vertical: true)
        if unavailable {
            Text(cL("Autopilot needs Face ID or a passcode on this phone."))
                .ckMargin(true)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func select(_ l: TrustLevel) {
        unavailable = false
        switch TrustChange.from(current, to: l) {
        case .free:
            if hub.setTrust(taskID, l) { level = l.rawValue }
            onDone()
        case .confirm:
            Motion.animate(Motion.smoothOut(Motion.fast)) { step = .confirmT2 }
        case .strong:
            if DeviceAuth.isAvailable { Motion.animate(Motion.smoothOut(Motion.fast)) { step = .configT3 } } else { unavailable = true }
        }
    }

    // MARK: T2 确认

    @ViewBuilder private var confirmT2: some View {
        HiTrustMeter(level: TrustLevel.trustedForTask.rawValue)
        Text(cL("Hi will stop asking for this task only. It ends when the task ends."))
            .ckMargin(true).fixedSize(horizontal: false, vertical: true)
        HStack(spacing: 8) {
            HiChip(cL("Back"), style: .outline) { Motion.animate(Motion.smoothOut(Motion.fast)) { step = .list } }
            Spacer(minLength: 8)
            HiChip(cL("Confirm"), style: .primary) {
                if hub.setTrust(taskID, .trustedForTask) { level = TrustLevel.trustedForTask.rawValue }
                onDone()
            }
        }
    }

    // MARK: T3：范围 + 到期 + Face ID

    private struct Dur: Hashable { let title: String; let seconds: TimeInterval }
    private static var durations: [Dur] { [Dur(title: cL("1 h"), seconds: 3600), Dur(title: cL("4 h"), seconds: 4 * 3600), Dur(title: cL("24 h"), seconds: 24 * 3600)] }

    private func name(_ c: ActionCategory) -> String {
        switch c {
        case .send: cL("Send messages")
        case .calendar: cL("Calendar")
        case .files: cL("Files")
        }
    }

    @ViewBuilder private var configT3: some View {
        HiTrustMeter(level: TrustLevel.autopilot.rawValue)
        CKRow(cL("Scope")) {
            FlowChips {
                ForEach(ActionCategory.allCases, id: \.self) { c in
                    HiChip(name(c), icon: categories.contains(c) ? .check : nil, style: categories.contains(c) ? .primary : .outline) {
                        if categories.contains(c) { categories.remove(c) } else { categories.insert(c) }
                    }
                }
            }
        }
        CKRow(cL("For")) {
            FlowChips {
                ForEach(Self.durations, id: \.self) { d in
                    HiChip(d.title, style: duration == d.seconds ? .primary : .outline) { duration = d.seconds }
                }
            }
        }
        Text(cL("Never automatic: original text, payments, deletes. Ends on its own, or tap Take back."))
            .ckMargin().fixedSize(horizontal: false, vertical: true)
        if failed { Text(cL("Not confirmed.")).ckMargin(true) }
        HStack(spacing: 8) {
            HiChip(cL("Back"), style: .outline) { Motion.animate(Motion.smoothOut(Motion.fast)) { step = .list } }
            Spacer(minLength: 8)
            HiChip(cL("Confirm with Face ID"), style: .primary, disabled: categories.isEmpty || busy) {
                busy = true; failed = false
                Task {
                    let ok = await hub.grantAutopilot(taskID: taskID, categories: ActionCategory.allCases.filter(categories.contains), duration: duration)
                    busy = false
                    if ok { level = TrustLevel.autopilot.rawValue; HiHaptics.success(); onDone() } else { failed = true }
                }
            }
        }
    }
}

/// 简易换行 chip 容器（横向排满再换行）。
struct FlowChips<Content: View>: View {
    let content: Content
    init(@ViewBuilder content: () -> Content) { self.content = content() }
    var body: some View {
        FlowLayout(spacing: 8) { content }
    }
}

struct FlowLayout: Layout {
    var spacing: CGFloat = 8
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        arrange(proposal.width ?? .infinity, subviews).size
    }
    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let r = arrange(bounds.width, subviews)
        for (i, p) in r.origins.enumerated() { subviews[i].place(at: CGPoint(x: bounds.minX + p.x, y: bounds.minY + p.y), proposal: .unspecified) }
    }
    private func arrange(_ width: CGFloat, _ subviews: Subviews) -> (size: CGSize, origins: [CGPoint]) {
        var x: CGFloat = 0, y: CGFloat = 0, rowH: CGFloat = 0, maxW: CGFloat = 0
        var origins: [CGPoint] = []
        for s in subviews {
            let sz = s.sizeThatFits(.unspecified)
            if x > 0, x + sz.width > width { x = 0; y += rowH + spacing; rowH = 0 }
            origins.append(CGPoint(x: x, y: y))
            x += sz.width + spacing; rowH = max(rowH, sz.height); maxW = max(maxW, x - spacing)
        }
        return (CGSize(width: maxW, height: y + rowH), origins)
    }
}
