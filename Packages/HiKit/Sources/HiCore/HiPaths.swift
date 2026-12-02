import Foundation

/// App 与扩展共享的标识和路径。
public enum HiPaths {
    public static let appGroup = "group.chat.anet.hi"
    public static let urlScheme = "anethi"

    /// App Group 共享容器（扩展写 spool 的地方）。单元测试/模拟器无 App Group 时退回临时目录。
    public static var groupContainer: URL {
        if let u = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: appGroup) { return u }
        return FileManager.default.temporaryDirectory.appendingPathComponent("anethi-group", isDirectory: true)
    }

    public static var spool: Spool { Spool(root: groupContainer.appendingPathComponent("Spool", isDirectory: true)) }

    /// 端侧隐私模型目录（privacy-fin.mlmodelc + xlmr-tok.bin），主 App 私有，排除出备份。
    public static func privacyModelDirectory() -> URL {
        var dir = (try? FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true))
            ?? FileManager.default.temporaryDirectory
        dir.appendPathComponent("PrivacyModel", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        var v = URLResourceValues()
        v.isExcludedFromBackup = true
        try? dir.setResourceValues(v)
        return dir
    }

    /// ANet 节点状态（`node.sqlite`）：Application Support，主 App 独占，排除出备份，数据保护级别 completeUntilFirstUserAuthentication（规格 1.5）。
    public static func nodeDirectory() throws -> URL { try protectedSupportDirectory("ANetNode") }

    /// 常驻 harness 日志（`harness.sqlite`、`harness.lock`）：同上。
    public static func harnessDirectory() throws -> URL { try protectedSupportDirectory("Harness") }

    private static func protectedSupportDirectory(_ name: String) throws -> URL {
        var dir = try FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
            .appendingPathComponent(name, isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        var v = URLResourceValues()
        v.isExcludedFromBackup = true
        try? dir.setResourceValues(v)
        #if os(iOS)
        try? FileManager.default.setAttributes([.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication], ofItemAtPath: dir.path)
        #endif
        return dir
    }

    /// Vault 放在主 App 自己的 Application Support（不在 App Group），并排除出 iCloud 设备备份。
    public static func vaultDirectory() throws -> URL {
        var dir = try FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
            .appendingPathComponent("Vault", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        var v = URLResourceValues()
        v.isExcludedFromBackup = true
        try? dir.setResourceValues(v)
        return dir
    }
}

/// 「锁定 Hi」(T0，design ux-v2 §10.1/§11.2)：开启后 Hi 拒绝一切下指令（不派任务、不批准），只采集。
/// 状态存在 App Group 的 UserDefaults，控制中心控件（扩展进程）与 App 共读写。
public enum HiLock {
    private static var defaults: UserDefaults? { UserDefaults(suiteName: HiPaths.appGroup) }
    public static var isOn: Bool {
        get { defaults?.bool(forKey: "hi.locked") ?? false }
        set { defaults?.set(newValue, forKey: "hi.locked") }
    }
}
