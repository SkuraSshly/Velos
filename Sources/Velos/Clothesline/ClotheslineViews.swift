// 晾衣绳的界面移植自 Tendedero（https://github.com/alejandrobujan/tendedero）的 LineView、PeggedView，
// 以及它的修改分支 Picline（https://github.com/Xinguangcuican/Picline）。
// Copyright (c) 2026 Alejandro Buján，MIT 许可证（全文见仓库根目录 THIRD_PARTY_NOTICES.md）。
// 卡片的层次（窗口浮在玻璃框里、两层影子、照片边上的细线）照 Tendedero 的网站 https://tendedero.app 的 css/site.css。
// 改动：去掉了搜索、文字便签；选中只在右上角打勾；文字改成中文。

import SwiftUI

/// 绳子和卡片的尺寸（点）
enum ClotheslineLayout {
    nonisolated static let photoMaxHeight: CGFloat = 104
    nonisolated static let cardWidth: CGFloat = 150
    /// 照片区域最大多大（卡片宽度减去两边留的空）
    nonisolated static let photoMaxSize = CGSize(width: cardWidth - 14, height: photoMaxHeight)
    /// 照片区域最小多大：很扁、很长的图缩下来只剩一条，卡片再小就放不下左上角的 ✕
    nonisolated static let photoMinSize = CGSize(width: 48, height: 34)

    /// 照片区域多大。图总是按原来的比例完整地缩进来，不裁、不放大去填满
    /// - Parameter floats: 图浮在框里（见 CardFrame.floats）：四周的留边也算在最大尺寸里，卡片正好包住它
    nonisolated static func photoSize(for size: CGSize, floats: Bool = false) -> CGSize {
        guard size.width > 0, size.height > 0 else { return photoMaxSize }
        let room = floats ? CardFrame.floatInsets : EdgeInsets()
        let image = imageSize(for: size, floats: floats)
        return CGSize(width: max(photoMinSize.width, image.width + room.leading + room.trailing),
                      height: max(photoMinSize.height, image.height + room.top + room.bottom))
    }

    /// 图本身在卡片里多大
    nonisolated static func imageSize(for size: CGSize, floats: Bool) -> CGSize {
        guard size.width > 0, size.height > 0 else { return photoMaxSize }
        let room = floats ? CardFrame.floatInsets : EdgeInsets()
        let scale = min((photoMaxSize.width - room.leading - room.trailing) / size.width,
                        (photoMaxSize.height - room.top - room.bottom) / size.height)
        return CGSize(width: size.width * scale, height: size.height * scale)
    }

    /// 图在卡片里的位置（card：卡片在屏幕上的位置，原点在左下角）。浮着的图四周还留了边，上面窄、下面宽
    nonisolated static func imageFrame(in card: CGRect, size: CGSize, floats: Bool) -> CGRect {
        let room = floats ? CardFrame.floatInsets : EdgeInsets()
        let image = imageSize(for: size, floats: floats)
        return CGRect(x: card.midX + (room.leading - room.trailing) / 2 - image.width / 2,
                      y: card.midY + (room.bottom - room.top) / 2 - image.height / 2, width: image.width, height: image.height)
    }

    /// 太扁或太长，铺不满最小的照片区域
    nonisolated static func isThin(_ size: CGSize) -> Bool {
        let image = imageSize(for: size, floats: false)
        return image.width < photoMinSize.width || image.height < photoMinSize.height
    }

    nonisolated static let spacing: CGFloat = cardWidth + 24
    nonisolated static let panelHeight: CGFloat = photoMaxHeight + 106
    static let ropeTop: CGFloat = 10
    static let pinAbove: CGFloat = 9.5

    /// 绳子从屏幕一边垂到另一边，中间往下坠一点（抛物线）
    static func sag(width: CGFloat) -> CGFloat { min(30, width * 0.018) }

