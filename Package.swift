// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "JiafangKuaileqi",
    platforms: [.macOS(.v14)],
    products: [
        .library(name: "JiafangCore", targets: ["JiafangCore"]),
        .library(name: "JiafangUI", targets: ["JiafangUI"]),
        .executable(name: "JiafangApp", targets: ["JiafangApp"]),
        .executable(name: "JiafangVerify", targets: ["JiafangVerify"]),
    ],
    targets: [
        // 核心层：格式解析、无损填充引擎、校验、批量处理（不依赖界面，便于单独复用与测试）
        .target(
            name: "JiafangCore",
            path: "Sources/JiafangCore"
        ),
        // 界面层：状态模型 + SwiftUI 视图（只依赖核心层）
        .target(
            name: "JiafangUI",
            dependencies: ["JiafangCore"],
            path: "Sources/JiafangUI",
            resources: [.process("Resources")]
        ),
        // 入口层：只有应用生命周期与菜单
        .executableTarget(
            name: "JiafangApp",
            dependencies: ["JiafangUI"],
            path: "Sources/JiafangApp"
        ),
        // 命令行验证工具：用同一套核心引擎批量导出，供独立脚本做像素级/元数据级验收
        .executableTarget(
            name: "JiafangVerify",
            dependencies: ["JiafangCore"],
            path: "Sources/JiafangVerify"
        ),
        .testTarget(
            name: "JiafangCoreTests",
            dependencies: ["JiafangCore"],
            path: "Tests/JiafangCoreTests",
            resources: [.copy("Fixtures")]
        ),
        .testTarget(
            name: "JiafangUITests",
            dependencies: ["JiafangUI", "JiafangCore"],
            path: "Tests/JiafangUITests",
            resources: [.copy("Fixtures")]
        ),
    ],
    swiftLanguageModes: [.v6]
)
