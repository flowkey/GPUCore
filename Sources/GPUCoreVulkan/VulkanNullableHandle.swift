#if os(Android) || os(Linux)
import CVulkan

// CVulkan.h has Vulkan define non-dispatchable handles as `uint64_t` on every platform, so Swift imports a nullable
// one as a plain integer, 0 when null.

/// A non-dispatchable handle in a C field, array or out-parameter, where it may be `VK_NULL_HANDLE`.
public typealias VulkanNullable<Handle> = Handle

/// `handle`, or nil when it is `VK_NULL_HANDLE`.
@inlinable public func nonNull(_ handle: UInt64) -> UInt64? { handle == VK_NULL_HANDLE ? nil : handle }
#endif