    static func ropeY(x: CGFloat, width: CGFloat) -> CGFloat {
        guard width > 0 else { return ropeTop }
        let f = x / width
        return ropeTop + 4 * sag(width: width) * f * (1 - f)
    }

    /// 这么宽的屏幕一次放得下几张（3 ~ 12 张）
    nonisolated static func capacity(width: CGFloat) -> Int { max(3, min(12, Int((width - 200) / spacing))) }

    /// 量卡片位置用的坐标（绳子挂好时和窗口坐标一样，左上角为原点）
    static let space = "clothesline"

    /// 钉住的照片在能滚动的绳子上留在左头不动（钉住的太多、几乎占满时就不留，一起滚）
    static func anchorsPinned(_ pinned: Int, visible: Int) -> Bool { pinned > 0 && pinned < visible - 1 }

    /// 照片间隔 spacing 居中挂。比一屏多时：最新的停在最右边，左右滑（scroll）看更早的；
    /// 前 pinned 张是钉住的，留在左头不动，其余在它们后面滚
    static func x(index: Int, count: Int, width: CGFloat, visible: Int, scroll: CGFloat = 0, pinned: Int = 0) -> CGFloat {
        guard count > visible else { return width / 2 + (CGFloat(index) - CGFloat(count - 1) / 2) * spacing }
        let newest = width / 2 + CGFloat(visible - 1) * spacing / 2
        if anchorsPinned(pinned, visible: visible), index < pinned { return newest - CGFloat(visible - 1 - index) * spacing }
        return newest - CGFloat(count - 1 - index) * spacing + scroll
    }

    /// 最多能往右滑多远（看到最早的那张）
    static func maxScroll(count: Int, visible: Int) -> CGFloat { CGFloat(max(0, count - visible)) * spacing }

    /// 在能滚动的绳子上，这张露出多少：1 是完整露出来；滑到屏幕边上、钉住的那几张后面时慢慢变淡，提示那边还有
    static func visibility(x: CGFloat, index: Int, count: Int, width: CGFloat, visible: Int, pinned: Int) -> CGFloat {
        guard count > visible else { return 1 }
        let anchored = anchorsPinned(pinned, visible: visible)
        if anchored, index < pinned { return 1 }
        let firstSlot = width / 2 - CGFloat(visible - 1) * spacing / 2 + CGFloat(anchored ? pinned : 0) * spacing
        let lastSlot = width / 2 + CGFloat(visible - 1) * spacing / 2
        // 从最边上的位置再往外滑一格，正好淡完；左右都没有钉住的时候，多留一点在屏幕边上看得见
        let fade = anchored ? spacing * 0.6 : spacing * 1.35
        return min(1, max(0, 1 - max(firstSlot - x, 0) / fade), max(0, 1 - max(x - lastSlot, 0) / (spacing * 1.35)))
    }
}

struct ClotheslineView: View {
    @ObservedObject var model: ClotheslineModel

    private var items: [ClotheslineItem] { model.items }
    private var pinned: Int { model.pinnedLead }

    private func cardX(_ index: Int, width: CGFloat) -> CGFloat {
        ClotheslineLayout.x(index: index, count: items.count, width: width, visible: model.visibleCount, scroll: model.scroll, pinned: pinned)
    }

