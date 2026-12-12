import SwiftUI

public enum ShFieldOrientation: Sendable { case vertical, horizontal }

/// shadcn Field 家族：label 14/20 500、description 13/18 muted、gap 8、group gap 20。
public struct ShFieldSet<Content: View>: View {
    let content: Content
    public init(@ViewBuilder content: () -> Content) { self.content = content() }
    public var body: some View { VStack(alignment: .leading, spacing: 16) { content } }
}

public struct ShFieldGroup<Content: View>: View {
    let content: Content
    public init(@ViewBuilder content: () -> Content) { self.content = content() }
    public var body: some View { VStack(alignment: .leading, spacing: 20) { content } }
}

public struct ShField<Control: View>: View {
    let label: String
    let description: String?
    let orientation: ShFieldOrientation
    /// The control is a line of text (a read-only value): label, value and description are one stack of captions.
    let textual: Bool
    let control: Control
    public init(_ label: String, description: String? = nil, orientation: ShFieldOrientation = .vertical, @ViewBuilder control: () -> Control) {
        self.label = label; self.description = description; self.orientation = orientation; self.textual = false; self.control = control()
    }
    fileprivate init(textual label: String, description: String?, control: Control) {
        self.label = label; self.description = description; self.orientation = .vertical; self.textual = true; self.control = control
    }
    public var body: some View {
        switch orientation {
        case .vertical where textual:
            // Text under text: the type scale's stack gap (caption over caption), not the gap above a control.
            HiTextStack(.caption, above: .caption) {
                ShFieldLabel(label)
                control
                if let description { ShFieldDescription(description) }
            }
        case .vertical:
            VStack(alignment: .leading, spacing: 8) {
                ShFieldLabel(label)
                control
                if let description { ShFieldDescription(description) }
            }
        case .horizontal:
            HStack(alignment: .center, spacing: 12) {
                HiTextStack(.caption, above: .caption) {
                    ShFieldLabel(label)
                    if let description { ShFieldDescription(description) }
                }
                Spacer(minLength: 8)
                control
            }
            .frame(minHeight: 44)
        }
    }
}

public extension ShField where Control == HiText {
    /// A read-only value (`caption`, foreground ink) under its label, and an optional description under it.
    init(_ label: String, value: String, description: String? = nil) {
        self.init(textual: label, description: description, control: HiText(value, .caption, ink: .primary))
    }
}

public struct ShFieldLabel: View {
    let text: String
    public init(_ text: String) { self.text = text }
    public var body: some View { HiText(text, .caption, strong: true, ink: .primary) }
}

public struct ShFieldDescription: View {
    let text: String
    public init(_ text: String) { self.text = text }
    public var body: some View { HiText(text, .caption) }
}

public struct ShFieldError: View {
    let text: String
    public init(_ text: String) { self.text = text }
    public var body: some View { Text(verbatim: text).hiType(.caption, script: .of(text)).foregroundStyle(Color.sh.destructive).accessibilityAddTraits(.updatesFrequently) }
}

public struct ShFieldSeparator: View {
    public init() {}
    public var body: some View { ShSeparator().padding(.vertical, 4) }
}
