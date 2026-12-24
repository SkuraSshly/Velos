import AppKit
import ImageIO
import Synchronization
import Testing
import VelosOCRKit
@testable import Velos

/// 丢过图的几个地方：都用合成图片、临时文件夹，不碰用户的文件
@Suite(.serialized) @MainActor struct HistoryTests {
    private func folder() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("velos-tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    /// 每个 seed 一张不同的图
    private func picture(_ seed: Int, width: Int = 400, height: Int = 260) -> CGImage {
        let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                space: CGColorSpace(name: CGColorSpace.displayP3)!,
                                bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)!
        context.setFillColor(CGColor(gray: 1, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        for i in 0..<60 {
            context.setFillColor(CGColor(red: CGFloat((seed * 37 + i * 11) % 255) / 255, green: CGFloat(i) / 60, blue: 0.4, alpha: 1))
            context.fill(CGRect(x: (seed * 13 + i * 29) % width, y: (i * 17) % height, width: 23, height: 9))
        }
        return context.makeImage()!
    }

    private func hang(_ image: CGImage, date: Date = Date()) throws {
        let png = try #require(ImageEncoder.encode(image, format: .png, scale: 2))
        ScreenshotHistory.write(png: png, image: image, scale: 2, date: date)
    }

    @Test func 同一毫秒挂上几张_一张不少() throws {
        ScreenshotHistory.debugDirectory = try folder()
        let now = Date()
        for seed in 0..<5 { try hang(picture(seed), date: now) }
        #expect(ScreenshotHistory.entries().count == 5)
    }

    @Test func 选几张一起保存_一张不少() async throws {
        ScreenshotHistory.debugDirectory = try folder()
        let output = try folder()
        ScreenshotOutput.dryRunDirectory = output
        defer { ScreenshotOutput.dryRunDirectory = nil }
        for round in 0..<5 {
            let captures = (0..<6).map { CapturedImage(image: picture(round * 10 + $0), scale: 2, sourceRect: .zero) }
            await withCheckedContinuation { (done: CheckedContinuation<Void, Never>) in
                var left = captures.count
                for capture in captures {
                    ScreenshotOutput.save(capture) { _ in
                        left -= 1
                        if left == 0 { done.resume() }
                    }
                }
            }
        }
        #expect(try FileManager.default.contentsOfDirectory(atPath: output.path).count == 30)
    }

    /// 复制到一块单独的剪贴板，不碰用户的
    private func copying(to board: NSPasteboard) -> OutputOptions {
        OutputOptions(copyToClipboard: true, saveToFile: false, showThumbnail: false, format: .png,
                      directory: FileManager.default.temporaryDirectory, pasteboard: board, recordsHistory: false)
    }

    /// 排着队的都做完，它们通知主线程的也都送到了
    private func settle() async {
        ScreenshotOutput.encoding.sync {}
        ScreenshotOutput.saving.sync {}
        await withCheckedContinuation { done in DispatchQueue.main.async { done.resume() } }
    }

    @Test func 连着截两张_剪贴板里马上就是后一张_先截的不会再盖回来() async throws {
        let board = NSPasteboard(name: .init("local.velos.tests.\(UUID().uuidString)"))
        defer { board.releaseGlobally() }
        func width() -> Int? { board.data(forType: .png).flatMap(NSBitmapImageRep.init(data:))?.pixelsWide }
        ScreenshotOutput.deliver(picture(1, width: 2400, height: 6000), scale: 2, sourceRect: .zero, shutter: false, options: copying(to: board))
        ScreenshotOutput.deliver(picture(2), scale: 2, sourceRect: .zero, shutter: false, options: copying(to: board))
        #expect(width() == 400)   // 还在后台压缩就粘贴：等它好了，给的就是这一张
        await settle()
        #expect(width() == 400)
    }

    @Test func 存文件的硬盘很慢_粘贴不用跟着等() {
        let board = NSPasteboard(name: .init("local.velos.tests.\(UUID().uuidString)"))
        defer { board.releaseGlobally() }
        ScreenshotOutput.saving.suspend()
        defer { ScreenshotOutput.saving.resume() }
        ScreenshotOutput.deliver(picture(1), scale: 2, sourceRect: .zero, shutter: false, options: copying(to: board))
        #expect(board.data(forType: .png) != nil)
    }

    @Test func 截完马上复制别的_不会被截图盖掉() async throws {
        let board = NSPasteboard(name: .init("local.velos.tests.\(UUID().uuidString)"))
        defer { board.releaseGlobally() }
        ScreenshotOutput.deliver(picture(1, width: 2400, height: 6000), scale: 2, sourceRect: .zero, shutter: false, options: copying(to: board))
        board.clearContents()
        board.setString("后来复制的字", forType: .string)
        await settle()
        #expect(board.string(forType: .string) == "后来复制的字")
    }

    @Test func 挂上时说得出是哪一刻截的那张() async throws {
        ScreenshotHistory.debugDirectory = try folder()
        await settle()   // 前面的测试发的通知先送完
        var arrivals: [ScreenshotHistory.Arrival?] = []
        let observer = NotificationCenter.default.addObserver(forName: ScreenshotHistory.didChange, object: nil, queue: nil) { note in
            MainActor.assumeIsolated { arrivals.append(note.userInfo?[ScreenshotHistory.arrivalKey] as? ScreenshotHistory.Arrival) }
        }
        defer { NotificationCenter.default.removeObserver(observer) }
        let start = Date(), dates = (0..<3).map { start.addingTimeInterval(Double($0)) }
        try hang(picture(1), date: dates[0])
        try hang(picture(2), date: dates[1])
        try hang(picture(1), date: dates[2])   // 同一张又截了一次：挪到最新，飞过去的也是它
        ScreenshotHistory.shared.setPinned(ScreenshotHistory.entries(), true)   // 不是刚截的：没有要飞的
        await settle()
        #expect(arrivals.map { $0?.date } == dates + [nil])
        let entries = ScreenshotHistory.entries()
        #expect(arrivals[1...2].map { $0?.name } == entries.reversed().map(\.url.lastPathComponent))
    }

    @Test func 预览里改过的图_放在后台存_马上复制也是改过的() async throws {
        ScreenshotHistory.debugDirectory = try folder()
        try hang(picture(1))
        let entry = try #require(ScreenshotHistory.entries().first), history = ScreenshotHistory.shared
        let before = try Data(contentsOf: entry.thumbnailURL)
        let edited = try folder().appendingPathComponent("改过.png")
        let png = try #require(ImageEncoder.encode(picture(2), format: .png, scale: 1))
        ScreenshotOutput.encoding.suspend()
        history.replace(entry, withContentsOf: edited)
        let written = Result { try png.write(to: edited) }   // 这时才有文件：主线程上要是自己去读，就什么都读不到
        ScreenshotOutput.encoding.resume()
        try written.get()
        #expect(history.image(for: entry).flatMap(ScreenshotHistory.pixelHash) == ScreenshotHistory.pixelHash(picture(2)))
        await settle()
        let stored = try #require(NSImage(contentsOf: entry.url)?.cgImage(forProposedRect: nil, context: nil, hints: nil))
        #expect(ScreenshotHistory.pixelHash(stored) == ScreenshotHistory.pixelHash(picture(2)))
        #expect(try Data(contentsOf: entry.thumbnailURL) != before)
        // 指纹也换了：再截到原来那张是新的一张，不会当成同一张
        try hang(picture(1))
        #expect(ScreenshotHistory.entries().count == 2)
    }

    @Test func 预览里改完马上取下_不会自己挂回来() async throws {
        ScreenshotHistory.debugDirectory = try folder()
        try hang(picture(1))
        let entry = try #require(ScreenshotHistory.entries().first)
        let edited = try folder().appendingPathComponent("改过.png")
        try #require(ImageEncoder.encode(picture(2), format: .png, scale: 1)).write(to: edited)
        ScreenshotOutput.encoding.suspend()
        ScreenshotHistory.shared.replace(entry, withContentsOf: edited)
        try? FileManager.default.removeItem(at: entry.url)
        ScreenshotOutput.encoding.resume()
        await settle()
        #expect(ScreenshotHistory.entries().isEmpty)
    }

    @Test func 取消钉住很旧的图_不会消失_挪到最新() throws {
        ScreenshotHistory.debugDirectory = try folder()
        let start = Date().addingTimeInterval(-10_000)
        try hang(picture(0), date: start)
        ScreenshotHistory.shared.setPinned(ScreenshotHistory.entries(), true)
        for seed in 1...30 { try hang(picture(seed), date: start.addingTimeInterval(Double(seed))) }
        let old = ScreenshotHistory.entries().first { $0.pinned }
        let pinned = try #require(old)
        ScreenshotHistory.shared.setPinned([pinned], false, visible: 8)
        let newest = try #require(ScreenshotHistory.entries().first)
        #expect(!newest.pinned)
        #expect(ScreenshotHistory.shared.image(for: newest).flatMap(ScreenshotHistory.pixelHash) == ScreenshotHistory.pixelHash(picture(0)))
        #expect(FileManager.default.fileExists(atPath: newest.thumbnailURL.path))
    }

    @Test func 超出保留数量_最旧的走_钉住的留着() throws {
        ScreenshotHistory.debugDirectory = try folder()
        let start = Date().addingTimeInterval(-10_000), keep = ScreenshotHistory.retention
        try hang(picture(0), date: start)
        ScreenshotHistory.shared.setPinned(ScreenshotHistory.entries(), true)
        for seed in 1...(keep + 5) { try hang(picture(seed), date: start.addingTimeInterval(Double(seed))) }
        let left = ScreenshotHistory.entries()
        #expect(left.count == keep + 1 && left.filter(\.pinned).count == 1)
        #expect(ScreenshotHistory.keep(0) == 25 && ScreenshotHistory.keep(50) == 50 && ScreenshotHistory.keep(7) == 25)
    }

    @Test func 取消钉住不久前的图_还是同一张_回到按时间该在的位置() throws {
        ScreenshotHistory.debugDirectory = try folder()
        let start = Date().addingTimeInterval(-100)
        for seed in 0..<4 { try hang(picture(seed), date: start.addingTimeInterval(Double(seed))) }
        let before = ScreenshotHistory.entries()
        for entry in before {   // 每个位置都试：最新的、中间的、最旧的
            ScreenshotHistory.shared.setPinned([entry], true)
            ScreenshotHistory.shared.setPinned([entry], false, visible: 8)
            #expect(ScreenshotHistory.entries() == before)
        }
    }

    @Test func 钉住和取消钉住_卡片不重新挂() throws {
        ScreenshotHistory.debugDirectory = try folder()
        try hang(picture(0))
        let model = ClotheslineModel()
        model.reload()
        let card = try #require(model.items.first)
        for pinned in [true, false] {
            ScreenshotHistory.shared.setPinned([card.entry], pinned, visible: 8)
            model.reload()
            #expect(model.items.map(\.id) == [card.id])          // 同一张卡片：不会消失再落下来
            #expect(model.items.first?.thumb === card.thumb)     // 同一张图：不会闪
            #expect(model.items.first?.pinned == pinned)
        }
    }

    @Test func 取下的从绳上掉下去_拖走的不掉() throws {
        ScreenshotHistory.debugDirectory = try folder()
        let sound = Preferences.shared.soundEffects
        Preferences.shared.soundEffects = false
        defer { Preferences.shared.soundEffects = sound }
        let start = Date().addingTimeInterval(-100)
        for seed in 0..<5 { try hang(picture(seed), date: start.addingTimeInterval(Double(seed))) }
        let model = ClotheslineModel()
        model.reload()
        let ids = model.items.map(\.id)
        var fallen: [[URL]] = []
        model.onFall = { photos in
            fallen.append(photos.map(\.id))
            #expect(photos.allSatisfy { photo in model.items.contains { $0.id == photo.id } })   // 还挂着，位置量得到
        }
        model.movedAway([ids[0]])               // 拖到别处
        model.remove(ids[1], intoTrash: true)   // 拖到废纸篓
        #expect(fallen.isEmpty)
        model.remove(ids[2])
        model.removeAll()
        #expect(fallen == [[ids[2]], Array(ids[3...])])
        #expect(model.items.isEmpty)
    }

    @Test func 在访达里移动存好的文件_绳上的不受影响() throws {
        ScreenshotHistory.debugDirectory = try folder()
        let place = try folder(), image = picture(1)
        try hang(image)
        let file = place.appendingPathComponent("a.png")
        try Data("x".utf8).write(to: file)
        ScreenshotHistory.noteSaved(file, image: image)
        #expect(ScreenshotHistory.shared.savedFiles(for: ScreenshotHistory.entries()).count == 1)
        try FileManager.default.moveItem(at: file, to: place.appendingPathComponent("改了名.png"))
        #expect(ScreenshotHistory.entries().count == 1)
        #expect(ScreenshotHistory.shared.savedFiles(for: ScreenshotHistory.entries()).isEmpty)
    }

    @Test func 旧版挂的录屏替身拿掉_原文件不动() throws {
        let directory = try folder(), video = try folder().appendingPathComponent("录屏.mp4")
        ScreenshotHistory.debugDirectory = directory
        try Data("video".utf8).write(to: video)
        try hang(picture(1))
        let link = directory.appendingPathComponent("20261201-120000-000@1x.mp4")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: video)
        ScreenshotHistory.removeLegacyLinks()
        #expect((try? FileManager.default.destinationOfSymbolicLink(atPath: link.path)) == nil)
        #expect(FileManager.default.fileExists(atPath: video.path))
        #expect(ScreenshotHistory.entries().count == 1)
    }

    @Test func PNG像素和DPI不变() throws {
        let image = picture(3)
        let data = try #require(ImageEncoder.encode(image, format: .png, scale: 2))
        let source = try #require(CGImageSourceCreateWithData(data as CFData, nil))
        let back = try #require(CGImageSourceCreateImageAtIndex(source, 0, nil))
        #expect(ScreenshotHistory.pixelHash(back) == ScreenshotHistory.pixelHash(image))
        let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]
        #expect(abs((properties?[kCGImagePropertyDPIWidth] as? Double ?? 0) - 144) < 0.5)
        #expect(back.colorSpace?.name == CGColorSpace.displayP3)
    }
}

