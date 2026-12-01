#if DEBUG
import Foundation
import HiCore

/// 仅 DEBUG：模拟器截图用。`-HiDemoData` 注入示例记忆；`-HiRoute memory|activity|settings|detail|ask-demo`。
extension AppModel {
    func applyDebugLaunchArguments() {
        let args = ProcessInfo.processInfo.arguments
        if args.contains("-HiDemoData") { seedDemo() }
        guard let i = args.firstIndex(of: "-HiRoute"), i + 1 < args.count else { return }
        switch args[i + 1] {
        case "memory": showMemory = true
        case "activity": showActivity = true
        case "settings": showActivity = true; showSettings = true
        case "detail": showMemory = true; debugOpenFirst = true
        case "ask-demo": debugAsk = "我上周和谁讨论过 KV Cache？"
        default: break
        }
    }

    private func seedDemo() {
        guard !items.contains(where: { $0.id == "demo-0" }) else { return }
        let samples: [(MemoryItem.Kind, String, String?)] = [
            (.text, "明天下午三点和 AutoDL 讨论抢占式推理的 KV Cache 共享方案", nil),
            (.voice, "给 Agent 的语音：把这周的周报整理成三段", nil),
            (.link, "Agent Network 开发者文档 · 配对流程", nil),
            (.screenshot, "截屏：订单 #8841 的物流状态", nil),
            (.screenNarration, "Show & Tell：演示新建工作区的步骤", nil),
            (.photo, "白板照片：Q1 路线图草稿", nil),
        ]
        for (n, s) in samples.enumerated() {
            var m = MemoryItem(id: "demo-\(n)", kind: s.0, entry: .hiInput, status: .ready)
            m.contentText = s.1
            m.title = s.1
            m.capturedAt = Date().addingTimeInterval(Double(-n) * (n < 3 ? 2400 : 90000))
            if s.0 == .link { m.url = "https://agentnetwork.org.cn/docs" }
            try? vault.upsert(m)
        }
        reload()
    }
}
#endif
