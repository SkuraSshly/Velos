#if DEBUG
import AppKit
import SwiftUI

/// README 录屏那张：拍下来的界面是静止的，只有红框里的日落在动，计时跟着一秒一秒走。
/// 和标题图一样是只用 CSS 动画的 SVG
enum ShowcaseSunset {
    /// 录多少秒，再加上淡回开头
    static let seconds = 8, loop = 8.8
    /// 红框里的画面
    private static let video = ShowcaseArt.Scene.sundown.window

    private static func n(_ v: CGFloat, _ digits: Int = 1) -> String { ShowcaseWeb.number(Double(v), digits) }

    /// 山脊和倒影的边：太阳只画在天上，它的倒影只画在水里映着天的地方
    private static func outlines() -> (sky: String, lake: String) {
        let w = Int(video.width), h = Int(video.height), horizon = Int(video.height * 0.70)
        var light = ShowcaseLandscape.sundown(0)
        (light.top, light.mid, light.low, light.far, light.near, light.haze) = (0xFFFFFF, 0xFFFFFF, 0xFFFFFF, 0, 0, 0)
        (light.glow, light.mist, light.cloud, light.sunSize) = (0, 0, 0, 0.0001)
        var gray = [UInt8](repeating: 0, count: w * h)
        guard let image = ShowcaseLandscape.image(light, size: video.size, stage: CGRect(origin: .zero, size: video.size), grain: 0) else { return ("", "") }
        CGContext(data: &gray, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue)?
            .draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        func line(_ y: (Int) -> Int) -> String { stride(from: 0, to: w, by: 2).map { "L\($0) \(y($0))" }.joined() }
        let ridge = line { x in (0..<horizon).first { gray[$0 * w + x] < 110 } ?? horizon }
        let shore = line { x in (horizon..<h).first { gray[$0 * w + x] > 110 } ?? h }
        return ("M0 0" + ridge + "L\(w) \(horizon)V0Z", "M0 \(h)" + shore + "L\(w) \(h)Z")
    }

