#if DEBUG
import AppKit

/// README 图里的内容：都是自己画的，没有真的截图、没有别人的图片
enum ShowcaseArt {
    static func hex(_ v: UInt32, _ a: CGFloat = 1) -> NSColor {
        NSColor(srgbRed: CGFloat((v >> 16) & 0xFF)/255, green: CGFloat((v >> 8) & 0xFF)/255, blue: CGFloat(v & 0xFF)/255, alpha: a)
    }

    static let ink = hex(0x2E2523), soft = hex(0x8F7F79), coral = hex(0xE8683F), line = hex(0x2E2523, 0.09)

    static func system(_ size: CGFloat, _ weight: NSFont.Weight = .regular) -> NSFont { .systemFont(ofSize: size, weight: weight) }
    static func rounded(_ size: CGFloat, _ weight: NSFont.Weight = .semibold) -> NSFont {
        let f = NSFont.systemFont(ofSize: size, weight: weight)
        return f.fontDescriptor.withDesign(.rounded).flatMap { NSFont(descriptor: $0, size: size) } ?? f
    }
    static func song(_ size: CGFloat, bold: Bool = false) -> NSFont { NSFont(name: bold ? "STSongti-SC-Bold" : "STSongti-SC-Regular", size: size) ?? system(size) }
    static func book(_ size: CGFloat, italic: Bool = false) -> NSFont { NSFont(name: italic ? "Baskerville-Italic" : "Baskerville", size: size) ?? system(size) }

    // MARK: - 窗口

    static func window(_ c: ShowcaseSketch, _ r: CGRect, radius: CGFloat = 18, background: NSColor = .white, lights: CGPoint? = CGPoint(x: 20, y: 20), edge: Bool = true, _ content: (CGRect) -> Void = { _ in }) {
        let path = c.round(r, radius)
        c.shadow(path, hex(0x1E0F28, 0.34), blur: 46, y: 22)
        c.shadow(path, hex(0x1E0F28, 0.18), blur: 8, y: 3)
        c.fill(path, background)
        c.clipped(path) { content(r) }
        if edge {
            c.stroke(c.round(r.insetBy(dx: 0.25, dy: 0.25), radius), hex(0x000000, 0.13), 0.5)
            c.stroke(c.round(r.insetBy(dx: 0.9, dy: 0.9), radius - 0.9), hex(0xFFFFFF, 0.42), 0.8)
        }
        if let lights { trafficLights(c, CGPoint(x: r.minX + lights.x, y: r.minY + lights.y)) }
    }

    static func trafficLights(_ c: ShowcaseSketch, _ p: CGPoint) {
        for (i, color) in [hex(0xFF5F57), hex(0xFEBC2E), hex(0x28C840)].enumerated() {
            let q = CGPoint(x: p.x + CGFloat(i)*20, y: p.y)
            c.dot(q, 6, color)
            c.stroke(CGPath(ellipseIn: CGRect(x: q.x - 5.75, y: q.y - 5.75, width: 11.5, height: 11.5), transform: nil), hex(0x000000, 0.12), 0.5)
        }
    }

    // MARK: - 早上：步道地图

    /// 路线（窗口里的坐标）
    static let trail: [CGPoint] = [(286, 352), (302, 306), (290, 262), (322, 224), (378, 200), (430, 172), (486, 150), (552, 121), (604, 150), (632, 196), (676, 236), (722, 262), (760, 312), (744, 366),
                                   (684, 392), (596, 386), (500, 378), (398, 384), (330, 380), (286, 352)].map { CGPoint(x: $0.0, y: $0.1) }
    static let summit = CGPoint(x: 554, y: 118)

    static func smooth(_ pts: [CGPoint]) -> CGPath {
        let p = CGMutablePath(); p.move(to: pts[0])
        for i in 0..<(pts.count - 1) {
            let a = pts[max(i - 1, 0)], b = pts[i], d = pts[i + 1], e = pts[min(i + 2, pts.count - 1)]
            p.addCurve(to: d, control1: CGPoint(x: b.x + (d.x - a.x)/6, y: b.y + (d.y - a.y)/6), control2: CGPoint(x: d.x - (e.x - b.x)/6, y: d.y - (e.y - b.y)/6))
        }
        return p
    }

    static func map(_ c: ShowcaseSketch, _ r: CGRect) {
        guard let base = ShowcaseTrailMap.image(size: r.size, scale: c.scale) else { return }
        c.image(base, in: r)
        c.context.saveGState(); c.context.translateBy(x: r.minX, y: r.minY)
        let path = smooth(trail)
        c.stroke(path, hex(0xFFFDF8, 0.95), 5)
        c.stroke(path, hex(0x7B4F3C), 2.1, dash: [0.1, 5.2])
        // 地名
        let halo = hex(0xFBF3E6, 0.92)
        func peak(_ p: CGPoint, _ name: String, _ height: String) {
            let t = CGMutablePath(); t.move(to: CGPoint(x: p.x, y: p.y - 4.4)); t.addLine(to: CGPoint(x: p.x + 4.6, y: p.y + 3.4)); t.addLine(to: CGPoint(x: p.x - 4.6, y: p.y + 3.4)); t.closeSubpath()
            c.stroke(t, halo, 2.4); c.fill(t, hex(0x6E4536))
            c.text(name, CGPoint(x: p.x, y: p.y - 22), system(12.5, .semibold), hex(0x5A372B), align: .center, halo: halo)
            c.text(height, CGPoint(x: p.x, y: p.y + 5.5), system(9.5, .medium), hex(0x8A6250), align: .center, halo: halo)
        }
        peak(summit, "望日台", "1,286")
        peak(CGPoint(x: 735, y: 56), "青岚", "874")
        peak(CGPoint(x: 312, y: 160), "石门", "812")
        c.text("云湖", CGPoint(x: 612, y: 314), system(15, .medium), hex(0x4F8486), align: .center, kern: 9)
        c.text("松径", CGPoint(x: 414, y: 194), system(10.5, .medium), hex(0x7E6552), halo: halo)
        c.text("鹿鸣谷", CGPoint(x: 700, y: 214), system(10.5, .medium), hex(0x7E6552), align: .center, halo: halo)
        c.text("溪口", CGPoint(x: 304, y: 344), system(10.5, .medium), hex(0x7E6552), halo: halo)
        // 比例尺
        c.stroke({ let p = CGMutablePath(); p.move(to: CGPoint(x: 700, y: 408)); p.addLine(to: CGPoint(x: 700, y: 412)); p.addLine(to: CGPoint(x: 760, y: 412)); p.addLine(to: CGPoint(x: 760, y: 408)); return p }(), hex(0x6E5546, 0.75), 1)
        c.text("500 米", CGPoint(x: 730, y: 396), system(9, .medium), hex(0x6E5546, 0.85), align: .center)
        c.context.restoreGState()
        sidebar(c, CGRect(x: r.minX + 9, y: r.minY + 9, width: 224, height: r.height - 18), under: base, at: r)
    }

