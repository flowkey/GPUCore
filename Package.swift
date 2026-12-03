// swift-tools-version: 6.2
import PackageDescription

/// Whether to build for Embedded Swift, as a wasm module does.
///
/// `GPUCORE_EMBEDDED=1` compiles the neutral and WebGPU modules in Embedded mode. It leaves out the Metal and Vulkan
/// backends, the shader plugin and the tests, which need the full Swift runtime.
///
/// The Embedded standard library is built for macOS 14 and iOS 18, so an Embedded build for an Apple host targets
/// those.
let isEmbedded = Context.environment["GPUCORE_EMBEDDED"] == "1"

let swiftSettings: [SwiftSetting] = isEmbedded ? [.enableExperimentalFeature("Embedded")] : []

let embeddedTargets: [Target] = [
    .target(name: "GPUCore", swiftSettings: swiftSettings),
    // Dawn's webgpu.h and its wrappers. Nothing is linked, because a wasm module imports the functions it calls.
    .systemLibrary(name: "CWebGPU", path: "Sources/CWebGPU"),
    // Empty everywhere but wasm, because only the browser draws with WebGPU.
    .target(name: "GPUCoreWebGPU", dependencies: ["GPUCore", "CWebGPU"], swiftSettings: swiftSettings),
]

let runtimeTargets: [Target] = [
    // Empty on platforms without Metal.
    .target(
        name: "GPUCoreMetal",
        dependencies: ["GPUCore"],
        linkerSettings: [
            .linkedFramework("Metal", .when(platforms: [.macOS, .iOS])),
            .linkedFramework("QuartzCore", .when(platforms: [.macOS, .iOS])),
        ]
    ),

    // The Khronos headers and the static inline wrappers. The loader is opened at run time, so nothing links libvulkan.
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
    .testTarget(
        name: "GPUCoreVulkanTests",
        dependencies: ["GPUCore", "GPUCoreVulkan", "CVulkan"],
        // The GLSL its SPIR-V tables were compiled from.
        exclude: ["Shaders"]
    ),
]

let embeddedProducts: [Product] = [
    .library(name: "GPUCore", targets: ["GPUCore"]),
    .library(name: "GPUCoreWebGPU", targets: ["GPUCoreWebGPU"]),
]

let runtimeProducts: [Product] = [
    .library(name: "GPUCoreMetal", targets: ["GPUCoreMetal"]),
    .library(name: "GPUCoreVulkan", targets: ["GPUCoreVulkan"]),
    .plugin(name: "CompileShaders", targets: ["CompileShaders"]),
]

let package = Package(
    name: "GPUCore",
    platforms: isEmbedded ? [.macOS(.v14), .iOS(.v18)] : [.macOS(.v13), .iOS(.v15)],
    products: isEmbedded ? embeddedProducts : embeddedProducts + runtimeProducts,
    targets: isEmbedded ? embeddedTargets : embeddedTargets + runtimeTargets,
    swiftLanguageModes: [.v6]
)