    /// - Parameters:
    ///   - photo: 拍下来的整张图（2 倍）
    ///   - digits: 控制条上每一秒的数字，和它在图里的位置
    static func svg(photo: CGImage, digits: [CGImage], at digitsFrame: CGRect) -> String {
        var css = ""
        let sun = ShowcaseLandscape.sundownSun, radius = video.height * sun.radius, center = CGPoint(x: video.width * sun.x, y: video.height * sun.y)
        let drop = video.height * 0.155, horizon = video.height * 0.70, end = Double(seconds) + 0.3

        func still(_ sink: Double) -> String {
            var light = ShowcaseLandscape.sundown(sink); light.sunSize = 0.0001   // 太阳另外画
            let pixels = CGSize(width: video.width * 2, height: video.height * 2)
            return ShowcaseLandscape.image(light, size: pixels, stage: CGRect(origin: .zero, size: pixels), grain: 0.5).map { ShowcaseWeb.link($0, quality: 0.7) } ?? ""
        }
        func track(_ name: String, _ period: Double = loop, _ stops: [(Double, String, String)]) -> String {
            var t = ShowcaseTrack(name, period)
            stops.forEach { t.at($0.0, $0.1, $0.2) }
            css += t.css
            return name
        }

        // 天慢慢暗下来，太阳落到山后，倒影从水边升起来
        let dusk = track("dusk", loop, [(0, "opacity:0", ""), (end, "opacity:1", ""), (loop, "opacity:1", "")])
        let sinking = track("sink", loop, [(0, "transform:translateY(0)", ""), (loop, "transform:translateY(\(n(drop * loop / end, 2))px)", "")])
        let rising = track("rise", loop, [(0, "transform:translateY(0)", ""), (loop, "transform:translateY(\(n(-drop * loop / end / 0.98, 2))px)", "")])
        let edges = outlines(), mirrored = horizon + (horizon - center.y) / 0.98
        var bands = "", clips = "<clipPath id=\"sky\"><path d=\"\(edges.sky)\"/></clipPath><clipPath id=\"lake\"><path d=\"\(edges.lake)\"/></clipPath>"
        // 倒影切成细细的一条一条，像水波那样一条接一条地晃，越近晃得越大
        let top: CGFloat = 326, slices = 24, height = (video.height - top) / CGFloat(slices)
        var random = ShowcaseRandom(7)
        for i in 0..<slices {
            let sway = 0.5 + 2.4 * CGFloat(i) / CGFloat(slices), phase = Double(i) * 0.62, still = random.bell() * sway * 0.5
            let wave = track("r\(i)", 2.8, (0...8).map { (2.8 * Double($0) / 8, "transform:translateX(\(n(still + sway * sin(phase + .pi * Double($0) / 4), 2))px)", "") })
            clips += "<clipPath id=\"b\(i)\"><path d=\"M0 \(n(top + CGFloat(i) * height, 2))h720v\(n(height + 0.3, 2))H0Z\"/></clipPath>"
            bands += "<g clip-path=\"url(#b\(i))\"><g class=\"\(wave)\"><circle class=\"\(rising)\" cx=\"\(n(center.x))\" cy=\"\(n(mirrored, 2))\" r=\"\(n(radius, 2))\" fill=\"url(#below)\"/></g></g>"
        }

        // 船慢慢划，鸟扇着翅膀飞远
        let boat = ShowcaseArt.sundownBoat, hull = ShowcaseWeb.path(ShowcaseArt.boatShape(.zero, width: 48)), mirror = ShowcaseWeb.path(ShowcaseArt.boatShape(.zero, width: 48, flip: -0.72))
        let rowing = track("row", loop, [(0, "transform:translateX(0)", ""), (loop, "transform:translateX(92px)", "")])
        let bobbing = track("bob", 3.2, [(0, "transform:rotate(-.9deg)", ShowcaseTrack.sine), (1.6, "transform:translateY(1px) rotate(.9deg)", ShowcaseTrack.sine), (3.2, "transform:rotate(-.9deg)", "")])
        let leaving = track("away", loop, [(0, "transform:translate(0,0)", ""), (loop, "transform:translate(-74px,-26px)", "")])
        var birds = ""
        for (i, bird) in ShowcaseArt.birds.enumerated() {
            let beat = 0.86 + 0.11 * Double(i)
            let flap = track("w\(i)", beat, [(0, "transform:scaleY(1)", ShowcaseTrack.sine), (beat * 0.45, "transform:scaleY(-.45)", ShowcaseTrack.sine), (beat, "transform:scaleY(1)", "")])
            birds += "<g transform=\"translate(\(n(bird.at.x)) \(n(bird.at.y)))\"><path class=\"\(flap)\" d=\"\(ShowcaseWeb.path(ShowcaseArt.wings(.zero, bird.span)))\"/></g>"
        }

        // 红框里的画面有两份：动的那份录完淡出去，底下是停在开头的一份，接回去不会跳
        let content = "<use href=\"#first\"/><use class=\"\(dusk)\" href=\"#last\" opacity=\"0\"/>"
            + "<g clip-path=\"url(#sky)\"><circle class=\"\(sinking)\" cx=\"\(n(center.x))\" cy=\"\(n(center.y, 2))\" r=\"\(n(radius, 2))\" fill=\"url(#above)\"/></g>"
            + "<g clip-path=\"url(#lake)\" opacity=\".8\">\(bands)</g>"
            + "<g class=\"\(leaving)\" fill=\"none\" stroke=\"#4a2742\" stroke-opacity=\".85\" stroke-width=\"1.3\" stroke-linecap=\"round\">\(birds)</g>"
            + "<g transform=\"translate(\(n(boat.x)) \(n(boat.y)))\"><g class=\"\(rowing)\"><path d=\"\(mirror)\" fill=\"#3a1d36\" opacity=\".3\"/><g class=\"\(bobbing)\"><path d=\"\(hull)\" fill=\"#3a1d36\"/><path d=\"M0-6.2L19.2-21.1\" stroke=\"#3a1d36\" stroke-width=\".9\" stroke-linecap=\"round\"/></g></g></g>"
        let ending = track("end", loop, [(0, "opacity:1", ""), (end, "opacity:1", ShowcaseTrack.sine), (loop - 0.02, "opacity:0", ""), (loop, "opacity:0", "")])
        let waiting = track("wait", loop, [(0, "opacity:0", "step-end"), (end, "opacity:1", ""), (loop, "opacity:1", "")])

        // 计时：每一秒换一张数字
        var clock = ""
        for (i, image) in digits.enumerated() where i > 0 {
            let on = Double(i), off = i == digits.count - 1 ? loop : on + 1
            var stops = [(0.0, "opacity:0", "step-end"), (on, "opacity:1", "step-end")]
            if off < loop { stops.append((off, "opacity:0", "step-end")) }
            clock += "<image class=\"\(track("d\(i)", loop, stops + [(loop, "opacity:0", "")]))\" opacity=\"0\" x=\"\(n(digitsFrame.minX, 2))\" y=\"\(n(digitsFrame.minY, 2))\" width=\"\(n(digitsFrame.width, 2))\" height=\"\(n(digitsFrame.height, 2))\" href=\"\(ShowcaseWeb.link(image, quality: 0.85))\"/>"
        }

        let frame = ShowcaseWeb.path(RoundedRectangle(cornerRadius: 10, style: .continuous).path(in: CGRect(origin: .zero, size: video.size)).cgPath)
        return """
        <svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 1120 700" width="1120" height="700" role="img">
        <style>
        \(css).\(waiting) *{animation:none}
        @media (prefers-reduced-motion:reduce){*{animation:none!important}}
        </style>
        <defs>\(clips)<clipPath id="frame"><path d="\(frame)"/></clipPath>
        <linearGradient id="above" x2="0" y2="1"><stop stop-color="#fff6dc"/><stop offset=".45" stop-color="#fdf0c2"/><stop offset="1" stop-color="#fbd98a"/></linearGradient>
        <linearGradient id="below" x2="0" y2="1"><stop stop-color="#f6cf8c"/><stop offset="1" stop-color="#f9e6bd"/></linearGradient>
        <image id="first" width="720" height="450" href="\(still(0))"/>
        <image id="last" width="720" height="450" href="\(still(1))"/></defs>
        <image width="1120" height="700" href="\(ShowcaseWeb.link(photo, quality: 0.82))"/>
        <g transform="translate(\(n(video.minX)) \(n(video.minY)))"><g clip-path="url(#frame)"><g class="\(waiting)">\(content)</g><g class="\(ending)">\(content)</g></g></g>
        \(clock)
        </svg>

        """
    }
}
#endif
