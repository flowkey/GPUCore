// swift-tools-version: 6.2
import PackageDescription

/// `GPUCORE_EMBEDDED=1` compiles the neutral and WebGPU modules in Embedded mode, for wasm, and leaves out everything
/// that needs the full Swift runtime: the Metal and Vulkan backends, the shader plugin and the tests.
let isEmbedded = Context.environment["GPUCORE_EMBEDDED"] == "1"

let swiftSettings: [SwiftSetting] = isEmbedded ? [.enableExperimentalFeature("Embedded")] : []

var targets: [Target] = [
    .target(name: "GPUCore", swiftSettings: swiftSettings),
    // Dawn's webgpu.h, which the browser's WebGPU bridge implements. Nothing is linked: a wasm module imports the
    // functions it calls, and a native host links its own WebGPU implementation.
    .systemLibrary(name: "CWebGPU", path: "Sources/CWebGPU"),
    .target(name: "GPUCoreWebGPU", dependencies: ["GPUCore", "CWebGPU"], swiftSettings: swiftSettings),
]

var products: [Product] = [
    .library(name: "GPUCore", targets: ["GPUCore"]),
    .library(name: "GPUCoreWebGPU", targets: ["GPUCoreWebGPU"]),
]

if !isEmbedded {
    targets += [
        // Empty on platforms without Metal.
        .target(
            name: "GPUCoreMetal",
            dependencies: ["GPUCore"],
            linkerSettings: [
                .linkedFramework("Metal", .when(platforms: [.macOS, .iOS])),
                .linkedFramework("QuartzCore", .when(platforms: [.macOS, .iOS])),
            ]
        ),
        // The Khronos headers only: the loader is opened at run time, nothing links libvulkan.
        .target(name: "CVulkan", exclude: ["README.md"]),
        // Empty on Apple platforms, which draw with Metal.
        .target(name: "GPUCoreVulkan", dependencies: ["GPUCore", "CVulkan"]),
        .plugin(
            name: "CompileShaders",
            capability: .buildTool(),
            dependencies: ["CompileShadersTool"],
            path: "Plugins/CompileShaders"
        ),
        .executableTarget(name: "CompileShadersTool", path: "Tools/CompileShaders"),
        .testTarget(name: "GPUCoreTests", dependencies: ["GPUCore"]),
        .testTarget(name: "GPUCoreMetalTests", dependencies: ["GPUCore", "GPUCoreMetal"]),
        .testTarget(name: "GPUCoreVulkanTests", dependencies: ["GPUCore", "GPUCoreVulkan", "CVulkan"]),
    ]

    products += [
        .library(name: "GPUCoreMetal", targets: ["GPUCoreMetal"]),
        .library(name: "GPUCoreVulkan", targets: ["GPUCoreVulkan"]),
        .plugin(name: "CompileShaders", targets: ["CompileShaders"]),
    ]
}

let package = Package(
    name: "GPUCore",
    platforms: [.macOS(.v13), .iOS(.v15)],
    products: products,
    targets: targets,
    swiftLanguageModes: [.v6]
)
