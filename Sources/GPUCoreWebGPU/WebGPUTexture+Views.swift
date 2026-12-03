#if os(WASI)
import CWebGPU
import GPUCore

/// Textures the host made, such as a canvas's.
extension WebGPUTexture {
    /// A texture over the host's `texture`, which it adds a reference to and releases when it is deinitialized.
    ///
    /// The host's texture has one level and one sample. Its size and format are passed in, because a browser's bridge
    /// has no calls to ask a texture for them. It needs these WebGPU usages:
    /// - texture binding, copy source and copy destination, for every color texture
    /// - render attachment, for a `renderTarget`
    ///
    /// A color texture is `sampled`, because a pass only draws into a texture that keeps what it draws. Nil for a
    /// color texture that isn't sampled, a format this backend doesn't draw into, or a view that can't be made.
    public convenience init?(
        borrowing texture: WGPUTexture,
        width: Int,
        height: Int,
        format: GPUTextureFormat,
        usage: GPUTextureUsage
    ) {
        let isSampledColor = (format == .rgba8Unorm || format == .bgra8Unorm) && usage.contains(.sampled)
        let isStencilTarget = format == .stencil8 && usage == .renderTarget
        guard
            isSampledColor || isStencilTarget,
            let webGPUFormat = format.webGPUFormat,
            let extentWidth = UInt32(exactly: width),
            let extentHeight = UInt32(exactly: height),
            extentWidth > 0,
            extentHeight > 0,
            let view = levelView(of: texture, format: webGPUFormat, firstLevel: 0, levelCount: 1)
        else {
            return nil
        }

        let isRenderTarget = usage.contains(.renderTarget)
        let attachmentView = isRenderTarget
            ? levelView(of: texture, format: webGPUFormat, firstLevel: 0, levelCount: 1)
            : nil

        if isRenderTarget && attachmentView == nil {
            wgpuTextureViewRelease(view)
            return nil
        }

        let descriptor = GPUTextureDescriptor(
            width: width,
            height: height,
            format: format,
            isMipmapped: false,
            sampleCount: 1,
            usage: usage
        )

        wgpuTextureAddRef(texture)
        self.init(
            texture,
            view: view,
            attachmentView: attachmentView,
            extent: WGPUExtent3D(width: extentWidth, height: extentHeight, depthOrArrayLayers: 1),
            descriptor: descriptor
        )
    }
}

/// A 2D view of `levelCount` levels of `texture`, starting at `firstLevel`.
func levelView(
    of texture: WGPUTexture,
    format: WGPUTextureFormat,
    firstLevel: UInt32,
    levelCount: UInt32
) -> WGPUTextureView? {
    var descriptor = WGPUTextureViewDescriptor()
    descriptor.format = format
    descriptor.dimension = WGPUTextureViewDimension_2D
    descriptor.baseMipLevel = firstLevel
    descriptor.mipLevelCount = levelCount
    descriptor.baseArrayLayer = 0
    descriptor.arrayLayerCount = 1
    descriptor.aspect = WGPUTextureAspect_All

    return wgpuTextureCreateView(texture, &descriptor)
}
#endif
