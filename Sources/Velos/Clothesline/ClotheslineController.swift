// 晾衣绳的面板和放下 / 收起的规则参考 Tendedero（https://github.com/alejandrobujan/tendedero）的 LinePanel、AppDelegate，
// Copyright (c) 2026 Alejandro Buján，MIT 许可证（全文见仓库根目录 THIRD_PARTY_NOTICES.md）。
// 改动：Tendedero 一直每秒查 30 次鼠标位置；这里平时每秒看 10 次，键按着或绳子放下来时才看得勤，省电也更跟手。

import AppKit
import Carbon.HIToolbox
import Combine
import SwiftUI

/// 晾衣绳：最近的截图挂在屏幕顶上一根绳子上，平时藏在菜单栏后面。
///
/// 怎么放下来：
/// - 按住 ⌥（设置里可以换成 ⌃ ⇧ ⌘，或关掉）把鼠标推到屏幕最上面，全屏 App 里也行
/// - 快捷键（默认 ⌥F）或菜单「晾衣绳」：放下 / 收起
/// 怎么收起：鼠标离开绳子 1 秒（刚在绳上做完一件事是 4 秒，好接着拖下一张）；点绳子外面任何地方（包括菜单栏）；再按一次快捷键。
///
/// 怎么知道鼠标在哪：自己定时看一眼（鼠标位置、键按着没有），不需要任何权限，在谁的电脑上都一样。不要改回等系统通知：
/// - 「只听的事件分接」（CGEventTap）要「输入监控」权限：一建系统就弹窗问「想接收来自任何应用程序的按键」，换谁都会犹豫；
///   没答应的话照样建得起来，只是一直关着、什么都收不到（macOS 27.3 实测）。2.5～2.11 就是这样，绳子只在答应过的电脑上放得下来
/// - NSEvent 全局监听不要权限，但以前用过，鼠标在菜单栏、很多 App 上时收不到移动
///
/// 收起后面板和缩略图全部释放，空闲内存不变。
@MainActor
final class ClotheslineController {
    static let shared = ClotheslineController()

    private let model = ClotheslineModel()
    private var panel: ClotheslinePanel?
    private(set) var isRevealed = false
    /// 用快捷键或菜单放下来的：鼠标还没进过绳子时不因为「鼠标不在绳子上」收起
    private var openedOnPurpose = false
    private var pointerWasInside = false
    private var revealedAt = Date.distantPast
    private var clickMonitors: [Any] = []
    /// 定时看一眼鼠标
    private var pointerTimer: Timer?
    private var stayAwake: NSObjectProtocol?
    private var lastPoint: CGPoint?
    private var push = TopEdgePush()
    private var retractTimer: Timer?
    private var releaseTask: Task<Void, Never>?
    private var observers: Set<AnyCancellable> = []
    private var historyObserver: NSObjectProtocol?

    /// 鼠标离开多久收起
    nonisolated static let retractDelay: TimeInterval = 1.0
    /// 刚在绳上做完一件事（拖走一张、用完右键菜单 / 共享 / 快速查看、按 Delete 取下）：鼠标多半在别处，
    /// 多等一会儿好接着拖下一张；到点还没回来就收起
    nonisolated static let lingerDelay: TimeInterval = 4.0

    private init() {}

    /// 卡片里照片在屏幕上的位置（快速查看从这里放大出来、缩回这里）；绳子收着或这张不在绳上时为 nil
    private func photoFrame(of entry: ScreenshotHistory.Entry) -> CGRect? {
        guard let card = cardFrame(of: entry), let item = model.items.first(where: { $0.id == entry.url }) else { return nil }
        return ClotheslineLayout.imageFrame(in: card, size: item.thumb.size, floats: item.floats)
    }

    /// 卡片本身（玻璃框的外沿，不算歪）在屏幕上的位置（全局坐标）
    private func cardFrame(of entry: ScreenshotHistory.Entry) -> CGRect? {
        guard isRevealed, let panel, let box = model.hitRects[entry.url] else { return nil }
        // 卡片挂着是歪的，量到的是把歪卡片框住的那个正框（比卡片本身大一圈）：中心不变，按歪的角度算回卡片本身的大小
        let tilt = (model.items.first { $0.id == entry.url }?.tilt ?? 0) * .pi / 180
        let c = cos(tilt), s = abs(sin(tilt)), d = c * c - s * s
        let size = d > 0.5 ? CGSize(width: (box.width * c - box.height * s) / d, height: (box.height * c - box.width * s) / d) : box.size
        let card = CGRect(x: box.midX - size.width / 2, y: box.midY - size.height / 2, width: size.width, height: size.height)
        // 卡片位置是窗口坐标（左上角为原点），换成屏幕坐标
        return CGRect(x: panel.frame.minX + card.minX, y: panel.frame.maxY - card.maxY, width: card.width, height: card.height)
    }