    var body: some View {
        GeometryReader { geo in
            let width = geo.size.width
            ZStack(alignment: .topLeading) {
                Rope(width: width)

                // 空绳子：一句提示；第一次使用：多写一句怎么把绳子叫下来（有照片时写在照片下面）
                if let coaching = model.coachingText {
                    Text(coaching)
                        .font(.system(size: 12, weight: .medium, design: .rounded))
                        .foregroundStyle(.primary)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 7)
                        .background(.regularMaterial, in: Capsule())
                        .position(x: width / 2, y: items.isEmpty ? ClotheslineLayout.ropeY(x: width / 2, width: width) + 40
                                                                 : ClotheslineLayout.panelHeight + 18)
                        .transition(.opacity)
                } else if items.isEmpty {
                    Text("截一张图，它就会挂在这里")
                        .font(.system(size: 12, weight: .medium, design: .rounded))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
                        .background(.regularMaterial, in: Capsule())
                        .position(x: width / 2, y: ClotheslineLayout.ropeY(x: width / 2, width: width) + 34)
                        .transition(.opacity)
                }

                if let x = knotX(width: width) {
                    Knot()
                        .position(x: x, y: ClotheslineLayout.ropeY(x: x, width: width) + 0.5)
                        .transition(.opacity)
                }

                ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                    let x = cardX(index, width: width)
                    let shown = ClotheslineLayout.visibility(x: x, index: index, count: items.count, width: width,
                                                             visible: model.visibleCount, pinned: pinned)
                    let ropeY = ClotheslineLayout.ropeY(x: x, width: width)
                    PeggedView(item: item, model: model, isShown: shown > 0)
                        .frame(width: ClotheslineLayout.cardWidth, height: ClotheslineLayout.panelHeight - ropeY, alignment: .top)
                        .opacity(shown)
                        .allowsHitTesting(shown > 0.5)
                        .zIndex(index < pinned ? 1 : 0)   // 别的从钉住的后面滑过去
                        // 挂上来：从上面落下。拿走的马上从绳上消失：取下的由 ClotheslineFall 接着画它掉下去，拖走的已经在别处了
                        .transition(Motion.isReduced ? .opacity
                                    : .asymmetric(insertion: .opacity.combined(with: .offset(y: -30)), removal: .identity))
                        .position(x: x, y: ropeY - ClotheslineLayout.pinAbove + (ClotheslineLayout.panelHeight - ropeY) / 2)
                }
            }
            // 卡片的位置在这个坐标里量：不跟着绳子滑下来 / 收上去的那段动画走，量到的始终是挂好时的位置
            // （截图飞过来时绳子还在往下滑，量窗口坐标会量到半空中，飞过头）
            .coordinateSpace(name: ClotheslineLayout.space)
            .animation(Motion.animation(.spring(response: 0.55, dampingFraction: 0.78)), value: items.map(\.id))
            .animation(Motion.animation(.spring(response: 0.55, dampingFraction: 0.78)), value: items.map(\.pinned))
            .animation(.easeInOut(duration: 0.3), value: items.isEmpty)
            // 收起时整条绳子藏在屏幕顶上，从菜单栏下面滑出来，就像自动隐藏的程序坞
            .offset(y: model.revealed ? 0 : -(ClotheslineLayout.panelHeight + 12))
            .animation(model.revealed ? Motion.animation(.spring(response: 0.42, dampingFraction: 0.82)) : .easeIn(duration: 0.22),
                       value: model.revealed)
        }
        .onPreferenceChange(HitRectsKey.self) { rects in
            MainActor.assumeIsolated { model.hitRects = rects }
        }
    }

    /// 绳结：钉住的那几张右边打一个结，结左边的都是钉住的
    private func knotX(width: CGFloat) -> CGFloat? {
        guard pinned > 0 else { return nil }
        let last = cardX(pinned - 1, width: width)
        // 能滚动时结跟着钉住的留在原地，后面的从结那里滑进去
        if items.count > model.visibleCount || pinned == items.count { return last + ClotheslineLayout.spacing / 2 }
        return (last + cardX(pinned, width: width)) / 2
    }
}

/// 绳结：结左边挂着的都是钉住的
private struct Knot: View {
    var body: some View {
        ZStack {
            Ellipse()
                .fill(Color(white: 0.5))
                .frame(width: 7, height: 5.5)
                .shadow(color: .black.opacity(0.25), radius: 1, y: 1)
            Path { p in
                p.move(to: CGPoint(x: 3.5, y: 3))
                p.addQuadCurve(to: CGPoint(x: 1.5, y: 11), control: CGPoint(x: 3.8, y: 7))
                p.move(to: CGPoint(x: 4, y: 3))
                p.addQuadCurve(to: CGPoint(x: 6.5, y: 10), control: CGPoint(x: 4.5, y: 7))
            }
            .stroke(Color(white: 0.55), style: StrokeStyle(lineWidth: 1, lineCap: .round))
            .frame(width: 8, height: 12)
            .offset(y: 5)
        }
        .allowsHitTesting(false)
    }
}

