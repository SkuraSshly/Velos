// 晾衣绳的设计和部分代码移植自 Tendedero（https://github.com/alejandrobujan/tendedero）和它的修改分支
// Picline（https://github.com/Xinguangcuican/Picline）的 Line：多选（⇧ 连选、⌘ 加选）、钉住、打开。
// Copyright (c) 2026 Alejandro Buján，MIT 许可证（全文见仓库根目录 THIRD_PARTY_NOTICES.md）。
// 这里改成以 Velos 的「最近截图」为数据，界面换成 Velos 的样子。

import AppKit
import Combine

/// 绳上挂的一张截图
struct ClotheslineItem: Identifiable, Equatable {
    let entry: ScreenshotHistory.Entry
    let thumb: NSImage
    /// 每张照片都挂得有点歪，像真的晾衣绳（按文件名固定，重新读取时不会乱晃）
    let tilt: Double
    /// 浮在玻璃框里（见 CardFrame.floats）
    let floats: Bool

    var id: URL { entry.url }
    var pinned: Bool { entry.pinned }
    /// 卡片里照片那一块多大
    var photoSize: CGSize { ClotheslineLayout.photoSize(for: thumb.size, floats: floats) }

    static func == (a: ClotheslineItem, b: ClotheslineItem) -> Bool {
        a.id == b.id && a.thumb === b.thumb && a.pinned == b.pinned
    }
}

/// 晾衣绳上挂了什么、每张能做什么。
/// 数据就是「最近截图」：钉住的挂在最左边，其余最新的在右边。只在绳子放下来时读缩略图，收起后释放。
/// 比一屏多时左右滑着看（设置里保留几张就有几张，加上钉住的）
@MainActor
final class ClotheslineModel: ObservableObject {
    @Published private(set) var items: [ClotheslineItem] = []
    @Published private(set) var doneIDs: Set<URL> = []
    /// 存成过文件的：右键菜单里有「在访达中显示」
    @Published private(set) var savedIDs: Set<URL> = []
    /// 刚做完的事在卡片下面显示的小标签（「已复制」「已存好」）
    private(set) var doneText = "已复制"
    /// 选中的：⌘ 单击加选 / 取消一张，⇧ 单击从上次选的那张一路选到这张
    @Published private(set) var selectedIDs: Set<URL> = []
    @Published var draggingID: URL?
    @Published var pressedID: URL?
    /// 绳子已经从菜单栏下面滑下来
    @Published var revealed = false
    /// 一阵风：绳子放下来时照片轻轻晃一下
    @Published private(set) var gust = 0
    /// 正在从截图位置飞过来的（连着截时可能有几张）：真卡片先藏着，飞到了再出现
    @Published var flyingIDs: Set<URL> = []
    /// 第一次使用：绳子自己放下来，写一句怎么用（这时的提示文字）
    @Published var coachingText: String?

    /// 滑了多远（点）：0 是最新的那头，越大看到的越早
    @Published private(set) var scroll: CGFloat = 0

    /// 这几张马上要从绳上取下：趁它们还挂着，从现在的位置画它们掉下去（见 ClotheslineFall）
    var onFall: (([ClotheslineItem]) -> Void)?

    /// 各张卡片的位置（窗口坐标，左上角为原点），由视图上报。面板只在鼠标在卡片上时接收点击，其余地方点击穿透
    var hitRects: [URL: CGRect] = [:]
    /// 屏幕上一次放得下几张
    var visibleCount = 8

    /// ⇧ 连选从哪张量起：上一次单独选上的那张
    private var anchorID: URL?
    private var copyGeneration = 0

    // MARK: - 读取

    /// 从「最近截图」重新读：钉住的在最左边（按钉上的先后），其余最新的在右边。已经读过的缩略图直接沿用
    func reload() {
        let all = ScreenshotHistory.entries()
        let order = ScreenshotHistory.pinnedOrder()
        let pinned = all.filter(\.pinned).sorted {
            (order.firstIndex(of: $0.url.lastPathComponent) ?? 0) < (order.firstIndex(of: $1.url.lastPathComponent) ?? 0)
        }
        let loose = Array(all.filter { !$0.pinned }.reversed())
        let known = Dictionary(uniqueKeysWithValues: items.map { ($0.id, $0) })
        items = (pinned + loose).compactMap { entry in
            // 已经挂着的：图不用重新读（只是钉住、取消钉住时不会闪一下）
            if let old = known[entry.url] {
                return old.pinned == entry.pinned ? old : ClotheslineItem(entry: entry, thumb: old.thumb, tilt: old.tilt, floats: old.floats)
            }
            guard let thumb = NSImage(contentsOf: entry.thumbnailURL) ?? ScreenshotHistory.shared.image(for: entry)
                .map({ NSImage(cgImage: $0, size: .zero) }) else { return nil }
            let floats = thumb.cgImage(forProposedRect: nil, context: nil, hints: nil).map(CardFrame.floats) ?? false
            return ClotheslineItem(entry: entry, thumb: thumb, tilt: Self.tilt(for: entry.url), floats: floats)
        }
        selectedIDs.formIntersection(items.map(\.id))
        scroll(by: 0)   // 少了几张：别停在空的地方
        refreshSaved()
    }

