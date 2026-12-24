#if DEBUG
import AppKit
import ImageIO
import SwiftUI

/// 一块画布：左上角是原点，单位是点
struct ShowcaseSketch {
    let context: CGContext
    let size: CGSize
    let scale: CGFloat

    static func image(_ size: CGSize, scale: CGFloat = 2, _ draw: (ShowcaseSketch) -> Void) -> CGImage {
        let c = CGContext(data: nil, width: Int((size.width*scale).rounded()), height: Int((size.height*scale).rounded()), bitsPerComponent: 8, bytesPerRow: 0,
                          space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        c.translateBy(x: 0, y: CGFloat(c.height)); c.scaleBy(x: scale, y: -scale)
        c.interpolationQuality = .high
        let old = NSGraphicsContext.current
        NSGraphicsContext.current = NSGraphicsContext(cgContext: c, flipped: true)
        draw(ShowcaseSketch(context: c, size: size, scale: scale))
        NSGraphicsContext.current = old
        return c.makeImage()!
    }

    // MARK: 形状

    func round(_ r: CGRect, _ radius: CGFloat) -> CGPath { RoundedRectangle(cornerRadius: radius, style: .continuous).path(in: r).cgPath }

    func fill(_ path: CGPath, _ color: NSColor) { context.setFillColor(color.cgColor); context.addPath(path); context.fillPath() }
    func fill(_ r: CGRect, _ color: NSColor, radius: CGFloat = 0) { fill(radius > 0 ? round(r, radius) : CGPath(rect: r, transform: nil), color) }
    func stroke(_ path: CGPath, _ color: NSColor, _ width: CGFloat, dash: [CGFloat] = []) {
        context.saveGState()
        context.setStrokeColor(color.cgColor); context.setLineWidth(width); context.setLineCap(.round); context.setLineJoin(.round)
        context.setLineDash(phase: 0, lengths: dash)
        context.addPath(path); context.strokePath(); context.restoreGState()
    }
    func dot(_ p: CGPoint, _ r: CGFloat, _ color: NSColor) { fill(CGPath(ellipseIn: CGRect(x: p.x - r, y: p.y - r, width: r*2, height: r*2), transform: nil), color) }

    func clipped(_ path: CGPath, _ body: () -> Void) { context.saveGState(); context.addPath(path); context.clip(); body(); context.restoreGState() }

    func gradient(_ path: CGPath, _ colors: [NSColor], from: CGPoint, to: CGPoint, locations: [CGFloat]? = nil) {
        guard let g = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB)!, colors: colors.map(\.cgColor) as CFArray, locations: locations) else { return }
        clipped(path) { context.drawLinearGradient(g, start: from, end: to, options: [.drawsBeforeStartLocation, .drawsAfterEndLocation]) }
    }
    func glow(_ p: CGPoint, _ r: CGFloat, _ color: NSColor) {
        guard let g = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB)!, colors: [color.cgColor, color.withAlphaComponent(color.alphaComponent*0.32).cgColor, color.withAlphaComponent(0).cgColor] as CFArray, locations: [0, 0.45, 1]) else { return }
        context.drawRadialGradient(g, startCenter: p, startRadius: 0, endCenter: p, endRadius: r, options: [])
    }

    func shadow(_ path: CGPath, _ color: NSColor, blur: CGFloat, y: CGFloat) {
        // 只画影子，不画形状本身
        context.saveGState()
        let outside = CGMutablePath(); outside.addRect(CGRect(x: -400, y: -400, width: size.width + 800, height: size.height + 800)); outside.addPath(path)
        context.addPath(outside); context.clip(using: .evenOdd)
        context.setShadow(offset: CGSize(width: 0, height: -y*scale), blur: blur*scale, color: color.cgColor)
        context.setFillColor(NSColor.black.cgColor); context.addPath(path); context.fillPath()
        context.restoreGState()
    }

    func image(_ image: CGImage, in r: CGRect, radius: CGFloat = 0, alpha: CGFloat = 1) {
        context.saveGState()
        if radius > 0 { context.addPath(round(r, radius)); context.clip() }
        context.setAlpha(alpha)
        context.translateBy(x: r.minX, y: r.maxY); context.scaleBy(x: 1, y: -1)
        context.draw(image, in: CGRect(origin: .zero, size: r.size))
        context.restoreGState()
    }

    // MARK: 文字

    enum Align { case left, center, right }

    @discardableResult
    func text(_ s: String, _ p: CGPoint, _ font: NSFont, _ color: NSColor, align: Align = .left, kern: CGFloat = 0, halo: NSColor? = nil) -> CGFloat {
        let a = NSAttributedString(string: s, attributes: [.font: font, .foregroundColor: color, .kern: kern])
        let w = a.size().width - kern
        let x = align == .left ? p.x : align == .center ? p.x - w/2 : p.x - w
        if let halo {
            let h = NSAttributedString(string: s, attributes: [.font: font, .foregroundColor: halo, .strokeColor: halo, .strokeWidth: 26, .kern: kern])
            h.draw(at: CGPoint(x: x, y: p.y))
        }
        a.draw(at: CGPoint(x: x, y: p.y))
        return w
    }

    @discardableResult
    func paragraph(_ s: String, in r: CGRect, _ font: NSFont, _ color: NSColor, line: CGFloat, align: NSTextAlignment = .natural, indent: CGFloat = 0, kern: CGFloat = 0, draw: Bool = true) -> CGFloat {
        let style = NSMutableParagraphStyle()
        style.minimumLineHeight = line; style.maximumLineHeight = line; style.alignment = align; style.firstLineHeadIndent = indent; style.hyphenationFactor = 0.6
        let a = NSAttributedString(string: s, attributes: [.font: font, .foregroundColor: color, .paragraphStyle: style, .kern: kern, .baselineOffset: (line - font.pointSize)*0.22])
        if draw { a.draw(with: r, options: [.usesLineFragmentOrigin, .usesFontLeading]) }
        return a.boundingRect(with: CGSize(width: r.width, height: 5000), options: [.usesLineFragmentOrigin, .usesFontLeading]).height
    }

    /// 鼠标指针（系统自己的箭头），尖尖在 p
    func pointer(at p: CGPoint) {
        let cursor = NSCursor.arrow, size = cursor.image.size
        cursor.image.draw(in: CGRect(x: p.x - cursor.hotSpot.x, y: p.y - cursor.hotSpot.y, width: size.width, height: size.height),
                          from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
    }

    func symbol(_ name: String, center p: CGPoint, size: CGFloat, weight: NSFont.Weight = .medium, _ color: NSColor) {
        let config = NSImage.SymbolConfiguration(pointSize: size, weight: weight).applying(.init(paletteColors: [color]))
        guard let i = NSImage(systemSymbolName: name, accessibilityDescription: nil)?.withSymbolConfiguration(config) else { return }
        i.draw(in: CGRect(x: p.x - i.size.width/2, y: p.y - i.size.height/2, width: i.size.width, height: i.size.height), from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
    }
}

/// 给网页用的图：AVIF（同样清楚，比 PNG 小十几倍）、SVG 路径
enum ShowcaseWeb {
    static func avif(_ image: CGImage, quality: Double) -> Data {
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(data, "public.avif" as CFString, 1, nil) else { return Data() }
        CGImageDestinationAddImage(destination, image, [kCGImageDestinationLossyCompressionQuality: quality] as CFDictionary)
        CGImageDestinationFinalize(destination)
        return data as Data
    }

    static func link(_ image: CGImage, quality: Double) -> String { "data:image/avif;base64," + avif(image, quality: quality).base64EncodedString() }

    /// 一位小数就够细；去掉没用的 .0
    static func number(_ v: Double, _ digits: Int = 1) -> String {
        let s = String(format: "%.\(digits)f", v)
        guard digits > 0 else { return s }
        let short = s.replacingOccurrences(of: "\\.?0+$", with: "", options: .regularExpression)
        return short == "-0" ? "0" : short
    }

    static func path(_ path: CGPath) -> String {
        var d = ""
        func p(_ q: CGPoint) -> String { number(q.x, 2) + " " + number(q.y, 2) }
        path.applyWithBlock { e in
            let q = e.pointee.points
            switch e.pointee.type {
            case .moveToPoint: d += "M" + p(q[0])
            case .addLineToPoint: d += "L" + p(q[0])
            case .addQuadCurveToPoint: d += "Q" + p(q[0]) + " " + p(q[1])
            case .addCurveToPoint: d += "C" + p(q[0]) + " " + p(q[1]) + " " + p(q[2])
            case .closeSubpath: d += "Z"
            @unknown default: break
            }
        }
        return d
    }
}

/// SVG 里的一条动画：什么时刻是什么样，再怎么过去
struct ShowcaseTrack {
    static let sine = "cubic-bezier(.37,0,.63,1)"

    let name: String, period: Double
    private var stops: [(t: Double, css: String, ease: String)] = []

    init(_ name: String, _ period: Double) { self.name = name; self.period = period }
    mutating func at(_ t: Double, _ css: String, _ ease: String = "") { stops.append((t, css, ease)) }

    var css: String {
        "@keyframes \(name){" + stops.map { "\(ShowcaseWeb.number($0.t / period * 100, 3))%{\($0.css)\($0.ease.isEmpty ? "" : ";animation-timing-function:\($0.ease)")}" }.joined() + "}"
            + ".\(name){animation:\(name) \(ShowcaseWeb.number(period, 2))s linear infinite}\n"
    }

    static func move(_ x: CGFloat, _ y: CGFloat, scale s: CGFloat = 1) -> String {
        "transform:translate(\(ShowcaseWeb.number(x, 2))px,\(ShowcaseWeb.number(y, 2))px)" + (s == 1 ? "" : " scale(\(ShowcaseWeb.number(s, 4)))")
    }
    static func opacity(_ v: Double) -> String { "opacity:\(ShowcaseWeb.number(v, 3))" }
}

/// 固定的随机数：每次画出来都一样
struct ShowcaseRandom: RandomNumberGenerator {
    var state: UInt64
    init(_ seed: UInt64) { state = seed &* 0x9E3779B97F4A7C15 | 1 }
    mutating func next() -> UInt64 { state ^= state << 13; state ^= state >> 7; state ^= state << 17; return state }
    mutating func unit() -> CGFloat { CGFloat.random(in: 0..<1, using: &self) }
    mutating func bell() -> CGFloat { (unit() + unit() + unit() - 1.5) / 1.5 }
}
#endif
