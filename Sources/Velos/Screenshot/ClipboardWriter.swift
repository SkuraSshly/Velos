import AppKit
import Synchronization

/// 把截图放进剪贴板：PNG（无损、带色彩配置文件）+ TIFF（老一些的软件只认 TIFF）。
///
/// 两种格式都是「按需提供」：剪贴板里先只登记有哪些格式，真正有程序读取（也就是粘贴）时，
/// 系统才来向 Velos 要数据。这样：
/// - 截完那一刻就能占上剪贴板，图随后在后台压缩：马上粘贴就是这张；之后再截的、再复制的排在它后面，不会反过来被它盖掉
/// - TIFF 只在需要时才从 PNG 转换，平时不占内存
/// - Velos 能知道「截图已经被粘贴了」，从而收起对应的缩略图（macOS 没有别的办法得知别的 App 粘贴了）
@MainActor
final class ClipboardWriter: NSObject, NSPasteboardItemDataProvider {
    /// 剪贴板内容被替换之前，需要保持提供者存活
    private static var current: ClipboardWriter?
    private let png: @Sendable () -> Data?
    private var onFirstRead: (() -> Void)?

    private init(png: @escaping @Sendable () -> Data?, onFirstRead: (() -> Void)?) {
        self.png = png
        self.onFirstRead = onFirstRead
    }

    /// - Parameters:
    ///   - onFirstRead: 第一次有程序读取（粘贴）时回调
    ///   - png: 粘贴时才来要；还没压缩好就等一下再给
    static func write(to pasteboard: NSPasteboard, onFirstRead: (() -> Void)? = nil, png: @escaping @Sendable () -> Data?) {
        let writer = ClipboardWriter(png: png, onFirstRead: onFirstRead)
        let item = NSPasteboardItem()
        item.setDataProvider(writer, forTypes: [.png, .tiff])
        pasteboard.clearContents()
        pasteboard.writeObjects([item])
        current = writer
    }

    nonisolated func pasteboard(_ pasteboard: NSPasteboard?, item: NSPasteboardItem,
                                provideDataForType type: NSPasteboard.PasteboardType) {
        guard let png = png() else { return }
        switch type {
        case .png:
            item.setData(png, forType: .png)
        case .tiff:
            guard let rep = NSBitmapImageRep(data: png), let tiff = rep.tiffRepresentation(using: .lzw, factor: 0) else { return }
            item.setData(tiff, forType: .tiff)
        default:
            return
        }
        // 系统会在主线程上回调；回调只触发一次
        MainActor.assumeIsolated {
            let callback = onFirstRead
            onFirstRead = nil
            callback?()
        }
    }

    nonisolated func pasteboardFinishedWithDataProvider(_ pasteboard: NSPasteboard) {
        MainActor.assumeIsolated {
            if Self.current === self { Self.current = nil }
        }
    }
}

/// 一张还在后台压缩的 PNG：要用它的先等一下，压缩好就拿到
final class PendingPNG: Sendable {
    private let ready = DispatchGroup()
    private let data = Mutex<Data?>(nil)

    init() { ready.enter() }

    /// 压缩好了（失败时给 nil）。一定要调用一次，不然等着的会一直等下去
    func fill(_ png: Data?) {
        data.withLock { $0 = png }
        ready.leave()
    }

    func wait() -> Data? {
        ready.wait()
        return data.withLock { $0 }
    }
}
