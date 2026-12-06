import SwiftUI

/// shadcn Input 外观：h-9 rounded-md border bg-transparent px-3；聚焦 border-ring + 3pt ring/50；无效 border-destructive。
public struct ShFieldChrome: ViewModifier {
    @Environment(\.colorScheme) private var scheme
    var focused: Bool
    var invalid: Bool
    var minHeight: CGFloat
    public func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: ShRadius.md, style: .continuous)
        content
            .hiType(.body, field: true)     // 17 pt（≥ 16：避免 iOS 聚焦缩放）
            .foregroundStyle(Color.sh.foreground)
            .tint(Color.sh.foreground)
            .padding(.horizontal, 12).padding(.vertical, 8)
            .frame(minHeight: minHeight)
            .background { shape.fill(scheme == .dark ? Color.sh.input.opacity(0.3) : Color.sh.background).shShadow(.xs) }
            .overlay(shape.strokeBorder(invalid ? Color.sh.destructive : (focused ? Color.sh.ring : Color.sh.input), lineWidth: 1))
            .overlay {
                if focused || invalid {
                    shape.inset(by: -1.5).strokeBorder((invalid ? Color.sh.destructive : Color.sh.ring).opacity(scheme == .dark && invalid ? 0.4 : (invalid ? 0.2 : 0.5)), lineWidth: 3)
                        .transition(.opacity)
                }
            }
            .motion(Motion.td.smoothOut(Motion.td.quick), value: focused)
            .motion(Motion.td.smoothOut(Motion.td.quick), value: invalid)
    }
}

public extension View {
    func shField(focused: Bool = false, invalid: Bool = false, minHeight: CGFloat = 36) -> some View {
        modifier(ShFieldChrome(focused: focused, invalid: invalid, minHeight: minHeight))
    }
}

/// 单行/多行输入。多行即 Textarea。
public struct ShInput: View {
    let placeholder: String
    @Binding var text: String
    var axis: Axis
    var lines: ClosedRange<Int>
    var secure: Bool
    var invalid: Bool
    @FocusState private var focus: Bool
    var externalFocus: FocusState<Bool>.Binding?

    public init(_ placeholder: String, text: Binding<String>, axis: Axis = .horizontal, lines: ClosedRange<Int> = 1...1,
                secure: Bool = false, invalid: Bool = false, focus: FocusState<Bool>.Binding? = nil) {
        self.placeholder = placeholder; self._text = text; self.axis = axis; self.lines = lines
        self.secure = secure; self.invalid = invalid; self.externalFocus = focus
    }

    public var body: some View {
        field
            .shField(focused: focused, invalid: invalid, minHeight: axis == .vertical ? 64 : 36)
            .accessibilityLabel(placeholder)
    }

    private var focused: Bool { externalFocus?.wrappedValue ?? focus }

    @ViewBuilder private var field: some View {
        let prompt = Text(placeholder).foregroundStyle(Color.sh.mutedForeground)
        if secure {
            SecureField("", text: $text, prompt: prompt).focused($focus)
        } else if let ef = externalFocus {
            TextField("", text: $text, prompt: prompt, axis: axis).lineLimit(lines).focused(ef)
        } else {
            TextField("", text: $text, prompt: prompt, axis: axis).lineLimit(lines).focused($focus)
        }
    }
}

/// shadcn Label。
public struct ShLabel: View {
    let text: String
    public init(_ text: String) { self.text = text }
    public var body: some View { HiText(text, .callout) }
}

