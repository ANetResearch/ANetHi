import ANetWire
import CryptoKit
import Foundation
import HiCore

/// Which APNs environment this build's device token belongs to. A token from the wrong one is answered `BadDeviceToken` and the relay
/// deletes it, so this must follow the real signing, not the build configuration: an Xcode-installed Release build is still development.
nonisolated enum PushEnvironment: String, Sendable, Equatable {
    case sandbox, production

    /// `embedded.mobileprovision` carries the `aps-environment` the build was signed with; an App Store or TestFlight build has no
    /// profile on the device and is production. The simulator has no profile: sandbox.
    static func detect(profile: Data?, isSimulator: Bool) -> PushEnvironment {
        if isSimulator { return .sandbox }
        guard let profile else { return .production }
        return aps(in: profile) ?? .production
    }

    static func aps(in profile: Data) -> PushEnvironment? {
        // The profile is CMS-signed; the property list inside is plain XML between these two markers.
        guard let start = profile.range(of: Data("<?xml".utf8)), let end = profile.range(of: Data("</plist>".utf8), in: start.lowerBound..<profile.endIndex) else { return nil }
        let xml = profile.subdata(in: start.lowerBound..<end.upperBound)
        guard let plist = try? PropertyListSerialization.propertyList(from: xml, options: [], format: nil) as? [String: Any],
              let ents = plist["Entitlements"] as? [String: Any], let v = ents["aps-environment"] as? String else { return nil }
        return v == "development" ? .sandbox : (v == "production" ? .production : nil)
    }

    static var current: PushEnvironment {
        #if targetEnvironment(simulator)
        return .sandbox
        #else
        let data = Bundle.main.url(forResource: "embedded", withExtension: "mobileprovision").flatMap { try? Data(contentsOf: $0) }
        return detect(profile: data, isSimulator: false)
        #endif
    }
}

/// Where the relay is and what it calls itself (the audience of every signature).
nonisolated struct PushEndpoint: Sendable, Equatable {
    var origin: URL
    var service: String

    /// The relay is served by the hub operator under `<hub>/push/`, so the origin is the node's hub and the audience is its host (design
    /// 18 section 6.2). DEBUG builds may point at a rig relay with `-HiPushOrigin` / `-HiPushService`.
    static func resolve(hubURL: URL?, arguments: [String] = ProcessInfo.processInfo.arguments, debugBuild: Bool = HubURLPolicy.debugBuild) -> PushEndpoint? {
        func arg(_ n: String) -> String? {
            guard let i = arguments.firstIndex(of: n), i + 1 < arguments.count else { return nil }
            return arguments[i + 1]
        }
        if debugBuild, let o = arg("-HiPushOrigin"), let u = try? HubURLPolicy.validate(o, allowLocalCleartext: true) {
            let service = arg("-HiPushService") ?? PushAuth.defaultService(origin: u)
            return service.map { PushEndpoint(origin: u, service: $0) }
        }
        guard let hubURL, let origin = try? HubURLPolicy.validate(hubURL), let service = PushAuth.defaultService(origin: origin) else { return nil }
        return PushEndpoint(origin: origin, service: service)
    }

    func url(_ action: String) -> URL { origin.appendingPathComponent("push/v1/" + action) }
    static func target(_ action: String) -> String { "/push/v1/" + action }
}

/// What the logs may carry of a token or an AID: the first 4 bytes of its SHA-256, like the relay's own logs. Never the value.
nonisolated enum PushLog {
    static func tag(_ s: String) -> String { SHA256.hash(data: Data(s.utf8)).prefix(4).map { String(format: "%02x", $0) }.joined() }
}

nonisolated enum PushHex {
    static func encode(_ d: Data) -> String { d.map { String(format: "%02x", $0) }.joined() }
}
