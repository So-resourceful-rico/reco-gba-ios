import Foundation

/// Thread-safe snapshot of the last complete emulator frame.
final class FrameStore {
    private let lock = NSLock()
    private var bytes = [UInt8]()
    private(set) var width = 240
    private(set) var height = 160

    /// Copies the visible frame out of VBA-M's padded framebuffer.
    func update(from source: UnsafePointer<UInt8>, width: Int, height: Int, stride: Int) {
        self.width = width
        self.height = height
        let rowBytes = width * 4
        let needed = rowBytes * height
        var snapshot = [UInt8](repeating: 0, count: needed)

        snapshot.withUnsafeMutableBytes { destination in
            guard let dest = destination.baseAddress else { return }
            for y in 0..<height {
                // VBA-M's non-libretro 32-bit framebuffer reserves a padding
                // row before the visible area: row y starts at (y + 1) * stride.
                let src = source.advanced(by: (y + 1) * stride * 4)
                memcpy(dest.advanced(by: y * rowBytes), src, rowBytes)
            }
        }

        lock.lock()
        bytes = snapshot
        lock.unlock()
    }

    func snapshot() -> ([UInt8], Int, Int) {
        lock.lock()
        defer { lock.unlock() }
        return (bytes, width, height)
    }
}
