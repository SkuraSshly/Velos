#if DEBUG
import AppKit
import SwiftUI

/// README 的标题图：同一片湖，一天里的五种光。每种光截一张挂到绳上，夜里全部取下，第二天重新开始。
///
/// 是一个自己会动的 SVG（只有 CSS 动画，GitHub 的 README 里能直接放）。飞上去、晃、掉下来都照 App 里的动作算
enum ShowcaseHero {
    static let size = CGSize(width: 1120, height: 600)
    /// 截的那一块（宽高比和挂在绳上的图一样）
    private static let region = CGRect(x: 275, y: 168, width: 570, height: 356.25)
    /// 一种光停多久、一轮多长（秒）
    private static let part = 4.0, loop = 20.0
    /// 每一段里：开始拖、拖完、截下来
    private static let drag = (from: 0.80, to: 1.50), shot = 1.80
    private static let fallStart = 18.6

    /// 标题的颜色跟着光变：白天是图标那种暖橙，日落时被照亮
    private static let inks: [(top: UInt32, bottom: UInt32)] = [(0xFF9A5E, 0xC9344C), (0xFB9A62, 0xD6414B), (0xE9653A, 0xA82A40), (0xFFF3DC, 0xFFB87F), (0xFFB27E, 0xD8434B)]
    private static let tilts = [-1.7, 1.3, -0.9, 1.8, -1.4]

    private static let photo = CGSize(width: 136, height: 85), inset: CGFloat = 4, pinAbove: CGFloat = 14
    private static let ropeTop: CGFloat = 42

    // MARK: - 底图

