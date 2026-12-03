#if os(Android) || os(Linux)
import CVulkan
import GPUCore

extension VulkanDevice {
    /// Maps clip space onto `rectangle`, with clip-space y up. A rectangle without pixels is skipped.
    ///
    /// The viewport isn't clipped to the pass's area. It is only kept within the device's viewport limits.
    public func setViewport(_ rectangle: GPUPixelRectangle) {
        guard let slot = passSlot, let pass = frame?.pass, rectangle.width > 0, rectangle.height > 0 else {
            return
        }

        var viewport = Self.viewport(rectangle, in: pass, limits: limits)
        context.functions.vkCmdSetViewport(slot.commandBuffer, 0, 1, &viewport)
    }

    public func setScissor(_ rectangle: GPUPixelRectangle) {
        guard let slot = passSlot, let pass = frame?.pass else {
            return
        }

        var scissor = Self.scissor(rectangle, in: pass)
        context.functions.vkCmdSetScissor(slot.commandBuffer, 0, 1, &scissor)
    }

    /// The viewport of `rectangle` in the turned target, clamped to the viewport limits.
    ///
    /// Its height is negative, so its top edge maps onto the rectangle's first row.
    static func viewport(
        _ rectangle: GPUPixelRectangle,
        in pass: VulkanPassState,
        limits: VkPhysicalDeviceLimits
    ) -> VkViewport {
        let quarterTurns = pass.quarterTurns
        let turnedRectangle = Self.turned(rectangle, width: pass.width, height: pass.height, quarterTurns: quarterTurns)
        let lowestBound = limits.viewportBoundsRange.0
        let highestBound = limits.viewportBoundsRange.1

        let width = min(Float(turnedRectangle.extent.width), Float(limits.maxViewportDimensions.0))
        let height = min(Float(turnedRectangle.extent.height), Float(limits.maxViewportDimensions.1))
        let x = min(max(Float(turnedRectangle.offset.x), lowestBound), highestBound - width)
        let top = min(max(Float(turnedRectangle.offset.y), lowestBound), highestBound - height)
        return VkViewport(x: x, y: top + height, width: width, height: -height, minDepth: 0, maxDepth: 1)
    }

    /// `rectangle` clipped to the pass's area and turned with the target.
    ///
    /// A scissor without pixels sits at the area's origin, so its offset is never negative.
    static func scissor(_ rectangle: GPUPixelRectangle, in pass: VulkanPassState) -> VkRect2D {
        let clipped = pass.area.intersection(rectangle)
        return Self.turned(clipped, width: pass.width, height: pass.height, quarterTurns: pass.quarterTurns)
    }

    /// Where `rectangle` lands in the pixels of a `width` x `height` target turned clockwise by `quarterTurns`.
    ///
    /// A viewport may reach past the target, so the arithmetic wraps instead of trapping, and the result is clamped.
    static func turned(_ rectangle: GPUPixelRectangle, width: Int, height: Int, quarterTurns: Int) -> VkRect2D {
        let right = width &- rectangle.x &- rectangle.width
        let bottom = height &- rectangle.y &- rectangle.height
        let (x, y, turnedWidth, turnedHeight) = switch quarterTurns {
        case 1: (bottom, rectangle.x, rectangle.height, rectangle.width)
        case 2: (right, bottom, rectangle.width, rectangle.height)
        case 3: (rectangle.y, right, rectangle.height, rectangle.width)
        default: (rectangle.x, rectangle.y, rectangle.width, rectangle.height)
        }

        let offset = VkOffset2D(x: Int32(clamping: x), y: Int32(clamping: y))
        let extent = VkExtent2D(width: UInt32(clamping: turnedWidth), height: UInt32(clamping: turnedHeight))
        return VkRect2D(offset: offset, extent: extent)
    }
}
#endif
