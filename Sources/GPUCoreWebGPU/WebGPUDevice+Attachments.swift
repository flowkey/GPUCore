#if os(WASI)
import CWebGPU
import GPUCore

/// What a pipeline is made for and a pass draws into. WebGPU invalidates the whole pass when a pipeline doesn't match.
struct WebGPUAttachmentFormats: Equatable {
    var colorFormat: GPUTextureFormat
    var sampleCount: Int
    var hasStencil: Bool
}

/// Checks on a pass's attachments.
extension WebGPUDevice {
    /// The view a pass draws into for `target`, its size and its format.
    ///
    /// The view is nil unless a texture is a single-sampled color texture that is both sampled and a render target.
    /// A render target alone is an attachment each pass clears and discards, so it keeps nothing a pass draws.
    static func attachment(
        of target: GPURenderTarget<WebGPUTexture, WebGPUDrawable>
    ) -> (view: WGPUTextureView?, size: GPUPixelSize, format: GPUTextureFormat) {
        switch target {
        case .texture(let texture):
            let keepsColor = texture.isSampled && texture.sampleCount == 1 && texture.format != .stencil8
            let view = keepsColor ? texture.attachmentView : nil
            return (view, GPUPixelSize(width: texture.width, height: texture.height), texture.format)

        case .drawable(let drawable):
            return (drawable.view, GPUPixelSize(width: drawable.width, height: drawable.height), drawable.format)
        }
    }

    /// Whether `texture` is absent, or a render target of `size`, `format` and `sampleCount` samples.
    static func attachmentFits(
        _ texture: WebGPUTexture?,
        size: GPUPixelSize,
        format: GPUTextureFormat,
        sampleCount: Int
    ) -> Bool {
        guard let texture else {
            return true
        }

        let sizeFits = texture.width == size.width && texture.height == size.height
        let formatFits = texture.format == format && texture.sampleCount == sampleCount
        return texture.attachmentView != nil && sizeFits && formatFits
    }
}
#endif
