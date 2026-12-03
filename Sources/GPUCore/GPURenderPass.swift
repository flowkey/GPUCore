/// One render pass, with what it draws into and how it starts.
///
/// A stencil is cleared to 0 at the start of the pass and discarded at its end. So is a multisampled color.
/// The viewport starts as the whole target and the scissor as the pass's area.
public struct GPURenderPass<Texture, Drawable> {
    public var target: GPURenderTarget<Texture, Drawable>
    /// A multisampled render target the pass draws into, resolved into `target` at its end.
    public var multisampledColor: Texture?
    public var stencil: Texture?

    /// The color the pass clears its area to. Nil keeps what the target holds.
    public var clearColor: GPUColor?

    /// The pixels the pass draws into, or nil for the whole target.
    ///
    /// With a clear color, the target outside the area is undefined afterwards, because some backends clear whole
    /// targets.
    public var area: GPUPixelRectangle?

    public init(
        target: GPURenderTarget<Texture, Drawable>,
        multisampledColor: Texture?,
        stencil: Texture?,
        clearColor: GPUColor?,
        area: GPUPixelRectangle?
    ) {
        self.target = target
        self.multisampledColor = multisampledColor
        self.stencil = stencil
        self.clearColor = clearColor
        self.area = area
    }
}

/// What a pass draws into.
public enum GPURenderTarget<Texture, Drawable> {
    /// A texture that is both `sampled` and a render target, which later passes and frames can sample.
    case texture(Texture)
    /// The frame's drawable, presented when the frame ends.
    case drawable(Drawable)
}

/// Where shaders find a pipeline's inputs on each backend.
///
/// Clip space has y up and the viewport's origin is top left on every backend, as in Metal and WebGPU. The Vulkan
/// backend flips its viewports to match.
///
/// Vertex buffer slot n is Metal buffer index n, Vulkan binding n and WebGPU vertex buffer n.
///
/// Vertex attribute location n is Metal's `[[attribute(n)]]`, GLSL's `layout(location = n)` and WGSL's
/// `@location(n)`.
///
/// Texture slot n is Metal texture n with sampler n, and Vulkan set 0 binding n as a combined image sampler. In WebGPU
/// it is group 1, with the texture at binding 2n and its sampler at binding 2n + 1.
///
/// Uniform bytes are Metal buffer index `metalUniformBufferIndex` in both stages, and Vulkan push constants at offset
/// 0. In WebGPU they are group 0 binding 0, a uniform buffer bound at a dynamic offset in steps of
/// `webGPUUniformSlotByteCount`.
public enum GPUShaderInterface {
    /// Vulkan guarantees 128 bytes of push constants.
    public static let maximumUniformByteCount = 128
    /// Above the vertex buffer slots a pipeline uses.
    public static let metalUniformBufferIndex = 16
    /// WebGPU's minimum uniform buffer offset alignment.
    public static let webGPUUniformSlotByteCount = 256
}