    /// 重新看哪些存过文件
    private func refreshSaved() {
        let saved = Set(ScreenshotHistory.shared.savedFiles(for: items.map(\.entry)).keys)
        if saved != savedIDs { savedIDs = saved }
    }

    /// 这一张的图改过了：下次 reload 重新读它的缩略图
    func forget(_ url: URL) {
        items.removeAll { $0.id == url }
    }

    /// 收起后不再占着缩略图
    func unload() {
        items = []
        hitRects = [:]
        selectedIDs = []
        doneIDs = []
        anchorID = nil
        scroll = 0
    }

    /// 最左边钉住的有几张
    var pinnedLead: Int { items.prefix { $0.pinned }.count }

    /// -2.5° ~ 2.5°，由文件名决定
    private static func tilt(for url: URL) -> Double {
        var hash: UInt64 = 1469598103934665603
        for byte in url.lastPathComponent.utf8 { hash = (hash ^ UInt64(byte)) &* 1099511628211 }
        return Double(hash % 1000) / 1000 * 5 - 2.5
    }

    /// 一阵风：卡片轻轻晃一下
    func breeze() { gust += 1 }

    // MARK: - 左右滑

    func scroll(by delta: CGFloat) {
        let next = min(ClotheslineLayout.maxScroll(count: items.count, visible: visibleCount), max(0, scroll + delta))
        if next != scroll { scroll = next }
    }

    /// 回到最新的那头
    func scrollToNewest() { if scroll != 0 { scroll = 0 } }

    // MARK: - 选择（移植自 Picline 的 Line.select）

    var selectedItems: [ClotheslineItem] { items.filter { selectedIDs.contains($0.id) } }

    /// ⌘ 单击：加选 / 取消这一张；⇧ 单击：从上次选的那张一路选到这张（两头都算）
    func select(_ id: URL, extending: Bool, toggling: Bool) {
        guard let index = items.firstIndex(where: { $0.id == id }) else { return }
        if extending, let anchor = anchorID, let from = items.firstIndex(where: { $0.id == anchor }) {
            let run = from <= index ? from...index : index...from
            selectedIDs = Set(items[run].map(\.id))
            return
        }
        if selectedIDs.contains(id) { selectedIDs.remove(id) } else { selectedIDs.insert(id) }
        anchorID = id
    }

    func clearSelection() {
        selectedIDs.removeAll()
        anchorID = nil
    }

    /// 这次操作的对象：在选中的几张里就是选中的全部，否则只是这一张
    func targets(_ id: URL) -> [ClotheslineItem] {
        if selectedIDs.contains(id), selectedIDs.count > 1 { return selectedItems }
        return items.filter { $0.id == id }
    }

    // MARK: - 操作

    /// 单击：复制。一张复制成图片（无损 PNG），几张时复制成文件（聊天软件里粘贴就是这几个）
    func copy(_ id: URL) {
        let photos = targets(id)
        guard !photos.isEmpty else { return }
        if photos.count == 1 {
            ScreenshotHistory.shared.copy(photos[0].entry)
        } else {
            let urls = photos.compactMap { ScreenshotHistory.shared.sharingFile(for: $0.entry) }
            let pasteboard = Self.pasteboard
            pasteboard.clearContents()
            pasteboard.writeObjects(urls.map { url in
                let item = NSPasteboardItem()
                item.setString(url.absoluteString, forType: .fileURL)
                return item
            })
            Log.capture.notice("晾衣绳：复制了 \(urls.count) 张")
        }
        showDone("已复制", on: photos)
    }

