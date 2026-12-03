#if canImport(Metal)
import GPUCore
import Metal

/// Checks on a pass's attachments.
extension MetalDevice {
    /// Whether the pass's attachments fit its target and each other.
    ///
    /// A texture target must be sampled as well as a render target, because a texture that is only a render target is
    /// memoryless on iOS and keeps nothing after the pass.
    ///
    /// The other attachments fit when:
    /// - A multisampled color is a render target with 4 samples and the target's format and size.
    /// - A stencil is a `stencil8` render target of the target's size, with as many samples as the color it draws with.
    static func attachmentsFit(_ pass: GPURenderPass<MetalTexture, MetalDrawable>) -> Bool {
        let (targetWidth, targetHeight, targetKeepsPixels) = switch pass.target {
        case .texture(let texture): (texture.width, texture.height, texture.isSampled && texture.isRenderTarget)
        case .drawable(let drawable): (drawable.width, drawable.height, true)
        }

        let targetFormat = attachmentFormats(of: pass).colorFormat

        let multisampledColorFits = pass.multisampledColor.map { multisampledColor in
            let sizeFits = multisampledColor.width == targetWidth && multisampledColor.height == targetHeight
            let formatFits = multisampledColor.sampleCount == 4 && multisampledColor.format == targetFormat
            return sizeFits && formatFits && multisampledColor.isRenderTarget
        } ?? true

        let colorSampleCount = pass.multisampledColor?.sampleCount ?? 1
        let stencilFits = pass.stencil.map { stencil in
            let sizeFits = stencil.width == targetWidth && stencil.height == targetHeight
            let formatFits = stencil.format == .stencil8 && stencil.sampleCount == colorSampleCount
            return sizeFits && formatFits && stencil.isRenderTarget
        } ?? true

        return targetKeepsPixels && multisampledColorFits && stencilFits
    }

    static func attachmentFormats(of pass: GPURenderPass<MetalTexture, MetalDrawable>) -> MetalAttachmentFormats {
        let targetFormat = switch pass.target {
        case .texture(let texture): texture.format
        case .drawable(let drawable): drawable.format
        }

        return MetalAttachmentFormats(
            colorFormat: targetFormat,
            sampleCount: pass.multisampledColor?.sampleCount ?? 1,
            hasStencil: pass.stencil != nil
        )
    }
}
#endif
