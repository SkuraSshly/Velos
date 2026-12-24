import AppKit
import Metal
import QuartzCore
import Synchronization

/// 用着色器把一块玻璃画进图层。整个 App 共用一份，第一次用到时才建
@MainActor
final class LiquidGlassRenderer {
    /// 没有 Metal（例如某些虚拟机）时是 nil，改用系统玻璃
    static let shared = LiquidGlassRenderer()

    let device: MTLDevice
    private let queue: MTLCommandQueue
    private let pipeline: MTLRenderPipelineState
    /// 不需要后面画面的玻璃也要绑一张图
    private let blank: MTLTexture

    /// 编译着色器要一百多毫秒：启动后在后台先编一次，系统会记住结果，真正用到时就快了
    nonisolated static func warmUp() {
        DispatchQueue.global(qos: .utility).async {
            compiled.withLock { $0 = $0 ?? compile() }
        }
    }

    private struct Compiled: @unchecked Sendable {
        let device: MTLDevice
        let pipeline: MTLRenderPipelineState
    }
    private nonisolated static let compiled = Mutex<Compiled?>(nil)

    private nonisolated static func compile() -> Compiled? {
        guard let device = MTLCreateSystemDefaultDevice(),
              let library = try? device.makeLibrary(source: LiquidGlassShader.source, options: nil) else { return nil }
        let shape = MTLRenderPipelineDescriptor()
        shape.colorAttachments[0].pixelFormat = .bgra8Unorm
        shape.vertexFunction = library.makeFunction(name: "glassVertex")
        shape.fragmentFunction = library.makeFunction(name: "glassFragment")
        guard let pipeline = try? device.makeRenderPipelineState(descriptor: shape) else { return nil }
        return Compiled(device: device, pipeline: pipeline)
    }

    private init?() {
        guard let ready = Self.compiled.withLock({ slot in slot = slot ?? Self.compile(); return slot }),
              let queue = ready.device.makeCommandQueue() else { return nil }
        let device = ready.device
        let blankShape = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: 1, height: 1, mipmapped: false)
        guard let blank = device.makeTexture(descriptor: blankShape) else { return nil }
        self.device = device
        self.queue = queue
        self.pipeline = ready.pipeline
        self.blank = blank
    }

    static func makeLayer() -> CAMetalLayer {
        let layer = CAMetalLayer()
        layer.device = shared?.device
        layer.pixelFormat = .bgra8Unorm
        layer.isOpaque = false
        layer.presentsWithTransaction = true   // 和按钮、文字同一帧出现，移动时不脱节
        layer.actions = ["contents": NSNull(), "bounds": NSNull(), "position": NSNull()]
        return layer
    }

    /// 玻璃后面的画面：一张带各级缩小图的贴图（越缩小越糊，玻璃边缘用得到）
    /// - Parameter draw: 按像素画，原点在左下角
    func texture(size: CGSize, space: CGColorSpace, draw: (CGContext) -> Void) -> MTLTexture? {
        let width = Int(size.width), height = Int(size.height)
        guard width > 0, height > 0,
              let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)
        else { return nil }
        draw(context)
        let shape = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: width, height: height, mipmapped: true)
        guard let data = context.data, let texture = device.makeTexture(descriptor: shape) else { return nil }
        texture.replace(region: MTLRegionMake2D(0, 0, width, height), mipmapLevel: 0, withBytes: data, bytesPerRow: context.bytesPerRow)
        if texture.mipmapLevelCount > 1, let buffer = queue.makeCommandBuffer(), let blit = buffer.makeBlitCommandEncoder() {
            blit.generateMipmaps(for: texture)
            blit.endEncoding()
            buffer.commit()
        }
        return texture
    }

    func draw(_ uniforms: LiquidGlassUniforms, back: MTLTexture?, in layer: CAMetalLayer) {
        guard let drawable = layer.nextDrawable(), let buffer = encode(uniforms, back: back, to: drawable.texture) else { return }
        buffer.commit()
        buffer.waitUntilScheduled()
        drawable.present()
    }

    /// 画成一张图：不会动的玻璃画一次就够，不用一直占着一个 Metal 图层
    func image(_ uniforms: LiquidGlassUniforms) -> CGImage? {
        let width = Int(uniforms.size.x), height = Int(uniforms.size.y)
        guard width > 0, height > 0 else { return nil }
        let shape = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: width, height: height, mipmapped: false)
        shape.usage = .renderTarget
        shape.storageMode = .shared
        guard let texture = device.makeTexture(descriptor: shape), let buffer = encode(uniforms, back: nil, to: texture),
              let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue),
              let data = context.data else { return nil }
        buffer.commit()
        buffer.waitUntilCompleted()
        texture.getBytes(data, bytesPerRow: context.bytesPerRow, from: MTLRegionMake2D(0, 0, width, height), mipmapLevel: 0)
        return context.makeImage()
    }

    private func encode(_ uniforms: LiquidGlassUniforms, back: MTLTexture?, to target: MTLTexture) -> MTLCommandBuffer? {
        guard let buffer = queue.makeCommandBuffer() else { return nil }
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = target
        pass.colorAttachments[0].loadAction = .clear
        pass.colorAttachments[0].clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 0)
        guard let encoder = buffer.makeRenderCommandEncoder(descriptor: pass) else { return nil }
        encoder.setRenderPipelineState(pipeline)
        // 放进数组再传：着色器要的长度含末尾补齐的空位，单独一个结构体没有那几个字节，会读到别人的内存
        encoder.setFragmentBytes([uniforms], length: MemoryLayout<LiquidGlassUniforms>.stride, index: 0)
        encoder.setFragmentTexture(back ?? blank, index: 0)
        encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
        encoder.endEncoding()
        return buffer
    }
}

/// 知道自己画面的视图（截图界面、缩略图）：上面的玻璃从它这里取后面的画面来弯折
@MainActor
protocol GlassBackdrop: NSView {
    var glassColorSpace: CGColorSpace { get }
    /// 画出 rect（自己的坐标）那一块，画到 context 的 rect 位置
    func drawGlassBackdrop(_ rect: CGRect, in context: CGContext)
}

extension GlassBackdrop {
    /// 后面的画面变了：上面的玻璃重画
    func refreshGlass() {
        func visit(_ view: NSView) {
            for child in view.subviews where !child.isHidden {
                if let plate = child as? GlassPlate { plate.redraw() } else { visit(child) }
            }
        }
        visit(self)
    }
}
