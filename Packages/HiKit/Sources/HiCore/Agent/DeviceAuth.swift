import Foundation
#if canImport(LocalAuthentication)
import LocalAuthentication
#endif

/// 生物识别 / 设备密码确认（T3 升档、限时允许）。注入式，测试里换成固定结果。
public typealias Authenticator = @Sendable (_ reason: String) async -> Bool

public enum DeviceAuth {
    /// Face ID，不可用时回退设备密码；都不可用 → false（T3 不可用，UI 说明）。
    public static let system: Authenticator = { reason in
        #if canImport(LocalAuthentication)
        let ctx = LAContext()
        var error: NSError?
        guard ctx.canEvaluatePolicy(.deviceOwnerAuthentication, error: &error) else { return false }
        return (try? await ctx.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: reason)) ?? false
        #else
        return false
        #endif
    }

    /// 设备能否做本机确认（决定是否向用户提供 T3）。
    public static var isAvailable: Bool {
        #if canImport(LocalAuthentication)
        var error: NSError?
        return LAContext().canEvaluatePolicy(.deviceOwnerAuthentication, error: &error)
        #else
        return false
        #endif
    }
}