    private static func blurred(_ image: CGImage, _ radius: CGFloat) -> CGImage {
        let input = CIImage(cgImage: image)
        let out = input.clampedToExtent().applyingFilter("CIGaussianBlur", parameters: ["inputRadius": radius]).cropped(to: input.extent)
        return CIContext(options: [.workingColorSpace: CGColorSpace(name: CGColorSpace.sRGB)!]).createCGImage(out, from: input.extent) ?? image
    }

    private static func sidebar(_ c: ShowcaseSketch, _ s: CGRect, under base: CGImage, at map: CGRect) {
        let path = c.round(s, 12)
        c.shadow(path, hex(0x3A2418, 0.22), blur: 18, y: 5)
        c.clipped(path) {
            c.image(blurred(base, 26), in: map)
            c.fill(s, hex(0xFFFCF7, 0.80))
        }
        c.stroke(c.round(s.insetBy(dx: 0.4, dy: 0.4), 11.6), hex(0xFFFFFF, 0.9), 0.8)
        trafficLights(c, CGPoint(x: s.minX + 20, y: s.minY + 20))
        let x = s.minX + 18, w = s.width - 36
        c.text("望日台环线", CGPoint(x: x, y: s.minY + 46), system(20, .bold), ink)
        c.text("云湖 · 下午出发", CGPoint(x: x, y: s.minY + 74), system(11.5), soft)

        // 海拔图
        let g = CGRect(x: x, y: s.minY + 124, width: w, height: 52)
        let heights: [CGFloat] = [0.06, 0.10, 0.22, 0.30, 0.28, 0.44, 0.58, 0.72, 0.90, 1.0, 0.86, 0.62, 0.46, 0.34, 0.20, 0.12, 0.09, 0.10, 0.07, 0.06]
        let points = heights.enumerated().map { CGPoint(x: g.minX + g.width*CGFloat($0.offset)/CGFloat(heights.count - 1), y: g.maxY - g.height*$0.element) }
        let curve = smooth(points), area = CGMutablePath()
        area.addPath(curve); area.addLine(to: CGPoint(x: g.maxX, y: g.maxY + 8)); area.addLine(to: CGPoint(x: g.minX, y: g.maxY + 8)); area.closeSubpath()
        c.gradient(area, [hex(0xF08A5D, 0.42), hex(0xF08A5D, 0.02)], from: CGPoint(x: 0, y: g.minY), to: CGPoint(x: 0, y: g.maxY + 8))
        c.stroke(curve, coral, 2)
        let top = points[9]
        c.dot(top, 5.2, .white); c.dot(top, 3.4, coral)
        c.text("1,286 米", CGPoint(x: top.x, y: top.y - 21), system(10, .semibold), ink, align: .center)

        // 全程、用时、爬升
        for (i, (value, unit, label)) in [("9.4", "公里", "全程"), ("2:50", "", "用时"), ("612", "米", "爬升")].enumerated() {
            let px = x + CGFloat(i)*(w/3) + (i == 0 ? 0 : 6)
            let vw = c.text(value, CGPoint(x: px, y: s.minY + 196), rounded(17), ink)
            c.text(unit, CGPoint(x: px + vw + 2, y: s.minY + 203), system(9.5, .medium), soft)
            c.text(label, CGPoint(x: px, y: s.minY + 218), system(10.5), soft)
        }
        c.fill(CGRect(x: x, y: s.minY + 246, width: w, height: 0.8), line)

        // 一路上的地方
        let stops = [("溪口", "15:00", "figure.walk"), ("松径", "16:10", "tree.fill"), ("望日台", "17:50", "mountain.2.fill"), ("云湖", "19:20", "water.waves")]
        for (i, (name, time, icon)) in stops.enumerated() {
            let y = s.minY + 272 + CGFloat(i)*36
            if i < stops.count - 1 { c.fill(CGRect(x: x + 10.4, y: y + 13, width: 1.2, height: 10), hex(0xE8683F, 0.32), radius: 0.6) }
            c.dot(CGPoint(x: x + 11, y: y), 11, hex(0xF6D9C6))
            c.symbol(icon, center: CGPoint(x: x + 11, y: y), size: 9.5, weight: .semibold, hex(0xB9512E))
            c.text(name, CGPoint(x: x + 32, y: y - 8.5), system(13, .medium), ink)
            c.text(time, CGPoint(x: x + w, y: y - 7.5), rounded(11.5, .medium), soft, align: .right)
        }
    }

