/// A buffer on a GPU device.
public protocol GPUBuffer: AnyObject {
    var byteCount: Int { get }
}

/// A texture on a GPU device.
public protocol GPUTexture: AnyObject {
    var width: Int { get }
    var height: Int { get }
    var format: GPUTextureFormat { get }
    var mipLevelCount: Int { get }
    var sampleCount: Int { get }
}

/// The texture a surface hands out for one frame.
public protocol GPUDrawable: AnyObject {
    var width: Int { get }
    var height: Int { get }
    var format: GPUTextureFormat { get }
    /// How many quarter turns clockwise the drawable's pixels are turned from the target the client draws.
    ///
    /// Many Android compositors can't rotate, and would otherwise turn every frame on the GPU. The client's vertex
    /// shader turns clip space by this. Viewports, scissors and pass areas stay in the unturned target.
    var quarterTurns: Int { get }
}

/// The pixel layouts a texture holds.
///
/// The one- and two-channel formats are sampled through a swizzle, like OpenGL's `GL_ALPHA` and `GL_LUMINANCE_ALPHA`.
/// Alpha reads as (0, 0, 0, a) and luminance-alpha as (l, l, l, a). WebGPU has no swizzles, so it refuses them.
public enum GPUTextureFormat: Equatable, Hashable, Sendable {
    case rgba8Unorm
    case bgra8Unorm
    case luminanceAlpha8Unorm
    case alpha8Unorm
    /// An 8-bit stencil. Vulkan devices without `S8_UINT` use a depth-stencil format whose depth stays unused.
    case stencil8

    public var bytesPerPixel: Int {
        switch self {
        case .rgba8Unorm, .bgra8Unorm: 4
        case .luminanceAlpha8Unorm: 2
        case .alpha8Unorm, .stencil8: 1
        }
    }
}

/// What a texture is used for.
public struct GPUTextureUsage: OptionSet, Sendable {
    public let rawValue: Int

    public init(rawValue: Int) {
        self.rawValue = rawValue
    }

    /// Bound with `setTextures`, copied, uploaded to and read back.
    public static let sampled = GPUTextureUsage(rawValue: 1)
    /// Drawn into by passes.
    ///
    /// A render target that isn't `sampled` is an attachment each pass clears and discards, such as a multisampled
    /// color or a stencil. Backends keep it in tile memory where they can.
    public static let renderTarget = GPUTextureUsage(rawValue: 2)
}

public struct GPUTextureDescriptor: Equatable, Sendable {
    public var width: Int
    public var height: Int
    public var format: GPUTextureFormat
    public var usage: GPUTextureUsage

    /// Whether it has a full chain of mip levels down to 1 x 1.
    public var isMipmapped: Bool
    /// 1, or 4 for a multisampled render target.
    public var sampleCount: Int

    public init(
        width: Int,
        height: Int,
        format: GPUTextureFormat,
        isMipmapped: Bool,
        sampleCount: Int,
        usage: GPUTextureUsage
    ) {
        self.width = width
        self.height = height
        self.format = format
        self.isMipmapped = isMipmapped
        self.sampleCount = sampleCount
        self.usage = usage
    }

    /// The number of levels down to 1 x 1, or 1 when not mipmapped.
    public var mipLevelCount: Int {
        isMipmapped ? Int.bitWidth - max(width, height, 1).leadingZeroBitCount : 1
    }
}

/// How a texture is filtered, always clamped to its edges.
public struct GPUSamplerDescriptor: Equatable, Sendable {
    /// Bilinear when true, nearest otherwise.
    public var filtersLinearly: Bool
    /// Linear between mip levels when true, level 0 only otherwise.
    public var filtersMipmapsLinearly: Bool

    public init(filtersLinearly: Bool, filtersMipmapsLinearly: Bool) {
        self.filtersLinearly = filtersLinearly
        self.filtersMipmapsLinearly = filtersMipmapsLinearly
    }
}

public struct GPUPixelSize: Equatable, Sendable {
    public var width: Int
    public var height: Int

    public init(width: Int, height: Int) {
        self.width = width
        self.height = height
    }
}

/// A rectangle of pixels, its origin top left.
public struct GPUPixelRectangle: Equatable, Sendable {
    public var x: Int
    public var y: Int
    public var width: Int
    public var height: Int

    public init(x: Int, y: Int, width: Int, height: Int) {
        self.x = x
        self.y = y
        self.width = width
        self.height = height
    }
}

/// A premultiplied color, each channel from 0 to 1.
public struct GPUColor: Equatable, Sendable {
    public var red: Double
    public var green: Double
    public var blue: Double
    public var alpha: Double

    public init(red: Double, green: Double, blue: Double, alpha: Double) {
        self.red = red
        self.green = green
        self.blue = blue
        self.alpha = alpha
    }
}

extension GPUPixelRectangle {
    /// The pixels both rectangles cover. Empty, at this one's origin, when they don't meet.
    public func intersection(_ other: GPUPixelRectangle) -> GPUPixelRectangle {
        let left = max(x, other.x)
        let top = max(y, other.y)
        let right = min(x &+ width, other.x &+ other.width)
        let bottom = min(y &+ height, other.y &+ other.height)
        if right <= left || bottom <= top {
            return GPUPixelRectangle(x: x, y: y, width: 0, height: 0)
        }

        return GPUPixelRectangle(x: left, y: top, width: right - left, height: bottom - top)
    }
}
