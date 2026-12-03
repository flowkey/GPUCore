extension GPUTextureFormat {
    /// Tightly packed pixels of this format as R, G, B, A bytes, as a shader samples them.
    ///
    /// A stencil reads as its value in red.
    public func rgbaPixels(_ bytes: UnsafeRawBufferPointer) -> [UInt8] {
        let pixelCount = bytes.count / bytesPerPixel
        var rgba = [UInt8](repeating: 0, count: pixelCount * 4)
        for pixelIndex in 0 ..< pixelCount {
            let sourceIndex = pixelIndex * bytesPerPixel
            let destinationIndex = pixelIndex * 4
            switch self {
            case .rgba8Unorm:
                rgba[destinationIndex] = bytes[sourceIndex]
                rgba[destinationIndex + 1] = bytes[sourceIndex + 1]
                rgba[destinationIndex + 2] = bytes[sourceIndex + 2]
                rgba[destinationIndex + 3] = bytes[sourceIndex + 3]

            case .bgra8Unorm:
                rgba[destinationIndex] = bytes[sourceIndex + 2]
                rgba[destinationIndex + 1] = bytes[sourceIndex + 1]
                rgba[destinationIndex + 2] = bytes[sourceIndex]
                rgba[destinationIndex + 3] = bytes[sourceIndex + 3]

            case .luminanceAlpha8Unorm:
                rgba[destinationIndex] = bytes[sourceIndex]
                rgba[destinationIndex + 1] = bytes[sourceIndex]
                rgba[destinationIndex + 2] = bytes[sourceIndex]
                rgba[destinationIndex + 3] = bytes[sourceIndex + 1]

            case .alpha8Unorm:
                rgba[destinationIndex + 3] = bytes[sourceIndex]

            case .stencil8:
                rgba[destinationIndex] = bytes[sourceIndex]
            }
        }

        return rgba
    }
}

extension UnsafeRawBufferPointer {
    /// Whether the buffer holds `rowCount` rows that start `bytesPerRow` apart and are `packedBytesPerRow` long.
    ///
    /// Callers hand in pixels with their own sizes, and an upload must not read past them.
    public func holdsRows(_ rowCount: Int, bytesPerRow: Int, packedBytesPerRow: Int) -> Bool {
        guard rowCount >= 0, packedBytesPerRow >= 0, bytesPerRow >= packedBytesPerRow else {
            return false
        }

        let (byteCount, overflowed) = bytesPerRow.multipliedReportingOverflow(by: rowCount)
        return !overflowed && byteCount <= count
    }
}
