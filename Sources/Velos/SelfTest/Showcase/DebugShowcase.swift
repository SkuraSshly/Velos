#if DEBUG
import AppKit
import ScreenCaptureKit
import Translation
import VelosOCRKit

/// README 的图（只编进 debug 版本）：同一台 Mac 从早到晚的一天，五张界面截图，加上会动的标题图。
/// - 桌面是 Velos 自己画的（ShowcaseArt：壁纸、菜单栏、窗口里的内容），不读取真实屏幕；盖在上面的截图、绳子、录屏、翻译都是真的界面
/// - 只截取 Velos 自己的窗口（SCContentFilter 的 including 方式），其他 App、通知等不可能出现在图里
/// 用法：先 ./install-test.sh 并退出测试版，再 open --env VELOS_SHOWCASE=/输出目录 "/Applications/Velos 测试版.app"（约 20 秒，结束后自动退出），
/// 拍出来的就是 docs/images 里的文件。
/// 不要直接开 build/Velos.app：系统会弹权限提示，把截图界面打断，少拍几张
@MainActor
enum DebugShowcase {
    nonisolated static var outputDir: URL? {
        ProcessInfo.processInfo.environment["VELOS_SHOWCASE"].map { URL(fileURLWithPath: $0, isDirectory: true) }
    }

    /// 拍在最清楚的那块屏上：接着普通分辨率的显示器时，图也不糊
    nonisolated static var screen: NSScreen? { NSScreen.screens.max { $0.backingScaleFactor < $1.backingScaleFactor } }

    // MARK: - 演示桌面

    /// 舞台里的一块（左上角为原点）→ 屏幕上的位置
    private static func global(_ rect: CGRect, on screen: NSScreen) -> CGRect {
        let stage = ShowcaseArt.stage(in: screen.frame.size)
        return CGRect(x: screen.frame.minX + stage.minX + rect.minX, y: screen.frame.maxY - stage.minY - rect.maxY, width: rect.width, height: rect.height)
    }

    /// 截图界面自测钩子：用演示桌面代替真实屏幕
    static func syntheticScreen(for screen: NSScreen) -> DebugUITest.Synthetic? {
        guard outputDir != nil, let image = desktopImage(for: screen) else { return nil }
        let frozen = FrozenDisplay(displayID: screen.displayID, screen: screen, image: image, scale: screen.backingScaleFactor)
        return DebugUITest.Synthetic(frozen: frozen, windows: [global(ShowcaseArt.Scene.map.window, on: screen)])
    }

    /// 合成的演示桌面图片（垫在 Velos 窗口后面截图用）
    static func desktopImage(for screen: NSScreen, _ scene: ShowcaseArt.Scene = .map) -> CGImage? {
        ShowcaseArt.desktop(scene, screen: screen.frame.size, scale: screen.backingScaleFactor)
    }

    // MARK: - 截取