@Suite(.serialized) @MainActor struct TranslationSwitchTests {
    @Test func 换了引擎_先选的慢结果不会盖掉后选的() async throws {
        let returned = Mutex<Set<EngineID>>([])
        EngineID.debugOnline = { engine, _ in
            try? await Task.sleep(for: .milliseconds(engine == .deepl ? 300 : 30))
            returned.withLock { _ = $0.insert(engine) }
            return engine.rawValue
        }
        defer { EngineID.debugOnline = nil }
        let result = OCRResult(text: "hello world, this is a test", language: .english, confidence: 1, lines: [])
        let model = TranslationModel(result: result, recognitionTime: .zero)
        model.use(.deepl)
        try await Task.sleep(for: .milliseconds(20))
        model.use(.baidu)
        // 等两个都回来了再看，不等固定的时间：同时跑着别的测试，忙的时候会来不及
        for _ in 0..<250 where returned.withLock({ $0.count }) < 2 || model.status != .done {
            try await Task.sleep(for: .milliseconds(20))
        }
        try await Task.sleep(for: .milliseconds(50))
        #expect(model.engine == .baidu)
        #expect(model.translation == EngineID.baidu.rawValue)
        #expect(model.status == .done)
    }

    private func window(_ text: String = "hello world, this is a test") -> TranslationWindow {
        _ = NSApplication.shared
        let result = OCRResult(text: text, language: .english, confidence: 1, lines: [])
        return TranslationWindow(model: TranslationModel(result: result, recognitionTime: .zero), near: CGRect(x: 100, y: 100, width: 200, height: 100))
    }