/// 一张照片和它的夹子：挂上去时荡一下，有风时轻轻晃
struct PeggedView: View {
    let item: ClotheslineItem
    @ObservedObject var model: ClotheslineModel
    /// 滑到看不见的地方了：只占位、不画（挂 100 张时放下绳子、滑动都不卡）
    var isShown = true

    /// 卡片自己的动画状态（命令行工具没有 SwiftUI 的宏插件，不能用 @State，改用一个小的 ObservableObject）
    @StateObject private var motion = CardMotion()
    private var swing: Double { motion.swing }
    private var arrived: Bool { motion.arrived }
    private var hovering: Bool { motion.hovering }

    private var copied: Bool { model.doneIDs.contains(item.id) }
    private var selected: Bool { model.selectedIDs.contains(item.id) }
    private var dragging: Bool { model.draggingID == item.id }
    /// 浮起来：鼠标停在上面，或正被拖着（拖的时候鼠标已经不在卡片上，但不要因此缩回去）
    private var lifted: Bool { hovering || dragging }

    var body: some View {
        Group {
            if isShown {
                VStack(spacing: -12) {
                    Clothespin(pinned: item.pinned).zIndex(1)
                    card
                }
            } else {
                Color.clear.frame(width: item.photoSize.width, height: item.photoSize.height)
            }
        }
        .rotationEffect(.degrees(swing + item.tilt), anchor: .top)
        .offset(y: arrived ? 0 : -46)
        // 截图还在飞过来：先藏着，飞到了直接出现（飞过来的那张和它一模一样，正好盖在上面，再在上面淡掉）
        .opacity(arrived && !isFlying ? 1 : 0)
        .transaction { if isFlying { $0.animation = nil } }
        .onChange(of: isFlying) { was, now in if was && !now { land() } }
        .onAppear(perform: arrive)
        .onChange(of: model.gust) { _, _ in breeze() }
        .onChange(of: copied) { _, isCopied in if isCopied { nudge(3) } }
    }

    private var card: some View {
        // 鼠标停在上面：稍微浮起来。按下、开始拖时大小不变（不再缩一下又弹回来，那样看着像闪了两下），
        // 拖走时只平滑地变淡一次，表示它被拿起来了
        CardFace(item: item, selected: selected, lifted: lifted)
            .opacity(dragging ? 0.45 : 1)
            .animation(.easeOut(duration: 0.2), value: dragging)
            .overlay(alignment: .topLeading) {
                // 左上角的按钮：画在这里，点击由盖在上面的 GrabView 按同样的位置处理（见 CornerButton）
                CornerSymbol(pinned: item.pinned)
                    .frame(width: CornerButton.size, height: CornerButton.size)
                    .glassFrame(circle: true)
                    .padding(CornerButton.inset)
                    .opacity(hovering && !dragging ? 1 : 0)
                    .scaleEffect(hovering ? 1 : 0.6)
                    .allowsHitTesting(false)
            }
            .overlay(ClotheslineGrabArea(item: item, model: model))
            .overlay(alignment: .bottom) {
                if copied {
                    Label(model.doneText, systemImage: "checkmark")
                        .font(.system(size: 11, weight: .semibold, design: .rounded))
                        .foregroundStyle(.primary)
                        .fixedSize()
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .glassFrame(capsule: true)
                        .offset(y: 16)
                        .transition(.opacity.combined(with: .offset(y: -4)))
                }
            }
            .animation(.easeOut(duration: 0.18), value: hovering)
            .animation(.easeOut(duration: 0.2), value: copied)
            .onHover { motion.hovering = $0 }
            .background(
                GeometryReader { g in
                    Color.clear.preference(key: HitRectsKey.self, value: [item.id: g.frame(in: .named(ClotheslineLayout.space))])
                }
            )
    }