/// shadcn Switch：轨道 32x18.4、thumb 16（热区由外层 44pt 行高承担）。
public struct ShSwitchStyle: ToggleStyle {
    @Environment(\.isEnabled) private var enabled
    @Environment(\.colorScheme) private var scheme
    public init() {}
    public func makeBody(configuration: Configuration) -> some View {
        Button { configuration.isOn.toggle(); Haptics.select() } label: {
            HStack(spacing: 12) {
                configuration.label
                Spacer(minLength: 8)
                ZStack(alignment: configuration.isOn ? .trailing : .leading) {
                    Capsule().fill(configuration.isOn ? Color.sh.primary : (scheme == .dark ? Color.sh.input.opacity(0.8) : Color.sh.input))
                    Circle().fill(configuration.isOn ? (scheme == .dark ? Color.sh.primaryForeground : Color.sh.background) : (scheme == .dark ? Color.sh.foreground : Color.sh.background))
                        .frame(width: 16, height: 16).padding(1)
                }
                .frame(width: 32, height: 18.4)
                .motion(.timingCurve(0.34, 1.35, 0.64, 1, duration: 0.35), value: configuration.isOn)
            }
            .frame(minHeight: 44).contentShape(.rect)
        }
        .buttonStyle(.plain)
        .opacity(enabled ? 1 : 0.5)
        .accessibilityRepresentation { Toggle(isOn: configuration.$isOn) { configuration.label } }
    }
}

public extension ToggleStyle where Self == ShSwitchStyle { static var sh: ShSwitchStyle { ShSwitchStyle() } }

/// shadcn Tabs（pill 分段）：muted 底、选中项 background + 轻阴影，matchedGeometryEffect 滑动。
public struct ShTabs<Value: Hashable>: View {
    public struct Item: Identifiable {
        public let value: Value, title: String, icon: LucideIcon?
        public var id: Value { value }
        public init(_ value: Value, _ title: String, icon: LucideIcon? = nil) { self.value = value; self.title = title; self.icon = icon }
    }
    let items: [Item]
    @Binding var selection: Value
    @Namespace private var ns
    @Environment(\.colorScheme) private var scheme
    public init(selection: Binding<Value>, items: [Item]) { self._selection = selection; self.items = items }

    public var body: some View {
        HStack(spacing: 0) {
            ForEach(items) { it in
                let on = it.value == selection
                Button {
                    guard !on else { return }
                    Haptics.select()
                    Motion.animate(Motion.td.smoothOut(Motion.td.fast)) { selection = it.value }
                } label: {
                    HStack(spacing: 6) {
                        if let ic = it.icon { Icon(ic, size: 16) }
                        Text(it.title).lineLimit(1)
                    }
                    .hiType(.callout, strong: on)
                    .dynamicTypeSize(...DynamicTypeSize.accessibility3)
                    .foregroundStyle(on ? Color.sh.foreground : Color.sh.mutedForeground)
                    .frame(maxWidth: .infinity, minHeight: 38)
                    .background {
                        if on {
                            RoundedRectangle(cornerRadius: ShRadius.md - 2, style: .continuous)
                                .fill(scheme == .dark ? Color.sh.input.opacity(0.5) : Color.sh.background)
                                .overlay { if scheme == .dark { RoundedRectangle(cornerRadius: ShRadius.md - 2, style: .continuous).strokeBorder(Color.sh.input) } }
                                .shShadow(.sm)
                                .matchedGeometryEffect(id: "pill", in: ns)
                        }
                    }
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(on ? .isSelected : [])
            }
        }
        .padding(3)
        .background(Color.sh.muted, in: RoundedRectangle(cornerRadius: ShRadius.lg, style: .continuous))
    }
}

/// shadcn Switch 作为视图：标签 + 说明在左，开关在右。`Toggle` 只出现在 HiDesign 内部。
public struct ShSwitch: View {
    let isOn: Binding<Bool>
    let label: String
    let description: String?
    public init(isOn: Binding<Bool>, label: String, description: String? = nil) {
        self.isOn = isOn; self.label = label; self.description = description
    }
    public var body: some View {
        Toggle(isOn: isOn) {
            VStack(alignment: .leading, spacing: 2) {
                ShFieldLabel(label)
                if let description { ShFieldDescription(description) }
            }
        }
        .toggleStyle(.sh)
    }
}
