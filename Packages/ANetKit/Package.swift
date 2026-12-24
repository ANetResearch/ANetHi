// swift-tools-version: 6.2
import PackageDescription

// ANetKit: native Swift ANet node (spec 00-spec.md 1.2). WP0 declares the skeleton; WP-A owns the whole directory afterwards.
let package = Package(
    name: "ANetKit",
    platforms: [.iOS(.v26), .macOS(.v26)],
    products: [
        .library(name: "ANetWire", targets: ["ANetWire"]),
        .library(name: "ANetNode", targets: ["ANetNode"]),
        .library(name: "ANetHiBridge", targets: ["ANetHiBridge"]),
        .library(name: "ANetNotify", targets: ["ANetNotify"]),
    ],
    dependencies: [.package(path: "../HiKit")],
    targets: [
        // 纯协议编解码：只 import Foundation 和 CryptoKit。
        .target(name: "ANetWire"),
        // actor I/O：Keychain、SQLite、HubClient、收发管线。不 import HiCore / SwiftUI / UIKit / BackgroundTasks。
        .target(name: "ANetNode", dependencies: ["ANetWire"]),
        // 通知服务扩展与 App 共用：共享钥匙串副本、信箱窥视（只读不 ack）、通知文案。只 import Foundation、Security、ANetWire。
        .target(name: "ANetNotify", dependencies: ["ANetWire"], resources: [.process("Resources")]),
        // 唯一 import HiCore 的 ANetKit 目标：实现 ANetClient 与 ANetNodeControl。
        .target(name: "ANetHiBridge", dependencies: ["ANetNode", .product(name: "HiCore", package: "HiKit")]),
        .testTarget(name: "ANetWireTests", dependencies: ["ANetWire"], resources: [.copy("Vectors"), .copy("Resources")]),
        .testTarget(name: "ANetNotifyTests", dependencies: ["ANetNotify", "ANetWire"]),
        .testTarget(name: "ANetNodeTests", dependencies: ["ANetNode", "ANetWire"]),
        .testTarget(name: "ANetBridgeTests", dependencies: ["ANetHiBridge", "ANetNode", "ANetWire"]),
        .testTarget(name: "ANetInteropTests", dependencies: ["ANetNode", "ANetWire"]),   // skipped unless ANET_RIG_HUB_URL is set
    ]
)
