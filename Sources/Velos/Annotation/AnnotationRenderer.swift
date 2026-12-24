import AppKit
import CoreImage

/// 标注所在的底图：画布坐标（点，原点左下）与底图像素（原点左上）之间的换算
struct BaseImage {
    let image: CGImage
    /// 每点像素数
    let scale: CGFloat
    /// 画布高度（点），用于翻转 y
    let canvasHeight: CGFloat

    /// 画布矩形对应的像素矩形（取整并限制在图像内）
    func pixelRect(for rect: CGRect) -> CGRect {
        CGRect(x: rect.minX * scale, y: (canvasHeight - rect.maxY) * scale,
               width: rect.width * scale, height: rect.height * scale)
            .integral
            .intersection(CGRect(x: 0, y: 0, width: image.width, height: image.height))
    }

    /// pixelRect 的反过来：这块像素在画布上占的地方
    func canvasRect(forPixels pixels: CGRect) -> CGRect {
        CGRect(x: pixels.minX / scale, y: canvasHeight - pixels.maxY / scale, width: pixels.width / scale, height: pixels.height / scale)
    }

    func crop(_ rect: CGRect) -> CGImage? {
        let pixels = pixelRect(for: rect)
        guard !pixels.isEmpty else { return nil }
        return image.cropping(to: pixels)
    }
}

/// 画布上的位置对齐到像素。画在屏幕上是屏幕的像素，画进图片里是图片的像素
struct PixelGrid {
    private let ctx: CGContext

    init(_ ctx: CGContext) { self.ctx = ctx }

    /// 四条边都落在像素之间。大小先取整再放位置：拖着走时不会忽大忽小
    func align(_ rect: CGRect) -> CGRect {
        let device = ctx.convertToDeviceSpace(rect)
        return ctx.convertToUserSpace(CGRect(x: device.minX.rounded(), y: device.minY.rounded(),
                                             width: max(device.width.rounded(), 1), height: max(device.height.rounded(), 1)))
    }

    /// 描边的外框：线宽是整数个像素，里外两边都落在像素之间
    func align(stroke rect: CGRect, width: CGFloat) -> (rect: CGRect, width: CGFloat) {
        let unit = ctx.convertToUserSpace(CGSize(width: 1, height: 1)).width
        let width = max((width / unit).rounded(), 1) * unit
        return (align(rect.insetBy(dx: -width / 2, dy: -width / 2)).insetBy(dx: width / 2, dy: width / 2), width)
    }
}

/// 绘制标注。实时预览和最终输出用的是同一套绘制代码，所见即所得。
/// 横平竖直的边、文字的基线都对齐到像素（见 PixelGrid）：普通屏幕上落在半个像素上的边会糊成两行
@MainActor
final class AnnotationRenderer {
    let base: BaseImage
    /// 马赛克 / 模糊的处理结果缓存：区域和强度都没变就不重复计算
    private var patchCache: [UUID: (rect: CGRect, size: CGFloat, image: CGImage)] = [:]
    /// Core Image（GPU）只在用到模糊时创建，随这次截图一起释放，空闲时不占 GPU 资源
    private lazy var ciContext = CIContext(options: [.cacheIntermediates: false])

    init(base: BaseImage) {
        self.base = base
    }

    func draw(_ annotations: [Annotation], in ctx: CGContext) {
        for annotation in annotations {
            draw(annotation, in: ctx)
        }
    }

