#if os(WASI)
import CWebGPU
import GPUCore

/// A vertex buffer.
///
/// It is released, not destroyed, when it goes. A frame still recording may use it, and WebGPU keeps it alive for
/// the commands that do.
public final class WebGPUBuffer: GPUBuffer {
    public let buffer: WGPUBuffer
    public let byteCount: Int

    init(_ buffer: WGPUBuffer, byteCount: Int) {
        self.buffer = buffer
        self.byteCount = byteCount
    }

    deinit {
        wgpuBufferRelease(buffer)
    }
}

public final class WebGPUTexture: GPUTexture {
    public let texture: WGPUTexture
    /// Every level, for sampling.
    public let view: WGPUTextureView
    /// Level 0 alone, which passes draw into. Nil for a texture that isn't a render target.
    let attachmentView: WGPUTextureView?

    /// The size WebGPU copies take.
    let extent: WGPUExtent3D
    let isSampled: Bool

    public let width: Int
    public let height: Int
    public let format: GPUTextureFormat
    public let mipLevelCount: Int
    public let sampleCount: Int

    init(
        _ texture: WGPUTexture,
        view: WGPUTextureView,
        attachmentView: WGPUTextureView?,
        extent: WGPUExtent3D,
        descriptor: GPUTextureDescriptor
    ) {
        self.texture = texture
        self.view = view
        self.attachmentView = attachmentView

        self.extent = extent
        isSampled = descriptor.usage.contains(.sampled)

        width = descriptor.width
        height = descriptor.height
        format = descriptor.format
        mipLevelCount = descriptor.mipLevelCount
        sampleCount = descriptor.sampleCount
    }

    deinit {
        if let attachmentView {
            wgpuTextureViewRelease(attachmentView)
        }

        wgpuTextureViewRelease(view)
        wgpuTextureRelease(texture)
    }
}

public final class WebGPUSampler {
    public let sampler: WGPUSampler

    init(_ sampler: WGPUSampler) {
        self.sampler = sampler
    }

    deinit {
        wgpuSamplerRelease(sampler)
    }
}

/// Shaders compiled from WGSL source.
public final class WebGPUShaderLibrary {
    public let module: WGPUShaderModule

    init(_ module: WGPUShaderModule) {
        self.module = module
    }

    deinit {
        wgpuShaderModuleRelease(module)
    }
}

/// A render pipeline, its vertex buffers, and the layout and fixed samplers of its texture slots.
public final class WebGPUPipeline {
    let pipeline: WGPURenderPipeline
    /// What draws check the bound buffers against.
    let vertexBuffers: [GPUVertexBufferLayout]
    /// The layout of bind group 1. Nil for a pipeline without texture slots.
    let textureLayout: WGPUBindGroupLayout?
    let fixedSamplers: [WebGPUSampler?]
    let attachmentFormats: WebGPUAttachmentFormats

    init(
        _ pipeline: WGPURenderPipeline,
        vertexBuffers: [GPUVertexBufferLayout],
        textureLayout: WGPUBindGroupLayout?,
        fixedSamplers: [WebGPUSampler?],
        attachmentFormats: WebGPUAttachmentFormats
    ) {
        self.pipeline = pipeline
        self.vertexBuffers = vertexBuffers
        self.textureLayout = textureLayout
        self.fixedSamplers = fixedSamplers
        self.attachmentFormats = attachmentFormats
    }

    deinit {
        if let textureLayout {
            wgpuBindGroupLayoutRelease(textureLayout)
        }

        wgpuRenderPipelineRelease(pipeline)
    }
}

/// A surface the host made for a canvas or a window, and how the device last configured it.
public final class WebGPUSurface {
    public let surface: WGPUSurface
    /// The size of the canvas or window in pixels, which the host keeps up to date.
    public var pixelSize: GPUPixelSize?
    var configuredSize: GPUPixelSize?
    var configuredFormat: GPUTextureFormat?

    public init(_ surface: WGPUSurface, pixelSize: GPUPixelSize?) {
        self.surface = surface
        self.pixelSize = pixelSize
    }
}

/// The texture a surface handed out for one frame.
public final class WebGPUDrawable: GPUDrawable {
    let texture: WGPUTexture
    let view: WGPUTextureView

    public let width: Int
    public let height: Int
    public let format: GPUTextureFormat
    /// The browser and the window system turn canvases and windows themselves.
    public let quarterTurns = 0

    init(_ texture: WGPUTexture, view: WGPUTextureView, size: GPUPixelSize, format: GPUTextureFormat) {
        self.texture = texture
        self.view = view
        width = size.width
        height = size.height
        self.format = format
    }

    deinit {
        wgpuTextureViewRelease(view)
        wgpuTextureRelease(texture)
    }
}

extension GPUTextureFormat {
    /// Nil for the one- and two-channel formats. WebGPU can't swizzle them into the channels other backends sample.
    var webGPUFormat: WGPUTextureFormat? {
        switch self {
        case .rgba8Unorm: WGPUTextureFormat_RGBA8Unorm
        case .bgra8Unorm: WGPUTextureFormat_BGRA8Unorm
        case .stencil8: WGPUTextureFormat_Stencil8
        case .luminanceAlpha8Unorm, .alpha8Unorm: nil
        }
    }

    /// Nil for the formats a pipeline can't draw color into.
    var webGPUColorFormat: WGPUTextureFormat? {
        self == .stencil8 ? nil : webGPUFormat
    }

    /// The color format of a surface. Nil for a format GPUCore doesn't draw into.
    init?(surfaceFormat: WGPUTextureFormat) {
        switch surfaceFormat {
        case WGPUTextureFormat_RGBA8Unorm: self = .rgba8Unorm
        case WGPUTextureFormat_BGRA8Unorm: self = .bgra8Unorm
        default: return nil
        }
    }
}
#endif
