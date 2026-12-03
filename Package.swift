// swift-tools-version: 6.1
import PackageDescription

let package = Package(
    name: "GPUCore",
    platforms: [.macOS(.v13)],
    products: [
        .library(name: "GPUCoreVulkan", targets: ["GPUCoreVulkan"]),
    ],
    targets: [
        // The Khronos headers only: the loader is opened at run time, nothing links libvulkan.
        .target(name: "CVulkan", exclude: ["README.md"]),
        // Empty on Apple platforms, which draw with Metal.
        .target(name: "GPUCoreVulkan", dependencies: ["CVulkan"]),
        .testTarget(name: "GPUCoreVulkanTests", dependencies: ["GPUCoreVulkan", "CVulkan"]),
    ],
    swiftLanguageModes: [.v6]
)
