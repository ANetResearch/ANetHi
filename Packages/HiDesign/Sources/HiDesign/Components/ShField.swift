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
    let control: Control
    public init(_ label: String, description: String? = nil, orientation: ShFieldOrientation = .vertical, @ViewBuilder control: () -> Control) {
        self.label = label; self.description = description; self.orientation = orientation; self.control = control()
    }
    public var body: some View {
        switch orientation {
        case .vertical:
            VStack(alignment: .leading, spacing: 8) {
                ShFieldLabel(label)
                control
                if let description { ShFieldDescription(description) }
            }
        case .horizontal:
            HStack(alignment: .center, spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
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

public struct ShFieldLabel: View {
    let text: String
    public init(_ text: String) { self.text = text }
    public var body: some View { Text(text).font(.sh(.sm, .medium)).foregroundStyle(Color.sh.foreground) }
}

public struct ShFieldDescription: View {
    let text: String
    public init(_ text: String) { self.text = text }
    public var body: some View { Text(text).font(.sh(.sm13)).foregroundStyle(Color.sh.mutedForeground) }
}

public struct ShFieldError: View {
    let text: String
    public init(_ text: String) { self.text = text }
    public var body: some View { Text(text).font(.sh(.sm13)).foregroundStyle(Color.sh.destructive).accessibilityAddTraits(.updatesFrequently) }
}

public struct ShFieldSeparator: View {
    public init() {}
    public var body: some View { ShSeparator().padding(.vertical, 4) }
}
