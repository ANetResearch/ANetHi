// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "HiKit",
    defaultLocalization: "en",
    platforms: [.iOS(.v26), .macOS(.v26)],
    products: [
        .library(name: "HiCore", targets: ["HiCore"]),
        .library(name: "HiLLM", targets: ["HiLLM"]),
        .library(name: "HiTokenizer", targets: ["HiTokenizer"]),
        .library(name: "HiPrivacyModel", targets: ["HiPrivacyModel"]),
        .library(name: "HiAgentCore", targets: ["HiAgentCore"]),
        .library(name: "HiAgent", targets: ["HiAgent"]),
        .library(name: "HiIntent", targets: ["HiIntent"]),
    ],
    targets: [
        // 记忆库（SQLite + FTS5）、采集 spool、隐私（鉴敏/脱敏/复敏）、数据模型。无第三方依赖。
        .target(name: "HiCore", resources: [.process("Resources")]),
        // OpenAI 兼容的 LLM 客户端（默认 DeepSeek）与 Hi 输入的意图路由。
        .target(name: "HiLLM", dependencies: ["HiCore"], resources: [.process("Resources")]),
        // XLM-R SentencePiece 分词器（隐私模型端侧推理用），纯 Swift。
        .target(name: "HiTokenizer"),
        // Fixtures/task-states.json: the shared task-state fixture (the same bytes in ANet One, `uit:fixtures/task-states.json`).
        .testTarget(name: "HiCoreTests", dependencies: ["HiCore", "HiLLM"], resources: [.copy("Fixtures")]),
        // 金融隐私模型（Core ML）检测器：只给主 App 用。
        .target(name: "HiPrivacyModel", dependencies: ["HiCore", "HiTokenizer"]),
        .testTarget(name: "HiTokenizerTests", dependencies: ["HiTokenizer", "HiPrivacyModel", "HiCore"]),
        // 常驻 harness 的 pi 内核（规格 1.2；WP-B 接手整个文件）。HiAgentCore：消息、事件、循环、Agent、工具、JSONSchema、FauxProvider（仅 Foundation）。
        .target(name: "HiAgentCore"),
        // 存储、持久化、provider、策略、工具（Provider/ Session/ Durable/ Policy/ Privacy/ Tools/）。
        .target(name: "HiAgent", dependencies: ["HiAgentCore", "HiCore", "HiLLM"]),
        .testTarget(name: "HiAgentCoreTests", dependencies: ["HiAgentCore"], resources: [.copy("Goldens")]),
        // 端侧意图判别（Jev）：DecisionContext、规则兜底、策略、纠正日志、App 命令与提醒时间解析。纯 Swift；JevDecider（Core ML，`#if canImport(CoreML)`）、JevTokenizer、JevConfig 在 RUNTIME 流追加。
        .target(name: "HiIntent", dependencies: ["HiCore", "HiTokenizer"]),
        .testTarget(name: "HiIntentTests", dependencies: ["HiIntent", "HiCore", "HiTokenizer"], exclude: ["GoldenGenerator"], resources: [.copy("Fixtures")]),
        .testTarget(name: "HiAgentTests", dependencies: ["HiAgent", "HiAgentCore", "HiCore", "HiLLM"], resources: [.copy("Fixtures"), .copy("Goldens")]),
    ]
)
