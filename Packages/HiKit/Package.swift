// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "HiKit",
    platforms: [.iOS(.v26), .macOS(.v26)],
    products: [
        .library(name: "HiCore", targets: ["HiCore"]),
        .library(name: "HiLLM", targets: ["HiLLM"]),
        .library(name: "HiTokenizer", targets: ["HiTokenizer"]),
    ],
    targets: [
        // 记忆库（SQLite + FTS5）、采集 spool、隐私（鉴敏/脱敏/复敏）、数据模型。无第三方依赖。
        .target(name: "HiCore"),
        // OpenAI 兼容的 LLM 客户端（默认 DeepSeek）与 Hi 输入的意图路由。
        .target(name: "HiLLM", dependencies: ["HiCore"]),
        // XLM-R SentencePiece 分词器（隐私模型端侧推理用），纯 Swift。
        .target(name: "HiTokenizer"),
        .testTarget(name: "HiCoreTests", dependencies: ["HiCore", "HiLLM"]),
        .testTarget(name: "HiTokenizerTests", dependencies: ["HiTokenizer"]),
    ]
)
