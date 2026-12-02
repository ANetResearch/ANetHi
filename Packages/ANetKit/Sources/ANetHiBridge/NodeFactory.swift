import Foundation
import HiCore
import ANetNode

public enum ANetHiBridge {
    /// Builds the node and the two app-facing views of it. `nodeDirectory` defaults to `HiPaths.nodeDirectory()`.
    /// A `vault` makes finished task results land as `agentResult` memory items.
    public static func makeNode(nodeDirectory: URL? = nil, keystore: Keystore = KeychainKeystore(), vault: Vault? = nil,
                                transport: HubTransport = URLSessionHubTransport(), texts: EventMapper.Texts = .init(),
                                deviceName: String = "ANet Hi") async throws -> (client: NodeANetClient, control: NodeController) {
        let dir = try nodeDirectory ?? HiPaths.nodeDirectory()
        let node = try await ANetNode(config: NodeConfig(directory: dir, keystore: keystore, transport: transport, deviceName: deviceName))
        let mapper = EventMapper(source: node.events, vault: vault, texts: texts)
        return (NodeANetClient(node: node, mapper: mapper), NodeController(node: node))
    }
}
