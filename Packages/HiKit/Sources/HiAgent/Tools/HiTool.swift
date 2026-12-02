import Foundation
import HiAgentCore
import HiCore

/// A Hi tool: an `AgentTool` with a visibility floor. A tool below the run's effective trust is absent from the `tools` array
/// (Doc12 s10.1), and the gate still refuses a hallucinated call to it.
public protocol HiTool: AgentTool {
    var minTrust: TrustLevel { get }
}
