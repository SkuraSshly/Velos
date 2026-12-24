import AppKit

/// 截图完成后的输出选项（默认取自设置；自测时可以传入单独的选项，不改动用户设置）
struct OutputOptions: @unchecked Sendable {
    var copyToClipboard: Bool
    var saveToFile: Bool
    var showThumbnail: Bool
    var format: ImageFormat
    var directory: URL
    /// 只在主线程上用（所以上面敢标 Sendable）
    var pasteboard: NSPasteboard
    /// 记进「最近截图」
    var recordsHistory: Bool

    @MainActor
    static func current() -> OutputOptions {
        let prefs = Preferences.shared
        return OutputOptions(
            copyToClipboard: prefs.screenshotCopyToClipboard,
            saveToFile: prefs.screenshotSaveToFile,
            showThumbnail: prefs.screenshotShowThumbnail,
            format: prefs.imageFormat,
            directory: SaveLocation.directory(for: .screenshot),
            pasteboard: .general,
            recordsHistory: prefs.historyEnabled
        )
    }
}

/// 截图结果的输出：复制到剪贴板、保存到文件、屏幕角落显示缩略图。
///
/// 保存时机：默认按 Enter 只复制 + 显示缩略图，不自动存文件；
/// 用户在缩略图上点「保存」或在截图界面按 ⌘S 才保存（设置里可改为每次自动保存）。
///
/// 画质：
/// - 以原生像素输出，不缩放、不压缩（PNG 无损）
/// - 文件里写入色彩配置文件（Display P3 或 sRGB）和 DPI
/// - 剪贴板始终放 PNG（无损），格式设置只影响保存的文件
@MainActor
enum ScreenshotOutput {
    /// 后台排两队，各自一张做完再做下一张：先截的先好，也只有一张在占着压缩用的内存。
    /// 压缩单独一队：存文件、挂上绳那一队碰上网络硬盘、睡着的移动硬盘会很慢，等着粘贴的不能跟着等
    nonisolated static let encoding = DispatchQueue(label: "local.velos.encoding", qos: .userInitiated, autoreleaseFrequency: .workItem)
    nonisolated static let saving = DispatchQueue(label: "local.velos.saving", qos: .userInitiated, autoreleaseFrequency: .workItem)

    #if DEBUG
    /// 自测用：固定输出选项（复制 + 缩略图、不自动保存、PNG），写入私有剪贴板，不受也不影响用户设置
    static var dryRun = false
    /// 自测用：文件保存到这里，而不是用户的保存文件夹
    static var dryRunDirectory: URL?
    #endif

    /// 当前设置；forceSave 表示这次明确要求保存（⌘S、缩略图上的「保存」）
    private static func resolvedOptions(_ options: OutputOptions?, forceSave: Bool) -> OutputOptions {
        var options = options ?? .current()
        #if DEBUG
        if dryRun {
            options.pasteboard = NSPasteboard(name: .init("local.velos.selftest"))
            options.copyToClipboard = true
            options.showThumbnail = true
            options.saveToFile = false
            options.format = .png
        }
        if let dryRunDirectory { options.directory = dryRunDirectory }
        #endif
        if forceSave { options.saveToFile = true }
        return options
    }

    /// 截图完成后的输出
    /// - Parameters:
    ///   - image: 原生像素截图
    ///   - scale: 每点像素数
    ///   - sourceRect: 截取的位置（全局坐标），钉图时钉在原位
    ///   - forceSave: 无论设置如何都保存文件（截图界面按 ⌘S）
    ///   - shutter: 响一声「咔嚓」（截图、长截图完成时；编辑窗口里改完再输出时不响）
    static func deliver(_ image: CGImage, scale: CGFloat, sourceRect: CGRect,
                        forceSave: Bool = false, shutter: Bool = true, options: OutputOptions? = nil) {
        let options = resolvedOptions(options, forceSave: forceSave)
        if shutter { SoundEffects.play(.shutter) }
        let capture = CapturedImage(image: image, scale: scale, sourceRect: sourceRect)

        // 开着晾衣绳时：截图直接挂到绳上（绳子放下来一会儿），不再在角落显示缩略图；
        // 否则缩略图先出现（不等编码），手感更快
        if options.showThumbnail {
            if options.recordsHistory, ClotheslineController.shared.isEnabled {
                ClotheslineController.shared.showNextCapture(capture)
            } else {
                ThumbnailManager.shared.show(capture)
            }
        }
        guard options.copyToClipboard || options.saveToFile || options.recordsHistory else { return }

        // 截图一被粘贴（有程序来读剪贴板），对应的缩略图就完成了使命，自动收起。
        // 弱引用：剪贴板内容可能保留很久，不能因此一直占着这张截图的内存
        let onPaste: (() -> Void)? = options.showThumbnail
            ? { [weak capture] in
                guard let capture else { return }
                Log.capture.notice("截图已被粘贴，收起缩略图")
                ThumbnailManager.shared.dismiss(capture)
            }
            : nil

        // 剪贴板现在就占上，图在后台压缩好再填进去
        let copied = options.copyToClipboard ? PendingPNG() : nil
        if let copied {
            encoding.async { copied.fill(ImageEncoder.encode(image, format: .png, scale: scale)) }
            ClipboardWriter.write(to: options.pasteboard, onFirstRead: onPaste) { copied.wait() }
        }

        // 文件名在主线程确定（与截图时间一致），编码和写文件放到后台
        let fileName = SaveLocation.fileName(prefix: "截图", fileExtension: options.format.fileExtension, date: capture.date)
        let date = capture.date
        saving.async {
            let result = encodeAndSave(image, png: copied?.wait(), scale: scale, fileName: fileName, options: options)
            DispatchQueue.main.async {
                // 有了原生分辨率的无损 PNG，缩略图就不必再保留十几 MB 的未压缩图像
                if let png = result.png {
                    if options.copyToClipboard { Log.capture.notice("已复制到剪贴板（PNG，\(png.count / 1024) KB）") }
                    capture.adoptNativePNG(png)
                }
                if let url = result.fileURL {
                    capture.fileURL = url
                    Log.capture.notice("已保存：\(url.lastPathComponent, privacy: .public)")
                }
            }
            // 最近截图：存原生分辨率的无损 PNG（已经编码过就直接用）
            if options.recordsHistory, let png = result.png ?? ImageEncoder.encode(image, format: .png, scale: scale) {
                // 先记下存成了哪个文件，再挂上绳（挂上时绳子就知道它存过了）
                if let url = result.fileURL { ScreenshotHistory.noteSaved(url, image: image) }
                ScreenshotHistory.write(png: png, image: image, scale: scale, date: date)
            }
            if let error = result.error { DispatchQueue.main.async { showError(error) } }
        }
    }