    private var isFlying: Bool { model.flyingIDs.contains(item.id) }

    private func arrive() {
        // 飞过来的那张：飞的过程中它先静止挂好，飞的图正好落在它上面（晃着的话落下时对不上）；落下后自己晃一下
        if isFlying || Motion.isReduced {
            motion.swing = 0
            motion.arrived = true
            return
        }
        motion.swing = 16
        withAnimation(.spring(response: 0.42, dampingFraction: 0.72)) { motion.arrived = true }
        withAnimation(.interpolatingSpring(stiffness: 46, damping: 2.6)) { motion.swing = 0 }
    }

    /// 飞到了：不跳，从静止轻轻晃一下（和 Picline 一样 2.2°）
    private func land() {
        nudge(2.2)
    }

    private func breeze() {
        guard !isFlying else { return }   // 还在飞过来的那张不晃，落下时才对得上
        let delay = Double.random(in: 0...0.35)
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) {
            guard model.revealed else { return }
            nudge(Double.random(in: 1.6...3.4))
        }
    }

    private func nudge(_ degrees: Double) {
        guard model.revealed, !Motion.isReduced else { return }
        withAnimation(.easeOut(duration: 0.3)) { motion.swing = degrees }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
            withAnimation(.interpolatingSpring(stiffness: 38, damping: 2.4)) { motion.swing = 0 }
        }
    }
}

/// 一张卡片的样子：照片、玻璃框、影子。挂在绳上的和取下时掉下去的（ClotheslineFall）是同一个，接得上
struct CardFace: View {
    let item: ClotheslineItem
    var selected = false
    /// 浮起来一点
    var lifted = false

    var body: some View {
        photo
            // 同心圆角：照片的圆角 = 框的圆角 − 内边距
            .clipShape(RoundedRectangle(cornerRadius: CardFrame.radius - CardFrame.inset, style: .continuous))
            .overlay(PhotoEdge(cornerRadius: CardFrame.radius - CardFrame.inset))
            .padding(CardFrame.inset)
            .glassFrame(cornerRadius: CardFrame.radius)
            // 选中：下边中间打个勾（不加边框）
            .overlay(alignment: .bottom) {
                if selected {
                    Image(systemName: "checkmark.circle.fill")
                        .symbolRenderingMode(.palette)
                        .foregroundStyle(.white, Color(nsColor: Palette.accent))
                        .font(.system(size: 17, weight: .semibold))
                        .padding(5)
                        .allowsHitTesting(false)
                }
            }
            .background(OuterShadow(shape: RoundedRectangle(cornerRadius: CardFrame.radius, style: .continuous), layers: lifted ? .liftedCard : .card))
            .scaleEffect(lifted ? 1.035 : 1, anchor: .top)
    }

    /// 完整的一张图。窗口截图、很扁很长的图浮在玻璃框里，四周留一点边、下面有影子；其他截图正好铺满
    @ViewBuilder private var photo: some View {
        let image = Image(nsImage: item.thumb).resizable().interpolation(.high).scaledToFit()
        if item.floats {
            image
                .floating(radius: CardFrame.floatRadius(for: item.thumb.size))
                .padding(CardFrame.floatInsets)
                .frame(width: item.photoSize.width, height: item.photoSize.height)
        } else {
            image.frame(width: item.photoSize.width, height: item.photoSize.height)
        }
    }
}

/// 一张卡片的晃动、出现、悬停状态
@MainActor
final class CardMotion: ObservableObject {
    @Published var swing: Double = 0
    @Published var arrived = false
    @Published var hovering = false
}

enum CardFrame {
    static let radius: CGFloat = 16
    static let inset: CGFloat = 4
    /// 浮着的图四周留的边：上面窄、下面宽，影子落在下面
    static let floatInsets = EdgeInsets(top: 3.5, leading: 7, bottom: 9, trailing: 7)

