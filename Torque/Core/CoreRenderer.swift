import MetalKit
import MetalPerformanceShaders
import SwiftUI

@MainActor final class CoreRenderer: NSObject, MTKViewDelegate {
    private let device: MTLDevice
    private let queue: MTLCommandQueue
    private let points: MTLRenderPipelineState
    private let composite: MTLRenderPipelineState
    private let blur: MPSImageGaussianBlur
    private let shrink: MPSImageBilinearScale
    private var scene: MTLTexture?, small: MTLTexture?, bloom: MTLTexture?, tiny: MTLTexture?, wide: MTLTexture?
    private var last = CACurrentMediaTime()
    let driver: CoreDriver

    init?(view: MTKView, driver: CoreDriver) {
        guard let device = MTLCreateSystemDefaultDevice(), let queue = device.makeCommandQueue(),
              let lib = device.makeDefaultLibrary() else { return nil }
        self.device = device; self.queue = queue; self.driver = driver
        view.device = device
        view.colorPixelFormat = .bgra8Unorm
        view.framebufferOnly = true

        let p = MTLRenderPipelineDescriptor()
        p.vertexFunction = lib.makeFunction(name: "coreVertex")
        p.fragmentFunction = lib.makeFunction(name: "coreFragment")
        p.inputPrimitiveTopology = .point
        if let c = p.colorAttachments[0] {
            c.pixelFormat = .rgba16Float
            c.isBlendingEnabled = true
            c.sourceRGBBlendFactor = .one; c.destinationRGBBlendFactor = .one
            c.sourceAlphaBlendFactor = .one; c.destinationAlphaBlendFactor = .one
        }
        let q = MTLRenderPipelineDescriptor()
        q.vertexFunction = lib.makeFunction(name: "quadVertex")
        q.fragmentFunction = lib.makeFunction(name: "compositeFragment")
        q.colorAttachments[0]?.pixelFormat = view.colorPixelFormat
        guard let points = try? device.makeRenderPipelineState(descriptor: p),
              let composite = try? device.makeRenderPipelineState(descriptor: q) else { return nil }
        self.points = points; self.composite = composite
        blur = MPSImageGaussianBlur(device: device, sigma: 9)
        blur.edgeMode = .clamp
        shrink = MPSImageBilinearScale(device: device)
        super.init()
        // Rund 100 MB frei machen, sonst beendet iOS die App im Hintergrund früher
        NotificationCenter.default.addObserver(forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: .main) { [weak self, weak view] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.scene = nil; self.small = nil; self.bloom = nil; self.tiny = nil; self.wide = nil
                view?.releaseDrawables()
            }
        }
    }

    func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) { scene = nil }

    private func makeTextures(_ w: Int, _ h: Int) {
        func tex(_ w: Int, _ h: Int, _ usage: MTLTextureUsage) -> MTLTexture? {
            let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba16Float, width: max(1, w), height: max(1, h), mipmapped: false)
            d.usage = usage; d.storageMode = .private
            return device.makeTexture(descriptor: d)
        }
        scene = tex(w, h, [.renderTarget, .shaderRead])
        small = tex(w / 4, h / 4, [.shaderRead, .shaderWrite])
        bloom = tex(w / 4, h / 4, [.shaderRead, .shaderWrite])
        tiny = tex(w / 16, h / 16, [.shaderRead, .shaderWrite])
        wide = tex(w / 16, h / 16, [.shaderRead, .shaderWrite])
    }

    func draw(in view: MTKView) {
        let now = CACurrentMediaTime()
        driver.step(Float(now - last)); last = now
        let w = Int(view.drawableSize.width), h = Int(view.drawableSize.height)
        guard w > 0, h > 0 else { return }
        if scene == nil || scene?.width != w || scene?.height != h { makeTextures(w, h) }
        guard let scene, let small, let bloom, let tiny, let wide, let buffer = queue.makeCommandBuffer() else { return }

        let info = ProcessInfo.processInfo
        let tight = info.isLowPowerModeEnabled || info.thermalState.rawValue >= 2
        let threads = max(120, Int((tight ? 360 : 900) * driver.look.density)), count = threads * 240
        var u = driver.uniforms(size: view.drawableSize, points: Float(view.contentScaleFactor), threads: threads)
        var events = Array(driver.events.prefix(16)); events += Array(repeating: .zero, count: 16 - events.count)

        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = scene
        pass.colorAttachments[0].loadAction = .clear
        pass.colorAttachments[0].storeAction = .store
        pass.colorAttachments[0].clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 1)
        if let e = buffer.makeRenderCommandEncoder(descriptor: pass) {
            e.setRenderPipelineState(points)
            e.setVertexBytes(&u, length: MemoryLayout<CoreUniforms>.stride, index: 0)
            e.setVertexBytes(&events, length: MemoryLayout<SIMD4<Float>>.stride * 16, index: 1)
            e.drawPrimitives(type: .point, vertexStart: 0, vertexCount: count)
            e.endEncoding()
        }
        shrink.encode(commandBuffer: buffer, sourceTexture: scene, destinationTexture: small)
        blur.encode(commandBuffer: buffer, sourceTexture: small, destinationTexture: bloom)
        shrink.encode(commandBuffer: buffer, sourceTexture: bloom, destinationTexture: tiny)
        blur.encode(commandBuffer: buffer, sourceTexture: tiny, destinationTexture: wide)

        // Drawable erst jetzt holen, damit es möglichst kurz belegt ist
        guard let out = view.currentRenderPassDescriptor, let drawable = view.currentDrawable,
              let e = buffer.makeRenderCommandEncoder(descriptor: out) else { buffer.commit(); return }
        e.setRenderPipelineState(composite)
        e.setFragmentTexture(scene, index: 0)
        e.setFragmentTexture(bloom, index: 1)
        e.setFragmentTexture(wide, index: 2)
        e.setFragmentBytes(&u, length: MemoryLayout<CoreUniforms>.stride, index: 0)
        e.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
        e.endEncoding()
        buffer.present(drawable)
        buffer.commit()
    }
}

struct CoreView: UIViewRepresentable {
    let driver: CoreDriver
    var active: Bool
    var calm: Bool        // kleiner Kern in den Modulen: 60 statt 120 Bilder
    var resting = false   // die KI rechnet und bekommt die Leistung

    @MainActor final class Holder { var renderer: CoreRenderer? }
    func makeCoordinator() -> Holder { Holder() }

    func makeUIView(context: Context) -> MTKView {
        let v = MTKView()
        v.backgroundColor = .black
        v.isOpaque = true
        v.isUserInteractionEnabled = false
        context.coordinator.renderer = CoreRenderer(view: v, driver: driver)
        v.delegate = context.coordinator.renderer
        return v
    }
    func updateUIView(_ v: MTKView, context: Context) {
        v.isPaused = !active
        let low = ProcessInfo.processInfo.isLowPowerModeEnabled
        v.preferredFramesPerSecond = resting ? 20 : low ? 30 : (calm ? 60 : 120)
    }
}
