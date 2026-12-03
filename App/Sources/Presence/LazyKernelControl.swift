import Foundation
import HiAgent
import HiCore

/// The shared kernel (`LazyKernelEngine`) answers the presence calls once it exists; asking builds it (a control call means a run exists).
extension LazyKernelEngine: HarnessControl, HarnessConnectivity {
    func pause(_ run: HarnessRunID) async -> ControlResult { await ensure()?.pause(run) ?? .notFound }
    func resume(_ run: HarnessRunID) async -> ControlResult { await ensure()?.resume(run) ?? .notFound }
    func steer(_ run: HarnessRunID, text: String, requestID: String) async -> ControlResult { await ensure()?.steer(run, text: text, requestID: requestID) ?? .notFound }
    func followUp(_ run: HarnessRunID, text: String, requestID: String) async -> ControlResult { await ensure()?.followUp(run, text: text, requestID: requestID) ?? .notFound }
    func status(of run: HarnessRunID) async -> RunStatus? { await ensure()?.status(of: run) }
    func activeStatuses() async -> [RunStatus] { await ensure()?.activeStatuses() ?? [] }

    func statusUpdates(for run: HarnessRunID?) -> AsyncStream<RunStatus> {
        AsyncStream(bufferingPolicy: .bufferingNewest(32)) { c in
            let t = Task {
                guard let k = await self.ensure() else { c.finish(); return }
                for await s in k.statusUpdates(for: run) { c.yield(s) }
                c.finish()
            }
            c.onTermination = { _ in t.cancel() }
        }
    }

    func connectivityRestored() async -> Int { await ensure()?.connectivityRestored() ?? 0 }
}
