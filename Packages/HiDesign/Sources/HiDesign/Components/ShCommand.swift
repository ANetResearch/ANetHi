import SwiftUI

/// shadcn Command：输入框（search 图标、h 44、有字时 `search → x` 变形）+ 列表。放在 `ShDrawer(.95)` 里用。
public struct ShCommand<Content: View>: View {
    @Binding var query: String
    let placeholder: String
    let content: Content
    @FocusState private var focused: Bool
    public init(query: Binding<String>, placeholder: String = "", @ViewBuilder content: () -> Content) {
        self._query = query; self.placeholder = placeholder; self.content = content()
    }
    public var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Button { if !query.isEmpty { query = "" } } label: {
                    MorphIcon(query.isEmpty ? .search : .x, size: 16).foregroundStyle(Color.sh.mutedForeground).frame(width: 28, height: 44)
                }
                .buttonStyle(.plain).accessibilityHidden(query.isEmpty)
                TextField("", text: $query, prompt: Text(placeholder).foregroundStyle(Color.sh.mutedForeground))
                    .focused($focused)
                    .font(.sh(.base)).foregroundStyle(Color.sh.foreground).tint(Color.sh.foreground)
                    .submitLabel(.search)
            }
            .padding(.horizontal, 12).frame(height: 44)
            ShSeparator()
            ScrollView { VStack(alignment: .leading, spacing: 0) { content }.padding(4) }
        }
        .onAppear { focused = true }
    }
}

public struct ShCommandGroup<Content: View>: View {
    let heading: String
    let content: Content
    public init(heading: String, @ViewBuilder content: () -> Content) { self.heading = heading; self.content = content() }
    public var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(heading).font(.shMono(.xs, .medium)).tracking(0.96).textCase(.uppercase).foregroundStyle(Color.sh.mutedForeground)
                .padding(.horizontal, 8).padding(.top, 12).padding(.bottom, 4).accessibilityAddTraits(.isHeader)
            content
        }
    }
}

public struct ShCommandItem: View {
    let icon: LucideIcon?
    let title: String
    let trailing: String?
    let action: () -> Void
    public init(icon: LucideIcon? = nil, title: String, trailing: String? = nil, action: @escaping () -> Void) {
        self.icon = icon; self.title = title; self.trailing = trailing; self.action = action
    }
    public var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                if let icon { Icon(icon, size: 16).foregroundStyle(Color.sh.mutedForeground) }
                Text(title).font(.sh(.sm)).foregroundStyle(Color.sh.foreground).lineLimit(1)
                Spacer(minLength: 8)
                if let trailing { Text(trailing).font(.shMono(.xs, .medium)).foregroundStyle(Color.sh.mutedForeground) }
            }
            .padding(.horizontal, 8).padding(.vertical, 10).frame(minHeight: 44).contentShape(.rect)
        }
        .buttonStyle(.plain)
    }
}

public struct ShCommandEmpty: View {
    let text: String
    public init(_ text: String) { self.text = text }
    public var body: some View { Text(text).font(.sh(.sm)).foregroundStyle(Color.sh.mutedForeground).frame(maxWidth: .infinity).padding(.vertical, 24) }
}

public struct ShCommandSeparator: View {
    public init() {}
    public var body: some View { ShSeparator().padding(.vertical, 4) }
}
