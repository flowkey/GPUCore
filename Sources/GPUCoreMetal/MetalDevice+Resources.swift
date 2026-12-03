#if canImport(Metal)
import GPUCore
import Metal

/// Textures and samplers, and the transfers of textures.
extension MetalDevice {
    /// A multisampled texture is a render target only, and never mipmapped.
    public func makeTexture(_ descriptor: GPUTextureDescriptor) -> MetalTexture? {
        let isSampled = descriptor.usage.contains(.sampled)
        let isRenderTarget = descriptor.usage.contains(.renderTarget)
        let isMultisampled = descriptor.sampleCount == 4
        let multisampledFitsUsage = isRenderTarget && !isSampled && !descriptor.isMipmapped
        guard
            descriptor.width > 0,
            descriptor.height > 0,
            descriptor.width <= maximumTextureSize,
            descriptor.height <= maximumTextureSize,
            descriptor.sampleCount == 1 || (isMultisampled && multisampledFitsUsage),
            isSampled || isRenderTarget,
            descriptor.format != .stencil8 || (isRenderTarget && !isSampled)
        else {
            return nil
        }

        let swizzle = descriptor.format.metalSwizzle
        let swizzleUsage: MTLTextureUsage = swizzle == nil ? [] : .pixelFormatView
        let sampledUsage: MTLTextureUsage = isSampled ? [.shaderRead] : []
        let renderTargetUsage: MTLTextureUsage = isRenderTarget ? [.renderTarget] : []

        let metalDescriptor = MTLTextureDescriptor()
        metalDescriptor.textureType = isMultisampled ? .type2DMultisample : .type2D
        metalDescriptor.pixelFormat = descriptor.format.metalPixelFormat
        metalDescriptor.width = descriptor.width
        metalDescriptor.height = descriptor.height
        metalDescriptor.mipmapLevelCount = descriptor.mipLevelCount
        metalDescriptor.sampleCount = descriptor.sampleCount
        metalDescriptor.usage = sampledUsage.union(renderTargetUsage).union(swizzleUsage)
        metalDescriptor.storageMode = isSampled ? .private : Self.attachmentStorageMode

        guard let texture = device.makeTexture(descriptor: metalDescriptor) else {
            return nil
        }

        let sampledTexture = if let swizzle { swizzleView(of: texture, swizzle: swizzle) } else { texture }
        guard let sampledTexture else {
            return nil
        }

        return MetalTexture(texture, sampledTexture: sampledTexture, format: descriptor.format, isSampled: isSampled)
    }

    private func swizzleView(of texture: any MTLTexture, swizzle: MTLTextureSwizzleChannels) -> (any MTLTexture)? {
        texture.makeTextureView(
            pixelFormat: texture.pixelFormat,
            textureType: texture.textureType,
            levels: 0 ..< texture.mipmapLevelCount,
            slices: 0 ..< 1,
            swizzle: swizzle
        )
    }

    /// Attachments are cleared and discarded in each pass, so on Apple GPUs they need no memory.
    #if os(iOS) && !targetEnvironment(simulator)
    static let attachmentStorageMode = MTLStorageMode.memoryless
    #else
    static let attachmentStorageMode = MTLStorageMode.private
    #endif

    /// Stages the rows tightly packed, through the chunks buffer writes go through.
    ///
    /// Drops pixels whose rows aren't a whole number of pixels apart, or that don't hold every row.
    public func replacePixels(of texture: MetalTexture, with pixels: UnsafeRawBufferPointer, bytesPerRow: Int) {
        let bytesPerPixel = texture.format.bytesPerPixel
        let (packedBytesPerRow, overflowed) = texture.width.multipliedReportingOverflow(by: bytesPerPixel)
        if overflowed {
            return
        }

        guard
            texture.isSampled,
            bytesPerRow % bytesPerPixel == 0,
            pixels.holdsRows(texture.height, bytesPerRow: bytesPerRow, packedBytesPerRow: packedBytesPerRow)
        else {
            return
        }

        for row in 0 ..< texture.height {
            let rowStart = row * bytesPerRow
            let stagingPixels = UnsafeRawBufferPointer(rebasing: pixels[rowStart ..< rowStart + packedBytesPerRow])
            let isStaged = uploads.write(
                .texture(texture),
                byteOffset: row * packedBytesPerRow,
                bytes: stagingPixels,
                makeChunk: { makeStagingChunk(byteCount: $0) }
            )

            if !isStaged {
                return
            }
        }

        if texture.mipLevelCount > 1 {
            withTransferEncoder { $0.generateMipmaps(for: texture.texture) }
        }
    }

    public func copy(_ source: MetalTexture, to destination: MetalTexture) {
        let sizesMatch = source.width == destination.width && source.height == destination.height
        guard source.isSampled, destination.isSampled, sizesMatch, source.format == destination.format else {
            return
        }

        withTransferEncoder { encoder in
            encoder.copy(
                from: source.texture,
                sourceSlice: 0,
                sourceLevel: 0,
                to: destination.texture,
                destinationSlice: 0,
                destinationLevel: 0,
                sliceCount: 1,
                levelCount: 1
            )
        }
    }

    public func generateMipmaps(of texture: MetalTexture) {
        if texture.mipLevelCount <= 1 || !texture.isSampled {
            return
        }

        withTransferEncoder { $0.generateMipmaps(for: texture.texture) }
    }

    public func makeSampler(_ descriptor: GPUSamplerDescriptor) -> MetalSampler? {
        let metalDescriptor = MTLSamplerDescriptor()
        metalDescriptor.minFilter = descriptor.filtersLinearly ? .linear : .nearest
        metalDescriptor.magFilter = descriptor.filtersLinearly ? .linear : .nearest
        metalDescriptor.mipFilter = descriptor.filtersMipmapsLinearly ? .linear : .notMipmapped
        metalDescriptor.sAddressMode = .clampToEdge
        metalDescriptor.tAddressMode = .clampToEdge

        return device.makeSamplerState(descriptor: metalDescriptor).map { MetalSampler($0) }
    }
}
#endif