    /// 点窗口最上面一条（藏着的标题栏）时，系统自己先处理，看着像点了别的 App：以前一点语言按钮窗口就没了
    @Test func 点顶上的语言和图钉_窗口不会自己关掉() {
        let window = window()
        var closed = false
        window.onClose = { closed = true }
        let frame = window.frame
        for x in stride(from: 5, to: frame.width, by: 40) {
            for y in [2.0, 14, 27, 31] { window.debugClickElsewhere(at: CGPoint(x: frame.minX + x, y: frame.maxY - y)) }
        }
        #expect(!closed)
        window.debugClickElsewhere(at: CGPoint(x: frame.midX, y: frame.maxY + 20))   // 真的点到外面：照样关
        #expect(closed)
    }

    @Test(arguments: [EngineID.apple, .deepl]) func 关了窗口_迟到的译文不动剪贴板(engine: EngineID) async throws {
        let board = NSPasteboard(name: .init("local.velos.tests.\(UUID().uuidString)"))
        let oldBoard = Clipboard.target, oldAuto = Preferences.shared.translateAutoCopy
        Clipboard.target = board
        Preferences.shared.translateAutoCopy = true
        let returned = Mutex(false)
        @Sendable func late() async -> String {
            try? await Task.sleep(for: .milliseconds(100))
            returned.withLock { $0 = true }
            return "迟到的译文"
        }
        EngineID.debugOnline = { _, _ in await late() }
        TranslationModel.debugTranslator = { _, _, _ in await late() }
        defer {
            EngineID.debugOnline = nil
            TranslationModel.debugTranslator = nil
            Preferences.shared.translateAutoCopy = oldAuto
            Clipboard.target = oldBoard
            board.releaseGlobally()
        }
        let window = window()
        window.model.use(engine)
        try await Task.sleep(for: .milliseconds(20))
        window.close(reason: "测试", returnsFocus: false)
        board.clearContents()
        board.setString("关窗后复制的字", forType: .string)
        for _ in 0..<250 where !returned.withLock({ $0 }) { try await Task.sleep(for: .milliseconds(20)) }
        try await Task.sleep(for: .milliseconds(50))
        #expect(board.string(forType: .string) == "关窗后复制的字")
    }