    func start() {
        ScreenshotHistory.removeLegacyLinks()
        model.onFall = { [weak self] photos in self?.fall(photos) }
        ClotheslineQuickLook.shared.cards = { [weak self] in self?.model.items.map(\.entry) ?? [] }
        ClotheslineQuickLook.shared.cardFrame = { [weak self] entry in self?.photoFrame(of: entry) }
        ClotheslineQuickLook.shared.cardImage = { [weak self] entry in self?.model.items.first { $0.id == entry.url }?.thumb }
        let prefs = Preferences.shared
        Publishers.CombineLatest(prefs.$clotheslineEnabled, prefs.$clotheslineHover)
            .removeDuplicates { $0 == $1 }
            .sink { [weak self] enabled, _ in
                // @Published 在值改之前发出：等这一轮改完再处理
                DispatchQueue.main.async {
                    guard let self else { return }
                    if !enabled, self.isRevealed { self.hide() }
                    self.updateMonitoring()
                }
            }
            .store(in: &observers)
        historyObserver = NotificationCenter.default.addObserver(forName: ScreenshotHistory.didChange, object: nil, queue: .main) { note in
            let changed = note.object as? URL, arrival = note.userInfo?[ScreenshotHistory.arrivalKey] as? ScreenshotHistory.Arrival
            MainActor.assumeIsolated {
                // 某一张改过（快速查看里标记、旋转）：它的卡片换成新的缩略图
                if let changed { ClotheslineController.shared.model.forget(changed) }
                ClotheslineController.shared.historyChanged(arrival)
            }
        }
        updateMonitoring()
        watchSpaces()
        showIntroIfNeeded()
    }

    // MARK: - 多个桌面、显示器变化（移植自 Picline）

    private var spaceObservers: [NSObjectProtocol] = []

