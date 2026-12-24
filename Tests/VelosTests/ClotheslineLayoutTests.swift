import AppKit
import ImageIO
import Testing
@testable import Velos

/// 晾衣绳的排列：居中、间隔一致、挂不下时挤近一点但不出屏幕；绳子中间往下坠
@Suite struct ClotheslineLayoutTests {
    @Test func 照片居中_间隔一致() {
        let xs = (0..<3).map { ClotheslineLayout.x(index: $0, count: 3, width: 1440, visible: 8) }
        #expect(abs(xs[1] - 720) < 0.01)
        #expect(abs((xs[1] - xs[0]) - ClotheslineLayout.spacing) < 0.01)
    }

    /// 20 张、一屏 8 张：每一张都能滑到完整露出来的位置
    @Test(arguments: [0, 3, 7]) func 比一屏多时_每张都滑得到(pinned: Int) {
        let width: CGFloat = 1710, count = 20, visible = 8
        let end = ClotheslineLayout.maxScroll(count: count, visible: visible)
        func shown(_ index: Int, _ scroll: CGFloat) -> CGFloat {
            let x = ClotheslineLayout.x(index: index, count: count, width: width, visible: visible, scroll: scroll, pinned: pinned)
            #expect(scroll > 0 || index < count - 1 || x < width - ClotheslineLayout.cardWidth / 2)
            return ClotheslineLayout.visibility(x: x, index: index, count: count, width: width, visible: visible, pinned: pinned)
        }
        for index in 0..<count {
            let best = stride(from: 0, through: end, by: ClotheslineLayout.spacing).map { shown(index, $0) }.max() ?? 0
            #expect(best > 0.99, "第 \(index) 张滑不到")
        }
        #expect(shown(count - 1, 0) > 0.99)                        // 一放下来最新的就在
        if pinned == 0 { #expect(shown(count - visible - 1, 0) > 0.05) }   // 再早一张露个边，看得出左边还有
    }

    @Test func 屏幕越宽挂得越多() {
        #expect(ClotheslineLayout.capacity(width: 1440) > ClotheslineLayout.capacity(width: 800))
        // 再窄也至少 3 张，再宽最多 12 张
        #expect(ClotheslineLayout.capacity(width: 100) == 3)
        #expect(ClotheslineLayout.capacity(width: 10000) == 12)
    }

    @Test func 绳子中间最低_两头最高() {
        let w: CGFloat = 1440
        #expect(ClotheslineLayout.ropeY(x: w / 2, width: w) > ClotheslineLayout.ropeY(x: 10, width: w))
        #expect(ClotheslineLayout.ropeY(x: 0, width: w) == ClotheslineLayout.ropeTop)
    }

    @Test(arguments: [(3000, 60), (40, 3000), (1600, 20000), (800, 600), (1170, 2532), (5, 5), (1400, 900), (1200, 400)], [true, false])
    func 图完整显示_比例不变_按钮放得下(size: (Int, Int), window: Bool) {
        let image = CGSize(width: size.0, height: size.1), floats = window || ClotheslineLayout.isThin(image)
        let photo = ClotheslineLayout.photoSize(for: image, floats: floats), shown = ClotheslineLayout.imageSize(for: image, floats: floats)
        #expect(abs(shown.width * image.height - shown.height * image.width) < 0.01 * image.width * image.height / 100)   // 不拉伸
        #expect(shown.width <= photo.width + 0.01 && shown.height <= photo.height + 0.01)                                   // 不裁
        #expect(photo.width <= ClotheslineLayout.photoMaxSize.width + 0.01 && photo.height <= ClotheslineLayout.photoMaxSize.height + 0.01)
        let card = CGRect(x: 0, y: 0, width: photo.width + CardFrame.inset * 2, height: photo.height + CardFrame.inset * 2)
        #expect(card.contains(CornerButton.hitRect) && CornerButton.hitRect.contains(CornerButton.frame))
        // 快速查看从图本身的位置放大出来：在卡片里、不碰到边
        let frame = ClotheslineLayout.imageFrame(in: card, size: image, floats: floats)
        #expect(frame.size == shown && card.insetBy(dx: CardFrame.inset - 0.01, dy: CardFrame.inset - 0.01).contains(frame))
        // 一般比例的框选截图：正好铺满，四周不留空
        if !floats { #expect(abs(shown.width - photo.width) < 0.01 && abs(shown.height - photo.height) < 0.01) }
    }

    @Test func 窗口截图和细长的图浮在框里() throws {
        func plain(_ width: Int, _ height: Int) -> CGImage {
            let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                    space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                    bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)!
            context.setFillColor(CGColor(gray: 0.5, alpha: 1))
            context.fill(CGRect(x: 0, y: 0, width: width, height: height))
            return context.makeImage()!
        }
        let window = try #require(ImageEncoder.rounded(plain(800, 600), radius: 24))
        #expect(CardFrame.floats(window))
        #expect(!CardFrame.floats(plain(800, 600)))                                                        // 框选的区域：铺满
        let shadowed = try #require(ImageEffects.windowWithShadow(window, scale: 2, cornerRadius: 24))
        #expect(!CardFrame.floats(shadowed))                                                               // 自己带阴影：原样放
        let long = try #require(ImageEncoder.rounded(plain(600, 4000), radius: 24))
        #expect(CardFrame.floats(long) && CardFrame.floats(plain(3000, 60)))                               // 很长、很扁：浮在中间
        // 卡片用的是缩略图，飞的时候用的是原图：两边判断要一样，落下时才不会跳
        for image in [window, long, plain(800, 600), plain(3000, 60), plain(60, 3000)] {
            let data = try #require(ScreenshotHistory.thumbnail(of: image))
            let source = try #require(CGImageSourceCreateWithData(data as CFData, nil))
            let thumbnail = try #require(CGImageSourceCreateImageAtIndex(source, 0, nil))
            #expect(CardFrame.floats(thumbnail) == CardFrame.floats(image))
            // 缩略图是整张图，没有裁
            #expect(abs(Double(thumbnail.width) / Double(thumbnail.height) / (Double(image.width) / Double(image.height)) - 1) < 0.15)
        }
    }

    /// 2.9 把一段临时文字交给系统当提示，停留片刻弹出来时文字早就释放了，会意外退出
    @MainActor @Test func 左上角按钮的提示文字由卡片自己给() {
        let card = ClotheslineGrabView(frame: CGRect(x: 0, y: 0, width: 150, height: 110))
        card.layout()
        #expect(card.view(card, stringForToolTip: 0, point: .zero, userData: nil) == "取下")
        card.isPinned = true
        #expect(card.view(card, stringForToolTip: 0, point: .zero, userData: nil) == "取消钉住")
    }
}

/// 取下时掉下去，和 Tendedero 一样：掉了几成 = 时间³，掉 520 点，最后歪 tilt × 8 + 20 度
@Suite @MainActor struct ClotheslineFallTests {
    @Test(arguments: [0, 0.1, 0.25, 0.5, 0.75, 0.9, 1]) func 开头几乎不动_越掉越快(time: Double) {
        #expect(abs(ClotheslineFall.curve.value(at: time) - time * time * time) < 0.001)
    }

    @Test(arguments: [-2.6, -1, 0, 1, 2.6]) func 总往右歪(tilt: Double) {
        #expect(abs(tilt + ClotheslineFall.turn(tilt: tilt) - (tilt * 8 + 20)) < 1e-9)
        #expect(ClotheslineFall.turn(tilt: tilt) > 0)
    }
}