    /// 把一张已有的截图保存到文件（缩略图上的「保存」按钮）。
    /// 使用当前设置的格式和保存文件夹；已经保存过则不重复保存。
    /// - Parameter onSaved: 存好后（主线程）告诉调用的一方存成了哪个文件
    static func save(_ capture: CapturedImage, onSaved: ((URL) -> Void)? = nil) {
        guard capture.fileURL == nil, !capture.isSaving, let image = capture.image else { return }
        capture.isSaving = true
        var options = resolvedOptions(nil, forceSave: true)
        options.copyToClipboard = false
        options.recordsHistory = false   // 截图完成时已经记过了
        let scale = capture.scale
        let fileName = SaveLocation.fileName(prefix: "截图", fileExtension: options.format.fileExtension, date: capture.date)
        saving.async {
            let result = encodeAndSave(image, scale: scale, fileName: fileName, options: options)
            if let url = result.fileURL { ScreenshotHistory.noteSaved(url, image: image) }
            DispatchQueue.main.async {
                capture.isSaving = false
                if let url = result.fileURL {
                    capture.fileURL = url
                    onSaved?(url)
                    Log.capture.notice("已保存：\(url.lastPathComponent, privacy: .public)")
                }
                if let error = result.error {
                    showError(error)
                }
            }
        }
    }

    private struct EncodeResult {
        /// 原生分辨率的无损 PNG（要复制，或保存的格式就是 PNG 时才有）
        var png: Data?
        var fileURL: URL?
        var error: String?
    }

    /// 在 saving 上执行：编码成设置的格式，写入文件
    /// - Parameter png: 给剪贴板压缩好的那份。保存格式也是 PNG 时用同一份，不重复编码
    nonisolated private static func encodeAndSave(_ image: CGImage, png: Data? = nil, scale: CGFloat, fileName: String,
                                                  options: OutputOptions) -> EncodeResult {
        var result = EncodeResult(png: png)
        if options.copyToClipboard, png == nil { result.error = "PNG 编码失败，未能复制到剪贴板。" }
        if options.saveToFile, options.format == .png, png == nil { result.png = ImageEncoder.encode(image, format: .png, scale: scale) }

        if options.saveToFile {
            guard let data = options.format == .png ? result.png : ImageEncoder.encode(image, format: options.format, scale: scale) else {
                result.error = "\(options.format.title) 编码失败，截图未保存。"
                return result
            }
            do {
                try FileManager.default.createDirectory(at: options.directory, withIntermediateDirectories: true)
                // 同一秒截的几张文件名一样：都在 saving 上一张一张存，找到的空名字不会被别的抢先
                let url = SaveLocation.uniqueURL(in: options.directory, fileName: fileName)
                try data.write(to: url, options: .atomic)
                result.fileURL = url
            } catch {
                result.error = "无法保存到「\(options.directory.path)」：\(error.localizedDescription)"
            }
        }
        return result
    }

    /// 输出失败要明确告诉用户，不能静默失败
    private static func showError(_ message: String) {
        Log.capture.error("截图输出失败：\(message, privacy: .public)")
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = "截图输出失败"
        alert.informativeText = message
        alert.addButton(withTitle: "好")
        alert.addButton(withTitle: "打开设置")
        if alert.runInFront() == .alertSecondButtonReturn {
            SettingsLauncher.open(.general)
        }
    }
}