    private func watchSpaces() {
        let workspace = NSWorkspace.shared.notificationCenter
        // 切换桌面、进出全屏 App：等切换动画放完，要是系统把绳子落在了原来那个桌面上，就在这个桌面上重新做一个
        spaceObservers.append(workspace.addObserver(forName: NSWorkspace.activeSpaceDidChangeNotification, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated {
                // 用快捷键放下来的只算在当时那个桌面
                ClotheslineController.shared.openedOnPurpose = false
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { ClotheslineController.shared.keepOnActiveSpace() }
            }
        })
        // 插拔显示器、改分辨率：绳子放下来时重新摆
        spaceObservers.append(NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification,
                                                                     object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { ClotheslineController.shared.screensChanged() }
        })
    }

    /// 绳子是所有桌面共用的一个窗口；用久了系统偶尔会把它绑死在某一个桌面上，换到别的桌面就看不见了。
    /// 这时在当前桌面重新做一个窗口，内容原样搬过去
    private func keepOnActiveSpace() {
        guard isRevealed, let old = panel, old.isVisible, !old.isOnActiveSpace else { return }
        Log.capture.notice("晾衣绳：不在当前桌面上，重新做一个窗口")
        let content = old.contentView
        old.contentView = NSView()
        old.orderOut(nil)
        let fresh = makePanel(content: content ?? NSView())
        fresh.setFrame(old.frame, display: false)
        fresh.ignoresMouseEvents = old.ignoresMouseEvents
        fresh.orderFrontRegardless()
    }

    private func screensChanged() {
        guard isRevealed, let panel else { return }
        guard let screen = panel.screen ?? Self.screenUnderPointer() else { return hide() }
        updateCapacity(for: screen)
        panel.place(on: screen)
        model.reload()
    }

    // MARK: - 第一次使用（移植自 Picline 0.3.0：第一次装上绳子自己下来 9 秒，写两行怎么用）

    private static let introKey = "clotheslineIntroShown"

    private func showIntroIfNeeded() {
        guard isEnabled, !AppIdentity.defaults.bool(forKey: Self.introKey) else { return }
        Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(3))   // 等 Velos 启动完
            guard let self, self.isEnabled, !self.isRevealed else { return }
            AppIdentity.defaults.set(true, forKey: Self.introKey)
            let hotkey = Preferences.shared.clotheslineHotkey.displayString
            self.model.coachingText = "按住 \(Preferences.shared.clotheslineModifier.symbol) 推到屏幕顶，或按 \(hotkey)"
            self.reveal(on: Self.screenUnderPointer(), onPurpose: true)
            Log.capture.notice("晾衣绳：第一次使用，放下来介绍一下")
            try? await Task.sleep(for: .seconds(9))
            self.model.coachingText = nil
            // 鼠标没过去就收起；过去了就照常（离开时收起）
            if self.isRevealed, !self.pointerWasInside { self.hide() }
        }
    }

    /// 屏幕多宽就挂几张
    private func updateCapacity(for screen: NSScreen) {
        model.visibleCount = ClotheslineLayout.capacity(width: screen.visibleFrame.width)
    }

    var isEnabled: Bool { Preferences.shared.clotheslineEnabled }

    /// 绳子放下来时面板的窗口编号：截图、录屏时不排除它（绳子是屏幕上的内容）
    var windowNumber: CGWindowID? {
        guard isRevealed, let panel, panel.windowNumber > 0 else { return nil }
        return CGWindowID(panel.windowNumber)
    }

    // MARK: - 截图后挂上去（代替角落的缩略图）

    /// 新截图挂上去以后，绳子放下来给你看多久（鼠标过去了就一直不收，离开后照常收起）
    static let peekDuration: TimeInterval = 2.5
    /// 等着下一张截图写进「最近截图」后放下来，放在哪块屏幕
    private var pendingPeekScreen: NSScreen?
    private var peekUntil = Date.distantPast
    private var peekTimer: Timer?

    /// 截图完成：在后台写进「最近截图」，写好后绳子放下来，新的一张挂在最右边。
    /// 截下来的图马上在原位「咔嚓」一下被拎起来，等绳子放下来后飞到它在绳上的位置
    func showNextCapture(_ capture: CapturedImage) {
        let rect = capture.sourceRect, date = capture.date
        pendingPeekScreen = NSScreen.screen(containing: CGPoint(x: rect.midX, y: rect.midY)) ?? Self.screenUnderPointer()
        // 挂上就「叮」：紧跟在截图的「咔嚓」后面（和 Tendedero 的网站一样）
        SoundEffects.play(.hang)
        // 减弱动态效果：不飞，新的一张直接出现在绳上
        guard !Motion.isReduced, let image = capture.image, let flight = ClotheslineFlight(image: image, from: rect) else { return }
        waitingFlights[date] = flight
        flight.show()
        // 等了 4 秒还没写进去（例如写文件失败）：这一张原地淡掉
        DispatchQueue.main.asyncAfter(deadline: .now() + 4) { [weak self] in
            self?.waitingFlights.removeValue(forKey: date)?.fadeAway()
        }
    }

    // MARK: - 截图飞到绳上（动画见 ClotheslineFlight）
    //
    // 顺序（照 Tendedero 的网站）：截完，图原样停在原位 → 写进「最近截图」、绳子放下来，新卡片从一开始就藏着 →
    // 卡片一排好就飞过去（0.65 秒，边飞边长出玻璃框和夹子）→ 落到那里，真卡片出现、轻轻晃一下

    /// 已经咔嚓拎起来、等着飞的截图，按截的那一刻找：连着截好几张时，每张都飞到自己的卡片上
    private var waitingFlights: [Date: ClotheslineFlight] = [:]

    /// 新卡片已经在绳上（藏着）：飞过去，落下后真卡片出现
    /// - Parameter attempts: 卡片还没排好（量不到位置）时再等一帧，最多等几次
    private func fly(_ flight: ClotheslineFlight, to id: URL, attempts: Int = 8) {
        guard let item = model.items.first(where: { $0.id == id }), let target = cardFrame(of: item.entry) else {
            if attempts > 0, isRevealed {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.03) { [weak self] in
                    self?.fly(flight, to: id, attempts: attempts - 1)
                }
                return
            }
            // 卡片没排出来（例如绳子已经收起）：原地淡掉
            flight.fadeAway()
            model.flyingIDs.remove(id)
            return
        }
        flight.show()
        // 飞的途中每一帧再量一次卡片的位置，卡片挪了就跟过去：落下时一定正好盖在它上面
        let tracker = Timer(timeInterval: 1.0 / 60, repeats: true) { [weak self, weak flight] timer in
            MainActor.assumeIsolated {
                guard let self, let flight, self.model.flyingIDs.contains(id),
                      let entry = self.model.items.first(where: { $0.id == id })?.entry,
                      let now = self.cardFrame(of: entry) else { return timer.invalidate() }
                flight.retarget(now)
            }
        }
        RunLoop.main.add(tracker, forMode: .common)
        flight.fly(to: target, tilt: item.tilt) { [weak self] in
            tracker.invalidate()
            // 真卡片出现（飞的这张在上面淡掉），落下的这张自己轻轻晃一下（见 PeggedView.land）
            self?.model.flyingIDs.remove(id)
        }
    }

    /// 取下的几张：从现在挂着的位置掉下去。正从截图位置飞过来的还没挂上，滑到看不见的地方的量不到位置，都不用掉
    private func fall(_ photos: [ClotheslineItem]) {
        guard let panel, let screen = panel.screen, !Motion.isReduced else { return }
        let cards = photos.compactMap { item -> ClotheslineFall.Card? in
            guard !model.flyingIDs.contains(item.id), let index = model.items.firstIndex(where: { $0.id == item.id }),
                  let frame = cardFrame(of: item.entry) else { return nil }
            let shown = ClotheslineLayout.visibility(x: frame.midX - panel.frame.minX, index: index, count: model.items.count,
                                                     width: panel.frame.width, visible: model.visibleCount, pinned: model.pinnedLead)
            return .init(item: item, frame: frame, lifted: frame.contains(NSEvent.mouseLocation), opacity: shown)
        }
        ClotheslineFall.show(cards, on: screen)
    }

    // MARK: - 风（和 Picline 一样：绳子放下来时，每隔 7～16 秒自己吹一阵，像一根真的绳子）

    /// 收起后这一轮的风就不再吹（每次放下来重新开始一轮）
    private var gustRound = 0

    private func scheduleGust() {
        gustRound += 1
        let round = gustRound
        DispatchQueue.main.asyncAfter(deadline: .now() + .random(in: 7...16)) { [weak self] in
            guard let self, self.gustRound == round, self.isRevealed else { return }
            if !self.model.items.isEmpty, self.model.draggingID == nil { self.model.breeze() }
            self.scheduleGust()
        }
    }

    private func peek(on screen: NSScreen?) {
        peekUntil = Date().addingTimeInterval(Self.peekDuration)
        if isRevealed {
            model.breeze()
        } else {
            reveal(on: screen, onPurpose: false)
        }
        peekTimer?.invalidate()
        let timer = Timer(timeInterval: Self.peekDuration, repeats: false) { _ in
            MainActor.assumeIsolated { ClotheslineController.shared.peekFinished() }
        }
        RunLoop.main.add(timer, forMode: .common)
        peekTimer = timer
    }

    private func peekFinished() {
        peekTimer = nil
        guard isRevealed, !pointerWasInside, !openedOnPurpose else { return }
        if isBusy { return }
        if !zone.contains(NSEvent.mouseLocation) { hide() }
    }

    /// 这些时候鼠标离开绳子也不收起：正在拖、菜单开着、按着照片、快速查看开着、
    /// 用 ⌘ / ⇧ 选中了几张（选好了要去别的窗口拖、要一起操作）。这时点绳子外面或按 ⌥F 收起
    private var isBusy: Bool {
        ClotheslineGrabView.isDragging || ClotheslineGrabView.isShowingMenu || model.pressedID != nil
            || ClotheslineQuickLook.shared.isOpen || !model.selectedIDs.isEmpty
    }

    private var isPeeking: Bool { Date() < peekUntil && !pointerWasInside }

    // MARK: - 放下与收起

    /// 快捷键、菜单：放下或收起
    func toggle() {
        // 鼠标正好在屏幕顶上时按 ⌥F：⌥ 一按下绳子就放下来了，紧接着的 F 是想打开它，不是收起
        let justPushed = !openedOnPurpose && Date().timeIntervalSince(revealedAt) < 0.5
        if isRevealed, !justPushed {
            hide()
        } else if isEnabled {
            reveal(on: Self.screenUnderPointer(), onPurpose: true)
        }
    }

    private func reveal(on screen: NSScreen?, onPurpose: Bool) {
        guard isEnabled, let screen else { return }
        releaseTask?.cancel()
        releaseTask = nil
        revealedAt = Date()
        openedOnPurpose = onPurpose
        pointerWasInside = false
        updateCapacity(for: screen)
        model.reload()
        let panel = self.panel ?? makePanel()
        panel.place(on: screen)
        panel.ignoresMouseEvents = true
        panel.orderFrontRegardless()
        isRevealed = true
        // 下一轮再放下，SwiftUI 才有「从藏着的位置滑下来」的动画
        DispatchQueue.main.async { [weak self] in
            guard let self, self.isRevealed else { return }
            self.model.revealed = true
            self.model.breeze()
            self.scheduleGust()
        }
        installClickMonitors()
        updateMonitoring()
        SoundEffects.warmUp()   // 绳上的操作会响：先把音频通道打开
        Log.capture.notice("晾衣绳：放下来（\(onPurpose ? "快捷键或菜单" : "推到屏幕顶，或刚截了图", privacy: .public)），\(self.model.items.count) 张")
    }

    /// 在绳上做完一件事：多等几秒再收（期间鼠标回到绳子上就不收，再离开时照常收起）
    func lingerAfterAction() {
        guard isRevealed else { return }
        retractTimer?.invalidate()
        scheduleRetract(after: Self.lingerDelay)
    }

    func hide() {
        guard isRevealed else { return }
        isRevealed = false
        openedOnPurpose = false
        retractTimer?.invalidate()
        retractTimer = nil
        peekTimer?.invalidate()
        peekTimer = nil
        peekUntil = .distantPast
        model.revealed = false
        gustRound += 1
        model.coachingText = nil
        model.clearSelection()
        panel?.ignoresMouseEvents = true
        ClotheslineQuickLook.shared.pointerOver(nil)
        ClotheslineUndo.shared.pointerOnLine(false)
        hoveredID = nil
        updateDeleteKey(pointerOnLine: false)
        removeClickMonitors()
        updateMonitoring()
        // 收起的动画放完后：面板、缩略图全部释放（空闲时不留任何东西）
        releaseTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(320))
            guard let self, !Task.isCancelled, !self.isRevealed else { return }
            self.panel?.orderOut(nil)
            self.panel?.contentView = nil
            self.panel = nil
            self.model.unload()
            self.releaseTask = nil
        }
        Log.capture.notice("晾衣绳：收起")
    }

    private func makePanel() -> ClotheslinePanel {
        let host = NSHostingView(rootView: ClotheslineView(model: model))
        host.sizingOptions = []
        host.wantsLayer = true
        host.layer?.backgroundColor = NSColor.clear.cgColor
        return makePanel(content: host)
    }

    private func makePanel(content: NSView) -> ClotheslinePanel {
        let panel = ClotheslinePanel(content: content)
        panel.onScroll = { [weak self] event in self?.scrolled(event) }
        panel.onEmptyClick = { [weak self] in self?.hide() }   // 点在照片之间的空处：和点绳子外面一样
        self.panel = panel
        return panel
    }

    /// 双指左右滑、滚轮：看更早的
    private func scrolled(_ event: NSEvent) {
        let delta = abs(event.scrollingDeltaX) >= abs(event.scrollingDeltaY) ? event.scrollingDeltaX : event.scrollingDeltaY
        model.scroll(by: event.hasPreciseScrollingDeltas ? delta : delta * 12)
        // 鼠标没动、卡片动了：等卡片排好，重新看鼠标指着的是哪张（空格、Delete 按它来）
        DispatchQueue.main.async { [weak self] in
            guard let self, self.isRevealed else { return }
            self.updateWhileRevealed(NSEvent.mouseLocation)
        }
    }

    /// 在绳子上面的菜单栏那里滑：那一条不归绳子的面板，由全局监听转过来
    private func scrolledElsewhere(_ event: NSEvent) {
        guard isRevealed, let panel, let screen = panel.screen else { return }
        let point = NSEvent.mouseLocation
        guard point.y >= panel.frame.maxY, point.x >= screen.frame.minX, point.x <= screen.frame.maxX,
              point.y <= screen.frame.maxY + 1 else { return }
        scrolled(event)
    }

    /// - Parameter arrival: 刚挂上的那一张；只是钉住、取下、改过时没有
    private func historyChanged(_ arrival: ScreenshotHistory.Arrival?) {
        // 有一张要飞过来：先把它在绳上的卡片藏起来，再读一遍、放下绳子（这样它从头到尾都不会先露一下）
        let flight = arrival.flatMap { waitingFlights.removeValue(forKey: $0.date) }
        let flyingID = flight == nil ? nil : ScreenshotHistory.entries().first { $0.url.lastPathComponent == arrival?.name }?.url
        if let flyingID {
            model.flyingIDs.insert(flyingID)
            model.scrollToNewest()   // 新的挂在最右边：正滑着看旧的时也回来接它
        }
        if isRevealed { model.reload() }
        guard let screen = pendingPeekScreen else { return }
        // 连着截了几张、后面的还没写好：留着，等它们写好时接着放
        if waitingFlights.isEmpty { pendingPeekScreen = nil }
        peek(on: screen)
        guard let flight else { return }
        if let flyingID {
            // 绳子开始放下来、新卡片一排好就飞（和网站一样，只等一帧）
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.03) { [weak self] in self?.fly(flight, to: flyingID) }
        } else {
            flight.fadeAway()   // 没有新卡片可落（不该发生）：原地淡掉
        }
    }

    // MARK: - 鼠标（定时看一眼，不需要任何权限）

    private var canPush: Bool { isEnabled && Preferences.shared.clotheslineHover }

    /// 看不看、看多勤。绳子收着：每秒看 10 次键按下没有；键按着、或绳子放下来了：每秒 60 次，跟得上手。
    /// 绳子收着、又没开「鼠标推到屏幕顶放下」：完全不看
    private func updateMonitoring(held: Bool = false) {
        if isRevealed || (canPush && held) {
            watchPointer(every: 1.0 / 60)
        } else {
            watchPointer(every: canPush ? 0.1 : nil)
        }
    }

    /// - Parameter interval: nil 表示不看了
    private func watchPointer(every interval: TimeInterval?) {
        guard pointerTimer?.timeInterval != interval else { return }
        pointerTimer?.invalidate()
        pointerTimer = nil
        guard let interval else {
            if let stayAwake { ProcessInfo.processInfo.endActivity(stayAwake) }
            stayAwake = nil
            return
        }
        // 系统会让后台的 App 打盹（App Nap），定时器跟着变慢，绳子就时灵时不灵：看鼠标期间不许打盹，电脑照常能睡眠
        stayAwake = stayAwake ?? ProcessInfo.processInfo.beginActivity(options: .userInitiatedAllowingIdleSystemSleep,
                                                                       reason: "看鼠标有没有推到屏幕顶")
        let timer = Timer(timeInterval: interval, repeats: true) { _ in
            MainActor.assumeIsolated { ClotheslineController.shared.lookAtPointer() }
        }
        timer.tolerance = interval / 2   // 可以晚一点点，让系统凑在一起做，省电
        RunLoop.main.add(timer, forMode: .common)
        pointerTimer = timer
    }

    private func lookAtPointer() {
        #if DEBUG
        if debugIgnoresRealPointer { return }
        #endif
        pointer(at: NSEvent.mouseLocation, held: NSEvent.modifierFlags.contains(Preferences.shared.clotheslineModifier.flag))
    }

    /// - Parameter held: 设置里选的那个键按着
    private func pointer(at point: CGPoint, held: Bool) {
        let moved = point != lastPoint
        lastPoint = point
        let screens = held ? NSScreen.screens : []
        if canPush, let index = push.update(to: point, held: held, dragging: NSEvent.pressedMouseButtons != 0,
                                            at: ProcessInfo.processInfo.systemUptime, screens: screens.map(\.frame)),
           !isRevealed || panel?.screen?.displayID != screens[index].displayID {
            reveal(on: screens[index], onPurpose: false)
        } else if isRevealed {
            if moved {
                updateWhileRevealed(point)
            } else if pointerWasInside {
                // 鼠标停着、卡片可能还在动（慢的电脑上鼠标先到、卡片后排好；取下一张，旁边的挪过来）：一直重新认。
                // 鼠标没自己进过绳子就不认：刚截完图卡片正好落在鼠标底下，这时打字的空格不能被借走
                updateHover(point)
            }
        } else {
            updateMonitoring(held: held)
        }
    }

    // MARK: - Delete 取下（鼠标在绳子上、有选中的或指着一张时才借用 Delete 键，离开就还回去）

    /// 鼠标正指着的那张
    private var hoveredID: URL?
    private var deleteKey: UInt32?

    private func updateDeleteKey(pointerOnLine: Bool) {
        let wanted = pointerOnLine && (!model.selectedIDs.isEmpty || hoveredID != nil)
        if wanted, deleteKey == nil {
            deleteKey = HotkeyManager.shared.addTemporary(keyCode: kVK_Delete, modifiers: 0) { [weak self] in
                self?.deletePressed()
            }
        } else if !wanted, let key = deleteKey {
            HotkeyManager.shared.removeTemporary(key)
            deleteKey = nil
        }
    }

    /// 开始把图片拖走：鼠标不再「停在卡片上」，空格、Delete 马上还给系统。
    /// 拖放过程中收不到鼠标移动，不在这里还的话，放进聊天框后按空格会打开预览而不是打出空格
    func releaseHoverKeys() {
        hoveredID = nil
        ClotheslineQuickLook.shared.pointerOver(nil)
        updateDeleteKey(pointerOnLine: false)
    }

    /// 按 Delete：有选中的就取下选中的全部，否则取下鼠标指着的那张（和右键「取下」一样，⌘Z 能放回来）
    private func deletePressed() {
        guard let id = model.selectedIDs.first(where: { id in model.items.contains { $0.id == id } }) ?? hoveredID else { return }
        model.remove(id)   // 选中了几张时，remove 会取下选中的全部
        hoveredID = nil
        updateDeleteKey(pointerOnLine: false)
        lingerAfterAction()
    }

    /// 鼠标指着哪张：在卡片上时面板接收点击、借用空格和 Delete，其他地方点击穿透、键还给系统
    private func updateHover(_ point: CGPoint) {
        guard let panel else { return }
        // 截图、录屏的选区界面盖在绳子上面，它自己也用空格、Delete、⌘Z：这时候不抢
        let onLine = zone.contains(point) && !CaptureCoordinator.shared.isSelecting
        if !ClotheslineGrabView.isDragging {
            let local = panel.convertPoint(fromScreen: point)
            let flipped = CGPoint(x: local.x, y: panel.frame.height - local.y)
            // 按从左到右找：钉住的在前面，别的从它们后面滑过时算钉住的那张
            let hit = onLine ? model.items.first { model.hitRects[$0.id]?.insetBy(dx: -4, dy: -4).contains(flipped) == true } : nil
            var overCard = hit != nil
            // 比一屏多时：从绳子上方到照片下沿这一整条（包括空隙）都接收鼠标，在哪里都能滑
            if !overCard, onLine, model.items.count > model.visibleCount {
                let band = model.hitRects.values.reduce(CGRect.null) { $0.union($1) }
                overCard = !band.isNull && flipped.x >= 0 && flipped.x <= panel.frame.width && flipped.y >= 0 && flipped.y <= band.maxY + 4
            }
            if panel.ignoresMouseEvents == overCard { panel.ignoresMouseEvents = !overCard }
            // 鼠标停在卡片上时借用空格键（快速查看），离开就还回去
            ClotheslineQuickLook.shared.pointerOver(hit?.entry)
            hoveredID = hit?.id
        }
        ClotheslineUndo.shared.pointerOnLine(onLine)
        updateDeleteKey(pointerOnLine: onLine)
    }

    /// 绳子放下来、鼠标动了：重新认指着哪张；鼠标离开绳子一会儿就收起
    private func updateWhileRevealed(_ point: CGPoint) {
        updateHover(point)
        if zone.contains(point) {
            pointerWasInside = !CaptureCoordinator.shared.isSelecting   // 选截图区域时划过绳子不算自己进过
            retractTimer?.invalidate()
            retractTimer = nil
        } else if retractTimer == nil, !(openedOnPurpose && !pointerWasInside), !isPeeking, model.selectedIDs.isEmpty {
            // 刚截完图挂上来的那 2.5 秒里鼠标在别处是正常的，不因此收起（到点由 peekFinished 收）
            scheduleRetract()
        }
    }

    /// 绳子占的范围：从最低处到屏幕顶（包括菜单栏），往上移不会收起
    private var zone: CGRect {
        guard let panel else { return .null }
        var zone = panel.frame
        // 一直到屏幕最上沿再多一点（鼠标顶在最上面时 y 等于屏幕的 maxY，contains 不算上边线）
        if let screen = panel.screen { zone.size.height = screen.frame.maxY - zone.minY + 2 }
        return zone
    }

    private func scheduleRetract(after delay: TimeInterval = retractDelay) {
        let timer = Timer(timeInterval: delay, repeats: false) { _ in
            MainActor.assumeIsolated { ClotheslineController.shared.retractFinished() }
        }
        RunLoop.main.add(timer, forMode: .common)
        retractTimer = timer
    }

    private func retractFinished() {
        retractTimer = nil
        guard isRevealed else { return }
        // 正在拖、菜单开着、按着照片、选中了几张，或刚挂上新的一张还在给你看：等一会儿再看
        if isBusy || Date() < peekUntil { return scheduleRetract() }
        if !zone.contains(NSEvent.mouseLocation) { hide() }
    }

    /// 绳子放下来期间：点绳子外面任何地方（包括菜单栏）就收起；在菜单栏上滑动也能滑绳子
    private func installClickMonitors() {
        guard clickMonitors.isEmpty else { return }
        if let global = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown], handler: { _ in
            MainActor.assumeIsolated { ClotheslineController.shared.clickedElsewhere(at: NSEvent.mouseLocation) }
        }) { clickMonitors.append(global) }
        if let scroll = NSEvent.addGlobalMonitorForEvents(matching: .scrollWheel, handler: { event in
            nonisolated(unsafe) let event = event   // 全局监听总在主线程回调
            MainActor.assumeIsolated { ClotheslineController.shared.scrolledElsewhere(event) }
        }) { clickMonitors.append(scroll) }
    }

    private func removeClickMonitors() {
        clickMonitors.forEach(NSEvent.removeMonitor)
        clickMonitors.removeAll()
    }

    /// 点在别的 App 上（Velos 自己的窗口收到的点击不经过全局监听）
    private func clickedElsewhere(at point: CGPoint) {
        // 快速查看开着时点别处只是关预览，绳子留着
        guard isRevealed, !ClotheslineGrabView.isShowingMenu, !ClotheslineQuickLook.shared.isOpen else { return }
        hide()
    }

    // MARK: - 屏幕区域

    static func screenUnderPointer() -> NSScreen? {
        NSScreen.screen(containing: NSEvent.mouseLocation) ?? NSScreen.main ?? NSScreen.screens.first
    }

    #if DEBUG
    var debugModel: ClotheslineModel { model }
    var debugPanel: NSPanel? { panel }
    var debugIsWatchingPointer: Bool { pointerTimer != nil }
    /// 自测时不看真的鼠标，只认 debugPointer 给的位置
    var debugIgnoresRealPointer = false
    /// 自测：假装鼠标移到了这里（不动用户的鼠标），held 表示按着设置里选的键
    func debugPointer(at point: CGPoint, held: Bool = false) { pointer(at: point, held: held) }
    func debugFinishRetract(pointer: CGPoint) {
        retractTimer?.invalidate()
        retractTimer = nil
        if isRevealed, !zone.contains(pointer) { hide() }
    }
    var debugIsWaitingToRetract: Bool { retractTimer != nil }
    #endif
}

/// 屏幕顶上一条透明的面板：浮在所有 App、所有桌面上，从不抢焦点，只有卡片上能点，其他地方点击穿透
final class ClotheslinePanel: ScreenPanel {
    init(content: NSView) {
        super.init(level: .floating)
        isMovable = false
        ignoresMouseEvents = true
        contentView = content
    }

    /// 双指滑动、滚轮
    var onScroll: ((NSEvent) -> Void)?

    override func sendEvent(_ event: NSEvent) {
        if event.type == .scrollWheel, let onScroll {
            onScroll(event)
        } else {
            super.sendEvent(event)
        }
    }

    /// 点在照片之间的空处（照片自己会处理点击，到不了这里）
    var onEmptyClick: (() -> Void)?

    override func mouseDown(with event: NSEvent) { onEmptyClick?() }

    /// 挂在菜单栏下面，和屏幕一样宽
    func place(on screen: NSScreen) {
        let visible = screen.visibleFrame
        let height = ClotheslineLayout.panelHeight + 44   // 往下多留一点：第一次使用的提示放得下
        let target = CGRect(x: visible.minX, y: visible.maxY - height, width: visible.width, height: height)
        if frame != target { setFrame(target, display: true) }
    }
}
