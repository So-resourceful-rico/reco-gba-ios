import Foundation
import MetalKit

/// Draws the emulator frame into an MTKView using a single textured quad.
final class Renderer: NSObject, MTKViewDelegate {
    private let device: MTLDevice
    private let commandQueue: MTLCommandQueue
    private let pipelineState: MTLRenderPipelineState
    private var texture: MTLTexture?
    private let frameStore: FrameStore

    init?(view: MTKView, frameStore: FrameStore) {
        self.frameStore = frameStore
        guard let device = view.device ?? MTLCreateSystemDefaultDevice(),
              let queue = device.makeCommandQueue(),
              let library = device.makeDefaultLibrary(),
              let vertex = library.makeFunction(name: "vbam_vertex"),
              let fragment = library.makeFunction(name: "vbam_fragment") else {
            return nil
        }

        self.device = device
        self.commandQueue = queue

        let pipelineDescriptor = MTLRenderPipelineDescriptor()
        pipelineDescriptor.vertexFunction = vertex
        pipelineDescriptor.fragmentFunction = fragment
        pipelineDescriptor.colorAttachments[0].pixelFormat = view.colorPixelFormat

        do {
            pipelineState = try device.makeRenderPipelineState(descriptor: pipelineDescriptor)
        } catch {
            return nil
        }

        super.init()
        view.device = device
        view.delegate = self
        view.clearColor = MTLClearColor(red: 0.05, green: 0.05, blue: 0.07, alpha: 1)
    }

    private func ensureTexture(width: Int, height: Int) {
        if let texture, texture.width == width, texture.height == height { return }
        // VBA-M writes 0xAABBGGRR words, i.e. R,G,B,A in memory order, so the
        // texture must be RGBA (using BGRA here swaps the red and blue channels).
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: .rgba8Unorm,
            width: width,
            height: height,
            mipmapped: false
        )
        descriptor.usage = [.shaderRead]
        descriptor.storageMode = .shared
        texture = device.makeTexture(descriptor: descriptor)
    }

    func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {}

    func draw(in view: MTKView) {
        guard let drawable = view.currentDrawable,
              let renderPass = view.currentRenderPassDescriptor,
              let commandBuffer = commandQueue.makeCommandBuffer(),
              let encoder = commandBuffer.makeRenderCommandEncoder(descriptor: renderPass) else {
            return
        }

        let (bytes, width, height) = frameStore.snapshot()
        if !bytes.isEmpty {
            ensureTexture(width: width, height: height)
            if let texture {
                let region = MTLRegionMake2D(0, 0, width, height)
                bytes.withUnsafeBytes { raw in
                    if let base = raw.baseAddress {
                        texture.replace(region: region, mipmapLevel: 0,
                                        withBytes: base, bytesPerRow: width * 4)
                    }
                }
                encoder.setRenderPipelineState(pipelineState)
                encoder.setFragmentTexture(texture, index: 0)
                encoder.setFragmentSamplerState(sampler, index: 0)
                encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 6)
            }
        }

        encoder.endEncoding()
        commandBuffer.present(drawable)
        commandBuffer.commit()
    }

    private lazy var sampler: MTLSamplerState? = {
        let descriptor = MTLSamplerDescriptor()
        descriptor.minFilter = .nearest
        descriptor.magFilter = .nearest
        descriptor.sAddressMode = .clampToEdge
        descriptor.tAddressMode = .clampToEdge
        return device.makeSamplerState(descriptor: descriptor)
    }()
}
