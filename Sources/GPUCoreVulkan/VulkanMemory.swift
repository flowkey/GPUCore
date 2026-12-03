#if os(Android) || os(Linux)
import CVulkan

/// Device memory without an allocator library: one `VkDeviceMemory` per resource.
///
/// A renderer holds a few dozen allocations at most (geometry buffers, attachments, staging chunks). That is far below
/// the guaranteed `maxMemoryAllocationCount` of 4096. Dedicated allocations make `bufferImageGranularity` and
/// suballocation irrelevant.
public struct VulkanMemory {
    /// One memory type of the device: its index and property flags.
    public struct MemoryType: Equatable, Sendable {
        public var index: UInt32
        public var flags: VkMemoryPropertyFlags

        public init(index: UInt32, flags: VkMemoryPropertyFlags) {
            self.index = index
            self.flags = flags
        }
    }

    /// An allocation and the type it came from.
    ///
    /// The type's flags say whether the memory is host-coherent, lazily allocated, and so on.
    public struct Allocation {
        public var memory: VkDeviceMemory
        public var type: MemoryType
        public var byteCount: VkDeviceSize
    }

    public let types: [MemoryType]

    public init(types: [MemoryType]) {
        self.types = types
    }

    public init(_ properties: VkPhysicalDeviceMemoryProperties) {
        let types = withUnsafeBytes(of: properties.memoryTypes) { bytes in
            bytes.bindMemory(to: VkMemoryType.self)
                .prefix(Int(properties.memoryTypeCount))
                .enumerated()
                .map { MemoryType(index: UInt32($0.offset), flags: $0.element.propertyFlags) }
        }

        self.init(types: types)
    }

    /// The first type allowed by `allowedTypeBits` that has every `required` flag.
    ///
    /// `allowedTypeBits` is a resource's `memoryTypeBits`. A type that also has every `preferred` flag comes first.
    /// Nil when no allowed type has the required flags.
    public func pick(
        allowedTypeBits: UInt32,
        required: VkMemoryPropertyFlags,
        preferred: VkMemoryPropertyFlags
    ) -> MemoryType? {
        let candidates = types.lazy.filter {
            allowedTypeBits & (1 << $0.index) != 0 && $0.flags & required == required
        }

        return candidates.first { $0.flags & preferred == preferred } ?? candidates.first
    }

    /// Allocates `requirements.size` bytes of a type picked as by `pick`.
    ///
    /// Nil when no type fits or the device refuses.
    public func allocate(
        _ requirements: VkMemoryRequirements,
        required: VkMemoryPropertyFlags,
        preferred: VkMemoryPropertyFlags,
        device: VkDevice,
        functions: VulkanFunctions
    ) -> Allocation? {
        let memoryType = pick(allowedTypeBits: requirements.memoryTypeBits, required: required, preferred: preferred)
        guard let memoryType else {
            return nil
        }

        var allocateInfo = VkMemoryAllocateInfo()
        allocateInfo.sType = VK_STRUCTURE_TYPE_MEMORY_ALLOCATE_INFO
        allocateInfo.allocationSize = requirements.size
        allocateInfo.memoryTypeIndex = memoryType.index
        var memory: VulkanNullable<VkDeviceMemory> = VK_NULL_HANDLE
        guard
            functions.vkAllocateMemory(device, &allocateInfo, nil, &memory) == VK_SUCCESS,
            let memory = nonNull(memory)
        else {
            return nil
        }

        return Allocation(memory: memory, type: memoryType, byteCount: requirements.size)
    }

    public static func free(_ allocation: Allocation, device: VkDevice, functions: VulkanFunctions) {
        functions.vkFreeMemory(device, allocation.memory, nil)
    }
}

extension VulkanMemory {
    /// The flags for each kind of resource a backend makes.
    public enum Use {
        /// Geometry buffers: device-local.
        case geometry
        /// Staging chunks: host-visible and coherent, persistently mapped.
        case staging
        /// Multisampled color and stencil: lazily allocated when a type allows it, else device-local.
        ///
        /// Lazily allocated memory is tile memory on tilers.
        case transientAttachment
        /// Test read-back: host-visible, and cached when possible, which is then invalidated before reading.
        case readBack

        public var required: VkMemoryPropertyFlags {
            switch self {
            case .geometry, .transientAttachment:
                VkMemoryPropertyFlags(VK_MEMORY_PROPERTY_DEVICE_LOCAL_BIT.rawValue)
            case .staging:
                VkMemoryPropertyFlags(
                    VK_MEMORY_PROPERTY_HOST_VISIBLE_BIT.rawValue | VK_MEMORY_PROPERTY_HOST_COHERENT_BIT.rawValue
                )
            case .readBack:
                VkMemoryPropertyFlags(VK_MEMORY_PROPERTY_HOST_VISIBLE_BIT.rawValue)
            }
        }

        public var preferred: VkMemoryPropertyFlags {
            switch self {
            case .geometry, .staging: 0
            case .transientAttachment: VkMemoryPropertyFlags(VK_MEMORY_PROPERTY_LAZILY_ALLOCATED_BIT.rawValue)
            case .readBack: VkMemoryPropertyFlags(VK_MEMORY_PROPERTY_HOST_CACHED_BIT.rawValue)
            }
        }
    }

    public func allocate(
        _ requirements: VkMemoryRequirements,
        for use: Use,
        device: VkDevice,
        functions: VulkanFunctions
    ) -> Allocation? {
        allocate(requirements, required: use.required, preferred: use.preferred, device: device, functions: functions)
    }
}
#endif
