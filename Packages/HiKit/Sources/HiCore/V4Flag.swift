import Foundation

/// UX v4 开关（WP0 拥有，冻结）。
/// DEBUG：默认 **开**；`-HiV4 0` 回到 v3 根（`HiRootView` 的 v3 分支），`-HiV4 1` 显式开。
/// Release：关，直到 WP4 清理（v4 成为唯一根后此类型删除）。
public enum V4Flag {
    public static var isOn: Bool { isOn(arguments: ProcessInfo.processInfo.arguments) }

    /// 纯函数（可测）：解析 `-HiV4 0|1`。
    public static func isOn(arguments: [String]) -> Bool {
        #if DEBUG
        if let i = arguments.firstIndex(of: "-HiV4"), i + 1 < arguments.count { return arguments[i + 1] != "0" }
        return true
        #else
        return false
        #endif
    }
}
