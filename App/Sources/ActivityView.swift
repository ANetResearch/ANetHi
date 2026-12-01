import HiDesign
import SwiftUI

/// Activity：任务、结果、批准、记忆请求。ANet 配对完成前是空状态。
struct ActivityView: View {
    @Environment(AppModel.self) private var model
    var body: some View {
        @Bindable var model = model
        ShScreen(String(localized: "Activity", comment: "Activity tab title"), trailing: {
            Button { model.showSettings = true } label: { Icon(.settings, size: 20) }
                .buttonStyle(.sh(.ghost, size: .icon)).accessibilityLabel(String(localized: "Settings", comment: "Accessibility label for the settings button"))
        }) {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    group(String(localized: "Needs your attention", comment: "Activity section label"), count: 0)
                    group(String(localized: "In progress", comment: "Activity section label"), count: 0)
                    ShCard {
                        VStack(alignment: .leading, spacing: 12) {
                            Icon(.network, size: 20)
                                .frame(width: 40, height: 40)
                                .background(Color.sh.muted, in: RoundedRectangle(cornerRadius: ShRadius.lg, style: .continuous))
                            ShCardHeader(String(localized: "Your Agent Network isn’t paired yet", comment: "Activity empty-state card title"),
                                         description: String(localized: "Run the command below on your computer or server, then scan the code here. Once paired, tasks you give Hi are handed to your own Agent.", comment: "Activity empty-state card description"))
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
            Text("None yet").font(.sh(.sm)).foregroundStyle(Color.sh.mutedForeground)
                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            ShSeparator()
        }
    }
}