    // MARK: - 桃花源记

    /// 一棵桃树：矮矮的树干，几根枝，一大蓬花。远的又小又淡
    static func peachTree(_ c: ShowcaseSketch, _ foot: CGPoint, height h: CGFloat, seed: UInt64, lean: CGFloat = 0, haze: CGFloat = 0) {
        var r = ShowcaseRandom(seed)
        let mist = hex(0xF6E2DC), bark = hex(0x54363A).blended(withFraction: haze, of: mist) ?? hex(0x54363A)
        let fork = CGPoint(x: foot.x + lean*h*0.10, y: foot.y - h*0.30), crown = CGPoint(x: foot.x + lean*h*0.24, y: foot.y - h*0.62)
        let tones: [UInt32] = [0xC9607C, 0xDC7D94, 0xEA9BAC, 0xF4B6C1, 0xFAD0D4, 0xFFE9E7]
        func petal(_ p: CGPoint, _ tone: Int, _ size: CGFloat) {
            let color = hex(tones[min(5, max(0, tone))]).blended(withFraction: haze, of: mist) ?? hex(0xFAD0D4)
            c.dot(p, max(0.4, size), color.withAlphaComponent(0.92))
        }
        // 一根越来越细的枝
        func limb(_ a: CGPoint, _ b: CGPoint, _ w0: CGFloat, _ w1: CGFloat, bend: CGFloat) {
            let n = 14, m = CGPoint(x: (a.x + b.x)/2 + bend, y: (a.y + b.y)/2)
            var left: [CGPoint] = [], right: [CGPoint] = []
            for i in 0...n {
                let s = CGFloat(i)/CGFloat(n), u = 1 - s
                let q = CGPoint(x: u*u*a.x + 2*u*s*m.x + s*s*b.x, y: u*u*a.y + 2*u*s*m.y + s*s*b.y)
                let d = CGPoint(x: 2*u*(m.x - a.x) + 2*s*(b.x - m.x), y: 2*u*(m.y - a.y) + 2*s*(b.y - m.y)), l = max(hypot(d.x, d.y), 0.001), w = max(w0 + (w1 - w0)*s, 0.35)/2
                left.append(CGPoint(x: q.x - d.y/l*w, y: q.y + d.x/l*w)); right.append(CGPoint(x: q.x + d.y/l*w, y: q.y - d.x/l*w))
            }
            let path = CGMutablePath(); path.addLines(between: left + right.reversed()); path.closeSubpath(); c.fill(path, bark)
        }
        let count = Int(min(max(h*9, 90), 1500)), rx = h*0.56, ry = h*0.33
        for _ in 0..<(count/4) {   // 后面的一层，深一点
            let a = r.unit()*6.283, q = sqrt(r.unit())
            petal(CGPoint(x: crown.x + cos(a)*q*rx*0.92, y: crown.y + sin(a)*q*ry*0.92 + h*0.02), Int(r.unit()*2.4), h*(0.012 + 0.010*r.unit()))
        }
        limb(foot, fork, h*0.070, h*0.046, bend: lean*h*0.03)
        for i in 0..<5 {
            let a = -CGFloat.pi*(0.12 + 0.76*CGFloat(i)/4) + (r.unit() - 0.5)*0.2
            limb(fork, CGPoint(x: crown.x + cos(a)*rx*0.72, y: crown.y + ry*0.25 + sin(a)*ry*0.95), h*0.034, h*0.008, bend: (r.unit() - 0.5)*h*0.10)
        }
        let puffs = 17
        for k in 0..<puffs {   // 前面一团一团的，上面亮、下面暗
            let a = r.unit()*6.283, q = sqrt(r.unit())*0.86, m = CGPoint(x: crown.x + cos(a)*q*rx, y: crown.y + sin(a)*q*ry), size = h*(0.085 + 0.050*r.unit())
            for _ in 0..<(count*3/4/puffs) {
                let d = CGPoint(x: r.bell()*size*1.5, y: r.bell()*size*1.15)
                petal(CGPoint(x: m.x + d.x, y: m.y + d.y), Int(2.9 - d.y/size*2.0 + r.bell()*1.3 + CGFloat(k)*0.03), h*(0.008 + 0.011*r.unit()))
            }
        }
    }

