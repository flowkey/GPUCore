#if os(Android)
import Android

/// An `ANativeWindow` whose frames go to an `AImageReader`, so a process without an app can present to a window.
///
/// The media library is opened at run time, so the test target links nothing more.
final class ImageReaderWindow {
    private typealias NewReader = @convention(c) (
        _ width: Int32,
        _ height: Int32,
        _ format: Int32,
        _ usage: UInt64,
        _ maximumImageCount: Int32,
        _ reader: UnsafeMutablePointer<OpaquePointer?>
    ) -> Int32

    private typealias GetWindow = @convention(c) (
        _ reader: OpaquePointer,
        _ window: UnsafeMutablePointer<OpaquePointer?>
    ) -> Int32

    private typealias AcquireImage = @convention(c) (
        _ reader: OpaquePointer,
        _ image: UnsafeMutablePointer<OpaquePointer?>
    ) -> Int32

    private typealias DeleteObject = @convention(c) (_ object: OpaquePointer) -> Void

    /// The `ANativeWindow *`, owned by the reader.
    let window: UnsafeMutableRawPointer
    private let reader: OpaquePointer
    private let acquireLatestImage: AcquireImage
    private let deleteImage: DeleteObject
    private let deleteReader: DeleteObject

    /// Nil where the media library or the reader isn't available.
    init?(width: Int32, height: Int32) {
        guard
            let library = dlopen("libmediandk.so", RTLD_NOW),
            let newReader = dlsym(library, "AImageReader_newWithUsage"),
            let getWindow = dlsym(library, "AImageReader_getWindow"),
            let acquireLatestImage = dlsym(library, "AImageReader_acquireLatestImage"),
            let deleteImage = dlsym(library, "AImage_delete"),
            let deleteReader = dlsym(library, "AImageReader_delete")
        else {
            return nil
        }

        // `AIMAGE_FORMAT_RGBA_8888`, drawn into by the GPU.
        let rgbaFormat: Int32 = 1
        let gpuColorOutput: UInt64 = 1 << 9
        let makeReader = unsafeBitCast(newReader, to: NewReader.self)
        var reader: OpaquePointer?
        guard makeReader(width, height, rgbaFormat, gpuColorOutput, 4, &reader) == 0, let reader else {
            return nil
        }

        let deleteReaderFunction = unsafeBitCast(deleteReader, to: DeleteObject.self)
        var window: OpaquePointer?
        guard unsafeBitCast(getWindow, to: GetWindow.self)(reader, &window) == 0, let window else {
            deleteReaderFunction(reader)
            return nil
        }

        self.deleteReader = deleteReaderFunction
        self.window = UnsafeMutableRawPointer(window)
        self.reader = reader
        self.acquireLatestImage = unsafeBitCast(acquireLatestImage, to: AcquireImage.self)
        self.deleteImage = unsafeBitCast(deleteImage, to: DeleteObject.self)
    }

    deinit {
        deleteReader(reader)
    }

    /// Takes and drops the newest presented frame, so the window always has a free buffer for the next one.
    func consumeLatestImage() {
        var image: OpaquePointer?
        if acquireLatestImage(reader, &image) == 0, let image {
            deleteImage(image)
        }
    }
}
#endif
