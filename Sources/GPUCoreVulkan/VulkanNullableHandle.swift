#if os(Android) || os(Linux)
import CVulkan

// Vulkan defines non-dispatchable handles as pointers on 64-bit platforms and as `uint64_t` on 32-bit ones, so Swift
// imports a nullable one as an optional pointer on the first and as a plain integer, 0 when null, on the second.
#if _pointerBitWidth(_64)
/// A non-dispatchable handle in a C field, array or out-parameter, where it may be `VK_NULL_HANDLE`.
public typealias VulkanNullable<Handle> = Handle?

/// The C macro is a pointer cast on 64-bit platforms, which Swift does not import.
public var VK_NULL_HANDLE: OpaquePointer? { nil }

/// `handle`, or nil when it is `VK_NULL_HANDLE`.
@inlinable public func nonNull<Handle>(_ handle: Handle?) -> Handle? { handle }
#else
/// A non-dispatchable handle in a C field, array or out-parameter, where it may be `VK_NULL_HANDLE`.
public typealias VulkanNullable<Handle> = Handle

/// `handle`, or nil when it is `VK_NULL_HANDLE`.
@inlinable public func nonNull(_ handle: UInt64) -> UInt64? { handle == VK_NULL_HANDLE ? nil : handle }
#endif
#endif