    @Test func 关窗只停自己的识别_钉住的不受影响() {
        let pinned = window(), new = window()
        for window in [pinned, new] { window.recognition = Task { try? await Task.sleep(for: .seconds(60)) } }
        new.close(reason: "测试", returnsFocus: false)
        #expect(new.recognition?.isCancelled == true && pinned.recognition?.isCancelled == false)
        pinned.close(reason: "测试", returnsFocus: false)
        #expect(pinned.recognition?.isCancelled == true)
    }

    @Test func Key没存进钥匙串_说出来_不当作存好了() throws {
        defer {
            EngineKeychain.debugStatus = nil
            EngineKeychain.forgetCached()
        }
        let settings = EngineSettingsModel(), engine = EngineID.deepl, field = try #require(engine.fields.first).key
        EngineKeychain.debugStatus = errSecSuccess
        settings.binding(engine, field).wrappedValue = "旧的 "
        #expect(engine.credential(field) == "旧的" && settings.result(engine) == nil)
        EngineKeychain.debugStatus = errSecAuthFailed
        settings.binding(engine, field).wrappedValue = "新的"
        #expect(engine.credential(field) == "旧的")
        #expect(settings.result(engine)?.contains("没能存进钥匙串") == true)
        settings.clear(engine, field)
        #expect(engine.isFilled(field))
        #expect(settings.result(engine)?.contains("没能清除") == true)
        EngineKeychain.debugStatus = errSecSuccess
        settings.clear(engine, field)
        #expect(!engine.isFilled(field) && settings.result(engine) == nil)
    }

    @Test func 指定的识别语言会传给识别服务() throws {
        var options = TextRecognizer.Options()
        options.language = .japanese
        let sent = try JSONEncoder().encode(OCRRequest(pointSize: .zero, options: options))
        #expect(try JSONDecoder().decode(OCRRequest.self, from: sent).options.language == .japanese)
    }

    @Test func 长截图选区对齐到整点_不超出原来的选区() {
        let selection = CGRect(x: 100.5, y: 200.5, width: 1609.5, height: 906.5)   // 右上角正好在 1710×1107 屏幕的角上
        let region = LongCaptureSession.wholePoints(selection)
        #expect(region == CGRect(x: 101, y: 201, width: 1609, height: 906))
        #expect(selection.contains(region))
    }
}
