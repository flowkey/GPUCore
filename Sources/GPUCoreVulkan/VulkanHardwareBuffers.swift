#if os(Android) || os(Linux)
import CVulkan

/// The entry points for sampling Android hardware buffers without a copy.
///
/// Hardware buffers are what `MediaCodec` decodes video into.
public struct VulkanHardwareBufferFunctions: Sendable {
    public let vkCreateSamplerYcbcrConversion: PFN_vkCreateSamplerYcbcrConversion
    public let vkDestroySamplerYcbcrConversion: PFN_vkDestroySamplerYcbcrConversion

    #if os(Android)
    public let vkGetAndroidHardwareBufferPropertiesANDROID: PFN_vkGetAndroidHardwareBufferPropertiesANDROID
    #endif

    init?(getDeviceProcAddr: PFN_vkGetDeviceProcAddr, device: VkDevice) {
        #if os(Android)
        func function<Function>(_ name: StaticString) -> Function? {
            VulkanLoader.deviceFunction(getDeviceProcAddr, device, name, as: Function.self)
        }

        guard
            let createConversion: PFN_vkCreateSamplerYcbcrConversion = function("vkCreateSamplerYcbcrConversion"),
            let destroyConversion: PFN_vkDestroySamplerYcbcrConversion = function("vkDestroySamplerYcbcrConversion"),
            let getProperties: PFN_vkGetAndroidHardwareBufferPropertiesANDROID = function(
                "vkGetAndroidHardwareBufferPropertiesANDROID"
            )
        else {
            return nil
        }

        vkCreateSamplerYcbcrConversion = createConversion
        vkDestroySamplerYcbcrConversion = destroyConversion
        vkGetAndroidHardwareBufferPropertiesANDROID = getProperties
        #else
        return nil
        #endif
    }
}

#if os(Android)
/// How the images of a hardware buffer are sampled.
///
/// The images have a Vulkan format, or the driver's opaque external format with `format` `UNDEFINED`. The YCbCr
/// conversion is the one the driver suggests, which callers knowing better correct. Buffers of one decoder share it.
public struct VulkanHardwareBufferFormat: Equatable, Sendable {
    public var format: VkFormat
    public var externalFormat: UInt64

    public var model: VkSamplerYcbcrModelConversion
    public var range: VkSamplerYcbcrRange
    public var swizzle: [UInt32]

    var xChromaOffset: VkChromaLocation
    var yChromaOffset: VkChromaLocation
    var filtersChromaLinearly: Bool
}

/// A hardware buffer's format and the memory importing it takes.
public struct VulkanHardwareBufferProperties: Sendable {
    public var format: VulkanHardwareBufferFormat
    var allocationSize: VkDeviceSize
    var memoryTypeBits: UInt32

    /// What `context` reports for `buffer`, an `AHardwareBuffer *`, or nil where the device cannot import it.
    public init?(of buffer: OpaquePointer, context: VulkanContext) {
        guard let functions = context.hardwareBuffers else {
            return nil
        }

        var properties = VkAndroidHardwareBufferPropertiesANDROID()
        var formatProperties = VkAndroidHardwareBufferFormatPropertiesANDROID()
        let result = CVulkanGetHardwareBufferProperties(
            functions.vkGetAndroidHardwareBufferPropertiesANDROID,
            context.device,
            buffer,
            &properties,
            &formatProperties
        )

        guard result == VK_SUCCESS else {
            return nil
        }

        let components = formatProperties.samplerYcbcrConversionComponents
        let linearFilterBit = VkFormatFeatureFlags(
            VK_FORMAT_FEATURE_SAMPLED_IMAGE_YCBCR_CONVERSION_LINEAR_FILTER_BIT.rawValue
        )

        format = VulkanHardwareBufferFormat(
            format: formatProperties.format,
            externalFormat: formatProperties.format == VK_FORMAT_UNDEFINED ? formatProperties.externalFormat : 0,
            model: formatProperties.suggestedYcbcrModel,
            range: formatProperties.suggestedYcbcrRange,
            swizzle: [components.r.rawValue, components.g.rawValue, components.b.rawValue, components.a.rawValue],
            xChromaOffset: formatProperties.suggestedXChromaOffset,
            yChromaOffset: formatProperties.suggestedYChromaOffset,
            filtersChromaLinearly: formatProperties.formatFeatures & linearFilterBit != 0
        )

        allocationSize = properties.allocationSize
        memoryTypeBits = properties.memoryTypeBits
    }
}
#endif
#endif
