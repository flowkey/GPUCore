#if os(WASI)
import CWebGPU
import GPUCore

/// Buffers, textures and samplers, and their transfers.
extension WebGPUDevice {
    public func makeBuffer(byteCount: Int) -> WebGPUBuffer? {
        guard byteCount > 0, let size = UInt64(exactly: byteCount) else {
            return nil
        }

        var descriptor = WGPUBufferDescriptor()
        descriptor.usage = WGPUBufferUsage_Vertex | WGPUBufferUsage_CopyDst | WGPUBufferUsage_CopySrc
        descriptor.size = size

        return wgpuDeviceCreateBuffer(device, &descriptor).map { WebGPUBuffer($0, byteCount: byteCount) }
    }

    /// WebGPU writes only whole multiples of 4 bytes.
    public func write(_ bytes: UnsafeRawBufferPointer, to buffer: WebGPUBuffer, at byteOffset: Int) {
        let (endOffset, overflowed) = byteOffset.addingReportingOverflow(bytes.count)
        let isAligned = byteOffset % 4 == 0 && bytes.count % 4 == 0
        if byteOffset < 0 || overflowed || endOffset > buffer.byteCount || !isAligned {
            return
        }

        guard let baseAddress = bytes.baseAddress, let offset = UInt64(exactly: byteOffset) else {
            return
        }

        wgpuQueueWriteBuffer(queue, buffer.buffer, offset, baseAddress, bytes.count)
    }

    /// Submitted on its own, so the copy runs after earlier writes and before later ones.
    public func copy(_ source: WebGPUBuffer, to destination: WebGPUBuffer, byteCount: Int) {
        guard
            byteCount > 0,
            byteCount % 4 == 0,
            byteCount <= source.byteCount,
            byteCount <= destination.byteCount,
            let size = UInt64(exactly: byteCount),
            let encoder = wgpuDeviceCreateCommandEncoder(device, nil)
        else {
            return
        }

        wgpuCommandEncoderCopyBufferToBuffer(encoder, source.buffer, 0, destination.buffer, 0, size)
        submit(encoder)
    }

    public func makeTexture(_ descriptor: GPUTextureDescriptor) -> WebGPUTexture? {
        let isSampled = descriptor.usage.contains(.sampled)
        let isRenderTarget = descriptor.usage.contains(.renderTarget)
        let multisampledFitsUsage = isRenderTarget && !isSampled && !descriptor.isMipmapped

        let samplesFitUsage = descriptor.sampleCount == 1 || (descriptor.sampleCount == 4 && multisampledFitsUsage)
        let formatFitsUsage = descriptor.format == .stencil8 ? isRenderTarget && !isSampled : true
        guard
            let format = descriptor.format.webGPUFormat,
            let width = UInt32(exactly: descriptor.width),
            let height = UInt32(exactly: descriptor.height),
            let mipLevelCount = UInt32(exactly: descriptor.mipLevelCount),
            width > 0,
            height > 0,
            descriptor.width <= maximumTextureSize,
            descriptor.height <= maximumTextureSize,
            isSampled || isRenderTarget,
            samplesFitUsage,
            formatFitsUsage
        else {
            return nil
        }

        // Mipmaps are drawn level by level, so a mipmapped texture is a render target too.
        let drawsLevels = isRenderTarget || descriptor.isMipmapped
        let sampledUsage = isSampled ? WGPUTextureUsage_TextureBinding | WGPUTextureUsage_CopyDst : 0
        let copyUsage = isSampled ? WGPUTextureUsage_CopySrc : 0
        let renderTargetUsage = drawsLevels ? WGPUTextureUsage_RenderAttachment : 0

        var textureDescriptor = WGPUTextureDescriptor()
        textureDescriptor.usage = sampledUsage | copyUsage | renderTargetUsage
        textureDescriptor.dimension = WGPUTextureDimension_2D
        textureDescriptor.size = WGPUExtent3D(width: width, height: height, depthOrArrayLayers: 1)
        textureDescriptor.format = format
        textureDescriptor.mipLevelCount = mipLevelCount
        textureDescriptor.sampleCount = descriptor.sampleCount == 4 ? 4 : 1

        guard let texture = wgpuDeviceCreateTexture(device, &textureDescriptor) else {
            return nil
        }

        guard let view = levelView(of: texture, format: format, firstLevel: 0, levelCount: mipLevelCount) else {
            wgpuTextureRelease(texture)
            return nil
        }

        let attachmentView = isRenderTarget ? levelView(of: texture, format: format, firstLevel: 0, levelCount: 1) : nil
        if isRenderTarget && attachmentView == nil {
            wgpuTextureViewRelease(view)
            wgpuTextureRelease(texture)
            return nil
        }

        return WebGPUTexture(
            texture,
            view: view,
            attachmentView: attachmentView,
            extent: textureDescriptor.size,
            descriptor: descriptor
        )
    }

