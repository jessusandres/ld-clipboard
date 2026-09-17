// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "LDClipboard",
    platforms: [.macOS(.v13)],
    products: [
        .executable(name: "LDClipboard", targets: ["LDClipboard"])
    ],
    targets: [
        .executableTarget(name: "LDClipboard"),
        .testTarget(name: "LDClipboardTests", dependencies: ["LDClipboard"])
    ]
)