    /// 浮着的图自己的圆角（窗口缩得很小，原来的圆角几乎看不出来，再切一刀）；细成一条的少切一点，别切成药丸
    static func floatRadius(for size: CGSize) -> CGFloat {
        let image = ClotheslineLayout.imageSize(for: size, floats: true)
        return min(5, min(image.width, image.height) / 4)
    }

    /// 这张图要不要浮在框里：窗口截图（四个角都透明：按窗口圆角截的、拉了圆角的），和太扁、太长铺不满框的
    static func floats(_ image: CGImage) -> Bool {
        let w = image.width, h = image.height
        func isClear(_ x: Int, _ y: Int) -> Bool {
            image.cropping(to: CGRect(x: x, y: y, width: 1, height: 1)).map(ImageEncoder.hasTransparentCorner) ?? false
        }
        // 上边正中间也是透明的：截的时候已经带了阴影、留了边，原样放就好
        if isClear(w / 2, 0) { return false }
        return ClotheslineLayout.isThin(CGSize(width: w, height: h))
            || isClear(0, 0) && isClear(w - 1, 0) && isClear(0, h - 1) && isClear(w - 1, h - 1)
    }

    // 玻璃的颜色：浅色外观偏白、深色外观偏深（数值照 tendedero.app 的 --card-glass、--glass-bg 等）
    static let cardTint = adaptive(light: (247, 247, 249, 0.72), dark: (58, 56, 70, 0.62))
    static let buttonTint = adaptive(light: (250, 250, 252, 0.80), dark: (40, 38, 52, 0.80))
    static let hairline = adaptive(light: (0, 0, 0, 0.10), dark: (0, 0, 0, 0.45))
    static let buttonEdgeTop = adaptive(light: (255, 255, 255, 0.85), dark: (255, 255, 255, 0.30))
    static let buttonEdgeBottom = adaptive(light: (255, 255, 255, 0.18), dark: (255, 255, 255, 0.05))
    static let ink = adaptive(light: (29, 29, 31, 1), dark: (245, 245, 247, 1))
    /// 影子带一点点蓝紫，落在玻璃上不显脏
    static let floatShadow = Color(.sRGB, red: 22 / 255, green: 15 / 255, blue: 64 / 255)

    private typealias RGBA = (red: CGFloat, green: CGFloat, blue: CGFloat, alpha: CGFloat)
    private static func adaptive(light: RGBA, dark: RGBA) -> Color {
        Color(nsColor: NSColor(name: nil) { appearance in
            let c = appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? dark : light
            return NSColor(srgbRed: c.red / 255, green: c.green / 255, blue: c.blue / 255, alpha: c.alpha)
        })
    }
}

/// 照片边上的细线：一圈极淡的深色线，浅色的图不会和框糊在一起；最外面再一道亮边
struct PhotoEdge: View {
    let cornerRadius: CGFloat

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        ZStack {
            shape.strokeBorder(Color.black.opacity(0.04), lineWidth: 1)
            shape.strokeBorder(Color.white.opacity(0.18), lineWidth: 0.5)
        }
        .allowsHitTesting(false)
    }
}

/// 一层影子
struct ShadowLayer {
    let color: Color
    let radius: CGFloat
    let y: CGFloat
}