    /// Drops pixels whose rows aren't a whole number of pixels apart, as the Metal backend does.
    public func replacePixels(of texture: WebGPUTexture, with pixels: UnsafeRawBufferPointer, bytesPerRow: Int) {
        let bytesPerPixel = texture.format.bytesPerPixel
        let (packedBytesPerRow, overflowed) = texture.width.multipliedReportingOverflow(by: bytesPerPixel)
        if overflowed {
            return
        }

        guard
            texture.isSampled,
            bytesPerRow % bytesPerPixel == 0,
            pixels.holdsRows(texture.height, bytesPerRow: bytesPerRow, packedBytesPerRow: packedBytesPerRow),
            let baseAddress = pixels.baseAddress,
            let rowStride = UInt32(exactly: bytesPerRow)
        else {
            return
        }

        var destination = WGPUTexelCopyTextureInfo()
        destination.texture = texture.texture
        destination.mipLevel = 0
        destination.aspect = WGPUTextureAspect_All

        var layout = WGPUTexelCopyBufferLayout(offset: 0, bytesPerRow: rowStride, rowsPerImage: texture.extent.height)
        var size = texture.extent
        wgpuQueueWriteTexture(queue, &destination, baseAddress, pixels.count, &layout, &size)
        generateMipmaps(of: texture)
    }

    public func copy(_ source: WebGPUTexture, to destination: WebGPUTexture) {
        let sameSize = source.width == destination.width && source.height == destination.height
        guard
            sameSize,
            source.isSampled,
            destination.isSampled,
            source.format == destination.format,
            let encoder = wgpuDeviceCreateCommandEncoder(device, nil)
        else {
            return
        }

        var sourceLocation = WGPUTexelCopyTextureInfo()
        sourceLocation.texture = source.texture
        sourceLocation.aspect = WGPUTextureAspect_All

        var destinationLocation = WGPUTexelCopyTextureInfo()
        destinationLocation.texture = destination.texture
        destinationLocation.aspect = WGPUTextureAspect_All

        var size = source.extent
        wgpuCommandEncoderCopyTextureToTexture(encoder, &sourceLocation, &destinationLocation, &size)
        submit(encoder)
    }

    /// Always nil, because a browser can't wait for the GPU to read the pixels back.
    public func readPixels(of texture: WebGPUTexture) -> [UInt8]? {
        nil
    }

    public func makeSampler(_ descriptor: GPUSamplerDescriptor) -> WebGPUSampler? {
        let filter = descriptor.filtersLinearly ? WGPUFilterMode_Linear : WGPUFilterMode_Nearest
        // Without mipmap filtering, level 0 alone is sampled, as Metal's `notMipmapped` does.
        let lastLevel: Float = descriptor.filtersMipmapsLinearly ? 32 : 0

        var samplerDescriptor = WGPUSamplerDescriptor()
        samplerDescriptor.addressModeU = WGPUAddressMode_ClampToEdge
        samplerDescriptor.addressModeV = WGPUAddressMode_ClampToEdge
        samplerDescriptor.addressModeW = WGPUAddressMode_ClampToEdge
        samplerDescriptor.magFilter = filter
        samplerDescriptor.minFilter = filter
        samplerDescriptor.mipmapFilter = WGPUMipmapFilterMode_Linear
        samplerDescriptor.lodMinClamp = 0
        samplerDescriptor.lodMaxClamp = lastLevel
        samplerDescriptor.maxAnisotropy = 1

        return wgpuDeviceCreateSampler(device, &samplerDescriptor).map { WebGPUSampler($0) }
    }
}
#endif
