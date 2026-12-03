#if os(Android) || os(Linux)
import CVulkan

/// What a physical device offers a renderer, and why it was rejected if it was.
public struct VulkanDeviceReport: Sendable, CustomStringConvertible {
    public enum Kind: Int, Sendable, Comparable {
        // The cases are in rank order, the preferred first.
        case discrete, integrated, virtual, cpu, other

        public static func < (left: Kind, right: Kind) -> Bool { left.rawValue < right.rawValue }

        init(_ type: VkPhysicalDeviceType) {
            switch type {
            case VK_PHYSICAL_DEVICE_TYPE_DISCRETE_GPU: self = .discrete
            case VK_PHYSICAL_DEVICE_TYPE_INTEGRATED_GPU: self = .integrated
            case VK_PHYSICAL_DEVICE_TYPE_VIRTUAL_GPU: self = .virtual
            case VK_PHYSICAL_DEVICE_TYPE_CPU: self = .cpu
            default: self = .other
            }
        }
    }

    public var name: String
    public var kind: Kind
    public var apiVersion: UInt32

    /// The first queue family with graphics.
    public var queueFamily: UInt32 = 0
    /// The stencil attachment format chosen (`VK_FORMAT_UNDEFINED` when none fits).
    public var stencilFormat = VK_FORMAT_UNDEFINED
    /// Whether color (RGBA8 and BGRA8) and stencil attachments can have 4 samples.
    public var supportsFourSamples = false

    /// Valid bits of the graphics queue family's timestamps.
    ///
    /// It is 0 when the family has no timestamps, and frames are then not timed.
    public var timestampValidBits: UInt32 = 0
    /// Nanoseconds per timestamp tick.
    public var timestampPeriod: Float = 0

    /// Why a renderer cannot use the device; nil when it can.
    public var rejection: String?

    public var stencilFormatName: String {
        switch stencilFormat {
        case VK_FORMAT_S8_UINT: "S8_UINT"
        case VK_FORMAT_D24_UNORM_S8_UINT: "D24_UNORM_S8_UINT"
        case VK_FORMAT_D32_SFLOAT_S8_UINT: "D32_SFLOAT_S8_UINT"
        default: "none"
        }
    }

    public var description: String {
        let fourSamples = supportsFourSamples ? "yes" : "no"
        let timestamps = timestampValidBits > 0 ? "yes" : "no"
        let rejectionNote = rejection.map { ", rejected: \($0)" } ?? ""
        return "\(name) (\(kind), Vulkan \(VulkanVersion.describe(apiVersion))): stencil \(stencilFormatName), "
            + "4x \(fourSamples), timestamps \(timestamps)\(rejectionNote)"
    }
}

/// A physical device and its report.
struct VulkanDeviceCandidate {
    var physicalDevice: VkPhysicalDevice
    var report: VulkanDeviceReport
}
#endif
