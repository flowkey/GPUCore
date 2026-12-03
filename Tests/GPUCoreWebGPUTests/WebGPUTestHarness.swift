import CWebGPU
import GPUCore
import GPUCoreWebGPU

/// The device the page made from the browser's adapter.
@_extern(wasm, module: "harness", name: "device")
@_extern(c, "harness_device")
func hostDevice() -> WGPUDevice?

/// A surface over the page's canvas.
@_extern(wasm, module: "harness", name: "canvasSurface")
@_extern(c, "harness_canvasSurface")
func hostCanvasSurface() -> WGPUSurface?

@_extern(wasm, module: "harness", name: "begin")
@_extern(c, "harness_begin")
func hostBegin(_ name: UnsafePointer<UInt8>, _ byteCount: Int)

@_extern(wasm, module: "harness", name: "fail")
@_extern(c, "harness_fail")
func hostFail(_ message: UnsafePointer<UInt8>?, _ byteCount: Int)

/// Copies level 0 of `texture` into a buffer the host maps once the GPU has finished, and returns the readback's id.
@_extern(wasm, module: "harness", name: "readBack")
@_extern(c, "harness_readBack")
func hostReadBack(_ texture: WGPUTexture, _ width: UInt32, _ height: UInt32, _ bytesPerPixel: UInt32) -> Int32

/// Copies the mapped bytes of a readback, tightly packed and top row first, to `destination`.
@_extern(wasm, module: "harness", name: "copyReadBack")
@_extern(c, "harness_copyReadBack")
func hostCopyReadBack(_ readbackIdentifier: Int32, _ destination: UnsafeMutableRawPointer?, _ byteCount: Int)

/// A device test. It records frames and readbacks, and returns the checks to run once the host has waited for the GPU.
struct WebGPUDeviceTest: Sendable {
    let name: StaticString
    let record: @Sendable (_ fixture: WebGPUTestFixture) throws(GPUError) -> () -> Void
}

/// The checks of the test the host is waiting for.
nonisolated(unsafe) var pendingChecks: (() -> Void)?

@_expose(wasm, "testCount")
@_cdecl("testCount")
func testCount() -> Int32 {
    Int32(truncatingIfNeeded: WebGPUDeviceTests.all.count)
}

/// Records test `index` on a new device. The host then waits for the GPU and calls `checkTest`.
@_expose(wasm, "recordTest")
@_cdecl("recordTest")
func recordTest(_ index: Int32) {
    pendingChecks = nil
    let testIndex = Int(index)
    if !WebGPUDeviceTests.all.indices.contains(testIndex) {
        return
    }

    let test = WebGPUDeviceTests.all[testIndex]
    hostBegin(test.name.utf8Start, test.name.utf8CodeUnitCount)
    guard let device = hostDevice(), let fixture = WebGPUTestFixture(device: device) else {
        fail("The fixture has no device or shaders")
        return
    }

    do {
        pendingChecks = try test.record(fixture)
    } catch {
        fail("Stopped by GPUError.\(name(of: error))")
    }
}

@_expose(wasm, "checkTest")
@_cdecl("checkTest")
func checkTest() {
    pendingChecks?()
    pendingChecks = nil
}

func fail(_ message: String) {
    var message = message
    message.withUTF8 { hostFail($0.baseAddress, $0.count) }
}

func text(_ staticText: StaticString) -> String {
    staticText.withUTF8Buffer { String(decoding: $0, as: UTF8.self) }
}

func expect(_ condition: Bool, _ description: StaticString) {
    if !condition {
        fail(text(description))
    }
}

func expect(_ actual: [UInt8], equals expected: [UInt8], _ description: StaticString) {
    if actual != expected {
        fail("\(text(description)): got \(listed(actual)), expected \(listed(expected))")
    }
}

func expect(_ actual: UInt8, in range: ClosedRange<UInt8>, _ description: StaticString) {
    if !range.contains(actual) {
        fail("\(text(description)): got \(actual), expected \(range.lowerBound) to \(range.upperBound)")
    }
}

/// Fails with `description` unless `body` throws `expected`.
func expect(throws expected: GPUError, _ description: StaticString, _ body: () throws(GPUError) -> Void) {
    do {
        try body()
        fail("\(text(description)): threw nothing")
    } catch {
        if error != expected {
            fail("\(text(description)): threw GPUError.\(name(of: error))")
        }
    }
}

/// `value`, or a failure naming `description` that stops the test.
func required<Value>(_ value: Value?, _ description: StaticString) throws(GPUError) -> Value {
    guard let value else {
        fail("\(text(description)) is nil")
        throw .invalidUse
    }

    return value
}

/// The bytes as a comma-separated list, at most the first 64.
func listed(_ bytes: [UInt8]) -> String {
    let numbers = bytes.prefix(64).map { String($0) }
    let suffix = bytes.count > 64 ? ", …" : ""
    return "[" + numbers.joined(separator: ", ") + suffix + "]"
}

func name(of error: GPUError) -> String {
    switch error {
    case .deviceLost: "deviceLost"
    case .surfaceUnavailable: "surfaceUnavailable"
    case .outOfMemory: "outOfMemory"
    case .invalidUse: "invalidUse"
    }
}

/// Level 0 of a texture as it is once the work submitted so far has run.
struct WebGPUReadback {
    let identifier: Int32
    let format: GPUTextureFormat
    let byteCount: Int

    init(_ texture: WebGPUTexture) {
        let width = UInt32(truncatingIfNeeded: texture.width)
        let height = UInt32(truncatingIfNeeded: texture.height)
        let bytesPerPixel = UInt32(truncatingIfNeeded: texture.format.bytesPerPixel)
        identifier = hostReadBack(texture.texture, width, height, bytesPerPixel)

        format = texture.format
        byteCount = texture.width * texture.height * texture.format.bytesPerPixel
    }

    /// The pixels as R, G, B, A bytes, top row first. Only valid in a test's checks.
    var pixels: [UInt8] {
        var bytes = [UInt8](repeating: 0, count: byteCount)
        bytes.withUnsafeMutableBytes { hostCopyReadBack(identifier, $0.baseAddress, $0.count) }
        return bytes.withUnsafeBytes { format.rgbaPixels($0) }
    }
}
