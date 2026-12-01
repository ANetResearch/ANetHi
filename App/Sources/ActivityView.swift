import HiDesign
import SwiftUI

/// Activity：任务、结果、批准、记忆请求。ANet 配对完成前是空状态。
struct ActivityView: View {
    @Environment(AppModel.self) private var model
    var body: some View {
        @Bindable var model = model
        ShScreen("Activity", trailing: {
            Button { model.showSettings = true } label: { Icon(.settings, size: 20) }
                .buttonStyle(.sh(.ghost, size: .icon)).accessibilityLabel("设置")
        }) {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    group("Needs your attention", count: 0)
                    group("In progress", count: 0)
                    ShCard {
                        VStack(alignment: .leading, spacing: 12) {
                            Icon(.network, size: 20)
                                .frame(width: 40, height: 40)
                                .background(Color.sh.muted, in: RoundedRectangle(cornerRadius: ShRadius.lg, style: .continuous))
                            ShCardHeader("还没有连接你的 Agent Network",
                                         description: "在你的电脑或服务器上运行下面的命令，然后在这里扫码。配对完成后，你在 Hi 里说的任务会交给你自己的 Agent 去做。")
                            Text("anet pair mobile").font(.shMono(.sm, .medium))
                                .padding(.horizontal, 12).frame(height: 36, alignment: .leading)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .background(Color.sh.muted, in: RoundedRectangle(cornerRadius: ShRadius.md, style: .continuous))
                        }
                    }
                }
                .padding(16)
            }
        }
        .navigationDestination(isPresented: $model.showSettings) { SettingsView() }
    }

    private func group(_ title: String, count: Int) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) { ShSectionLabel(title).fixedSize(); ShCountBadge(count) }
            Text("暂无").font(.sh(.sm)).foregroundStyle(Color.sh.mutedForeground)
                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            ShSeparator()
        }
    }
}
