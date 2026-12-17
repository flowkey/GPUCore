import Foundation
import PackagePlugin

/// Compiles each shader pair in `Shaders` to SPIR-V with `glslc`, into a `Vulkan<Name>Shaders` enum.
///
/// A pair is `<name>.vert` and `<name>.frag`. Without `glslc` the plugin compiles nothing, which only the Vulkan
/// backend misses.
@main
struct CompileShaders: BuildToolPlugin {
    func createBuildCommands(context: PluginContext, target: Target) throws -> [Command] {
        // A build tool plugin isn't told the destination, and on a Mac only an Android build uses Vulkan.
        #if os(macOS)
        guard ProcessInfo.processInfo.environment[EnvironmentVariable.androidBuild.rawValue] != nil else {
            return []
        }
        #endif

        guard let glslc = Self.glslc() else {
            let hint = "Set \(EnvironmentVariable.glslc.rawValue), \(EnvironmentVariable.androidNDKHome.rawValue) "
                + "or \(EnvironmentVariable.vulkanSDK.rawValue)."
            Diagnostics.warning("glslc wasn't found, so the Vulkan shaders aren't compiled. \(hint)")
            return []
        }

        let shaderDirectory = context.package.directoryURL.appending(path: "Shaders")
        let fileNames = try FileManager.default.contentsOfDirectory(atPath: shaderDirectory.path(percentEncoded: false))
        let vertexFileNames = fileNames.filter { $0.hasSuffix(".vert") }
        let shaderNames = vertexFileNames.map { String($0.dropLast(".vert".count)) }.sorted()

        let validator = glslc.deletingLastPathComponent().appending(path: "spirv-val")
        let hasValidator = FileManager.default.isExecutableFile(atPath: validator.path(percentEncoded: false))
        let tool = try context.tool(named: "CompileShadersTool").url

        return shaderNames.map { name in
            let vertex = shaderDirectory.appending(path: "\(name).vert")
            let fragment = shaderDirectory.appending(path: "\(name).frag")
            let typeName = "Vulkan\(name.prefix(1).uppercased())\(name.dropFirst())Shaders"
            let output = context.pluginWorkDirectoryURL.appending(path: "\(typeName).swift")

            return .buildCommand(
                displayName: "Compiling the \(name) shaders to SPIR-V",
                executable: tool,
                arguments: [
                    typeName,
                    output.path(percentEncoded: false),
                    glslc.path(percentEncoded: false),
                    hasValidator ? validator.path(percentEncoded: false) : "",
                    vertex.path(percentEncoded: false),
                    fragment.path(percentEncoded: false),
                ],
                inputFiles: [vertex, fragment],
                outputFiles: [output]
            )
        }
    }

    /// `GLSLC`, else the newest NDK's, else the Vulkan SDK's, else one on the `PATH`.
    private static func glslc() -> URL? {
        let environment = ProcessInfo.processInfo.environment
        if let path = environment[EnvironmentVariable.glslc.rawValue] {
            return URL(filePath: path)
        }

        let ndkCandidates = ndkDirectories(environment: environment).flatMap { glslcCandidates(inNDK: $0) }
        let vulkanSDKCandidates = glslcCandidates(inVulkanSDK: environment[EnvironmentVariable.vulkanSDK.rawValue])
        let pathCandidates = glslcCandidates(inPath: environment[EnvironmentVariable.path.rawValue])
        let candidates = ndkCandidates + vulkanSDKCandidates + pathCandidates
        return candidates.first { FileManager.default.isExecutableFile(atPath: $0.path(percentEncoded: false)) }
    }

    /// The Android SDKs named by the environment, then the default one in the user's Library.
    private static func androidSDKDirectories(environment: [String: String]) -> [URL] {
        let variables: [EnvironmentVariable] = [.androidHome, .androidSDKRoot]
        let configured = variables.compactMap { environment[$0.rawValue] }
        let home = FileManager.default.homeDirectoryForCurrentUser
        return configured.map { URL(filePath: $0) } + [home.appending(path: "Library/Android/sdk")]
    }

    /// The NDKs named by the environment, then every NDK in each Android SDK, newest first.
    private static func ndkDirectories(environment: [String: String]) -> [URL] {
        let variables: [EnvironmentVariable] = [.androidNDKHome, .androidNDKPath, .androidNDKRoot]
        let configured = variables.compactMap { environment[$0.rawValue] }
        let sdkDirectories = androidSDKDirectories(environment: environment)
        let installed = sdkDirectories.flatMap { subdirectoriesNewestFirst(of: $0.appending(path: "ndk")) }
        return configured.map { URL(filePath: $0) } + installed
    }

    /// `glslc` in each of the NDK's shader tool directories, newest first.
    private static func glslcCandidates(inNDK ndk: URL) -> [URL] {
        let toolDirectories = subdirectoriesNewestFirst(of: ndk.appending(path: "shader-tools"))
        return toolDirectories.map { $0.appending(path: "glslc") }
    }

    private static func glslcCandidates(inVulkanSDK vulkanSDK: String?) -> [URL] {
        guard let vulkanSDK else {
            return []
        }

        return [URL(filePath: vulkanSDK).appending(path: "bin/glslc")]
    }

    private static func glslcCandidates(inPath path: String?) -> [URL] {
        let directories = (path ?? "").split(separator: ":")
        return directories.map { URL(filePath: String($0)).appending(path: "glslc") }
    }

    /// The directory's subdirectories, sorted by their names' version numbers, highest first.
    private static func subdirectoriesNewestFirst(of directory: URL) -> [URL] {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: directory.path(percentEncoded: false))) ?? []
        let sortedNames = names.sorted { $0.compare($1, options: .numeric) == .orderedDescending }
        return sortedNames.map { directory.appending(path: $0) }
    }
}

/// The environment variables the plugin reads to decide whether to compile and to find `glslc`.
private enum EnvironmentVariable: String {
    case androidBuild = "ANDROID_BUILD"
    case glslc = "GLSLC"
    case vulkanSDK = "VULKAN_SDK"
    case path = "PATH"
    case androidHome = "ANDROID_HOME"
    case androidSDKRoot = "ANDROID_SDK_ROOT"
    case androidNDKHome = "ANDROID_NDK_HOME"
    case androidNDKPath = "ANDROID_NDK_PATH"
    case androidNDKRoot = "ANDROID_NDK_ROOT"
}
