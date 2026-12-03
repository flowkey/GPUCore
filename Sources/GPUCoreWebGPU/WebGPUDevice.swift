import CWebGPU
import GPUCore

/// `GPUDevice` over `webgpu.h`, on a device the host made.
///
/// The host is a browser, through its WebGPU bridge, or a native WebGPU implementation.
/// WebGPU keeps every object alive for the submitted work that uses it, so released resources need no bookkeeping.
/// Transfers are submitted to the queue as they are called, which runs them before any frame that ends later.
/// Nothing here waits for the GPU, because a browser can't.
public final class WebGPUDevice: GPUDevice {
    public let device: WGPUDevice
    let queue: WGPUQueue
    /// Used only to ask which formats a surface offers.
    let adapter: WGPUAdapter?
    /// WebGPU's default `maxTextureDimension2D`, which every device offers.
    public let maximumTextureSize = 8192

    let uniformLayout: WGPUBindGroupLayout
    /// Filled in order through a frame, and kept for the frames after it.
    var uniformBlocks: [WebGPUUniformBlock] = []
    var frame: WebGPUFrame?

    var submittedSerial: UInt64 = 0
    let finishedFrames = WebGPUFinishedFrames()
    var waitingActions = RetireQueue<() -> Void>()

    /// The mipmap pipelines, made when a texture first needs them.
    var mipmapper: WebGPUMipmapper?

    /// A device on the host's `device`, and the `adapter` it came from when the host has it.
    ///
    /// A native host calls `wgpuInstanceProcessEvents` on this device's thread between frames. Frames count as
    /// finished only there, so without it `afterSubmittedFrames` actions never run. Nil when the device refuses the
    /// queue or the uniform layout.
    public init?(device: WGPUDevice, adapter: WGPUAdapter?) {
        guard let queue = wgpuDeviceGetQueue(device) else {
            return nil
        }

        guard let uniformLayout = makeUniformLayout(device: device) else {
            wgpuQueueRelease(queue)
            return nil
        }

        self.device = device
        self.queue = queue
        self.adapter = adapter
        self.uniformLayout = uniformLayout
    }

    deinit {
        wgpuBindGroupLayoutRelease(uniformLayout)
        wgpuQueueRelease(queue)
    }

    /// Compiles WGSL source. Nil when the device refuses it.
    ///
    /// A browser reports compilation errors asynchronously, so a library that doesn't compile shows up as pipelines
    /// that draw nothing.
    public func makeShaderLibrary(source: String) -> WebGPUShaderLibrary? {
        var source = source
        let module = source.withUTF8 { CWebGPUCreateShaderModule(device, stringView($0)) }
        return module.map { WebGPUShaderLibrary($0) }
    }

    /// Runs `action` once the frames submitted so far have finished, now when they have or in a later call otherwise.
    public func afterSubmittedFrames(_ action: @escaping () -> Void) {
        waitingActions.retire(action, afterSerial: submittedSerial)
        runFinishedActions()
    }

    /// Runs the actions whose frames have finished. A browser can't wait for the others.
    public func waitUntilIdle() {
        runFinishedActions()
    }

    /// Nil, because the device asks for no timestamp queries.
    public var frameTimes: GPUFrameTimes? { nil }

    /// Runs the actions whose frames have finished.
    ///
    /// The actions run once the queue of them is drained, so an action may call back into the device.
    func runFinishedActions() {
        var finishedActions: [() -> Void] = []
        waitingActions.drain(finishedSerial: finishedFrames.serial) { finishedActions.append($0) }
        for action in finishedActions {
            action()
        }
    }

    /// Asks the queue to report when the frame of `serial` has finished.
    ///
    /// The callback runs where events are processed. In a browser that is the page's thread, and natively it is
    /// the host's call to `wgpuInstanceProcessEvents`.
    func reportFinish(ofSerial serial: UInt64) {
        var callback = WGPUQueueWorkDoneCallbackInfo()
        callback.mode = WGPUCallbackMode_AllowProcessEvents
        callback.callback = { _, _, completionPointer, _ in
            guard let completionPointer else {
                return
            }

            let completion = Unmanaged<WebGPUFrameCompletion>.fromOpaque(completionPointer).takeRetainedValue()
            let finishedFrames = completion.finishedFrames
            finishedFrames.serial = max(finishedFrames.serial, completion.serial)
        }

        let completion = WebGPUFrameCompletion(finishedFrames: finishedFrames, serial: serial)
        callback.userdata1 = Unmanaged.passRetained(completion).toOpaque()
        _ = wgpuQueueOnSubmittedWorkDone(queue, callback)
    }

    /// Finishes `encoder`, submits its commands and releases both. Submits nothing when the encoder fails.
    func submit(_ encoder: WGPUCommandEncoder) {
        defer {
            wgpuCommandEncoderRelease(encoder)
        }

        guard let commands = wgpuCommandEncoderFinish(encoder, nil) else {
            return
        }

        var commandBuffer: WGPUCommandBuffer? = commands
        wgpuQueueSubmit(queue, 1, &commandBuffer)
        wgpuCommandBufferRelease(commands)
    }
}

/// The newest frame serial the queue has reported finished.
///
/// The queue's callbacks hold it too, so it outlives a device that goes before its frames finish.
final class WebGPUFinishedFrames {
    var serial: UInt64 = 0
}

/// What the queue's callback for one frame updates when the frame has finished.
final class WebGPUFrameCompletion {
    let finishedFrames: WebGPUFinishedFrames
    let serial: UInt64

    init(finishedFrames: WebGPUFinishedFrames, serial: UInt64) {
        self.finishedFrames = finishedFrames
        self.serial = serial
    }
}

/// `utf8` as the string view WebGPU reads text from.
func stringView(_ utf8: UnsafeBufferPointer<UInt8>) -> WGPUStringView {
    let characters = UnsafeRawPointer(utf8.baseAddress)?.assumingMemoryBound(to: CChar.self)
    return WGPUStringView(data: characters, length: utf8.count)
}

/// `text`, which lives as long as the program, as a string view.
func stringView(_ text: StaticString) -> WGPUStringView {
    let characters = UnsafeRawPointer(text.utf8Start).assumingMemoryBound(to: CChar.self)
    return WGPUStringView(data: characters, length: text.utf8CodeUnitCount)
}
