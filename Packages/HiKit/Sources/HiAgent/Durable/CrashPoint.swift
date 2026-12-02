import Foundation

/// Where crash-injection tests may "kill" the kernel (spec 7.3 item 2). In production no hook is installed.
public enum CrashPoint: String, Sendable, CaseIterable {
    case afterUserCommit, midRequest, afterAssistantCommit, afterIntent, afterEffectBeforeResult
    case afterResultBeforeNextRequest, duringPark, afterSignalBeforeWake
}

/// Throws to stop the code at that point (the "process died" there). Production installs no hook.
public typealias CrashHook = @Sendable (CrashPoint) async throws -> Void
public struct CrashSignal: Error, Sendable { public init() {} }
