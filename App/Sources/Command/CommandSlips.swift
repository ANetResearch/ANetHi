import HiCore
import SwiftUI

/// WP4 入口：只改本文件（及 App/Sources/Command/*）。
enum CommandSlips {
    /// TODO(WP4): register(TaskSlipProvider()) —— 覆盖 .taskDraft / .task / .approve / .result；
    /// 同时在这里创建 CommandHub 并赋给 `model.commandCenter`。
    @MainActor static func register(into registry: SlipRegistry, model: AppModel) {
        // 暂无。
    }
}