    /// 截取屏幕上 globalRect（单位：点）：只截 Velos 自己的窗口，其他任何内容都不会出现
    private static func captureImage(_ globalRect: CGRect, on screen: NSScreen) async -> CGImage? {
        let pid = ProcessInfo.processInfo.processIdentifier
        guard let content = try? await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true),
              let display = content.displays.first(where: { $0.displayID == screen.displayID }) else { return nil }
        let filter = SCContentFilter(display: display, including: content.windows.filter { $0.owningApplication?.processID == pid })
        let scale = CGFloat(filter.pointPixelScale)
        let config = SCStreamConfiguration()
        config.width = Int(filter.contentRect.width * scale)
        config.height = Int(filter.contentRect.height * scale)
        config.showsCursor = false
        guard let full = try? await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config) else { return nil }
        let f = screen.frame
        let rect = globalRect.intersection(f)
        return full.cropping(to: CGRect(x: (rect.minX - f.minX) * scale, y: (f.maxY - rect.maxY) * scale,
                                        width: rect.width * scale, height: rect.height * scale).integral)
    }

    private static func save(_ image: CGImage, _ name: String, _ dir: URL) {
        try? NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])?.write(to: dir.appendingPathComponent(name))
    }

    /// 只截 Velos 自己的窗口
    private static func capture(_ globalRect: CGRect, on screen: NSScreen, name: String, dir: URL) async {
        if let image = await captureImage(globalRect, on: screen) { save(image, name, dir) }
    }

    /// 单独截取一个 Velos 窗口（设置窗口）
    static func captureWindow(_ window: NSWindow, name: String, dir: URL) async {
        guard let content = try? await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true),
              let target = content.windows.first(where: { $0.windowID == CGWindowID(window.windowNumber) }) else { return }
        let filter = SCContentFilter(desktopIndependentWindow: target)
        let scale = CGFloat(filter.pointPixelScale)
        let config = SCStreamConfiguration()
        config.width = Int(filter.contentRect.width * scale)
        config.height = Int(filter.contentRect.height * scale)
        config.showsCursor = false
        guard let image = try? await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config) else { return }
        try? NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])?.write(to: dir.appendingPathComponent(name))
    }

    /// 垫在录屏界面、缩略图下面的演示桌面窗口（只给截图用，鼠标可以穿透）
    static func makeBackdrop(for screen: NSScreen, image: CGImage, level: NSWindow.Level) -> NSWindow {
        let window = NSWindow(contentRect: screen.frame, styleMask: .borderless, backing: .buffered, defer: false)
        window.level = level
        window.isReleasedWhenClosed = false
        window.ignoresMouseEvents = true
        window.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle]
        let view = NSView(frame: CGRect(origin: .zero, size: screen.frame.size))
        view.wantsLayer = true
        view.layer?.contents = image
        view.layer?.contentsGravity = .resize
        window.contentView = view
        window.orderFrontRegardless()
        return window
    }

    // MARK: - 设置窗口实拍

    /// 拍设置窗口，再拍编辑截图、视频预览两种窗口（用 ScreenCaptureKit 拍 Velos 自己的窗口，能看到真实的玻璃效果）。
    /// 窗口后面垫一张合成的演示桌面，玻璃透出来的只有它，不会拍到真实屏幕内容。
    /// 用法：open --env VELOS_SETTINGS_SHOTS=/输出目录 build/Velos.app（设置窗口固定是浅色）
    static func runSettingsShotsIfRequested() {
        guard let path = ProcessInfo.processInfo.environment["VELOS_SETTINGS_SHOTS"] else { return }
        let dir = URL(fileURLWithPath: path, isDirectory: true)
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(500))
            guard let screen = NSScreen.main, let image = desktopImage(for: screen) else { return }
            let backdrop = makeBackdrop(for: screen, image: image, level: .normal)
            for tab in SettingsTab.allCases {
                SettingsWindowController.show(tab)
                try? await Task.sleep(for: .milliseconds(800))
                if let window = NSApp.windows.first(where: { $0.title == tab.title && $0.isVisible }) {
                    await captureWindow(window, name: "settings-\(tab.rawValue).png", dir: dir)
                    // 连同后面的演示桌面一起拍：看得出背景的玻璃是不是真的透光（只拍窗口时后面是空的，玻璃只会是一块灰）
                    if tab == .general {
                        await capture(window.frame.insetBy(dx: -40, dy: -40), on: screen,
                                      name: "settings-general-desktop.png", dir: dir)
                    }
                    // 内容超过一屏的页面：再拍一张滚到底的
                    if let scroll = Self.firstScrollView(in: window.contentView),
                       let document = scroll.documentView, document.frame.height > scroll.contentView.bounds.height + 1 {
                        let bottom = document.isFlipped ? document.frame.height - scroll.contentView.bounds.height : 0
                        scroll.contentView.scroll(to: CGPoint(x: 0, y: bottom))
                        scroll.reflectScrolledClipView(scroll.contentView)
                        try? await Task.sleep(for: .milliseconds(400))
                        await captureWindow(window, name: "settings-\(tab.rawValue)-bottom.png", dir: dir)
                    }
                }
            }
            // 另外两种带标题栏的窗口：编辑截图、视频预览（没有真的视频，只看窗口）
            SettingsWindowController.currentWindow?.orderOut(nil)
            if let picture = image.cropping(to: CGRect(x: 0, y: 0, width: image.width / 2, height: image.height / 2)) {
                AnnotationEditorWindowController.open(CapturedImage(image: picture, scale: screen.backingScaleFactor, sourceRect: .zero))
            }
            _ = VideoPreviewWindowController.show(dir.appendingPathComponent("演示.mp4"), videoSize: CGSize(width: 640, height: 360))
            try? await Task.sleep(for: .milliseconds(800))
            for (title, name) in [("编辑截图", "window-editor.png"), ("演示.mp4", "window-video.png")] {
                guard let window = NSApp.windows.first(where: { $0.title == title && $0.isVisible }) else { continue }
                await captureWindow(window, name: name, dir: dir)
            }
            backdrop.close()
            NSApp.terminate(nil)
        }
    }

    private static func firstScrollView(in view: NSView?) -> NSScrollView? {
        guard let view else { return nil }
        if let scroll = view as? NSScrollView { return scroll }
        for subview in view.subviews { if let found = firstScrollView(in: subview) { return found } }
        return nil
    }

    // MARK: - 拍摄

    static func runIfRequested() {
        guard let dir = outputDir else { return }
        ScreenshotOutput.dryRun = true
        ScreenshotOutput.dryRunDirectory = dir.appendingPathComponent("output", isDirectory: true)
        NSApp.appearance = NSAppearance(named: .aqua)   // 晾衣绳跟随系统的深浅，拍的时候统一用浅色
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(1))
            if let screen { await run(on: screen, dir: dir) }
            ToolStyleMemory.debugCleanUp()
            Log.capture.notice("界面截图拍摄完成")
            NSApp.terminate(nil)
        }
    }

    /// 舞台那一块拍下来，切成圆角；extras：真的界面拍不到的（手里拖着的图、鼠标指针）画在上面
    private static func shoot(on screen: NSScreen, extras: (ShowcaseSketch) -> Void = { _ in }) async -> CGImage? {
        guard let image = await captureImage(global(CGRect(origin: .zero, size: ShowcaseArt.stage), on: screen), on: screen) else { return nil }
        return ShowcaseSketch.image(ShowcaseArt.stage, scale: 2) { c in
            let r = CGRect(origin: .zero, size: c.size)
            c.clipped(c.round(r, 20)) {
                c.image(image, in: r)
                extras(c)
            }
        }
    }

    private static func write(_ data: Data?, _ name: String, _ dir: URL) {
        try? data?.write(to: dir.appendingPathComponent(name))
    }

    private static func run(on screen: NSScreen, dir: URL) async {
        func pause(_ milliseconds: Int) async { try? await Task.sleep(for: .milliseconds(milliseconds)) }
        func photograph(_ name: String, extras: (ShowcaseSketch) -> Void = { _ in }) async {
            write(await shoot(on: screen, extras: extras).map { ShowcaseWeb.avif($0, quality: 0.82) }, name + ".avif", dir)
        }
        /// 窗口里的一点（左上角为原点）→ 屏幕上的位置
        func point(_ scene: ShowcaseArt.Scene, _ x: CGFloat, _ y: CGFloat) -> CGPoint {
            global(CGRect(x: scene.window.minX + x, y: scene.window.minY + y, width: 0, height: 0), on: screen).origin
        }
        func backdrop(_ scene: ShowcaseArt.Scene) -> NSWindow? {
            desktopImage(for: screen, scene).map { makeBackdrop(for: screen, image: $0, level: .normal) }
        }

        // 标题图：不用拍，全是画出来的
        write(Data(ShowcaseHero.svg().utf8), "velos.svg", dir)

        // 1. 早上：选中地图窗口，圈出傍晚看日落的地方
        CaptureCoordinator.shared.beginScreenshot()
        await pause(600)
        guard let session = CaptureCoordinator.shared.debugSession else { return }
        func drag(_ points: [CGPoint]) {
            guard let first = points.first, let last = points.last else { return }
            session.overlayMouseDown(at: first)
            for p in points.dropFirst() { session.overlayMouseDragged(to: p) }
            session.overlayMouseUp(at: last)
        }
        func click(_ p: CGPoint) { session.overlayMouseDown(at: p); session.overlayMouseUp(at: p) }
        session.overlayMouseMoved(to: point(.map, 400, 300))
        await pause(300)
        click(point(.map, 400, 300))
        var style = AnnotationStyle()
        style.color = AnnotationPalette.colors[1]
        session.debugSetStyle(style)
        session.debugSelectTool(.highlighter)
        drag(stride(from: 62, through: 210, by: 8).map { point(.map, $0, 353) })
        style.color = AnnotationPalette.colors[0]
        session.debugSetStyle(style)
        session.debugSelectTool(.counter)
        click(point(.map, 266, 340))
        click(point(.map, 396, 172))
        session.debugSelectTool(.text)
        click(point(.map, 268, 62))
        session.debugAnnotator?.debugType("傍晚在这儿看日落")
        session.debugAnnotator?.debugTextView?.doCommand(by: #selector(NSResponder.insertNewline(_:)))
        session.debugSelectTool(.arrow)
        drag([point(.map, 440, 84), point(.map, 470, 94), point(.map, 494, 102)])
        // 手画的圈：起笔、收笔错开一点
        session.debugSelectTool(.pen)
        drag((0...72).map { i in
            let t = CGFloat(i) / 72, a = -2.55 + t * 6.75, r = 1 + 0.10 * t - 0.03 * sin(t * 9)
            return point(.map, 554 + cos(a) * 52 * r, 119 + sin(a) * 36 * r)
        })
        await pause(500)
        await photograph("annotate")
        // 截窗口时四个角是透明的，演示桌面没有真窗口，在这里照样切掉
        let annotated = session.debugResultImage().map { image in
            ShowcaseSketch.image(CGSize(width: image.width / 2, height: image.height / 2)) { c in
                c.image(image, in: CGRect(origin: .zero, size: c.size), radius: 20)
            }
        }

        // 2. 上午：早上圈好的图挂在绳子上，拖进聊天窗口
        let line = ClotheslineController.shared, prefs = Preferences.shared
        line.debugIgnoresRealPointer = true
        (prefs.clotheslineEnabled, prefs.screenshotShowThumbnail) = (true, true)
        ScreenshotHistory.shared.clear()
        await pause(300)
        session.debugPerform(.cancel)
        var desk = backdrop(.line)
        let pictures = [ShowcaseSketch.image(CGSize(width: 260, height: 330)) { ShowcaseArt.checklist($0) },
                        ShowcaseSketch.image(CGSize(width: 480, height: 320)) { ShowcaseArt.palette($0) },
                        ShowcaseSketch.image(CGSize(width: 270, height: 330)) { ShowcaseArt.sunCard($0) },
                        ShowcaseSketch.image(CGSize(width: 600, height: 400)) { ShowcaseArt.peachRiver($0, CGRect(origin: .zero, size: $0.size)) }, annotated].compactMap { $0 }
        for (i, picture) in pictures.enumerated() {
            guard let png = ImageEncoder.encode(picture, format: .png, scale: 2) else { continue }
            ScreenshotHistory.write(png: png, image: picture, scale: 2, date: Date().addingTimeInterval(Double(i - 20)))
        }
        await pause(400)
        line.toggle()
        if let panel = line.debugPanel {
            // 绳子只拉满舞台，挂在画出来的菜单栏下面
            line.debugModel.visibleCount = ClotheslineLayout.capacity(width: ShowcaseArt.stage.width)
            panel.setFrame(global(CGRect(x: 0, y: 30, width: ShowcaseArt.stage.width, height: panel.frame.height), on: screen), display: true)
        }
        await pause(2600)
        let card = line.debugModel.items.last
        line.debugModel.draggingID = card?.id
        await pause(500)
        await photograph("clothesline") { c in
            guard let card, let photo = annotated else { return }
            let size = ClotheslineLayout.imageSize(for: card.thumb.size, floats: card.floats), at = CGPoint(x: 662, y: 598)
            c.context.setShadow(offset: CGSize(width: 0, height: -12), blur: 28, color: ShowcaseArt.hex(0x1E0F28, 0.34).cgColor)
            c.image(photo, in: CGRect(x: at.x - size.width * 0.70, y: at.y - size.height * 0.72, width: size.width * 1.2, height: size.height * 1.2))
            c.context.setShadow(offset: .zero, blur: 0, color: nil)
            c.pointer(at: at)
        }
        line.debugModel.draggingID = nil
        line.hide()
        await pause(400)
        ScreenshotHistory.shared.clear()
        desk?.close()

        // 3. 中午：桃花源记，边滚边拼。文章一帧帧喂进去（不截真实屏幕），预览里是拼好的长图
        desk = backdrop(.article)
        let view = CGRect(x: ShowcaseArt.Scene.article.window.minX, y: ShowcaseArt.Scene.article.window.minY + ShowcaseArt.articleBar, width: 600, height: 460)
        let long = LongCaptureSession(region: global(view, on: screen), screen: screen)
        long.debugStartWithoutCapture()
        let scale = screen.backingScaleFactor, article = ShowcaseSketch.image(ShowcaseArt.articleSize, scale: scale) { ShowcaseArt.article($0) }
        for top in stride(from: 0, through: ShowcaseArt.articleScroll, by: 60) {
            if let crop = article.cropping(to: CGRect(x: 0, y: top * scale, width: view.width * scale, height: view.height * scale)), let frame = PixelFrame(image: crop) { long.debugFeed(frame) }
            await pause(60)
        }
        await pause(500)
        await photograph("long-capture")
        long.debugCancel()
        await pause(300)
        desk?.close()

        // 4. 傍晚：录下那场日落（没有真的开始录制）
        desk = backdrop(.sundown)
        let region = global(ShowcaseArt.Scene.sundown.window, on: screen), manager = RecordingManager.shared
        let frame = RecordingFrameWindow(region: region, screen: screen, isFullScreen: false)
        frame.orderFrontRegardless()
        manager.debugElapsedOverride = 12
        let controls = RecordingControlBar(manager: manager)
        controls.place(near: region, on: screen, isFullScreen: false)
        controls.orderFrontRegardless()
        await pause(500)
        if let photo = await shoot(on: screen) {
            // 计时每一秒拍一次，只留数字那一小块：README 里红框内的日落会动，计时跟着走
            let bar = controls.debugBarFrame, stage = global(CGRect(origin: .zero, size: ShowcaseArt.stage), on: screen)
            let place = CGRect(x: (bar.minX - stage.minX).rounded() + 30, y: (stage.maxY - bar.maxY).rounded() + 8, width: 50, height: bar.height.rounded() - 16)
            var digits: [CGImage] = []
            for second in 0..<ShowcaseSunset.seconds {
                manager.debugElapsedOverride = 12 + TimeInterval(second)
                await pause(350)
                if let image = await shoot(on: screen)?.cropping(to: place.applying(.init(scaleX: 2, y: 2))) { digits.append(image) }
            }
            write(Data(ShowcaseSunset.svg(photo: photo, digits: digits, at: place).utf8), "recording.svg", dir)
        }
        controls.close()
        frame.close()
        manager.debugElapsedOverride = nil
        desk?.close()

        // 5. 夜里：框选诗的第一节，真的识别一遍、真的翻译一遍。没下载过语言包的电脑用记下来的 Apple 译文（不弹下载提示）
        desk = backdrop(.book)
        let verse = ShowcaseArt.firstVerse.offsetBy(dx: ShowcaseArt.Scene.book.window.minX, dy: ShowcaseArt.Scene.book.window.minY)
        let origin = ShowcaseArt.stage(in: screen.frame.size).origin
        let pixels = verse.offsetBy(dx: origin.x, dy: origin.y).applying(.init(scaleX: scale, y: scale))
        guard let crop = desktopImage(for: screen, .book)?.cropping(to: pixels), let recognized = try? await OCRClient.shared.recognize(crop, pointSize: verse.size) else { return }
        if await LanguageAvailability().status(from: Locale.Language(identifier: "en"), to: Locale.Language(identifier: "zh-Hans")) != .installed {
            TranslationModel.debugTranslator = { _, _, _ in "真的会有一个早晨吗？\n有白天这种东西吗？\n我可以从山上看到它吗\n如果我和他们一样高呢？" }
        }
        let model = TranslationModel(result: recognized, recognitionTime: .milliseconds(180))
        model.use(.apple)
        let result = TranslationWindow(model: model, near: global(verse, on: screen))
        result.show()
        model.translate()
        await pause(3500)
        result.debugWindow.setFrame(global(CGRect(origin: CGPoint(x: 632, y: 206), size: result.debugWindow.frame.size), on: screen), display: true)
        await pause(500)
        await photograph("translate")
        Log.capture.notice("README 配图：译文窗口 \(result.debugWindow.frame.height, privacy: .public) 高，译文 \(model.translation, privacy: .public)")
        result.close(reason: "拍完了")
        TranslationModel.debugTranslator = nil
        desk?.close()
    }
}
#endif
