extension GPUTextureFormat {
    /// Tightly packed pixels of this format as R, G, B, A bytes, as a shader samples them.
    ///
    /// A stencil reads as its value in red.
    public func rgbaPixels(_ bytes: UnsafeRawBufferPointer) -> [UInt8] {
        let pixelCount = bytes.count / bytesPerPixel
        var rgba = [UInt8](repeating: 0, count: pixelCount * 4)
        for pixel in 0 ..< pixelCount {
            let source = pixel * bytesPerPixel
            let destination = pixel * 4
            switch self {
            case .rgba8Unorm:
                rgba[destination] = bytes[source]
                rgba[destination + 1] = bytes[source + 1]
                rgba[destination + 2] = bytes[source + 2]
                rgba[destination + 3] = bytes[source + 3]

            case .bgra8Unorm:
                rgba[destination] = bytes[source + 2]
                rgba[destination + 1] = bytes[source + 1]
                rgba[destination + 2] = bytes[source]
                rgba[destination + 3] = bytes[source + 3]

            case .luminanceAlpha8Unorm:
                rgba[destination] = bytes[source]
                rgba[destination + 1] = bytes[source]
                rgba[destination + 2] = bytes[source]
                rgba[destination + 3] = bytes[source + 1]

            case .alpha8Unorm:
                rgba[destination + 3] = bytes[source]

            case .stencil8:
                rgba[destination] = bytes[source]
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
        let (byteCount, overflowed) = bytesPerRow.multipliedReportingOverflow(by: rowCount)
        let rowsFit = !overflowed && byteCount <= count
        return rowCount >= 0 && packedBytesPerRow >= 0 && bytesPerRow >= packedBytesPerRow && rowsFit
    }
}