    /// 和画面一样大的灰度图，字是白的；圆体没有斜体，往前倾一点（和图标里的 V 一个方向）
    private static func title(_ scale: CGFloat, _ ink: (top: UInt32, bottom: UInt32)) -> ShowcaseLandscape.Title? {
        let baseline: CGFloat = 392, slant: CGFloat = 0.16
        let w = Int(size.width * scale), h = Int(size.height * scale)
        guard let c = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return nil }
        let line = CTLineCreateWithAttributedString(NSAttributedString(string: "Velos", attributes: [.font: ShowcaseArt.rounded(196, .heavy), .foregroundColor: NSColor.white, .kern: 2]))
        let b = CTLineGetBoundsWithOptions(line, .useGlyphPathBounds), left = (size.width - b.width - slant * b.height) / 2
        c.scaleBy(x: scale, y: scale)
        c.concatenate(CGAffineTransform(a: 1, b: 0, c: slant, d: 1, tx: left - b.minX, ty: size.height - baseline))
        CTLineDraw(line, c)
        let box = CGRect(x: left / size.width, y: (baseline - b.height) / size.height, width: (b.width + slant * b.height) / size.width, height: b.height / size.height)
        return c.makeImage().map { .init(shape: $0, box: box, top: ink.top, bottom: ink.bottom) }
    }

    private static func wallpaper(_ scene: ShowcaseArt.Scene, _ index: Int, scale: CGFloat, bar: Bool) -> CGImage {
        ShowcaseSketch.image(size, scale: scale) { c in
            let pixels = CGSize(width: size.width * scale, height: size.height * scale), all = CGRect(origin: .zero, size: size)
            if let image = ShowcaseLandscape.image(scene.light, size: pixels, stage: CGRect(origin: .zero, size: pixels), title: title(scale, inks[index]), grain: 0.35) { c.image(image, in: all) }
            if bar { ShowcaseArt.menuBar(c, scene, app: "访达") }
        }
    }

    // MARK: - 动作

    private static let sine = ShowcaseTrack.sine, smooth = "cubic-bezier(.45,0,.2,1)", out = "cubic-bezier(.2,.7,.3,1)"
    /// 越掉越快：时间的三次方（同 ClotheslineFall）
    private static let falling = "cubic-bezier(.3333,0,.6667,0)"

    private static func n(_ v: CGFloat, _ digits: Int = 1) -> String { ShowcaseWeb.number(Double(v), digits) }
    private static func move(_ x: CGFloat, _ y: CGFloat, scale s: CGFloat = 1) -> String { ShowcaseTrack.move(x, y, scale: s) }
    private static func turn(_ degrees: Double) -> String { "transform:rotate(\(n(degrees, 2))deg)" }
    private static func opacity(_ v: Double) -> String { ShowcaseTrack.opacity(v) }

    private static func ropeY(_ x: CGFloat) -> CGFloat {
        let f = x / size.width
        return ropeTop + 4 * min(30, size.width * 0.018) * f * (1 - f)
    }
    /// 绳上一共 count 张时，第 i 张的夹子顶在哪儿
    private static func place(_ i: Int, of count: CGFloat) -> CGPoint {
        let x = size.width / 2 + (CGFloat(i) - (count - 1) / 2) * 174
        return CGPoint(x: x, y: ropeY(x) - 9.5)
    }

    private static func ease(_ x: CGFloat) -> CGFloat { x < 0.5 ? 4 * x * x * x : 1 - pow(-2 * x + 2, 3) / 2 }
    private static func step(_ x: CGFloat, _ a: CGFloat, _ b: CGFloat) -> CGFloat { let t = min(1, max(0, (x - a) / (b - a))); return t * t * (3 - 2 * t) }

    /// 第 i 张：从截的那一块飞上去、挂好、给后来的让位、最后掉下去
    private static func card(_ i: Int) -> (tracks: [ShowcaseTrack], rest: CGPoint) {
        let start = Double(i) * part + shot, flight = 0.65, fall = fallStart + 0.06 * Double(i)
        var body = ShowcaseTrack("c\(i)", loop), sway = ShowcaseTrack("s\(i)", loop), frame = ShowcaseTrack("g\(i)", loop), square = ShowcaseTrack("q\(i)", loop), flash = ShowcaseTrack("f\(i)", loop)

        // 飞：和 ClotheslineFlight 一样，往上拱一点，玻璃框和夹子后半程才长出来
        func flying(_ raw: CGFloat) -> (css: String, k: CGFloat) {
            let k = ease(raw), to = place(i, of: CGFloat(i + 1)), cardTop = to.y + pinAbove
            let width = region.width + (photo.width + inset * 2 - region.width) * k
            let s = (width - inset * 2 * k) / photo.width
            let top = region.minY + (cardTop - region.minY) * k - sin(.pi * k) * 30
            return (move(region.midX + (to.x - region.midX) * k, top + inset * k - (pinAbove + inset) * s, scale: s), k)
        }
        body.at(0, opacity(0) + ";" + flying(0).css); body.at(start - 0.01, opacity(0) + ";" + flying(0).css)
        sway.at(0, turn(0)); sway.at(start, turn(0))
        frame.at(0, opacity(0)); frame.at(start, opacity(0))
        for r in 0...20 {
            let raw = CGFloat(r) / 20, t = start + flight * Double(raw), now = flying(raw)
            body.at(t, opacity(1) + ";" + now.css)
            if r > 0, r % 4 == 0 { sway.at(t, turn(tilts[i] * now.k)) }
            if r >= 8, r % 2 == 0 { frame.at(t, opacity(step(now.k, 0.35, 1))) }
        }
        // 截下来时是方角，飞起来以后才有圆角
        square.at(0, opacity(1)); square.at(start + 0.16, opacity(1)); square.at(start + 0.36, opacity(0)); square.at(loop, opacity(0))
        flash.at(0, opacity(0)); flash.at(start - 0.01, opacity(0)); flash.at(start, opacity(0.5), out); flash.at(start + 0.45, opacity(0)); flash.at(loop, opacity(0))

        // 落下时晃一下；后来的落下时也跟着轻轻晃
        func nudge(_ t: Double, _ degrees: Double) {
            sway.at(t, turn(tilts[i]), "cubic-bezier(.3,.6,.5,1)")
            var swing = degrees, at = t + 0.3
            for _ in 0..<6 { sway.at(at, turn(tilts[i] + swing), sine); swing *= -0.536; at += 0.519 }
            sway.at(at, turn(tilts[i]))
        }
        nudge(start + flight, 6.5)
        for later in (i + 1)..<max(5, i + 1) {
            let t = Double(later) * part + shot
            for r in 0...10 {
                let p = place(i, of: CGFloat(later) + step(CGFloat(r) / 10, 0, 1))
                body.at(t + 0.5 * Double(r) / 10, opacity(1) + ";" + move(p.x, p.y))
            }
            nudge(t + flight + 0.05 * Double(later - i), 2.6 / Double(later - i))
        }

        // 夜里取下：和 ClotheslineFall 一样，一张接一张，越掉越快、越来越歪、慢慢变淡
        let rest = place(i, of: 5)
        body.at(fall, opacity(1) + ";" + move(rest.x, rest.y), falling)
        body.at(fall + 0.55, opacity(0) + ";" + move(rest.x, rest.y + 520)); body.at(loop, opacity(0) + ";" + move(rest.x, rest.y + 520))
        sway.at(fall, turn(tilts[i]), falling); sway.at(fall + 0.55, turn(tilts[i] * 8 + 20)); sway.at(loop, turn(tilts[i] * 8 + 20))
        frame.at(loop, opacity(1))
        return ([body, sway, frame, square, flash], rest)
    }

    /// 拉选区：四条边、八个点、外面压暗。每一段都一样，四秒一轮
    private static func selection() -> (css: String, svg: String) {
        var css = "", svg = ""
        let w = region.width, h = region.height
        /// 一样东西从选区缩成一点，长到选区那么大
        func grow(_ name: String, _ from: String, _ to: String) -> String {
            var t = ShowcaseTrack(name, part)
            t.at(0, "transform:" + from); t.at(drag.from, "transform:" + from, smooth); t.at(drag.to, "transform:" + to); t.at(2.4, "transform:" + to); t.at(2.41, "transform:" + from); t.at(part, "transform:" + from)
            css += t.css
            return "class=\"\(name)\""
        }
        func fade(_ name: String, _ stops: [(Double, Double)]) -> String {
            var t = ShowcaseTrack(name, part)
            t.at(0, opacity(0)); stops.forEach { t.at($0.0, opacity($0.1)) }; t.at(part, opacity(0))
            css += t.css
            return "class=\"\(name)\" opacity=\"0\""
        }
        let far = 1200
        svg += "<g transform=\"translate(\(n(region.minX)) \(n(region.minY)))\">"
        // 外面压暗：上、左不动，右、下跟着选区走
        svg += "<g fill=\"#140a1c\" \(fade("dim", [(0.42, 0), (0.70, 0.30), (shot, 0.30), (shot + 0.10, 0)]))><path d=\"M-\(far)-\(far)H\(far)V0H-\(far)ZM-\(far) 0H0V\(far)H-\(far)Z\"/>"
        svg += "<g \(grow("dr", "translateX(0)", "translateX(\(n(w))px)"))><path d=\"M0 0H\(far)V\(far)H0Z\"/></g>"
        svg += "<g \(grow("db", "translateY(0) scaleX(0)", "translateY(\(n(h, 2))px) scaleX(1)"))><path d=\"M0 0H\(n(w))V\(far)H0Z\"/></g></g>"
        svg += "<g \(fade("sel", [(drag.from, 0), (drag.from + 0.06, 1), (shot, 1), (shot + 0.06, 0)]))>"
        for (name, from, to, line) in [("et", "scaleX(0)", "scaleX(1)", "M0 0H\(n(w))"), ("el", "scaleY(0)", "scaleY(1)", "M0 0V\(n(h, 2))"),
                                       ("eb", "translateY(0) scaleX(0)", "translateY(\(n(h, 2))px) scaleX(1)", "M0 0H\(n(w))"),
                                       ("er", "translateX(0) scaleY(0)", "translateX(\(n(w))px) scaleY(1)", "M0 0V\(n(h, 2))")] {
            svg += "<g \(grow(name, from, to))><path d=\"\(line)\" stroke=\"#fff\" stroke-opacity=\".55\" stroke-width=\"3.4\"/><path d=\"\(line)\" stroke=\"#f47a4d\" stroke-width=\"2\"/></g>"
        }
        for (i, p) in [(0, 0), (0.5, 0), (1, 0), (0, 0.5), (1, 0.5), (0, 1), (0.5, 1), (1, 1)].enumerated() {
            let to = "translate(\(n(w * p.0))px,\(n(h * p.1, 2))px)"
            svg += "<g \(grow("h\(i)", "translate(0,0)", to))><circle r=\"6.6\" fill=\"#2a1420\" fill-opacity=\".22\" cy=\".8\"/><circle r=\"5.6\" fill=\"#fff\"/></g>"
        }
        svg += "</g>"
        // 十字光标
        var cursor = ShowcaseTrack("cur", part)
        cursor.at(0, move(-46, -30)); cursor.at(0.42, move(-46, -30), out); cursor.at(0.76, move(0, 0)); cursor.at(drag.from, move(0, 0), smooth); cursor.at(drag.to, move(w, h)); cursor.at(part, move(w, h))
        css += cursor.css
        svg += "<g \(fade("cf", [(0.42, 0), (0.60, 1), (shot, 1), (shot + 0.22, 0)]))><g class=\"cur\"><path d=\"M-11 0H11M0-11V11\" stroke=\"#fff\" stroke-width=\"3.6\" stroke-linecap=\"round\"/><path d=\"M-11 0H11M0-11V11\" stroke=\"#241420\" stroke-width=\"1.5\" stroke-linecap=\"round\"/></g></g></g>"
        return (css, svg)
    }

    // MARK: - 拼起来

    static func svg() -> String {
        let scenes = Array(ShowcaseArt.Scene.allCases)
        var css = "", defs = "", body = ""

        // 壁纸：下一种光淡进来，盖满以后上一张就不画了；夜里那张最后淡出去，回到清晨
        for (i, scene) in scenes.enumerated() {
            let first = i == 0, last = i == scenes.count - 1, from = Double(i) * part
            var light = ShowcaseTrack("w\(i)", loop)
            light.at(0, opacity(first ? 1 : 0), first ? "step-end" : "")
            if !first { light.at(from - 0.7, opacity(0), sine); light.at(from + 0.5, opacity(1), last ? "" : "step-end") }
            if last { light.at(loop - 1.1, opacity(1), sine) } else { light.at(from + part + 0.6, opacity(0), "step-end") }
            if first { light.at(loop - 1.2, opacity(1), "step-end") }
            light.at(loop, opacity(first ? 1 : 0))
            css += light.css
            body += "<image class=\"w\(i)\" width=\"1120\" height=\"600\" href=\"\(ShowcaseWeb.link(wallpaper(scene, i, scale: 1.8, bar: true), quality: 0.68))\"\(last ? "" : " opacity=\"0\"")/>\n"
        }

        // 小船：一天里从左岸划到右岸，天黑点灯
        var boat = ShowcaseTrack("boat", loop), glow = ShowcaseTrack("lamp", loop), bob = ShowcaseTrack("bob", part)
        boat.at(0, opacity(0) + ";" + move(96, 560)); boat.at(0.8, opacity(1) + ";" + move(104, 560), "cubic-bezier(.3,.1,.6,1)")
        boat.at(17.4, opacity(1) + ";" + move(1004, 566)); boat.at(19.2, opacity(1) + ";" + move(1008, 566)); boat.at(19.9, opacity(0) + ";" + move(1010, 566)); boat.at(19.91, opacity(0) + ";" + move(96, 560)); boat.at(loop, opacity(0) + ";" + move(96, 560))
        glow.at(0, opacity(0)); glow.at(15.0, opacity(0), sine); glow.at(16.4, opacity(1)); glow.at(19.2, opacity(1)); glow.at(19.9, opacity(0)); glow.at(loop, opacity(0))
        bob.at(0, "transform:translateY(0) rotate(-.8deg)", sine); bob.at(part / 2, "transform:translateY(1.2px) rotate(.8deg)", sine); bob.at(part, "transform:translateY(0) rotate(-.8deg)")
        css += boat.css + glow.css + bob.css
        defs += "<radialGradient id=\"lamp\"><stop stop-color=\"#ffc27a\" stop-opacity=\".62\"/><stop offset=\".45\" stop-color=\"#ffc27a\" stop-opacity=\".2\"/><stop offset=\"1\" stop-color=\"#ffc27a\" stop-opacity=\"0\"/></radialGradient>"
        let shape = ShowcaseWeb.path(ShowcaseArt.boatShape(.zero, width: 46)), mirror = ShowcaseWeb.path(ShowcaseArt.boatShape(.zero, width: 46, flip: -0.72))
        body += "<g class=\"boat\" transform=\"translate(1008 566)\"><path d=\"\(mirror)\" fill=\"#2a1830\" opacity=\".24\"/><g class=\"bob\"><path d=\"\(shape)\" fill=\"#2a1830\"/><path d=\"M0-6L18.4-20.2\" stroke=\"#2a1830\" stroke-width=\".9\" stroke-linecap=\"round\"/>"
        body += "<g class=\"lamp\"><circle cx=\"15.6\" cy=\"-9\" r=\"46\" fill=\"url(#lamp)\"/><circle cx=\"15.6\" cy=\"-9\" r=\"2.1\" fill=\"#fff1cf\"/></g></g></g>\n"

        let select = selection()
        css += select.css

        // 绳子：两头淡出，像是从屏幕外面拉过来的
        let edge = ropeY(-20), sag = 2 * (ropeY(size.width / 2) - edge) + edge
        let rope = "M-20 \(n(edge, 2))Q560 \(n(sag, 2)) 1140 \(n(edge, 2))"
        defs += "<linearGradient id=\"rope\"><stop stop-color=\"#8c8c8c\" stop-opacity=\"0\"/><stop offset=\".08\" stop-color=\"#8c8c8c\"/><stop offset=\".92\" stop-color=\"#8c8c8c\"/><stop offset=\"1\" stop-color=\"#8c8c8c\" stop-opacity=\"0\"/></linearGradient>"
            + "<linearGradient id=\"shade\"><stop stop-opacity=\"0\"/><stop offset=\".08\" stop-opacity=\".16\"/><stop offset=\".92\" stop-opacity=\".16\"/><stop offset=\"1\" stop-opacity=\"0\"/></linearGradient>"
        body += "<g fill=\"none\"><path d=\"\(rope)\" transform=\"translate(0 1.4)\" stroke=\"url(#shade)\" stroke-width=\"2.2\"/><path d=\"\(rope)\" stroke=\"url(#rope)\" stroke-width=\"1.5\"/><path d=\"\(rope)\" transform=\"translate(0 -.4)\" stroke=\"#fff\" stroke-opacity=\".4\" stroke-width=\".45\"/></g>\n"
        // 卡片：玻璃框、影子、银夹子，和绳上的一样（原点在夹子顶上，绕着它晃）
        let outer = CGRect(x: -photo.width / 2 - inset, y: pinAbove, width: photo.width + inset * 2, height: photo.height + inset * 2), inner = outer.insetBy(dx: inset, dy: inset)
        func rounded(_ r: CGRect, _ radius: CGFloat) -> String { ShowcaseWeb.path(RoundedRectangle(cornerRadius: radius, style: .continuous).path(in: r).cgPath) }
        let room: CGFloat = 46, shadowSize = CGSize(width: outer.width + room * 2, height: outer.height + room * 2)
        let shadow = ShowcaseSketch.image(shadowSize, scale: 1) { c in
            let path = c.round(CGRect(x: room, y: room, width: outer.width, height: outer.height), 16)
            c.shadow(path, .black.withAlphaComponent(0.16), blur: 10, y: 5); c.shadow(path, .black.withAlphaComponent(0.13), blur: 22, y: 7)
        }
        defs += "<clipPath id=\"photo\"><path d=\"\(rounded(inner, 12))\"/></clipPath>"
        defs += "<linearGradient id=\"rim\" x2=\"0\" y2=\"1\"><stop stop-color=\"#fff\" stop-opacity=\".9\"/><stop offset=\"1\" stop-color=\"#fff\" stop-opacity=\".25\"/></linearGradient>"
        defs += "<linearGradient id=\"metal\"><stop stop-color=\"#b3b3b3\"/><stop offset=\".35\" stop-color=\"#ededed\"/><stop offset=\".65\" stop-color=\"#d1d1d1\"/><stop offset=\"1\" stop-color=\"#9e9e9e\"/></linearGradient>"
        defs += "<g id=\"glass\"><image x=\"\(n(outer.minX - room))\" y=\"\(n(outer.minY - room))\" width=\"\(n(shadowSize.width))\" height=\"\(n(shadowSize.height))\" href=\"\(ShowcaseWeb.link(shadow, quality: 0.6))\"/>"
            + "<path d=\"\(rounded(outer, 16))\" fill=\"#f7f7f9\" fill-opacity=\".8\" stroke=\"#000\" stroke-opacity=\".08\" stroke-width=\"1\"/><path d=\"\(rounded(outer.insetBy(dx: 0.4, dy: 0.4), 15.6))\" fill=\"none\" stroke=\"url(#rim)\" stroke-width=\".8\"/></g>"
        defs += "<g id=\"pin\"><rect x=\"-4.8\" y=\"1.6\" width=\"9.6\" height=\"26\" rx=\"3.7\" fill-opacity=\".22\"/><rect x=\"-4.5\" width=\"9\" height=\"26\" rx=\"3.5\" fill=\"url(#metal)\"/><rect x=\"-4.2\" y=\".3\" width=\"8.4\" height=\"25.4\" rx=\"3.2\" fill=\"none\" stroke=\"#fff\" stroke-opacity=\".75\" stroke-width=\".6\"/><rect x=\"-2.5\" y=\"8.5\" width=\"5\" height=\"1.4\" rx=\".7\" fill-opacity=\".32\"/></g>"
        for (i, scene) in scenes.enumerated() {
            let c = card(i), scale: CGFloat = 1.6
            css += c.tracks.map(\.css).joined()
            guard let crop = wallpaper(scene, i, scale: scale, bar: false).cropping(to: CGRect(x: region.minX * scale, y: region.minY * scale, width: region.width * scale, height: region.height * scale).integral) else { continue }
            let at = "x=\"\(n(inner.minX))\" y=\"\(n(inner.minY))\" width=\"\(n(inner.width))\" height=\"\(n(inner.height))\""
            defs += "<image id=\"p\(i)\" \(at) preserveAspectRatio=\"none\" href=\"\(ShowcaseWeb.link(crop, quality: 0.68))\"/>"
            body += "<g class=\"c\(i)\" transform=\"translate(\(n(c.rest.x)) \(n(c.rest.y, 2)))\"><g class=\"s\(i)\" transform=\"rotate(\(tilts[i]))\"><g class=\"g\(i)\"><use href=\"#glass\"/></g><g clip-path=\"url(#photo)\"><use href=\"#p\(i)\"/></g><use class=\"q\(i)\" href=\"#p\(i)\" opacity=\"0\"/>"
                + "<path d=\"\(rounded(inner.insetBy(dx: 0.5, dy: 0.5), 11.5))\" class=\"g\(i)\" fill=\"none\" stroke=\"#fff\" stroke-opacity=\".22\" stroke-width=\".8\"/><rect class=\"f\(i)\" \(at) fill=\"#fff\" opacity=\"0\"/><g class=\"g\(i)\"><use href=\"#pin\"/></g></g></g>\n"
        }

        body += select.svg + "\n"   // 压暗时绳子和卡片一起暗

        let stage = ShowcaseWeb.path(RoundedRectangle(cornerRadius: 20, style: .continuous).path(in: CGRect(origin: .zero, size: size)).cgPath)
        return """
        <svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 1120 600" width="1120" height="600" role="img" aria-label="Velos">
        <style>
        \(css)@media (prefers-reduced-motion:reduce){*{animation:none!important}}
        </style>
        <defs><clipPath id="stage"><path d="\(stage)"/></clipPath>\(defs)</defs>
        <g clip-path="url(#stage)">
        \(body)</g>
        </svg>

        """
    }
}
#endif
