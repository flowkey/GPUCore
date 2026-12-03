#if os(Android)
import Android

/// An `AHardwareBuffer` in the YCbCr 4:2:0 format video decoders write, filled by the CPU.
///
/// The native window library is opened at run time, so the test target links nothing more. Its structs are written
/// and read at their C offsets, which the NDK fixes for every ABI of a pointer size.
final class YCbCrHardwareBuffer {
    private typealias Allocate = @convention(c) (
        _ description: UnsafeRawPointer,
        _ buffer: UnsafeMutablePointer<OpaquePointer?>
    ) -> Int32

    private typealias LockPlanes = @convention(c) (
        _ buffer: OpaquePointer,
        _ usage: UInt64,
        _ fence: Int32,
        _ rectangle: UnsafeRawPointer?,
        _ planes: UnsafeMutableRawPointer
    ) -> Int32

    private typealias Unlock = @convention(c) (_ buffer: OpaquePointer, _ fence: UnsafeMutablePointer<Int32>?) -> Int32
    private typealias Release = @convention(c) (_ buffer: OpaquePointer) -> Void

    /// `AHARDWAREBUFFER_FORMAT_Y8Cb8Cr8_420`.
    private static let format: UInt32 = 0x23
    /// `AHARDWAREBUFFER_USAGE_CPU_WRITE_OFTEN`.
    private static let cpuWriteOften: UInt64 = 0x30
    /// `AHARDWAREBUFFER_USAGE_GPU_SAMPLED_IMAGE`.
    private static let gpuSampledImage: UInt64 = 0x100
    /// The size and alignment of a plane's data pointer, which set where each plane and its strides start.
    private static let pointerSize = MemoryLayout<UnsafeMutableRawPointer>.size

    /// The `AHardwareBuffer *`.
    let buffer: OpaquePointer
    let width: Int
    let height: Int

    private let lockPlanes: LockPlanes
    private let unlock: Unlock
    private let release: Release

    /// Nil where the library is missing or the allocator has no such buffer.
    init?(width: Int, height: Int) {
        guard
            let library = dlopen("libnativewindow.so", RTLD_NOW),
            let allocate = dlsym(library, "AHardwareBuffer_allocate"),
            let lockPlanes = dlsym(library, "AHardwareBuffer_lockPlanes"),
            let unlock = dlsym(library, "AHardwareBuffer_unlock"),
            let release = dlsym(library, "AHardwareBuffer_release"),
            let descriptionWidth = UInt32(exactly: width),
            let descriptionHeight = UInt32(exactly: height)
        else {
            return nil
        }

        // `AHardwareBuffer_Desc` has 32-bit width, height, layers and format, a 64-bit usage, then reserved fields.
        let description = UnsafeMutableRawPointer.allocate(byteCount: 40, alignment: 8)
        defer { description.deallocate() }
        description.initializeMemory(as: UInt8.self, repeating: 0, count: 40)

        description.storeBytes(of: descriptionWidth, toByteOffset: 0, as: UInt32.self)
        description.storeBytes(of: descriptionHeight, toByteOffset: 4, as: UInt32.self)
        description.storeBytes(of: 1, toByteOffset: 8, as: UInt32.self)
        description.storeBytes(of: Self.format, toByteOffset: 12, as: UInt32.self)
        description.storeBytes(of: Self.cpuWriteOften | Self.gpuSampledImage, toByteOffset: 16, as: UInt64.self)

        var buffer: OpaquePointer?
        guard unsafeBitCast(allocate, to: Allocate.self)(description, &buffer) == 0, let buffer else {
            return nil
        }

        self.buffer = buffer
        self.width = width
        self.height = height

        self.lockPlanes = unsafeBitCast(lockPlanes, to: LockPlanes.self)
        self.unlock = unsafeBitCast(unlock, to: Unlock.self)
        self.release = unsafeBitCast(release, to: Release.self)
    }

    deinit {
        release(buffer)
    }

    /// Writes `topLuma` into the top half and `bottomLuma` into the bottom half, with neutral chroma everywhere.
    ///
    /// False when the buffer can't be locked or doesn't have three planes.
    func fill(topLuma: UInt8, bottomLuma: UInt8) -> Bool {
        // `AHardwareBuffer_Planes` has a 32-bit plane count, then, aligned to a pointer, four planes of a pointer and two
        // 32-bit strides each.
        let planeSize = Self.pointerSize + 8
        let planes = UnsafeMutableRawPointer.allocate(byteCount: Self.pointerSize + 4 * planeSize, alignment: 8)
        defer { planes.deallocate() }
        guard lockPlanes(buffer, Self.cpuWriteOften, -1, nil, planes) == 0 else {
            return false
        }

        defer { _ = unlock(buffer, nil) }
        guard planes.load(as: UInt32.self) == 3 else {
            return false
        }

        for planeIndex in 0 ..< 3 {
            let isLuma = planeIndex == 0
            let plane = planes + Self.pointerSize + planeSize * planeIndex
            let planeHeight = isLuma ? height : height / 2
            let values = (0 ..< planeHeight).map { isLuma ? ($0 < planeHeight / 2 ? topLuma : bottomLuma) : 128 }
            guard write(rowValues: values, planeWidth: isLuma ? width : width / 2, plane: plane) else {
                return false
            }
        }

        return true
    }

    /// Writes `rowValues[row]` into every sample of each row of the plane described at `plane`.
    ///
    /// Each plane is a data pointer, a 32-bit pixel stride and a 32-bit row stride.
    private func write(rowValues: [UInt8], planeWidth: Int, plane: UnsafeMutableRawPointer) -> Bool {
        guard let data = plane.load(as: UnsafeMutableRawPointer?.self) else {
            return false
        }

        let pixelStride = Int(plane.load(fromByteOffset: Self.pointerSize, as: UInt32.self))
        let rowStride = Int(plane.load(fromByteOffset: Self.pointerSize + 4, as: UInt32.self))
        for (row, value) in rowValues.enumerated() {
            for column in 0 ..< planeWidth {
                data.storeBytes(of: value, toByteOffset: row * rowStride + column * pixelStride, as: UInt8.self)
            }
        }

        return true
    }
}
#endif
