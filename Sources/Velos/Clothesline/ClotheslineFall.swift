// 取下时掉下去的动画照 Tendedero（App：https://github.com/alejandrobujan/tendedero 的 CaptureFlight.fall；
// 网站：https://tendedero.app 的 js/line.js 里的 fall），Copyright (c) 2026 Alejandro Buján，MIT 许可证
// （全文见仓库根目录 THIRD_PARTY_NOTICES.md）。
// 掉多久、多远、多转几度、怎么变淡、几张之间隔多久都和他一样；画面用 Velos 自己的卡片。

import AppKit
import SwiftUI

/// 取下的图从绳上掉下去：夹子松了，连夹子一起往下掉，越掉越快、越来越歪、慢慢变淡，旁边的同时靠拢补上。
///
/// 放绳子的窗口只有屏幕顶上一条，在里面掉会被切断，所以画在一块和屏幕一样大的透明窗口上（不接收鼠标）
@MainActor
enum ClotheslineFall {
    /// 掉多久、掉多远（点）
    static let duration: TimeInterval = 0.55
    static let distance: CGFloat = 520
    /// 一起取下几张时一张接一张掉
    static let stagger: TimeInterval = 0.06
    /// 开头几乎不动，越来越快：掉了几成 = 时间过了几成的三次方
    static let curve = UnitCurve.bezier(startControlPoint: UnitPoint(x: 1.0 / 3, y: 0), endControlPoint: UnitPoint(x: 2.0 / 3, y: 0))

    /// 掉到底时比挂着的时候多转几度：总往右歪，挂着时就往右歪的转得更多
    static func turn(tilt: Double) -> Double { tilt * 7 + 20 }

    struct Card {
        let item: ClotheslineItem
        /// 卡片本身（玻璃框的外沿，不算歪）现在在屏幕上的位置（全局坐标）
        let frame: CGRect
        /// 鼠标正停在上面、浮起来了：从浮起来的样子开始掉
        let lifted: Bool
        /// 绳子两头露出一半的，从那么淡开始掉
        let opacity: CGFloat
    }

    static func show(_ cards: [Card], on screen: NSScreen) {
        guard !cards.isEmpty else { return }
        let window = ScreenPanel(frame: screen.frame, level: NSWindow.Level(NSWindow.Level.floating.rawValue + 1))   // 在绳子上面
        window.ignoresMouseEvents = true
        window.contentView = NSHostingView(rootView: FallView(cards: cards, screen: screen))
        window.orderFrontRegardless()
        DispatchQueue.main.asyncAfter(deadline: .now() + duration + stagger * Double(cards.count - 1) + 0.1) {
            window.orderOut(nil)
            window.close()
        }
    }
}

private struct FallView: View {
    let cards: [ClotheslineFall.Card]
    let screen: NSScreen
    @StateObject private var state = FallState()

    var body: some View {
        ZStack {
            ForEach(cards.indices, id: \.self) { n in
                let card = cards[n], tilt = card.item.tilt
                let frame = ClotheslineFlight.local(card.frame, in: screen)
                let k: CGFloat = state.fallen ? 1 : 0
                CardFace(item: card.item, lifted: card.lifted)
                    // 夹子：和绳上一样，露出卡片上沿 14 点
                    .overlay(alignment: .top) { Clothespin(pinned: card.item.pinned).offset(y: -14) }
                    .rotationEffect(.degrees(tilt))
                    .rotationEffect(.degrees(ClotheslineFall.turn(tilt: tilt) * k), anchor: .top)
                    .opacity(card.opacity * (1 - k))
                    .position(x: frame.midX, y: frame.midY)
                    .offset(y: ClotheslineFall.distance * k)
                    .animation(.timingCurve(ClotheslineFall.curve, duration: ClotheslineFall.duration)
                        .delay(ClotheslineFall.stagger * Double(n)), value: state.fallen)
            }
        }
        .ignoresSafeArea()
        .onAppear { state.fallen = true }
    }
}

/// 开始掉了没有（命令行工具没有 SwiftUI 的宏插件，不能用 @State）
@MainActor
private final class FallState: ObservableObject {
    @Published var fallen = false
}
