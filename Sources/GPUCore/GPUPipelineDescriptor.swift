/// The shaders and fixed state of a render pipeline, which every backend maps.
///
/// Every pipeline draws triangle lists with no culling and counter-clockwise front faces. Its texture slots are
/// sampled in the fragment stage, and its uniform bytes are visible to both stages. `GPUShaderInterface` says where
/// the shaders find each input on each backend.
public struct GPUPipelineDescriptor<ShaderLibrary, Sampler> {
    public var library: ShaderLibrary
    public var vertexFunction: StaticString
    public var fragmentFunction: StaticString

    /// The layout of each vertex buffer slot, in slot order.
    ///
    /// Empty for a pipeline that makes its vertices in the shader.
    public var vertexBuffers: [GPUVertexBufferLayout]

    public var textureSlots: [GPUTextureSlot<Sampler>]

    /// The format of the targets the pipeline draws into. Each format needs its own pipeline.
    public var colorFormat: GPUTextureFormat
    /// 1, or 4 for passes into a multisampled color.
    public var sampleCount: Int
    public var colorOutput: GPUColorOutput

    /// Nil for passes without a stencil. Passes with one need a stencil state, even one that only keeps.
    public var stencil: GPUStencilState?

    public init(
        library: ShaderLibrary,
        vertexFunction: StaticString,
        fragmentFunction: StaticString,
        vertexBuffers: [GPUVertexBufferLayout],
        textureSlots: [GPUTextureSlot<Sampler>],
        colorFormat: GPUTextureFormat,
        sampleCount: Int,
        colorOutput: GPUColorOutput,
        stencil: GPUStencilState?
    ) {
        self.library = library
        self.vertexFunction = vertexFunction
        self.fragmentFunction = fragmentFunction
        self.vertexBuffers = vertexBuffers
        self.textureSlots = textureSlots
        self.colorFormat = colorFormat
        self.sampleCount = sampleCount
        self.colorOutput = colorOutput
        self.stencil = stencil
    }
}

/// A texture the fragment stage samples.
public struct GPUTextureSlot<Sampler> {
    /// The sampler fixed into the pipeline, which every binding of the slot is sampled with.
    ///
    /// A YCbCr-converting sampler must be fixed, because Vulkan builds it into the binding layout as an immutable
    /// sampler.
    public var fixedSampler: Sampler?

    public init(fixedSampler: Sampler?) {
        self.fixedSampler = fixedSampler
    }
}

/// A texture bound to a slot, with its sampler. A nil sampler means the slot's fixed sampler.
public struct GPUTextureBinding<Texture, Sampler> {
    public var texture: Texture
    public var sampler: Sampler?

    public init(texture: Texture, sampler: Sampler?) {
        self.texture = texture
        self.sampler = sampler
    }
}

/// What a pipeline does with the color its fragment shader returns.
public enum GPUColorOutput: Equatable, Sendable {
    /// Replaces the target's color.
    case replace
    /// Premultiplied color over the target's color, as source plus target times one minus source alpha.
    case premultipliedOver
    /// Writes no color, for pipelines that only change the stencil.
    case none
}

public enum GPUVertexFormat: Equatable, Sendable {
    case float32x2
    case float32x3
    case float32x4
    case uint32
}

public struct GPUVertexAttribute: Equatable, Sendable {
    /// The shader location, the same number in every shader language.
    public var location: Int
    public var format: GPUVertexFormat
    public var offset: Int

    public init(location: Int, format: GPUVertexFormat, offset: Int) {
        self.location = location
        self.format = format
        self.offset = offset
    }
}

/// The layout of one vertex buffer slot of a pipeline.
public struct GPUVertexBufferLayout: Equatable, Sendable {
    public var stride: Int
    public var stepsPerInstance: Bool
    public var attributes: [GPUVertexAttribute]

    public init(stride: Int, stepsPerInstance: Bool, attributes: [GPUVertexAttribute]) {
        self.stride = stride
        self.stepsPerInstance = stepsPerInstance
        self.attributes = attributes
    }
}

/// What a stencil test does to a sample that passes it.
public enum GPUStencilOperation: Equatable, Sendable {
    case keep
    case zero
    case incrementWrap
    case decrementWrap
}

/// The stencil test against reference 0.
public enum GPUStencilComparison: Equatable, Sendable {
    case always
    case notEqual
}

/// The stencil state of one face. Samples failing the test keep the stencil.
public struct GPUStencilFace: Equatable, Sendable {
    public var comparison: GPUStencilComparison
    public var passOperation: GPUStencilOperation

    public init(comparison: GPUStencilComparison, passOperation: GPUStencilOperation) {
        self.comparison = comparison
        self.passOperation = passOperation
    }
}

/// The stencil test of a pipeline, with read mask 0xFF and reference 0.
public struct GPUStencilState: Equatable, Sendable {
    public var writeMask: UInt8
    public var front: GPUStencilFace
    public var back: GPUStencilFace

    public init(writeMask: UInt8, front: GPUStencilFace, back: GPUStencilFace) {
        self.writeMask = writeMask
        self.front = front
        self.back = back
    }
}
