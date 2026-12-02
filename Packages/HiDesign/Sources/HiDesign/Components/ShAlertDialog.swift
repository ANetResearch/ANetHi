import SwiftUI

public struct ShAlertAction {
    public enum Role: Sendable { case `default`, destructive }
    public var title: String
    public var role: Role
    public var handler: () -> Void
    public init(_ title: String, role: Role = .default, handler: @escaping () -> Void) { self.title = title; self.role = role; self.handler = handler }
}

public extension View {
    /// shadcn AlertDialog（Modal 06）：max-w 320、p 24、半径 lg、遮罩 black/50、无 X；Cancel 在左、Action 在右。
    func shAlertDialog(isPresented: Binding<Bool>, title: String, description: String, cancel: String, action: ShAlertAction) -> some View {
        overlay {
            ZStack {
                if isPresented.wrappedValue {
                    Color.black.opacity(0.5).ignoresSafeArea().transition(.opacity)
                    VStack(alignment: .leading, spacing: 8) {
                        Text(title).font(.sh(.lg, .semibold)).foregroundStyle(Color.sh.foreground).accessibilityAddTraits(.isHeader)
                        Text(description).font(.sh(.sm)).foregroundStyle(Color.sh.mutedForeground)
                        HStack(spacing: 8) {
                            Spacer(minLength: 0)
                            ShButton(cancel, variant: .outline) { isPresented.wrappedValue = false }
                            ShButton(action.title, variant: action.role == .destructive ? .destructive : .default) {
                                isPresented.wrappedValue = false
                                action.handler()
                            }
                        }
                        .padding(.top, 16)
                    }
                    .padding(24)
                    .frame(maxWidth: 320)
                    .background(Color.sh.background, in: RoundedRectangle(cornerRadius: ShRadius.lg, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: ShRadius.lg, style: .continuous).strokeBorder(Color.sh.border))
                    .shShadow(.lg)
                    .padding(ShSpace.s4)
                    .transition(.popIn)
                    .accessibilityAddTraits(.isModal)
                    .registersOverlay()
                }
            }
            .motion(Motion.td.smoothOut(isPresented.wrappedValue ? Motion.td.fast : Motion.td.quick), value: isPresented.wrappedValue)
        }
    }
}
