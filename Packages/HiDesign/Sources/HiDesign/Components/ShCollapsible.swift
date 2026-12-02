import SwiftUI

private struct ShDisclosureOpenKey: EnvironmentKey { static let defaultValue = false }
extension EnvironmentValues { var shDisclosureOpen: Bool { get { self[ShDisclosureOpenKey.self] } set { self[ShDisclosureOpenKey.self] = newValue } } }

/// `chevron-down ↔ chevron-up` 变形（随最近的 Collapsible / AccordionItem 状态）。
public struct ShDisclosureChevron: View {
    @Environment(\.shDisclosureOpen) private var open
    public init() {}
    public var body: some View {
        MorphIcon(open ? .chevronUp : .chevronDown, size: 16, spring: .smooth).foregroundStyle(Color.sh.mutedForeground)
    }
}

/// shadcn Collapsible：`trigger` 被包进一个 44 高的按钮（点按切换；`chevron` 默认追加在行尾），`content` 以 Accordion 21 展开（250 ms、内层 blur 2）。
public struct ShCollapsible<Trigger: View, Content: View>: View {
    @Binding var isOpen: Bool
    let chevron: Bool
    let trigger: Trigger
    let content: Content
    public init(isOpen: Binding<Bool>, chevron: Bool = true, @ViewBuilder trigger: () -> Trigger, @ViewBuilder content: () -> Content) {
        self._isOpen = isOpen; self.chevron = chevron; self.trigger = trigger(); self.content = content()
    }
    public var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Button {
                Motion.animate(Motion.td.smoothOut(Motion.td.fast)) { isOpen.toggle() }
            } label: {
                HStack(spacing: 8) { trigger; if chevron { Spacer(minLength: 0); ShDisclosureChevron() } }
                    .frame(minHeight: 44).contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityAddTraits(.isButton)
            .accessibilityValue(isOpen ? "expanded" : "collapsed")
            if isOpen {
                content.transition(.blurFade(blur: Motion.td.blur2, dy: -4))
            }
        }
        .environment(\.shDisclosureOpen, isOpen)
        .clipped()
    }
}

/// shadcn Accordion（多开）：`ShAccordion(openIDs: $set) { ShAccordionItem(id: "a") { 标题 } content: { 内容 } }`。
public struct ShAccordion<Content: View>: View {
    @Binding var openIDs: Set<String>
    let single: Bool
    let content: Content
    public init(openIDs: Binding<Set<String>>, single: Bool = false, @ViewBuilder content: () -> Content) {
        self._openIDs = openIDs; self.single = single; self.content = content()
    }
    public var body: some View {
        VStack(alignment: .leading, spacing: 0) { content }
            .environment(\.shAccordion, ShAccordionContext(openIDs: $openIDs, single: single))
    }
}

struct ShAccordionContext { var openIDs: Binding<Set<String>>; var single: Bool }
private struct ShAccordionKey: EnvironmentKey { nonisolated(unsafe) static var defaultValue: ShAccordionContext? = nil }
extension EnvironmentValues { var shAccordion: ShAccordionContext? { get { self[ShAccordionKey.self] } set { self[ShAccordionKey.self] = newValue } } }

public struct ShAccordionItem<Trigger: View, Content: View>: View {
    @Environment(\.shAccordion) private var ctx
    let id: String
    let trigger: Trigger
    let content: Content
    public init(id: String, @ViewBuilder trigger: () -> Trigger, @ViewBuilder content: () -> Content) {
        self.id = id; self.trigger = trigger(); self.content = content()
    }
    public var body: some View {
        let open = ctx?.openIDs.wrappedValue.contains(id) ?? false
        ShCollapsible(isOpen: Binding(
            get: { open },
            set: { on in
                guard let ctx else { return }
                if on { if ctx.single { ctx.openIDs.wrappedValue = [id] } else { ctx.openIDs.wrappedValue.insert(id) } }
                else { ctx.openIDs.wrappedValue.remove(id) }
            })) { trigger } content: { content }
    }
}
