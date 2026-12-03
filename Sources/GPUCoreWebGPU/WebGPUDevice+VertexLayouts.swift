#if os(WASI)
import CWebGPU
import GPUCore

/// Vertex buffer layouts in the form WebGPU takes, within the limits every WebGPU device has.
///
/// WebGPU answers a layout it refuses with an error pipeline, not NULL, so these are checked first.
extension WebGPUDevice {
    /// WebGPU's default `maxVertexAttributes`, which also bounds the locations.
    static let maximumVertexAttributeCount = 16
    /// WebGPU's default `maxVertexBufferArrayStride`.
    static let maximumVertexStride = 2048

    /// Each layout's stride, and the attributes of every layout in layout order.
    ///
    /// Nil for more than 16 attributes, a location taken twice, or a layout or attribute WebGPU refuses.
    static func vertexLayouts(
        _ layouts: [GPUVertexBufferLayout]
    ) -> (strides: [UInt64], attributes: [WGPUVertexAttribute])? {
        let strides = layouts.compactMap { stride($0) }
        if strides.count < layouts.count {
            return nil
        }

        let attributeLists = layouts.compactMap { webGPUAttributes(of: $0) }
        let attributes = attributeLists.flatMap { $0 }
        let locations = Set(attributes.map { $0.shaderLocation })
        guard
            attributeLists.count == layouts.count,
            attributes.count <= maximumVertexAttributeCount,
            locations.count == attributes.count
        else {
            return nil
        }

        return (strides, attributes)
    }

    /// The attributes of `layout`, whose stride is valid. Nil when WebGPU refuses one of them.
    private static func webGPUAttributes(of layout: GPUVertexBufferLayout) -> [WGPUVertexAttribute]? {
        let attributes = layout.attributes.compactMap { attribute($0, stride: layout.stride) }
        return attributes.count == layout.attributes.count ? attributes : nil
    }

    /// Nil for a stride that isn't a multiple of 4 from 4 to 2048.
    private static func stride(_ layout: GPUVertexBufferLayout) -> UInt64? {
        guard (4 ... maximumVertexStride).contains(layout.stride), layout.stride % 4 == 0 else {
            return nil
        }

        return UInt64(exactly: layout.stride)
    }

    /// Nil for a location outside 0 to 15, or an offset that isn't a multiple of 4 or leaves the value no room in
    /// the stride.
    private static func attribute(_ attribute: GPUVertexAttribute, stride: Int) -> WGPUVertexAttribute? {
        let (format, byteCount) = switch attribute.format {
        case .float32x2: (WGPUVertexFormat_Float32x2, 8)
        case .float32x3: (WGPUVertexFormat_Float32x3, 12)
        case .float32x4: (WGPUVertexFormat_Float32x4, 16)
        case .uint32: (WGPUVertexFormat_Uint32, 4)
        }

        guard
            (0 ..< maximumVertexAttributeCount).contains(attribute.location),
            attribute.offset >= 0,
            attribute.offset % 4 == 0,
            attribute.offset <= stride - byteCount,
            let location = UInt32(exactly: attribute.location),
            let offset = UInt64(exactly: attribute.offset)
        else {
            return nil
        }

        return WGPUVertexAttribute(nextInChain: nil, format: format, offset: offset, shaderLocation: location)
    }
}
#endif