    func draw(_ annotation: Annotation, in ctx: CGContext) {
        ctx.saveGState()
        defer { ctx.restoreGState() }
        // 半透明的先整个画好再一起变淡：箭头的头和杆、文字和底色叠着的地方不会更深
        let isFaded = annotation.allowsOpacity && annotation.opacity < 1
        if isFaded {
            ctx.setAlpha(annotation.opacity)
            let around = -(annotation.size + 24)
            ctx.beginTransparencyLayer(in: annotation.bounds.insetBy(dx: around, dy: around), auxiliaryInfo: nil)
        }
        defer { if isFaded { ctx.endTransparencyLayer() } }
        ctx.setLineCap(.round)
        ctx.setLineJoin(.round)
        let color = annotation.color.cgColor
        let grid = PixelGrid(ctx)

        switch annotation.shape {
        case .rectangle(let rect):
            if annotation.filled {
                ctx.setFillColor(color)
                ctx.fill(grid.align(rect))
            } else {
                let (frame, width) = grid.align(stroke: rect, width: annotation.lineWidth)
                ctx.setStrokeColor(color)
                ctx.setLineWidth(width)
                ctx.setLineJoin(.miter)
                ctx.stroke(frame)
            }

        case .ellipse(let rect):
            if annotation.filled {
                ctx.setFillColor(color)
                ctx.fillEllipse(in: grid.align(rect))
            } else {
                let (frame, width) = grid.align(stroke: rect, width: annotation.lineWidth)
                ctx.setStrokeColor(color)
                ctx.setLineWidth(width)
                ctx.strokeEllipse(in: frame)
            }

        case .line(let from, let to):
            var (a, b, width) = (from, to, annotation.lineWidth)
            // 横平竖直的线：两边正好落在像素上
            if a.x == b.x || a.y == b.y {
                let (box, aligned) = grid.align(stroke: CGRect(x: min(a.x, b.x), y: min(a.y, b.y), width: abs(a.x - b.x), height: abs(a.y - b.y)), width: width)
                (a, b, width) = (box.origin, CGPoint(x: box.maxX, y: box.maxY), aligned)
            }
            ctx.setStrokeColor(color)
            ctx.setLineWidth(width)
            ctx.strokeLineSegments(between: [a, b])

        case .arrow(let from, let to):
            drawArrow(from: from, to: to, width: annotation.lineWidth, color: color, in: ctx)

        case .pen(let points):
            ctx.setStrokeColor(color)
            ctx.setLineWidth(annotation.lineWidth)
            ctx.addPath(Self.smoothPath(points))
            ctx.strokePath()

        case .highlighter(let points):
            // 整条笔画一次描边，自身重叠的地方不会颜色加深
            ctx.setStrokeColor(annotation.color.withAlphaComponent(0.38).cgColor)
            ctx.setLineWidth(annotation.highlighterWidth)
            ctx.addPath(Self.smoothPath(points))
            ctx.strokePath()

        case .text(let string, let topLeft):
            let attributed = NSAttributedString(string: string,
                                                attributes: Annotation.textAttributes(color: annotation.textForeground,
                                                                                      fontSize: annotation.fontSize))
            let size = Self.textSize(attributed)
            let textRect = grid.align(CGRect(x: topLeft.x, y: topLeft.y - size.height, width: size.width, height: size.height))
            if annotation.filled { drawTextBackground(behind: textRect, fontSize: annotation.fontSize, color: color, in: ctx) }
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: false)
            // 从上往下排，框往右、往下放宽：g、y 的尾巴比算出来的框低一点，框正好的话会被切掉
            let room = CGRect(x: textRect.minX, y: textRect.minY - annotation.fontSize, width: textRect.width + annotation.fontSize, height: textRect.height + annotation.fontSize)
            attributed.draw(with: room, options: [.usesLineFragmentOrigin, .usesFontLeading])
            NSGraphicsContext.restoreGraphicsState()

        case .counter(let number, let center):
            let r = annotation.counterRadius
            let circle = grid.align(CGRect(x: center.x - r, y: center.y - r, width: r * 2, height: r * 2))
            ctx.setFillColor(color)
            ctx.fillEllipse(in: circle)
            // 按笔画的外框居中：按一行字的高度算的话，数字下面留着给 g、y 这类字母的空，会偏上
            let line = CTLineCreateWithAttributedString(NSAttributedString(string: "\(number)", attributes: [
                .font: roundedFont(ofSize: r * 1.15, weight: .bold),
                .foregroundColor: Annotation.textColor(onBackground: annotation.color),
            ]))
            let ink = CTLineGetBoundsWithOptions(line, .useGlyphPathBounds)
            ctx.textPosition = CGPoint(x: circle.midX - ink.midX, y: circle.midY - ink.midY)
            CTLineDraw(line, ctx)

        case .mosaic(let rect):
            if let patch = patch(for: annotation, rect: rect, make: { self.mosaic(rect, block: annotation.mosaicBlock) }) {
                ctx.interpolationQuality = .none
                ctx.draw(patch, in: base.canvasRect(forPixels: base.pixelRect(for: rect)))
            }

        case .blur(let rect):
            if let patch = patch(for: annotation, rect: rect, make: { self.blur(rect, radius: annotation.blurRadius) }) {
                ctx.draw(patch, in: base.canvasRect(forPixels: base.pixelRect(for: rect)))
            }
        }
    }

    // MARK: - 形状

    private func drawArrow(from: CGPoint, to: CGPoint, width: CGFloat, color: CGColor, in ctx: CGContext) {
        let dx = to.x - from.x, dy = to.y - from.y
        let length = hypot(dx, dy)
        guard length > 1 else { return }
        let ux = dx / length, uy = dy / length
        // 箭头头部大小随线宽变化，但不超过整支箭头的一半
        let headLength = min(max(12, width * 4), length * 0.5)
        let headHalfWidth = headLength * 0.45
        let base = CGPoint(x: to.x - ux * headLength, y: to.y - uy * headLength)

        ctx.setStrokeColor(color)
        ctx.setLineWidth(width)
        ctx.strokeLineSegments(between: [from, CGPoint(x: base.x + ux * 1, y: base.y + uy * 1)])

        ctx.setFillColor(color)
        ctx.move(to: to)
        ctx.addLine(to: CGPoint(x: base.x - uy * headHalfWidth, y: base.y + ux * headHalfWidth))
        ctx.addLine(to: CGPoint(x: base.x + uy * headHalfWidth, y: base.y - ux * headHalfWidth))
        ctx.closePath()
        ctx.fillPath()
    }

    /// 画笔轨迹平滑：先去掉抖动，再用相邻点的中点做二次贝塞尔曲线，去掉折线感
    static func smoothPath(_ points: [CGPoint]) -> CGPath {
        let points = steady(points)
        let path = CGMutablePath()
        guard let first = points.first else { return path }
        path.move(to: first)
        if points.count == 1 {
            path.addLine(to: first)
            return path
        }
        for i in 1..<points.count {
            let previous = points[i - 1], current = points[i]
            let mid = CGPoint(x: (previous.x + current.x) / 2, y: (previous.y + current.y) / 2)
            path.addQuadCurve(to: mid, control: previous)
        }
        path.addLine(to: points[points.count - 1])
        return path
    }

    /// 去掉抖动：普通屏幕上鼠标只报整数的位置，慢慢画出来的线一格一格的。
    /// 隔 2 点取一个，再和左右两个平均两遍；头尾不动
    static func steady(_ points: [CGPoint]) -> [CGPoint] {
        guard let first = points.first, let last = points.last else { return points }
        var kept = [first]
        for point in points where hypot(point.x - kept[kept.count - 1].x, point.y - kept[kept.count - 1].y) >= 2 { kept.append(point) }
        if kept[kept.count - 1] != last {
            // 最后一个点离得太近就顶替前一个，不留一小截朝着别处的尾巴
            if kept.count > 1 { kept[kept.count - 1] = last } else { kept.append(last) }
        }
        for _ in 0..<2 where kept.count > 2 {
            let old = kept
            for i in 1..<old.count - 1 {
                kept[i] = CGPoint(x: (old[i - 1].x + old[i].x * 2 + old[i + 1].x) / 4, y: (old[i - 1].y + old[i].y * 2 + old[i + 1].y) / 4)
            }
        }
        return kept
    }

    // MARK: - 文字

    /// 底色：比文字大一圈的圆角块，颜色就是所选颜色。正在打字时也用它，看到的就是完成后的样子
    func drawTextBackground(behind text: CGRect, fontSize: CGFloat, color: CGColor, in ctx: CGContext) {
        let pad = Annotation.textBackgroundPadding(fontSize: fontSize), radius = fontSize * 0.22
        let box = PixelGrid(ctx).align(text.insetBy(dx: -pad.width, dy: -pad.height))
        ctx.setFillColor(color)
        ctx.addPath(CGPath(roundedRect: box, cornerWidth: radius, cornerHeight: radius, transform: nil))
        ctx.fillPath()
    }

    static func textSize(_ attributed: NSAttributedString) -> CGSize {
        let bounds = attributed.boundingRect(with: CGSize(width: 10_000, height: 10_000),
                                             options: [.usesLineFragmentOrigin, .usesFontLeading])
        return CGSize(width: ceil(bounds.width), height: ceil(bounds.height))
    }

    // MARK: - 马赛克与模糊（基于底图的原始像素）

    private func patch(for annotation: Annotation, rect: CGRect, make: () -> CGImage?) -> CGImage? {
        if let cached = patchCache[annotation.id], cached.rect == rect, cached.size == annotation.size { return cached.image }
        guard let image = make() else { return nil }
        patchCache[annotation.id] = (rect, annotation.size, image)
        return image
    }

    /// 马赛克：先缩小（每个方块取平均色），再不插值地放大回原尺寸
    private func mosaic(_ rect: CGRect, block: CGFloat) -> CGImage? {
        guard let source = base.crop(rect) else { return nil }
        let blockPixels = max(1, block * base.scale)
        let smallWidth = max(1, Int((CGFloat(source.width) / blockPixels).rounded(.up)))
        let smallHeight = max(1, Int((CGFloat(source.height) / blockPixels).rounded(.up)))
        let space = source.colorSpace ?? CGColorSpace(name: CGColorSpace.sRGB)!
        let info = CGImageAlphaInfo.noneSkipFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
        guard let small = CGContext(data: nil, width: smallWidth, height: smallHeight, bitsPerComponent: 8,
                                    bytesPerRow: 0, space: space, bitmapInfo: info) else { return nil }
        small.interpolationQuality = .medium
        small.draw(source, in: CGRect(x: 0, y: 0, width: smallWidth, height: smallHeight))
        guard let reduced = small.makeImage(),
              let large = CGContext(data: nil, width: source.width, height: source.height, bitsPerComponent: 8,
                                    bytesPerRow: 0, space: space, bitmapInfo: info) else { return nil }
        large.interpolationQuality = .none
        large.draw(reduced, in: CGRect(x: 0, y: 0, width: CGFloat(smallWidth) * blockPixels,
                                       height: CGFloat(smallHeight) * blockPixels)
                                .offsetBy(dx: 0, dy: CGFloat(source.height) - CGFloat(smallHeight) * blockPixels))
        return large.makeImage()
    }

    /// 高斯模糊（Core Image，GPU 计算）；边缘先向外延伸，避免模糊后四周发黑
    private func blur(_ rect: CGRect, radius: CGFloat) -> CGImage? {
        guard let source = base.crop(rect) else { return nil }
        let input = CIImage(cgImage: source)
        let output = input.clampedToExtent()
            .applyingGaussianBlur(sigma: Double(radius * base.scale))
            .cropped(to: input.extent)
        return ciContext.createCGImage(output, from: input.extent, format: .BGRA8,
                                            colorSpace: source.colorSpace ?? CGColorSpace(name: CGColorSpace.sRGB))
    }

    // MARK: - 输出

    /// 把底图的一块区域连同标注合成一张原生像素图像
    /// - Parameter rect: 画布坐标中的区域（已对齐像素）
    func composite(_ annotations: [Annotation], cropping rect: CGRect) -> CGImage? {
        let pixels = base.pixelRect(for: rect)
        guard !pixels.isEmpty, let source = base.image.cropping(to: pixels) else { return nil }
        let space = base.image.colorSpace ?? CGColorSpace(name: CGColorSpace.sRGB)!
        // 切了圆角的截图（四角透明）在编辑窗口里再标注：保留透明，标注也不画到圆角外面
        let transparent = ImageEncoder.hasTransparentCorner(source)
        let alpha = transparent ? CGImageAlphaInfo.premultipliedFirst : CGImageAlphaInfo.noneSkipFirst
        guard let ctx = CGContext(data: nil, width: Int(pixels.width), height: Int(pixels.height), bitsPerComponent: 8,
                                  bytesPerRow: 0, space: space,
                                  bitmapInfo: alpha.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)
        else { return nil }
        // 先按像素 1:1 画底图（不插值，原图像素不变），再按「点」坐标叠加标注
        ctx.interpolationQuality = .none
        ctx.draw(source, in: CGRect(x: 0, y: 0, width: pixels.width, height: pixels.height))
        ctx.scaleBy(x: base.scale, y: base.scale)
        ctx.translateBy(x: -rect.minX, y: -rect.minY)
        ctx.interpolationQuality = .high
        draw(annotations, in: ctx)
        if transparent {
            // 按原图的透明度裁掉圆角外的标注
            ctx.saveGState()
            ctx.translateBy(x: rect.minX, y: rect.minY)
            ctx.scaleBy(x: 1 / base.scale, y: 1 / base.scale)
            ctx.setBlendMode(.destinationIn)
            ctx.interpolationQuality = .none
            ctx.draw(source, in: CGRect(x: 0, y: 0, width: pixels.width, height: pixels.height))
            ctx.restoreGState()
        }
        return ctx.makeImage()
    }
}
