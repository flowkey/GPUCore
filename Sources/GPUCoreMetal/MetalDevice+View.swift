#if os(macOS)
import AppKit
import Metal
import QuartzCore

extension MetalDevice {
    /// A layer drawing on this device that backs `view`, at `scale` pixels per point.
    ///
    /// It draws BGRA8 and isn't opaque, so what it leaves transparent shows the window behind.
    @MainActor
    public func makeLayer(backing view: NSView, scale: CGFloat) -> CAMetalLayer {
        let layer = CAMetalLayer()
        layer.device = device
        layer.pixelFormat = .bgra8Unorm
        layer.isOpaque = false
        layer.contentsScale = scale

        // A layer set before `wantsLayer` is hosted, so the view leaves its contents to it.
        view.layer = layer
        view.wantsLayer = true
        return layer
    }
}
#endif