    /// 卡片下面冒出一个小标签（1.2 秒后消失），卡片轻轻晃一下
    private func showDone(_ text: String, on photos: [ClotheslineItem]) {
        doneText = text
        copyGeneration += 1
        let generation = copyGeneration
        doneIDs = []
        doneIDs = Set(photos.map(\.id))
        Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(1.2))
            if self?.copyGeneration == generation { self?.doneIDs = [] }
        }
    }

    /// 右键「打开」：用默认的 App 打开（图片一般是「预览」），选中几张就一起打开
    func open(_ id: URL) {
        let urls = targets(id).compactMap { ScreenshotHistory.shared.sharingFile(for: $0.entry) }
        for url in urls { NSWorkspace.shared.open(url) }
    }

    /// 共享 / 隔空投送的文件（选中几张就几张）
    func shareFiles(_ id: URL) -> [URL] {
        targets(id).compactMap { ScreenshotHistory.shared.sharingFile(for: $0.entry) }
    }

    /// 保存到截图文件夹（按设置的格式），原来缩略图上的「保存」
    func save(_ id: URL) {
        var saved: [ClotheslineItem] = []
        for item in targets(id) {
            guard let capture = capture(of: item) else { continue }
            // 真的存好了才说「已存好」；右键菜单里多出「在访达中显示」
            ScreenshotOutput.save(capture) { [weak self] _ in
                saved.append(item)
                self?.refreshSaved()
                self?.showDone("已存好", on: saved)
            }
        }
    }

    /// 钉到屏幕上（钉图窗口）
    func pinToScreen(_ id: URL) {
        for item in targets(id) { ScreenshotHistory.shared.pin(item.entry) }
    }

    /// 钉在绳上：挂到最左边，新截图再多也不会把它挤掉；再点一次取消
    func setPinnedOnLine(_ id: URL, _ pinned: Bool) {
        if pinned { SoundEffects.play(.hang) }   // 钉上「叮」一声（取消钉住不响）
        ScreenshotHistory.shared.setPinned(targets(id).map(\.entry), pinned, visible: visibleCount)
    }

    func reveal(_ id: URL) {
        let urls = Array(ScreenshotHistory.shared.savedFiles(for: targets(id).map(\.entry)).values)
        if !urls.isEmpty { NSWorkspace.shared.activateFileViewerSelecting(urls) }
    }

    /// 取下（点 ✕、按 Delete、右键「取下」、拖到废纸篓）：原图移到废纸篓
    /// - Parameter intoTrash: 拖到程序坞的废纸篓上：图已经拿在手里放进去了，不再从绳上掉下来
    func remove(_ id: URL, intoTrash: Bool = false) {
        let photos = targets(id)
        guard !photos.isEmpty else { return }
        SoundEffects.play(intoTrash ? .trash : .takeDown)
        if !intoTrash { onFall?(photos) }
        take(photos)
        // 先暂存（⌘Z 能放回来），过一阵再进废纸篓
        ClotheslineUndo.shared.takeDown(photos.map(\.entry), disposal: .trash)
    }

    /// 拖到别处放下了（聊天窗口、访达、桌面……）：它从绳上走了，挂在那边。
    /// 拖出去的是副本，「最近截图」里这张直接删掉（不进废纸篓）
    /// - Parameter intoFinder: 放进了访达（文件夹、桌面）：不响；放进别的 App 是「发过去」的一声（和 Tendedero 的网站一样）
    func movedAway(_ ids: [URL], intoFinder: Bool = false) {
        let photos = items.filter { ids.contains($0.id) }
        guard !photos.isEmpty else { return }
        if !intoFinder { SoundEffects.play(.send) }
        take(photos)
        ClotheslineUndo.shared.takeDown(photos.map(\.entry), disposal: .delete)
        Log.capture.notice("晾衣绳：拖走了 \(photos.count) 张")
    }

    func removeAll() {
        let all = items
        guard !all.isEmpty else { return }
        SoundEffects.play(.takeDown)
        onFall?(all)
        take(all)
        ClotheslineUndo.shared.takeDown(all.map(\.entry), disposal: .trash)
    }

    /// 从绳上拿下来：马上消失，旁边的靠拢补上
    private func take(_ photos: [ClotheslineItem]) {
        let ids = Set(photos.map(\.id))
        selectedIDs.subtract(ids)
        if let anchorID, ids.contains(anchorID) { self.anchorID = nil }
        items.removeAll { ids.contains($0.id) }
    }

    /// 拖出去的文件：一张或选中的几张（和它们的 id，拖成功后从绳上拿下）
    func dragFiles(_ id: URL) -> [(id: URL, file: URL, thumb: NSImage)] {
        targets(id).compactMap { item in
            ScreenshotHistory.shared.sharingFile(for: item.entry).map { (item.id, $0, item.thumb) }
        }
    }

    private func capture(of item: ClotheslineItem) -> CapturedImage? {
        ScreenshotHistory.shared.capture(of: item.entry)
    }

    private static var pasteboard: NSPasteboard {
        #if DEBUG
        if ScreenshotOutput.dryRun { return NSPasteboard(name: .init("local.velos.selftest")) }
        #endif
        return .general
    }
}
