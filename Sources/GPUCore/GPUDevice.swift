/// A GPU device and the frame it records, with Metal, Vulkan or WebGPU behind one interface.
///
/// A device is used by one thread at a time. Several devices may share one underlying device and queue, so two
/// renderers can draw into each other's textures.
///
/// Writes, uploads, copies and mipmap generation may be called at any time. They run in call order, before the passes
/// of the next frame that ends. Resources stay alive until the frames that use them have finished.
///
/// A frame is `beginFrame`, any number of passes, and `endFrame`. Each pass is `beginPass`, state and draws, and
/// `endPass`. A later pass sees what earlier passes drew.
public protocol GPUDevice: AnyObject {
    associatedtype Buffer: GPUBuffer
    associatedtype Texture: GPUTexture
    associatedtype Sampler: AnyObject
    associatedtype Pipeline: AnyObject
    associatedtype Drawable: GPUDrawable

    /// Compiled shader code, which each backend makes from its own shader language.
    associatedtype ShaderLibrary: AnyObject

    /// The source of drawables, such as a `CAMetalLayer`, a Vulkan window surface or a WebGPU canvas.
    associatedtype Surface: AnyObject

    /// The largest width and height of a texture.
    var maximumTextureSize: Int { get }

    /// A device-local buffer for vertices. Nil when the device refuses it.
    func makeBuffer(byteCount: Int) -> Buffer?

    /// Copies `bytes` to `byteOffset` of `buffer` before the next frame's passes.
    ///
    /// The caller may reuse `bytes` as soon as this returns. Offset and count are multiples of 4. A write that doesn't
    /// fit the buffer is dropped.
    func write(_ bytes: UnsafeRawBufferPointer, to buffer: Buffer, at byteOffset: Int)

    /// Copies the first `byteCount` bytes of `source` to the start of `destination` before the next frame's passes.
    func copy(_ source: Buffer, to destination: Buffer, byteCount: Int)

    /// A texture with undefined contents. Nil when the descriptor is invalid or the device refuses it.
    func makeTexture(_ descriptor: GPUTextureDescriptor) -> Texture?

    /// Replaces level 0 of `texture` with `pixels`, in rows `bytesPerRow` apart, and regenerates its other levels.
    ///
    /// Pixels that don't cover the texture are ignored.
    func replacePixels(of texture: Texture, with pixels: UnsafeRawBufferPointer, bytesPerRow: Int)

    /// Copies level 0 of `source` into level 0 of `destination`, which has the same size and format.
    func copy(_ source: Texture, to destination: Texture)
    /// Makes every level of `texture` after the first from level 0.
    func generateMipmaps(of texture: Texture)

    /// Level 0 of a sampled texture as R, G, B, A bytes, top row first.
    ///
    /// Runs the pending uploads and waits for the GPU. Nil where the backend cannot wait, as in a browser.
    func readPixels(of texture: Texture) -> [UInt8]?

    /// A sampler, or nil when the device refuses it.
    func makeSampler(_ descriptor: GPUSamplerDescriptor) -> Sampler?
    /// A pipeline, or nil when the device refuses its shaders or state.
    func makePipeline(_ descriptor: GPUPipelineDescriptor<ShaderLibrary, Sampler>) -> Pipeline?

    /// The size of the surface's drawables in pixels, as the window or layer reports it. Nil when unknown.
    func pixelSize(of surface: Surface) -> GPUPixelSize?
    /// Waits for the frames drawing to `surface` and lets go of everything made for it, so its window can go.
    func releaseSurface(_ surface: Surface)

    /// Starts a frame. Waits while the earlier frames in flight occupy every frame slot.
    func beginFrame() throws(GPUError)

    /// The surface's next drawable of `size`, presented when the frame ends. At most one per frame.
    ///
    /// A surface whose size changed or went out of date is configured again first. When there is no drawable to draw
    /// into now, this throws `surfaceUnavailable` and the caller draws the frame later.
    func nextDrawable(of surface: Surface, size: GPUPixelSize) throws(GPUError) -> Drawable

    /// Submits the frame after the pending uploads, and presents its drawable. Does not wait for the GPU.
    func endFrame() throws(GPUError)

    func beginPass(_ pass: GPURenderPass<Texture, Drawable>) throws(GPUError)
    func setPipeline(_ pipeline: Pipeline)
    func setVertexBuffer(_ buffer: Buffer, offset: Int, slot: Int)
    /// Binds the textures of the pipeline's texture slots, in their order.
    func setTextures(_ bindings: [GPUTextureBinding<Texture, Sampler>])

    /// Uniforms for the next draws, in the vertex and fragment stages.
    ///
    /// At most `GPUShaderInterface.maximumUniformByteCount` bytes. The bytes after them read as zero, so a call with no
    /// bytes zeroes every uniform.
    func setUniformBytes(_ bytes: UnsafeRawBufferPointer)

    /// The pixels clip space maps onto, in the pass target before any rotation of the drawable.
    ///
    /// It isn't clipped to the pass's area. Vertices in the clip space of the whole target then land where they
    /// belong in a pass that draws only part of it.
    func setViewport(_ viewport: GPUPixelRectangle)

    /// The pixels draws may change, in the pass target before any rotation of the drawable.
    ///
    /// It is clipped to the pass's area.
    func setScissor(_ scissor: GPUPixelRectangle)

    /// Draws triangle lists. Draws with counts or firsts out of range are skipped.
    func draw(vertexCount: Int, instanceCount: Int, firstVertex: Int, firstInstance: Int)
    func endPass()

    /// Runs `action` on this device's thread once every frame submitted so far has finished on the GPU.
    func afterSubmittedFrames(_ action: @escaping () -> Void)
    /// Waits for the GPU and frees everything released so far.
    func waitUntilIdle()

    /// The GPU time of the frames that have finished so far. Nil where the device has no timestamps.
    ///
    /// Reading it never waits for frames still running.
    var frameTimes: GPUFrameTimes? { get }
}

/// How long finished frames took on the GPU.
public struct GPUFrameTimes: Equatable, Sendable {
    public var frameCount: Int
    public var totalNanoseconds: UInt64
    public var lastFrameNanoseconds: UInt64

    public init(frameCount: Int, totalNanoseconds: UInt64, lastFrameNanoseconds: UInt64) {
        self.frameCount = frameCount
        self.totalNanoseconds = totalNanoseconds
        self.lastFrameNanoseconds = lastFrameNanoseconds
    }
}

/// Why a frame could not be drawn.
public enum GPUError: Error, Equatable {
    /// The device is gone and must be made again.
    case deviceLost
    /// The surface has no drawable now, because it was lost, is being resized, or isn't ready.
    case surfaceUnavailable
    /// The device refused memory or an object the frame needs.
    case outOfMemory
    /// The call was out of order or its arguments were invalid, such as a pass outside a frame.
    case invalidUse
}
