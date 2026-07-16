// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "Qwen3ASRStudio",
    platforms: [.macOS(.v14)],
    products: [.executable(name: "Qwen3ASRStudio", targets: ["Qwen3ASRStudio"])],
    targets: [
        .executableTarget(
            name: "Qwen3ASRStudio",
            path: "Sources/Qwen3ASRStudio",
            exclude: ["Resources"],
            linkerSettings: [.linkedFramework("AVFoundation"), .linkedFramework("AppKit"), .linkedFramework("ScreenCaptureKit")]
        )
    ]
)
