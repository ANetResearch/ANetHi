import Foundation

/// `-HiV3` 开关：v3 根视图（`HiRootView`）或 v2 的 `NoteScreen`。DEBUG 默认开；Release 在收尾清理前恒为 false（v2 仍是真界面）。
/// 用法：`-HiV3 0` 回到 v2，`-HiV3`（或 `-HiV3 1`）强制 v3。收尾时删除本文件与 `HiView` 里的分支。
enum HiV3 {
    static var enabled: Bool {
        #if DEBUG
        let a = ProcessInfo.processInfo.arguments
        guard let i = a.firstIndex(of: "-HiV3") else { return true }
        guard i + 1 < a.count, !a[i + 1].hasPrefix("-") else { return true }
        return !["0", "no", "false", "off"].contains(a[i + 1].lowercased())
        #else
        return false
        #endif
    }
}