    /// 一只小船，船上一个戴斗笠的人
    /// 小船和船上戴斗笠的人（flip 是负数时画水里的倒影）
    static func boatShape(_ p: CGPoint, width w: CGFloat, flip: CGFloat = 1) -> CGPath {
        let m = CGMutablePath()
        func q(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: p.x + x*w, y: p.y + y*w*flip) }
        m.move(to: q(-0.5, -0.085)); m.addQuadCurve(to: q(0.5, -0.095), control: q(0.0, 0.055))
        m.addQuadCurve(to: q(-0.5, -0.085), control: q(0.0, 0.205))
        // 人：身子、斗笠
        m.move(to: q(-0.165, 0.0)); m.addQuadCurve(to: q(-0.06, -0.205), control: q(-0.155, -0.16)); m.addQuadCurve(to: q(0.035, 0.0), control: q(0.02, -0.15)); m.closeSubpath()
        m.move(to: q(-0.185, -0.19)); m.addQuadCurve(to: q(-0.062, -0.315), control: q(-0.10, -0.245)); m.addQuadCurve(to: q(0.066, -0.19), control: q(-0.02, -0.245)); m.closeSubpath()
        return m
    }

    static func boat(_ c: ShowcaseSketch, _ p: CGPoint, width w: CGFloat, _ color: NSColor, lamp: Bool = false, mirror: NSColor? = nil) {
        if let mirror { c.fill(boatShape(p, width: w, flip: -0.72), mirror) }
        c.fill(boatShape(p, width: w), color)
        let pole = CGMutablePath(); pole.move(to: CGPoint(x: p.x + 0.0*w, y: p.y - 0.13*w)); pole.addLine(to: CGPoint(x: p.x + 0.40*w, y: p.y - 0.44*w))
        c.stroke(pole, color, max(w*0.016, 0.6))
        if lamp {
            let l = CGPoint(x: p.x + 0.34*w, y: p.y - 0.20*w)
            c.glow(l, w*0.95, hex(0xFFC27A, 0.55)); c.glow(CGPoint(x: l.x, y: p.y + 0.14*w), w*0.5, hex(0xFFB266, 0.35)); c.dot(l, w*0.042, hex(0xFFF1CF))
        }
    }

    /// 缘溪行，忽逢桃花林，夹岸数百步，落英缤纷
    static func peachRiver(_ c: ShowcaseSketch, _ r: CGRect) {
        var light = ShowcaseLandscape.dawn
        (light.top, light.mid, light.low, light.far, light.near, light.haze) = (0xE9DDE6, 0xF8E3DC, 0xFFF0DF, 0xDDB9BF, 0x8F6F7C, 0xFBEADF)
        (light.sun, light.disc, light.sunAt, light.glow) = (0xFFD9B0, 0xFFF9EC, CGPoint(x: 0.52, y: 0.30), 0.42)
        (light.horizon, light.zoom, light.shift, light.lift, light.first) = (0.60, 0.80, 0.9, 0.86, 0)
        let px = CGSize(width: r.width*c.scale, height: r.height*c.scale)
        guard let base = ShowcaseLandscape.image(light, size: px, stage: CGRect(origin: .zero, size: px)) else { return }
        c.context.saveGState(); c.context.clip(to: r); c.image(base, in: r); c.context.translateBy(x: r.minX, y: r.minY)
        let w = r.width, h = r.height, far = h*0.60
        // 两岸
        for side in [-1.0, 1.0] as [CGFloat] {
            let bank = CGMutablePath(), x0 = w/2 + side*w*0.045, out = side < 0 ? -20 : w + 20
            bank.move(to: CGPoint(x: x0, y: far)); bank.addCurve(to: CGPoint(x: w/2 + side*w*0.36, y: h + 10), control1: CGPoint(x: w/2 + side*w*0.10, y: far + h*0.06), control2: CGPoint(x: w/2 + side*w*0.17, y: h*0.80))
            bank.addLine(to: CGPoint(x: out, y: h + 10)); bank.addLine(to: CGPoint(x: out, y: far - h*0.012)); bank.closeSubpath()
            c.gradient(bank, [hex(0xDCD8BD), hex(0xAFBB8E), hex(0x8FA277)], from: CGPoint(x: 0, y: far), to: CGPoint(x: 0, y: h))
        }
        var rand = ShowcaseRandom(77)
        // 地上的花瓣
        for _ in 0..<520 {
            let t = pow(rand.unit(), 0.7), y = far + (h - far)*t, side: CGFloat = rand.unit() < 0.5 ? -1 : 1
            let x = w/2 + side*(w*(0.06 + 0.30*t) + rand.unit()*w*0.4*t)
            c.context.setFillColor(hex(rand.unit() < 0.5 ? 0xF7C6CC : 0xFBE1E0, 0.75).cgColor); c.context.fillEllipse(in: CGRect(x: x, y: y, width: 0.8 + 2.4*t, height: 0.5 + 1.1*t))
        }
        // 树：从远到近，两岸错开
        for i in 0..<9 {
            let t = CGFloat(i)/8, depth = pow(t, 1.8)
            for side in [-1.0, 1.0] as [CGFloat] {
                let d = min(1, depth*(side < 0 ? 1.0 : 0.90)), y = far + (h - far)*0.80*d + 2
                let x = w/2 + side*(w*(0.080 + 0.385*d) + (rand.unit() - 0.4)*w*0.035)
                peachTree(c, CGPoint(x: x, y: y), height: h*(0.115 + 0.62*d), seed: UInt64(i*13 + (side < 0 ? 1 : 6)), lean: -side*0.35, haze: 0.62*(1 - t))
            }
        }
        boat(c, CGPoint(x: w*0.505, y: h*0.815), width: w*0.088, hex(0x5A3D48), mirror: hex(0x5A3D48, 0.26))
        // 落英缤纷
        for _ in 0..<130 {
            let t = rand.unit(), p = CGPoint(x: rand.unit()*w, y: h*(0.16 + 0.80*rand.unit()))
            c.context.saveGState(); c.context.translateBy(x: p.x, y: p.y); c.context.rotate(by: rand.unit()*6.28)
            c.context.setFillColor(hex([0xF5AEBB, 0xFBD3D6, 0xFFF1EF][Int(rand.unit()*3)], 0.9).cgColor); c.context.fillEllipse(in: CGRect(x: 0, y: 0, width: 1.4 + 2.6*t, height: 0.9 + 1.5*t)); c.context.restoreGState()
        }
        c.context.restoreGState()
    }

    /// 山有小口，仿佛若有光
    static func cave(_ c: ShowcaseSketch, _ r: CGRect) {
        guard let base = ShowcaseCave.image(size: CGSize(width: r.width*c.scale, height: r.height*c.scale)) else { return }
        c.context.saveGState(); c.context.addPath(c.round(r, 10)); c.context.clip(); c.image(base, in: r); c.context.translateBy(x: r.minX, y: r.minY)
        let w = r.width, h = r.height
        boat(c, CGPoint(x: w*0.415, y: h*0.850), width: w*0.088, hex(0x2B1B30), mirror: hex(0x2B1B30, 0.36))
        peachTree(c, CGPoint(x: w*0.055, y: h*1.02), height: h*0.92, seed: 21, lean: 0.5)
        peachTree(c, CGPoint(x: w*0.965, y: h*1.05), height: h*0.78, seed: 9, lean: -0.5)
        var rand = ShowcaseRandom(5)
        for _ in 0..<80 {
            let p = CGPoint(x: rand.unit()*w, y: h*(0.2 + 0.78*rand.unit())), t = rand.unit()
            c.context.setFillColor(hex([0xF5AEBB, 0xFBD3D6, 0xFFE9D8][Int(rand.unit()*3)], 0.85).cgColor); c.context.fillEllipse(in: CGRect(x: p.x, y: p.y, width: 1.3 + 2.2*t, height: 0.9 + 1.2*t))
        }
        c.context.restoreGState()
    }

    /// 土地平旷，屋舍俨然，有良田美池桑竹之属
    static func village(_ c: ShowcaseSketch, _ r: CGRect) {
        var light = ShowcaseLandscape.morning
        (light.top, light.mid, light.low, light.far, light.near, light.haze) = (0xDCE5DC, 0xF1EEDC, 0xFFF4DC, 0xC3CFBC, 0x7F9A80, 0xF8F0DC)
        (light.sunAt, light.glow, light.sun) = (CGPoint(x: 0.30, y: 0.16), 0.5, 0xFFE6B8)
        (light.horizon, light.zoom, light.shift, light.lift, light.first) = (0.56, 0.75, 4.3, 0.80, 0)
        let px = CGSize(width: r.width*c.scale, height: r.height*c.scale)
        guard let base = ShowcaseLandscape.image(light, size: px, stage: CGRect(origin: .zero, size: px)) else { return }
        c.context.saveGState(); c.context.addPath(c.round(r, 10)); c.context.clip(); c.image(base, in: r); c.context.translateBy(x: r.minX, y: r.minY)
        let w = r.width, h = r.height, far = h*0.555
        // 田：一块一块，近大远小
        let greens: [UInt32] = [0xDDDDB2, 0xC6D2A0, 0xE8DFAE, 0xB7C892, 0xD6D89F, 0xA9BE88, 0xE3D9A2, 0x9DB57F]
        for i in 0..<8 {
            let a = far + (h - far)*pow(CGFloat(i)/8, 1.5), b = far + (h - far)*pow(CGFloat(i + 1)/8, 1.5) + 1
            let band = CGMutablePath(), lift = (b - a)*0.45
            band.move(to: CGPoint(x: -5, y: a + (i % 2 == 0 ? lift : 0))); band.addCurve(to: CGPoint(x: w + 5, y: a + (i % 2 == 0 ? 0 : lift)), control1: CGPoint(x: w*0.35, y: a - lift), control2: CGPoint(x: w*0.65, y: a + lift*1.6))
            band.addLine(to: CGPoint(x: w + 5, y: h + 5)); band.addLine(to: CGPoint(x: -5, y: h + 5)); band.closeSubpath()
            c.fill(band, hex(greens[i]))
            c.clipped(band) {
                for k in 0..<26 {   // 田垄
                    let x = CGFloat(k)/25, line = CGMutablePath(); line.move(to: CGPoint(x: w*(0.5 + (x - 0.5)*1.1), y: a - 4)); line.addLine(to: CGPoint(x: w*(0.5 + (x - 0.5)*(i % 2 == 0 ? 2.4 : 1.7)), y: b + 6))
                    c.stroke(line, hex(0x6E8A58, 0.13), 0.5 + CGFloat(i)*0.12)
                }
            }
        }
        // 房子：白墙黑瓦
        func house(_ x: CGFloat, _ y: CGFloat, _ s: CGFloat) {
            c.fill(CGRect(x: x - s*0.5, y: y - s*0.46, width: s, height: s*0.46), hex(0xFBF5EA)); c.fill(CGRect(x: x - s*0.09, y: y - s*0.27, width: s*0.18, height: s*0.27), hex(0x8A6A58))
            let roof = CGMutablePath(); roof.move(to: CGPoint(x: x - s*0.66, y: y - s*0.42)); roof.addQuadCurve(to: CGPoint(x: x - s*0.40, y: y - s*0.80), control: CGPoint(x: x - s*0.45, y: y - s*0.54))
            roof.addLine(to: CGPoint(x: x + s*0.40, y: y - s*0.80)); roof.addQuadCurve(to: CGPoint(x: x + s*0.66, y: y - s*0.42), control: CGPoint(x: x + s*0.45, y: y - s*0.54)); roof.closeSubpath()
            c.fill(roof, hex(0x5E5560))
        }
        for (x, y, s) in [(0.34, 0.620, 0.040), (0.385, 0.634, 0.046), (0.445, 0.626, 0.038), (0.60, 0.640, 0.050), (0.665, 0.632, 0.044), (0.50, 0.680, 0.062), (0.575, 0.700, 0.066)] as [(CGFloat, CGFloat, CGFloat)] { house(w*x, h*y, w*s) }
        for (x, y, s, seed) in [(0.29, 0.640, 0.15, 3), (0.72, 0.655, 0.17, 5), (0.43, 0.700, 0.17, 8), (0.80, 0.740, 0.26, 12), (0.18, 0.780, 0.30, 15), (0.955, 1.02, 0.62, 18), (0.035, 1.06, 0.70, 24)] as [(CGFloat, CGFloat, CGFloat, UInt64)] {
            peachTree(c, CGPoint(x: w*x, y: h*y), height: h*s, seed: seed, lean: x < 0.5 ? 0.3 : -0.3, haze: max(0, 0.30 - s*0.6))
        }
        c.context.restoreGState()
    }

    /// 整篇文章（宽 600，很长）
    static let articleSize = CGSize(width: 600, height: 2100)
    static func article(_ c: ShowcaseSketch) {
        c.fill(CGRect(origin: .zero, size: articleSize), hex(0xFFFCF7))
        peachRiver(c, CGRect(x: 0, y: 0, width: 600, height: 330))
        c.text("桃花源记", CGPoint(x: 300, y: 372), song(40, bold: true), hex(0x35272A), align: .center, kern: 6)
        c.text("陶渊明", CGPoint(x: 300, y: 432), song(15), hex(0x9A8580), align: .center, kern: 5)
        let body = song(20), color = hex(0x3D2F30)
        var y: CGFloat = 494
        func p(_ s: String) { y += c.paragraph(s, in: CGRect(x: 62, y: y, width: 476, height: 900), body, color, line: 40, indent: 42, kern: 0.8) + 14 }
        func picture(_ height: CGFloat, _ draw: (ShowcaseSketch, CGRect) -> Void) { y += 20; draw(c, CGRect(x: 62, y: y, width: 476, height: height)); y += height + 32 }
        p("晋太元中，武陵人捕鱼为业。缘溪行，忘路之远近。忽逢桃花林，夹岸数百步，中无杂树，芳草鲜美，落英缤纷。渔人甚异之，复前行，欲穷其林。")
        picture(268, cave)
        p("林尽水源，便得一山，山有小口，仿佛若有光。便舍船，从口入。初极狭，才通人。复行数十步，豁然开朗。")
        p("土地平旷，屋舍俨然，有良田、美池、桑竹之属。阡陌交通，鸡犬相闻。其中往来种作，男女衣着，悉如外人。黄发垂髫，并怡然自乐。")
        picture(268, village)
        p("见渔人，乃大惊，问所从来。具答之。便要还家，设酒杀鸡作食。村中闻有此人，咸来问讯。自云先世避秦时乱，率妻子邑人来此绝境，不复出焉，遂与外人间隔。")
        p("问今是何世，乃不知有汉，无论魏晋。")
    }

    // MARK: - 夜里：书页

    /// 狄金森的诗（1891 年出版，公版）。夜里问一句「真的会有早晨吗」，正好接回第一张图的清晨
    static let poem = [["Will there really be a morning?", "Is there such a thing as day?", "Could I see it from the mountains", "If I were as tall as they?"],
                       ["Has it feet like water-lilies?", "Has it feathers like a bird?", "Is it brought from famous countries", "Of which I have never heard?"],
                       ["Oh, some scholar! Oh, some sailor!", "Oh, some wise man from the skies!", "Please to tell a little pilgrim", "Where the place called morning lies!"]]
    /// 第一节诗在书页里的位置：翻译的就是这一块
    static let firstVerse = CGRect(x: 124, y: 154, width: 300, height: 124)

    static func page(_ c: ShowcaseSketch, _ r: CGRect) {
        c.gradient(CGPath(rect: r, transform: nil), [hex(0xFBF3E4), hex(0xF5EAD6)], from: r.origin, to: CGPoint(x: r.maxX, y: r.maxY))
        let ink = hex(0x3B2E28), faint = hex(0x9C8874)
        c.text("EMILY DICKINSON", CGPoint(x: r.midX, y: r.minY + 42), book(11.5), faint, align: .center, kern: 3.6)
        c.text("Out of the Morning", CGPoint(x: r.midX, y: r.minY + 76), book(30, italic: true), ink, align: .center)
        let ornament = CGMutablePath(); ornament.move(to: CGPoint(x: r.midX - 26, y: r.minY + 131)); ornament.addLine(to: CGPoint(x: r.midX + 26, y: r.minY + 131))
        c.stroke(ornament, hex(0xB9A48C), 0.8); c.dot(CGPoint(x: r.midX, y: r.minY + 131), 2.2, hex(0xB9A48C))
        for (i, verse) in poem.enumerated() {
            for (n, line) in verse.enumerated() {
                c.text(line, CGPoint(x: r.minX + 139, y: r.minY + 162 + CGFloat(i)*126 + CGFloat(n)*27), book(18), ink)
            }
        }
    }

    // MARK: - 挂在绳上的小图

    /// 今天的颜色：正好是五张图的时间
    static func palette(_ c: ShowcaseSketch) {
        let r = CGRect(origin: .zero, size: c.size), tones: [(UInt32, String, UInt32)] = [(0xF1CFC6, "晨雾", 0x8A5A58), (0xB9CBBE, "远山", 0x3F5D52), (0xF2CF9F, "午后", 0x80583A), (0xE9785E, "落日", 0xFFF1E6), (0x3B3058, "夜色", 0xE9E0FA)]
        for (i, t) in tones.enumerated() {
            let w = r.width/5, b = CGRect(x: CGFloat(i)*w, y: 0, width: w + 1, height: r.height)
            c.fill(b, hex(t.0)); c.text(t.1, CGPoint(x: b.midX, y: r.height - 40), system(17, .semibold), hex(t.2), align: .center)
        }
    }

    /// 日落的时间：和傍晚那张图对得上
    static func sunCard(_ c: ShowcaseSketch) {
        let r = CGRect(origin: .zero, size: c.size)
        c.gradient(CGPath(rect: r, transform: nil), [hex(0xF7C49A), hex(0xEE8A6C), hex(0xB9566F)], from: .zero, to: CGPoint(x: 0, y: r.height))
        let m = CGPoint(x: r.midX, y: r.height*0.60), R = r.width*0.36
        let arc = CGMutablePath(); arc.addArc(center: m, radius: R, startAngle: .pi, endAngle: 0, clockwise: false)
        c.stroke(arc, hex(0xFFFFFF, 0.55), 3, dash: [0.1, 9])
        c.fill(CGRect(x: 26, y: m.y, width: r.width - 52, height: 1.6), hex(0xFFFFFF, 0.55), radius: 0.8)
        let s = CGPoint(x: m.x + R*cos(-0.42), y: m.y + R*sin(-0.42)); c.glow(s, 70, hex(0xFFF3C9, 0.8)); c.dot(s, 15, hex(0xFFF6DA))
        c.text("日落", CGPoint(x: r.midX, y: m.y + 26), system(22, .medium), hex(0xFFFFFF, 0.86), align: .center)
        c.text("18:24", CGPoint(x: r.midX, y: m.y + 52), rounded(56, .semibold), .white, align: .center)
    }

    /// 出门带什么
    static func checklist(_ c: ShowcaseSketch) {
        let r = CGRect(origin: .zero, size: c.size)
        c.fill(r, hex(0xFFF9EE))
        c.text("出门带上", CGPoint(x: 34, y: 30), system(30, .bold), ink)
        for (i, (item, done)) in [("水壶", true), ("外套", true), ("相机", true), ("一本书", false)].enumerated() {
            let y = 104 + CGFloat(i)*54, box = CGRect(x: 36, y: y, width: 27, height: 27)
            if done {
                c.fill(c.round(box, 8), hex(0xEE7B52))
                let k = CGMutablePath(); k.move(to: CGPoint(x: 43, y: y + 14)); k.addLine(to: CGPoint(x: 48, y: y + 19)); k.addLine(to: CGPoint(x: 57, y: y + 8.5)); c.stroke(k, .white, 3)
            } else { c.stroke(c.round(box.insetBy(dx: 1, dy: 1), 7), hex(0xD9C6B8), 2.2) }
            c.text(item, CGPoint(x: 78, y: y - 4), system(24, .medium), done ? hex(0xB7A79E) : ink)
        }
    }

    // MARK: - 上午：聊天

    static func chat(_ c: ShowcaseSketch, _ r: CGRect) {
        // 顶上：头像和名字
        let a = CGPoint(x: r.midX, y: r.minY + 34)
        if let face = ShowcaseLandscape.image(ShowcaseLandscape.sunset, size: CGSize(width: 88, height: 88), stage: CGRect(x: -86, y: -16, width: 200, height: 128)) {
            c.image(face, in: CGRect(x: a.x - 18, y: a.y - 18, width: 36, height: 36), radius: 18)
        }
        c.text("阿树", CGPoint(x: a.x, y: a.y + 23), system(12, .medium), ink, align: .center)
        func bubble(_ s: String, y: CGFloat, mine: Bool) {
            let f = system(14.5), w = NSAttributedString(string: s, attributes: [.font: f]).size().width + 28
            let b = CGRect(x: mine ? r.maxX - 24 - w : r.minX + 24, y: y, width: w, height: 35)
            if mine { c.gradient(c.round(b, 17.5), [hex(0xF29A6E), hex(0xEC7A50)], from: CGPoint(x: 0, y: b.minY), to: CGPoint(x: 0, y: b.maxY)) } else { c.fill(b, hex(0xF1ECE7), radius: 17.5) }
            c.text(s, CGPoint(x: b.minX + 14, y: b.minY + 8), f, mine ? .white : ink)
        }
        bubble("今天走哪条路？", y: r.minY + 92, mine: false)
        bubble("傍晚想看日落", y: r.minY + 132, mine: false)
        bubble("早上就圈好了", y: r.minY + 184, mine: true)
        // 输入框：图正要放进来
        let field = CGRect(x: r.minX + 24, y: r.maxY - 54, width: r.width - 48, height: 34)
        c.stroke(c.round(field.insetBy(dx: -2.5, dy: -2.5), 19.5), hex(0xEE7B52, 0.30), 4)
        c.fill(field, hex(0xFFFFFF), radius: 17); c.stroke(c.round(field, 17), hex(0xEE7B52, 0.9), 1.4)
    }

    // MARK: - 五个场景：同一台 Mac 的一天

    enum Scene: CaseIterable {
        case map, line, article, sundown, book

        var time: String { switch self { case .map: "8:06"; case .line: "10:24"; case .article: "13:30"; case .sundown: "18:20"; case .book: "22:10" } }
        var app: String { switch self { case .map: "地图"; case .line: "信息"; case .article: "阅读"; case .sundown: "影像"; case .book: "图书" } }
        var light: ShowcaseLandscape.Light {
            switch self { case .map: ShowcaseLandscape.dawn; case .line: ShowcaseLandscape.morning; case .article: ShowcaseLandscape.afternoon; case .sundown: ShowcaseLandscape.sunset; case .book: ShowcaseLandscape.night }
        }
        /// 主窗口（舞台里的坐标，左上角为原点）
        var window: CGRect {
            switch self {
            case .map: CGRect(x: 170, y: 58, width: 780, height: 430)
            case .line: CGRect(x: 300, y: 252, width: 520, height: 392)
            case .article: CGRect(x: 172, y: 70, width: 600, height: 498)
            case .sundown: CGRect(x: 200, y: 70, width: 720, height: 450)
            case .book: CGRect(x: 72, y: 74, width: 540, height: 566)
            }
        }
        /// 湖上那只小船：一天里慢慢从左岸划到右岸，夜里停下来点着灯
        var boat: (at: CGPoint, width: CGFloat) {
            switch self {
            case .map: (CGPoint(x: 78, y: 612), 40)
            case .line: (CGPoint(x: 206, y: 628), 42)
            case .article: (CGPoint(x: 872, y: 636), 42)
            case .sundown: (CGPoint(x: 1024, y: 604), 40)
            case .book: (CGPoint(x: 1010, y: 640), 44)
            }
        }
    }

    /// 图里露出来的那一块屏幕
    static let stage = CGSize(width: 1120, height: 700)
    static func stage(in screen: CGSize) -> CGRect {
        CGRect(x: ((screen.width - stage.width)/2).rounded(), y: ((screen.height - stage.height)/2).rounded(), width: stage.width, height: stage.height)
    }

    /// 文章窗口：标题栏下面是正文，已经往下滚了这么多
    static let articleBar: CGFloat = 38, articleScroll: CGFloat = 1320

    /// 一整块屏幕：壁纸、菜单栏、窗口
    static func desktop(_ scene: Scene, screen: CGSize, scale: CGFloat) -> CGImage {
        let stage = stage(in: screen)
        return ShowcaseSketch.image(screen, scale: scale) { c in
            let pixels = CGSize(width: screen.width*scale, height: screen.height*scale)
            if let wallpaper = ShowcaseLandscape.image(scene.light, size: pixels, stage: stage.applying(.init(scaleX: scale, y: scale))) { c.image(wallpaper, in: CGRect(origin: .zero, size: screen)) }
            c.context.saveGState(); c.context.translateBy(x: stage.minX, y: stage.minY)
            let near = hex(scene.light.near).blended(withFraction: 0.35, of: .black) ?? .black
            boat(c, scene.boat.at, width: scene.boat.width, near, lamp: scene == .book, mirror: near.withAlphaComponent(0.26))
            menuBar(c, scene)
            switch scene {
            case .map: window(c, scene.window, radius: 20, lights: nil) { map(c, $0) }
            case .line: window(c, scene.window) { chat(c, $0) }
            case .article:
                let page = ShowcaseSketch.image(articleSize, scale: scale) { article($0) }
                window(c, scene.window, radius: 14, background: hex(0xFFFCF7)) { r in
                    c.image(page, in: CGRect(x: r.minX, y: r.minY + articleBar - articleScroll, width: articleSize.width, height: articleSize.height))
                    c.fill(CGRect(x: r.minX, y: r.minY, width: r.width, height: articleBar), hex(0xFFDFCB))
                    c.text("桃花源记", CGPoint(x: r.midX, y: r.minY + 10), system(13, .semibold), hex(0x5A4642), align: .center)
                }
            case .sundown: window(c, scene.window, radius: 10, lights: nil, edge: false) { sundown(c, $0) }
            case .book: window(c, scene.window, background: hex(0xFBF3E4)) { page(c, $0) }
            }
            c.context.restoreGState()
        }
    }

    /// 傍晚的日落（见 ShowcaseSunset：动起来的那张从这一刻开始）
    static func sundown(_ c: ShowcaseSketch, _ r: CGRect) {
        let pixels = CGSize(width: r.width*c.scale, height: r.height*c.scale)
        if let image = ShowcaseLandscape.image(ShowcaseLandscape.sundown(0), size: pixels, stage: CGRect(origin: .zero, size: pixels)) { c.image(image, in: r) }
        boat(c, CGPoint(x: r.minX + sundownBoat.x, y: r.minY + sundownBoat.y), width: 48, hex(0x3A1D36), mirror: hex(0x3A1D36, 0.30))
        for bird in birds { c.stroke(wings(CGPoint(x: r.minX + bird.at.x, y: r.minY + bird.at.y), bird.span), hex(0x4A2742, 0.85), 1.3) }
    }

    /// 日落画面（720×450）里的小船和归鸟
    static let sundownBoat = CGPoint(x: 306, y: 380)
    static let birds: [(at: CGPoint, span: CGFloat)] = [(CGPoint(x: 216, y: 106), 9), (CGPoint(x: 239, y: 92), 7), (CGPoint(x: 253, y: 112), 6), (CGPoint(x: 276, y: 100), 5)]
    static func wings(_ p: CGPoint, _ s: CGFloat) -> CGPath {
        let m = CGMutablePath()
        m.move(to: CGPoint(x: p.x - s, y: p.y - s*0.30)); m.addQuadCurve(to: p, control: CGPoint(x: p.x - s*0.42, y: p.y - s*0.58))
        m.addQuadCurve(to: CGPoint(x: p.x + s, y: p.y - s*0.34), control: CGPoint(x: p.x + s*0.42, y: p.y - s*0.62))
        return m
    }

    static func menuBar(_ c: ShowcaseSketch, _ scene: Scene, app: String? = nil) {
        let color = scene == .sundown || scene == .book ? hex(0xFFFFFF, 0.94) : hex(0x2A2026, 0.88)
        var x: CGFloat = 22
        for (i, title) in [app ?? scene.app, "文件", "编辑", "显示", "窗口", "帮助"].enumerated() {
            x += c.text(title, CGPoint(x: x, y: 6.5), system(13, i == 0 ? .bold : .regular), color) + 19
        }
        let right = c.size.width > stage.width ? stage.width - 20 : c.size.width - 20
        let clock = c.text(scene.time, CGPoint(x: right, y: 6.5), system(13, .medium), color, align: .right)
        c.symbol("battery.75percent", center: CGPoint(x: right - clock - 26, y: 15), size: 13, weight: .regular, color)
        c.symbol("wifi", center: CGPoint(x: right - clock - 58, y: 14.5), size: 12.5, weight: .medium, color)
        // Velos 自己的菜单栏图标
        let mark = CGRect(x: right - clock - 97, y: 6, width: 18, height: 18)
        let tinted = NSImage(size: mark.size, flipped: false) { r in
            VelosMark.menuBar.draw(in: r); color.set(); r.fill(using: .sourceAtop); return true
        }
        tinted.draw(in: mark, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
    }
}
#endif
