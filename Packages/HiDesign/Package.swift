// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "HiDesign",
    defaultLocalization: "en",
    platforms: [.iOS(.v26)],
    products: [
        .library(name: "HiDesign", targets: ["HiDesign"]),
    ],
    dependencies: [
        // UX v3：AppLanguage（自管 lproj 查表）、HeroStep 规则在 HiCore。
        .package(path: "../HiKit"),
    ],
    targets: [
        // shadcn/ui (new-york-v4, neutral) 的 SwiftUI 移植 + transitions.dev 动效参数 + Lucide/MorphIcon 图标。
        .target(name: "HiDesign", dependencies: [.product(name: "HiCore", package: "HiKit")], resources: [.process("Resources")]),
        .testTarget(name: "HiDesignTests", dependencies: ["HiDesign"]),
    ]
)
