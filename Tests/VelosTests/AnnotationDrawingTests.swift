import AppKit
import Testing
@testable import Velos

/// 标注画出来清不清楚、居不居中：画进一张白底的小图里数像素
@MainActor
@Suite struct AnnotationDrawingTests {
    private struct Picture {
        let width: Int, height: Int
        let rgb: [UInt8]
        /// 原点在左上角
        subscript(x: Int, y: Int) -> (r: Int, g: Int, b: Int) {
            let i = (y * width + x) * 4
            return (Int(rgb[i]), Int(rgb[i + 1]), Int(rgb[i + 2]))
        }
        func box(where matches: ((r: Int, g: Int, b: Int)) -> Bool) -> CGRect {
            var box = CGRect.null
            for y in 0..<height { for x in 0..<width where matches(self[x, y]) { box = box.union(CGRect(x: x, y: y, width: 1, height: 1)) } }
            return box
        }
    }

    private func context(_ width: Int, _ height: Int) throws -> CGContext {
        let context = try #require(CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                                             space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
        context.setFillColor(CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        return context
    }

    private func draw(_ annotation: Annotation, scale: CGFloat = 1, size: Int = 100) throws -> Picture {
        let side = Int(CGFloat(size) * scale)
        let blank = try #require(try context(side, side).makeImage())
        let renderer = AnnotationRenderer(base: BaseImage(image: blank, scale: scale, canvasHeight: CGFloat(size)))
        let image = try #require(renderer.composite([annotation], cropping: CGRect(x: 0, y: 0, width: size, height: size)))
        let copy = try context(side, side)
        copy.draw(image, in: CGRect(x: 0, y: 0, width: side, height: side))
        let bytes = try #require(copy.data).assumingMemoryBound(to: UInt8.self)
        return Picture(width: side, height: side, rgb: Array(UnsafeBufferPointer(start: bytes, count: side * side * 4)))
    }

    private let black = NSColor(srgbRed: 0, green: 0, blue: 0, alpha: 1)

    @Test(arguments: [1.0, 2.0]) func 横平竖直的边不发虚(scale: CGFloat) throws {
        let rect = CGRect(x: 20.3, y: 30.6, width: 50.4, height: 40.3)
        for (shape, filled) in [(Annotation.Shape.rectangle(rect), false), (.rectangle(rect), true),
                                (.line(from: CGPoint(x: 10.2, y: 50.4), to: CGPoint(x: 10.2, y: 80.7)), false)] {
            let picture = try draw(Annotation(shape: shape, color: black, size: 3, filled: filled), scale: scale)
            // 穿过中间的一行：只有黑和白，没有灰
            let row = Int(CGFloat(100 - 60) * scale)
            #expect((0..<picture.width).allSatisfy { [0, 255].contains(picture[$0, row].r) })
        }
    }

    @Test(arguments: 1...12) func 序号的数字在圆的正中间(number: Int) throws {
        let picture = try draw(Annotation(shape: .counter(number, center: CGPoint(x: 50.3, y: 49.6)), color: black, size: 30), scale: 2)
        let circle = picture.box { $0.r < 128 }
        var digits = CGRect.null
        for y in Int(circle.minY)..<Int(circle.maxY) {
            for x in Int(circle.minX)..<Int(circle.maxX) where picture[x, y].r > 128
                && hypot(CGFloat(x) + 0.5 - circle.midX, CGFloat(y) + 0.5 - circle.midY) < circle.width / 2 - 3 {
                digits = digits.union(CGRect(x: x, y: y, width: 1, height: 1))
            }
        }
        #expect(abs(digits.midX - circle.midX) <= 1 && abs(digits.midY - circle.midY) <= 1, "\(digits) \(circle)")
    }

    @Test func 序号的字在每种颜色上都看得清() {
        let texts = AnnotationPalette.colors.map { Annotation.textColor(onBackground: $0) }
        //                 红      黄      绿      蓝      白      灰      黑
        #expect(texts == [.white, .black, .white, .white, .black, .white, .white])
    }

    @Test func 第二行的尾巴不会被切掉() throws {
        func ink(_ text: String) throws -> CGRect {
            try draw(Annotation(shape: .text(text, topLeft: CGPoint(x: 10, y: 95)), color: black, size: 20), scale: 2).box { $0.r < 128 }
        }
        // y 比没有尾巴的 v 低出来的部分，第一行和第二行一样多
        let first = try ink("y").maxY - ink("v").maxY, second = try ink("行\ny").maxY - ink("行\nv").maxY
        #expect(first > 6 && abs(first - second) <= 1, "\(first) \(second)")
    }

    @Test func 慢慢画的线不抖_头尾不动() {
        // 斜率 1/3 的直线，鼠标只报整数：y 一格一格地跳
        let points = (0...90).map { CGPoint(x: CGFloat($0), y: (CGFloat($0) / 3).rounded()) }
        let steady = AnnotationRenderer.steady(points)
        #expect(steady.first == points.first && steady.last == points.last)
        func wobble(_ list: [CGPoint]) -> CGFloat { list.dropFirst(2).dropLast(2).map { abs($0.y - $0.x / 3) }.max() ?? 0 }
        #expect(wobble(steady) < wobble(points) * 0.6, "\(wobble(points)) → \(wobble(steady))")
        #expect(AnnotationRenderer.steady([CGPoint(x: 5, y: 5)]) == [CGPoint(x: 5, y: 5)])
        #expect(AnnotationRenderer.steady([]).isEmpty)
    }

    @Test(arguments: [Annotation.Shape.mosaic(CGRect(x: 0, y: 0, width: 100, height: 100)), .blur(CGRect(x: 0, y: 0, width: 100, height: 100))])
    func 马赛克和模糊_改了强度再撤销_画面也变回去(shape: Annotation.Shape) throws {
        let stripes = try context(100, 100)
        stripes.setFillColor(CGColor(srgbRed: 0, green: 0, blue: 0, alpha: 1))
        for x in stride(from: 0, to: 100, by: 7) { stripes.fill(CGRect(x: x, y: 0, width: 3, height: 100)) }
        let renderer = AnnotationRenderer(base: BaseImage(image: try #require(stripes.makeImage()), scale: 1, canvasHeight: 100))
        let document = AnnotationDocument()
        func shown() throws -> Data {
            let image = try #require(renderer.composite(document.annotations, cropping: CGRect(x: 0, y: 0, width: 100, height: 100)))
            return try #require(image.dataProvider?.data) as Data
        }
        var annotation = Annotation(shape: shape, color: black, size: 4)
        document.add(annotation)
        let weak = try shown()
        document.recordUndo()
        annotation.size = 30
        document.replace(annotation)
        let strong = try shown()
        #expect(strong != weak)
        #expect(document.undo())
        #expect(try shown() == weak)
        #expect(document.redo())
        #expect(try shown() == strong)
    }

    @Test func 差一点点的线拉直_斜的不动() throws {
        let blank = try #require(try context(400, 400).makeImage())
        let controller = AnnotationController(base: BaseImage(image: blank, scale: 1, canvasHeight: 400))
        controller.canvasBounds = CGRect(x: 0, y: 0, width: 400, height: 400)
        controller.tool = .line
        for (start, end) in [(CGPoint(x: 10, y: 100), CGPoint(x: 310, y: 102)), (CGPoint(x: 10, y: 200), CGPoint(x: 310, y: 215))] {
            controller.mouseDown(at: start, shift: false)
            controller.mouseDragged(to: end, shift: false)
            controller.mouseUp(at: end, shift: false)
            controller.deselect()
        }
        let ends = controller.document.annotations.compactMap { annotation -> CGFloat? in
            if case .line(_, let to) = annotation.shape { to.y } else { nil }
        }
        #expect(ends == [100, 215])
    }
}