extension [ShadowLayer] {
    static var card: [ShadowLayer] { [.init(color: .black.opacity(0.10), radius: 5, y: 5), .init(color: .black.opacity(0.08), radius: 10, y: 5)] }
    /// 鼠标停在上面、浮起来时
    static var liftedCard: [ShadowLayer] { [.init(color: .black.opacity(0.14), radius: 7, y: 8), .init(color: .black.opacity(0.12), radius: 14, y: 8)] }
    /// 浮在框里的窗口：贴边一道实影，再一片散开的，铺满四周的留边（浓淡对着 tendedero.app 逐点量过）
    static var window: [ShadowLayer] {
        [.init(color: .black.opacity(0.08), radius: 0.6, y: 0.3),
         .init(color: CardFrame.floatShadow.opacity(0.14), radius: 5, y: 4.5),
         .init(color: CardFrame.floatShadow.opacity(0.15), radius: 13, y: 5)]   // 一直铺到玻璃框边
    }
    static var button: [ShadowLayer] { [.init(color: .black.opacity(0.06), radius: 1, y: 1), .init(color: CardFrame.floatShadow.opacity(0.20), radius: 7, y: 4)] }
}

/// 玻璃外面的影子，近处一层、远处一层。只画在形状外面——玻璃是半透明的，影子垫在下面会透上来发灰
struct OuterShadow<S: Shape>: View {
    let shape: S
    let layers: [ShadowLayer]
    /// 四周留出画影子的地方
    private let room: CGFloat = 50

    var body: some View {
        ZStack {
            ForEach(layers.indices, id: \.self) { i in
                // 填浅色：形状本身会被挖掉，边上抗锯齿剩下的一丝不能是黑的，不然像描了一圈黑边
                shape.fill(Color(white: 0.85)).shadow(color: layers[i].color, radius: layers[i].radius, y: layers[i].y)
            }
        }
        .padding(room)
        .mask {
            Rectangle()
                .overlay(shape.padding(room).blendMode(.destinationOut))
                .compositingGroup()
        }
        .drawingGroup()   // 画成一张图：卡片一直在晃，不用每一帧重算影子
        .padding(-room)
        .allowsHitTesting(false)
    }
}

extension View {
    /// 图浮在玻璃框里的样子：小圆角，贴边一道实影、下面一片散开的影子
    /// - Parameter progress: 飞过来时从 0 到 1 慢慢长出来
    func floating(radius: CGFloat, progress k: CGFloat = 1) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius * k, style: .continuous)
        return clipShape(shape).background(OuterShadow(shape: shape, layers: .window).opacity(k))
    }

    /// 晾衣绳卡片（和卡片上的按钮、飞过来的那张）的玻璃：静止的透明玻璃——磨砂 + 一层干净的底色 + 上亮下淡的清楚亮边。
    /// 不用系统的液态玻璃：卡片一直在晃、在飞、被拖动，液态玻璃会跟着不停地折射、流动，
    /// 靠得近的几块还会融到一起，看着像在冒泡；静止的玻璃动起来也是干净的
    func glassFrame(cornerRadius: CGFloat) -> some View {
        glass(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous), tint: CardFrame.cardTint,
              top: .white.opacity(0.55), bottom: .white.opacity(0.12))
    }

    /// 圆的小按钮：更白更实，盖在图上也看得清，自己带影子
    func glassFrame(circle: Bool) -> some View {
        glass(Circle(), tint: CardFrame.buttonTint, top: CardFrame.buttonEdgeTop, bottom: CardFrame.buttonEdgeBottom)
            .background(OuterShadow(shape: Circle(), layers: .button))
    }

    /// 小标签（「已复制」）
    func glassFrame(capsule: Bool) -> some View {
        glass(Capsule(), tint: CardFrame.buttonTint, top: CardFrame.buttonEdgeTop, bottom: CardFrame.buttonEdgeBottom)
            .background(OuterShadow(shape: Capsule(), layers: .button))
    }

    private func glass<S: Shape>(_ shape: S, tint: Color, top: Color, bottom: Color) -> some View {
        background(tint, in: shape)
            .background(.ultraThinMaterial, in: shape)
            .overlay(shape.stroke(LinearGradient(colors: [top, bottom], startPoint: .top, endPoint: .bottom), lineWidth: 0.75))
            .overlay(shape.stroke(CardFrame.hairline, lineWidth: 0.5).padding(-0.5))
    }
}

