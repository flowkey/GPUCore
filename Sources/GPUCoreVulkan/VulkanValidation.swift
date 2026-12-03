#if os(Android) || os(Linux)
import CVulkan

/// The errors and warnings the debug messenger reported from the loader, the drivers and the validation layer.
///
/// The Khronos validation layer, and with it synchronization validation, reports only when it is on. Tests require
/// both counts to stay zero.
public final class VulkanValidationLog: Sendable {
    struct State: Sendable {
        var errorCount = 0
        var warningCount = 0
        var messages: [String] = []
    }

    /// The number of messages kept for reports, while the counts go on past it.
    public static let keptMessageCount = 32
    private let state = MutexGuarded(State())

    public init() {}

    public var errorCount: Int { state.withLock { $0.errorCount } }
    public var warningCount: Int { state.withLock { $0.warningCount } }
    public var messageCount: Int { state.withLock { $0.errorCount &+ $0.warningCount } }
    /// The first `keptMessageCount` messages, each prefixed "error: " or "warning: ".
    public var messages: [String] { state.withLock { $0.messages } }

    func record(isError: Bool, _ message: String) {
        state.withLock { state in
            if isError { state.errorCount &+= 1 } else { state.warningCount &+= 1 }

            if state.messages.count < Self.keptMessageCount {
                state.messages.append((isError ? "error: " : "warning: ") + message)
            }
        }
    }

    /// The description of a messenger that reports warnings and errors of every message type to this log.
    ///
    /// The log must outlive the messenger. The context owns both.
    func messengerDescription() -> VkDebugUtilsMessengerCreateInfoEXT {
        let warningSeverity = VK_DEBUG_UTILS_MESSAGE_SEVERITY_WARNING_BIT_EXT.rawValue
        let errorSeverity = VK_DEBUG_UTILS_MESSAGE_SEVERITY_ERROR_BIT_EXT.rawValue

        let generalType = VK_DEBUG_UTILS_MESSAGE_TYPE_GENERAL_BIT_EXT.rawValue
        let validationType = VK_DEBUG_UTILS_MESSAGE_TYPE_VALIDATION_BIT_EXT.rawValue
        let performanceType = VK_DEBUG_UTILS_MESSAGE_TYPE_PERFORMANCE_BIT_EXT.rawValue

        var description = VkDebugUtilsMessengerCreateInfoEXT()
        description.sType = VK_STRUCTURE_TYPE_DEBUG_UTILS_MESSENGER_CREATE_INFO_EXT
        description.messageSeverity = VkDebugUtilsMessageSeverityFlagsEXT(warningSeverity | errorSeverity)
        description.messageType = VkDebugUtilsMessageTypeFlagsEXT(generalType | validationType | performanceType)
        description.pfnUserCallback = { severity, _, callbackData, userData in
            guard let userData else {
                return VkBool32(VK_FALSE)
            }

            let log = Unmanaged<VulkanValidationLog>.fromOpaque(userData).takeUnretainedValue()
            let text = callbackData?.pointee.pMessage.map { String(cString: $0) } ?? "(no message)"
            let isError = severity.rawValue & VK_DEBUG_UTILS_MESSAGE_SEVERITY_ERROR_BIT_EXT.rawValue != 0
            log.record(isError: isError, text)
            return VkBool32(VK_FALSE)
        }

        description.pUserData = Unmanaged.passUnretained(self).toOpaque()
        return description
    }
}
#endif
