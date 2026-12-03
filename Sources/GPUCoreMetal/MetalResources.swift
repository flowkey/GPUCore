#if canImport(Metal)
import GPUCore
import Metal
import QuartzCore

/// A device-local buffer. Command buffers retain it, so it lives until the frames using it have finished.
public final class MetalBuffer: GPUBuffer {
    public let buffer: any MTLBuffer
    public var byteCount: Int { buffer.length }

    init(_ buffer: any MTLBuffer) {
        self.buffer = buffer
    }
}

/// Buffers are told apart by identity, as `UploadQueue` tracks the ranges written to each.
extension MetalBuffer: Hashable {
    public static func == (left: MetalBuffer, right: MetalBuffer) -> Bool {
        left === right
    }

    public func hash(into hasher: inout Hasher) {
        hasher.combine(ObjectIdentifier(self))
    }
}

public final class MetalTexture: GPUTexture {
    public let texture: any MTLTexture
    /// What shaders sample. It is `texture` itself, or a view that swizzles its channels.
    ///
    /// Metal refuses a swizzle on a render target, so the swizzle goes on a view.
    public let sampledTexture: any MTLTexture

    public let format: GPUTextureFormat
    let isSampled: Bool

    public var width: Int { texture.width }
    public var height: Int { texture.height }
    public var mipLevelCount: Int { texture.mipmapLevelCount }
    public var sampleCount: Int { texture.sampleCount }
    var isRenderTarget: Bool { texture.usage.contains(.renderTarget) }

    /// Wraps a texture another renderer made on the same device.
    ///
    /// Nil when its pixel format isn't `format`'s, or when it is sampled but multisampled, a stencil or not readable by
    /// shaders.
    public init?(_ texture: any MTLTexture, sampledTexture: any MTLTexture, format: GPUTextureFormat, isSampled: Bool) {
        let isSampleable = texture.sampleCount == 1 && texture.usage.contains(.shaderRead) && format != .stencil8
        let samplingFits = isSampleable || !isSampled
        guard texture.pixelFormat == format.metalPixelFormat, samplingFits else {
            return nil
        }

        self.texture = texture
        self.sampledTexture = sampledTexture
        self.format = format
        self.isSampled = isSampled
    }
}

/// Textures are told apart by identity, as `UploadQueue` tracks the rows written to each.
extension MetalTexture: Hashable {
    public static func == (left: MetalTexture, right: MetalTexture) -> Bool {
        left === right
    }

    public func hash(into hasher: inout Hasher) {
        hasher.combine(ObjectIdentifier(self))
    }
}

/// Where a staged upload goes.
///
/// A texture's rows are staged tightly packed, so a byte offset into it is a row times the row's packed byte count.
enum MetalUploadDestination: Hashable {
    case buffer(MetalBuffer)
    case texture(MetalTexture)
}

public final class MetalSampler {
    public let sampler: any MTLSamplerState

    init(_ sampler: any MTLSamplerState) {
        self.sampler = sampler
    }
}

/// Shaders compiled from MSL source.
public final class MetalShaderLibrary {
    public let library: any MTLLibrary

    init(_ library: any MTLLibrary) {
        self.library = library
    }
}

/// A render pipeline state with the stencil state and fixed samplers it draws with.
///
/// Metal keeps the three apart, and a draw needs all of them.
public final class MetalPipeline {
    let renderState: any MTLRenderPipelineState
    let stencilState: (any MTLDepthStencilState)?
    let fixedSamplers: [MetalSampler?]
    let vertexBuffers: [GPUVertexBufferLayout]
    let attachmentFormats: MetalAttachmentFormats

    init(
        renderState: any MTLRenderPipelineState,
        stencilState: (any MTLDepthStencilState)?,
        fixedSamplers: [MetalSampler?],
        vertexBuffers: [GPUVertexBufferLayout],
        attachmentFormats: MetalAttachmentFormats
    ) {
        self.renderState = renderState
        self.stencilState = stencilState
        self.fixedSamplers = fixedSamplers
        self.vertexBuffers = vertexBuffers
        self.attachmentFormats = attachmentFormats
    }
}

/// What a pipeline is made for and a pass draws into. Metal aborts a draw whose pipeline doesn't match its pass.
struct MetalAttachmentFormats: Equatable {
    var colorFormat: GPUTextureFormat
    var sampleCount: Int
    var hasStencil: Bool
}

/// A drawable of a `CAMetalLayer`, presented when its frame ends.
public final class MetalDrawable: GPUDrawable {
    public let drawable: any CAMetalDrawable
    public let format: GPUTextureFormat
    public var width: Int { drawable.texture.width }
    public var height: Int { drawable.texture.height }
    /// Core Animation turns layers itself.
    public let quarterTurns = 0

    init(_ drawable: any CAMetalDrawable, format: GPUTextureFormat) {
        self.drawable = drawable
        self.format = format
    }
}

extension GPUTextureFormat {
    /// Luminance-alpha is stored as RG8 and alpha as R8, swizzled when sampled, so both can also be drawn into.
    var metalPixelFormat: MTLPixelFormat {
        switch self {
        case .rgba8Unorm: .rgba8Unorm
        case .bgra8Unorm: .bgra8Unorm
        case .luminanceAlpha8Unorm: .rg8Unorm
        case .alpha8Unorm: .r8Unorm
        case .stencil8: .stencil8
        }
    }

    /// Nil for the formats sampled as they are.
    var metalSwizzle: MTLTextureSwizzleChannels? {
        switch self {
        case .luminanceAlpha8Unorm: MTLTextureSwizzleChannels(red: .red, green: .red, blue: .red, alpha: .green)
        case .alpha8Unorm: MTLTextureSwizzleChannels(red: .zero, green: .zero, blue: .zero, alpha: .red)
        case .rgba8Unorm, .bgra8Unorm, .stencil8: nil
        }
    }
}
#endif
