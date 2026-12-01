import SwiftUI

/// Activity：任务、结果、批准、记忆请求。ANet 配对完成前是空状态。
struct ActivityView: View {
    var body: some View {
        List {
            Section("Needs your attention") {
                Text("暂无").foregroundStyle(.secondary)
            }
            Section("In progress") {
                Text("暂无").foregroundStyle(.secondary)
            }
            Section {
                VStack(alignment: .leading, spacing: 6) {
                    Label("还没有连接你的 Agent Network", systemImage: "point.3.filled.connected.trianglepath.dotted")
                        .font(.headline)
                    Text("在你的电脑或服务器上运行 `anet pair mobile`，然后在这里扫码。配对完成后，你在 Hi 里说的任务会交给你自己的 Agent 去做。")
                        .font(.footnote).foregroundStyle(.secondary)
                }
                .padding(.vertical, 4)
            }
        }
        .navigationTitle("Activity")
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                NavigationLink { SettingsView() } label: { Image(systemName: "gearshape") }
            }
        }
    }
}
