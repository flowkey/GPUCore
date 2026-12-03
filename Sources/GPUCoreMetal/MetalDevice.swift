#if canImport(Metal)
import GPUCore
import Metal
import QuartzCore

/// `GPUDevice` over Metal.
///
/// Command buffers retain what they use, so released resources live until their frames have finished without any
/// bookkeeping here. Transfers go into a command buffer of their own, committed before the next frame's. Buffer writes
/// and copies and pixel uploads are staged through `UploadQueue`. Texture copies, mipmaps and readbacks each get a blit
/// encoder of their own after the staged uploads, so Metal keeps dependent transfers in call order.
public final class MetalDevice: GPUDevice {
    public let device: any MTLDevice
    public let queue: any MTLCommandQueue
    /// Apple GPUs from the A9 on, and Macs, take textures up to 16384 pixels wide. Earlier ones take 8192.
    public let maximumTextureSize: Int

    /// The transfers since the last frame ended.
    var transferCommandBuffer: (any MTLCommandBuffer)?
    var uploads = UploadQueue<any MTLBuffer, MetalUploadDestination>()
    var frame: MetalFrame?

    /// Submitted frames that may still run, oldest first, each with the transfers committed before it.
    var framesInFlight: [MetalFrameInFlight] = []
    var submittedSerial: UInt64 = 0
    var waitingActions = RetireQueue<() -> Void>()
    var finishedFrameTimes = GPUFrameTimes(frameCount: 0, totalNanoseconds: 0, lastFrameNanoseconds: 0)
    /// Set once a frame's or a transfer's command buffer has failed. Every later frame then throws `deviceLost`.
    var isDeviceLost = false

    /// Whether a command buffer has failed.
    ///
    /// The device always asks Metal, so `commandBufferHasFailed` has a default. Only tests set other values, because
    /// Metal offers no way to make a command buffer fail on demand.
    var commandBufferHasFailed: (_ commandBuffer: any MTLCommandBuffer) -> Bool = { $0.status == .error }

    /// The frames the CPU may record ahead of the GPU.
    static let frameSlotCount = 2

    /// A device on another renderer's device and queue, so both draw into the same textures.
    public init(device: any MTLDevice, queue: any MTLCommandQueue) {
        self.device = device
        self.queue = queue
        self.maximumTextureSize = device.supportsFamily(.apple3) || device.supportsFamily(.mac2) ? 16384 : 8192
    }

    /// A device on the system's default device. Nil where there is none.
    public convenience init?() {
        guard let device = MTLCreateSystemDefaultDevice(), let queue = device.makeCommandQueue() else {
            return nil
        }

        self.init(device: device, queue: queue)
    }

    /// Compiles MSL source. Nil when it doesn't compile.
    public func makeShaderLibrary(source: String) -> MetalShaderLibrary? {
        guard let library = try? device.makeLibrary(source: source, options: nil) else {
            return nil
        }

        return MetalShaderLibrary(library)
    }

    public func afterSubmittedFrames(_ action: @escaping () -> Void) {
        waitingActions.retire(action, afterSerial: submittedSerial)
        collectFinishedFrames()
    }

    /// Also frees the staging chunks of transfers committed outside a frame, which no frame's end would free.
    public func waitUntilIdle() {
        let transferCommandBuffer = commitTransfers()
        transferCommandBuffer?.waitUntilCompleted()
        isDeviceLost = isDeviceLost || transferCommandBuffer.map(commandBufferHasFailed) == true
        for frame in framesInFlight {
            frame.commandBuffer.waitUntilCompleted()
        }

        // Before the actions run, which may submit frames whose chunks are still in use.
        uploads.reclaim(finishedSerial: submittedSerial &+ 1, release: { _ in })
        collectFinishedFrames()
    }

    public var frameTimes: GPUFrameTimes? {
        collectFinishedFrames()
        return finishedFrameTimes
    }

    /// Forgets the finished frames, adds their GPU times, and runs the actions that waited for them.
    ///
    /// The actions run once the queue of them is drained, so an action may call back into the device.
    func collectFinishedFrames() {
        while let oldest = framesInFlight.first, Self.hasFinished(oldest.commandBuffer) {
            framesInFlight.removeFirst()
            let transfersFailed = oldest.transferCommandBuffer.map(commandBufferHasFailed) == true
            isDeviceLost = isDeviceLost || commandBufferHasFailed(oldest.commandBuffer) || transfersFailed
            addTime(of: oldest.commandBuffer)
        }

        let finishedSerial = framesInFlight.first.map { $0.serial &- 1 } ?? submittedSerial
        // Command buffers retain the chunks they read, so a released chunk needs nothing more.
        uploads.reclaim(finishedSerial: finishedSerial, release: { _ in })

        var finishedActions: [() -> Void] = []
        waitingActions.drain(finishedSerial: finishedSerial) { finishedActions.append($0) }
        for action in finishedActions {
            action()
        }
    }

    private func addTime(of commandBuffer: any MTLCommandBuffer) {
        if commandBuffer.status != .completed || commandBuffer.gpuEndTime <= commandBuffer.gpuStartTime {
            return
        }

        let seconds = commandBuffer.gpuEndTime - commandBuffer.gpuStartTime
        guard let nanoseconds = UInt64(exactly: (seconds * 1_000_000_000).rounded()) else {
            return
        }

        finishedFrameTimes.frameCount &+= 1
        finishedFrameTimes.totalNanoseconds &+= nanoseconds
        finishedFrameTimes.lastFrameNanoseconds = nanoseconds
    }

    static func hasFinished(_ commandBuffer: any MTLCommandBuffer) -> Bool {
        commandBuffer.status == .completed || commandBuffer.status == .error
    }
}

/// A submitted frame's command buffer, and the transfers committed before it on the same queue.
struct MetalFrameInFlight {
    var serial: UInt64
    var commandBuffer: any MTLCommandBuffer
    var transferCommandBuffer: (any MTLCommandBuffer)?
}
#endif
