import CWebGPU
import GPUCore

/// Surfaces and their drawables.
extension WebGPUDevice {
    public func pixelSize(of surface: WebGPUSurface) -> GPUPixelSize? {
        surface.pixelSize
    }

    /// Unconfigures the surface, so it is configured again before it is next drawn to.
    ///
    /// Nothing waits, because WebGPU keeps the surface's textures alive for the frames using them. A browser's
    /// bridge has no unconfigure call, and its canvas lets go of its textures itself.
    ///
    /// A frame drawing to the surface lets go of its texture first, and presents nothing.
    public func releaseSurface(_ surface: WebGPUSurface) {
        if frame?.surface === surface {
            frame?.surface = nil
            frame?.drawable = nil
        }

        #if !os(WASI)
        if surface.configuredSize != nil {
            wgpuSurfaceUnconfigure(surface.surface)
        }
        #endif

        surface.configuredSize = nil
        surface.configuredFormat = nil
    }

    /// Configures the surface first when its size changed, and again when its texture is out of date.
    ///
    /// Throws `surfaceUnavailable` when the surface still has no texture to draw into.
    public func nextDrawable(of surface: WebGPUSurface, size: GPUPixelSize) throws(GPUError) -> WebGPUDrawable {
        guard
            let frame,
            frame.drawable == nil,
            let width = UInt32(exactly: size.width),
            let height = UInt32(exactly: size.height),
            width > 0,
            height > 0
        else {
            throw .invalidUse
        }

        if surface.configuredSize != size {
            configure(surface, width: width, height: height)
            surface.configuredSize = size
        }

        var surfaceTexture = currentTexture(of: surface)
        if surfaceTexture.status == WGPUSurfaceGetCurrentTextureStatus_Outdated {
            configure(surface, width: width, height: height)
            surfaceTexture = currentTexture(of: surface)
        }

        guard
            Self.usableStatuses.contains(surfaceTexture.status),
            let texture = surfaceTexture.texture,
            let format = surface.configuredFormat,
            let webGPUFormat = format.webGPUFormat,
            let view = levelView(of: texture, format: webGPUFormat, firstLevel: 0, levelCount: 1)
        else {
            if let texture = surfaceTexture.texture {
                wgpuTextureRelease(texture)
            }

            surface.configuredSize = nil
            throw .surfaceUnavailable
        }

        let drawable = WebGPUDrawable(texture, view: view, size: size, format: format)
        self.frame?.drawable = drawable
        self.frame?.surface = surface
        return drawable
    }

    /// Releases the texture of a surface texture that isn't usable.
    private func currentTexture(of surface: WebGPUSurface) -> WGPUSurfaceTexture {
        var surfaceTexture = WGPUSurfaceTexture()
        wgpuSurfaceGetCurrentTexture(surface.surface, &surfaceTexture)
        if Self.usableStatuses.contains(surfaceTexture.status) {
            return surfaceTexture
        }

        if let texture = surfaceTexture.texture {
            wgpuTextureRelease(texture)
        }

        surfaceTexture.texture = nil
        return surfaceTexture
    }

    private static let usableStatuses = [
        WGPUSurfaceGetCurrentTextureStatus_SuccessOptimal,
        WGPUSurfaceGetCurrentTextureStatus_SuccessSuboptimal,
    ]

    /// Takes BGRA8 or RGBA8, in the adapter's order of preference, with premultiplied alpha where offered.
    private func configure(_ surface: WebGPUSurface, width: UInt32, height: UInt32) {
        let (format, alphaMode) = preferredConfiguration(of: surface)

        var configuration = WGPUSurfaceConfiguration()
        configuration.device = device
        configuration.format = format
        configuration.usage = WGPUTextureUsage_RenderAttachment
        configuration.width = width
        configuration.height = height
        configuration.alphaMode = alphaMode
        configuration.presentMode = WGPUPresentMode_Fifo

        wgpuSurfaceConfigure(surface.surface, &configuration)
        surface.configuredFormat = GPUTextureFormat(surfaceFormat: format)
    }

    /// A surface without an adapter to ask is premultiplied BGRA8, which every canvas accepts.
    private func preferredConfiguration(
        of surface: WebGPUSurface
    ) -> (format: WGPUTextureFormat, alphaMode: WGPUCompositeAlphaMode) {
        var capabilities = WGPUSurfaceCapabilities()
        guard
            let adapter,
            wgpuSurfaceGetCapabilities(surface.surface, adapter, &capabilities) == WGPUStatus_Success
        else {
            return (WGPUTextureFormat_BGRA8Unorm, WGPUCompositeAlphaMode_Premultiplied)
        }

        defer {
            wgpuSurfaceCapabilitiesFreeMembers(capabilities)
        }

        let formats = UnsafeBufferPointer(start: capabilities.formats, count: max(capabilities.formatCount, 0))
        let format = formats.first { GPUTextureFormat(surfaceFormat: $0) != nil } ?? WGPUTextureFormat_BGRA8Unorm
        let alphaModes = UnsafeBufferPointer(start: capabilities.alphaModes, count: max(capabilities.alphaModeCount, 0))
        let premultiplies = alphaModes.contains(WGPUCompositeAlphaMode_Premultiplied)
        return (format, premultiplies ? WGPUCompositeAlphaMode_Premultiplied : WGPUCompositeAlphaMode_Auto)
    }
}
