import SwiftUI

public struct ShAlertAction {
    public enum Role: Sendable { case `default`, destructive }
    public var title: String
    public var role: Role
    public var handler: () -> Void
    public init(_ title: String, role: Role = .default, handler: @escaping () -> Void) { self.title = title; self.role = role; self.handler = handler }
}

/// AlertDialog 卡片本体（max-w 320、p 24、半径 lg、`border`、`shadow-lg`）。画廊直接画它。
public struct ShAlertDialogCard: View {
    let title: String, description: String, cancel: String
    let action: ShAlertAction
    let onCancel: () -> Void
    let onAction: () -> Void
    public init(title: String, description: String, cancel: String, action: ShAlertAction, onCancel: @escaping () -> Void = {}, onAction: @escaping () -> Void = {}) {
        self.title = title; self.description = description; self.cancel = cancel; self.action = action; self.onCancel = onCancel; self.onAction = onAction
    }
    public var body: some View {
        let shape = RoundedRectangle(cornerRadius: ShRadius.lg, style: .continuous)
        VStack(alignment: .leading, spacing: 8) {
            Text(title).font(.sh(.lg, .semibold)).foregroundStyle(Color.sh.foreground).accessibilityAddTraits(.isHeader)
            Text(description).font(.sh(.sm)).foregroundStyle(Color.sh.mutedForeground).fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 8) {
                Spacer(minLength: 0)
                ShButton(cancel, variant: .outline, action: onCancel)
                ShButton(action.title, variant: action.role == .destructive ? .destructive : .default, action: onAction)
            }
            .padding(.top, 16)
        }
        .padding(24)
        .frame(maxWidth: 320)
        .background { shape.fill(Color.sh.background).shShadow(.lg) }
        .overlay(shape.strokeBorder(Color.sh.border))
        .accessibilityElement(children: .contain)
        .accessibilityAddTraits(.isModal)
    }
}

public extension View {
    /// shadcn AlertDialog（Modal 06）：max-w 320、p 24、半径 lg、遮罩 black/50（深色 60）、无 X；Cancel 在左、Action 在右。
    func shAlertDialog(isPresented: Binding<Bool>, title: String, description: String, cancel: String, action: ShAlertAction) -> some View {
        modifier(ShAlertDialogModifier(isPresented: isPresented, title: title, description: description, cancel: cancel, action: action))
    }
}

private struct ShAlertDialogModifier: ViewModifier {
    @Binding var isPresented: Bool
    let title: String, description: String, cancel: String
    let action: ShAlertAction
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduce
    func body(content: Content) -> some View {
        content.overlay {
            ZStack {
                if isPresented {
                    ShWindowSpace { _, _ in
                        ZStack {
                            Color.black.opacity(scheme == .dark ? 0.6 : 0.5).contentShape(.rect).onTapGesture { isPresented = false }
                                .accessibilityHidden(true)
                            ShAlertDialogCard(title: title, description: description, cancel: cancel, action: action,
                                              onCancel: { isPresented = false },
                                              onAction: { isPresented = false; action.handler() })
                                .padding(ShSpace.s4)
                                .transition(reduce ? .opacity : .tdModal)
                        }
                    }
                    .transition(.opacity)
                    .registersOverlay()
                }
            }
            .animation(reduce ? nil : Motion.td.smoothOut(isPresented ? Motion.td.fast : Motion.td.quick), value: isPresented)
        }
    }
}