/// 左上角按钮里的图案：粗圆头的 ✕（取下）；钉住的是「取消钉住」，免得顺手把要留的图取下
private struct CornerSymbol: View {
    let pinned: Bool

    var body: some View {
        if pinned {
            Image(systemName: "pin.slash").font(.system(size: 9, weight: .bold)).foregroundStyle(CardFrame.ink)
        } else {
            Path { p in
                p.move(to: CGPoint(x: 1.6, y: 1.6)); p.addLine(to: CGPoint(x: 6.4, y: 6.4))
                p.move(to: CGPoint(x: 6.4, y: 1.6)); p.addLine(to: CGPoint(x: 1.6, y: 6.4))
            }
            .stroke(CardFrame.ink, style: StrokeStyle(lineWidth: 2.1, lineCap: .round))
            .frame(width: 8, height: 8)
        }
    }
}

/// 夹子：银色的小金属夹，夹住绳子的地方有一道缝；钉住的是深灰色（一眼看出哪些不会被挤掉）
struct Clothespin: View {
    var pinned = false

    private let spaceGrey = LinearGradient(
        stops: [
            .init(color: Color(white: 0.30), location: 0),
            .init(color: Color(white: 0.47), location: 0.35),
            .init(color: Color(white: 0.38), location: 0.65),
            .init(color: Color(white: 0.24), location: 1),
        ],
        startPoint: .leading, endPoint: .trailing)

    private let metal = LinearGradient(
        stops: [
            .init(color: Color(white: 0.70), location: 0),
            .init(color: Color(white: 0.93), location: 0.35),
            .init(color: Color(white: 0.82), location: 0.65),
            .init(color: Color(white: 0.62), location: 1),
        ],
        startPoint: .leading, endPoint: .trailing)

    var body: some View {
        RoundedRectangle(cornerRadius: 3.5, style: .continuous)
            .fill(pinned ? spaceGrey : metal)
            .frame(width: 9, height: 26)
            .overlay(
                RoundedRectangle(cornerRadius: 3.5, style: .continuous)
                    .strokeBorder(Color.white.opacity(pinned ? 0.35 : 0.75), lineWidth: 0.6)
            )
            .overlay(alignment: .top) {
                Capsule().fill(Color.black.opacity(pinned ? 0.55 : 0.32)).frame(width: 5, height: 1.4).padding(.top, 8.5)
            }
            .shadow(color: .black.opacity(0.30), radius: 1, y: 1.5)
            .allowsHitTesting(false)
    }
}

/// 一根细细的中灰色绳子：浅色、深色背景上都看得清；两头淡出，像是从屏幕外面拉过来的
struct Rope: View {
    let width: CGFloat

    private var path: Path {
        Path { p in
            let top = ClotheslineLayout.ropeTop
            p.move(to: CGPoint(x: -20, y: top))
            p.addQuadCurve(to: CGPoint(x: width + 20, y: top),
                           control: CGPoint(x: width / 2, y: top + 2 * ClotheslineLayout.sag(width: width)))
        }
    }

    var body: some View {
        ZStack {
            path.stroke(Color.black.opacity(0.22), lineWidth: 1.4).offset(y: 1.2).blur(radius: 1.2)
            path.stroke(Color(white: 0.55), lineWidth: 1.2)
            path.stroke(Color.white.opacity(0.45), lineWidth: 0.4).offset(y: -0.35)
        }
        .mask(
            LinearGradient(stops: [
                .init(color: .clear, location: 0),
                .init(color: .black, location: 0.08),
                .init(color: .black, location: 0.92),
                .init(color: .clear, location: 1),
            ], startPoint: .leading, endPoint: .trailing)
        )
        .allowsHitTesting(false)
    }
}

struct HitRectsKey: PreferenceKey {
    static let defaultValue: [URL: CGRect] = [:]
    static func reduce(value: inout [URL: CGRect], nextValue: () -> [URL: CGRect]) {
        value.merge(nextValue()) { $1 }
    }
}
