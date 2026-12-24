import AppKit

// 截图工具栏、录屏条、下拉菜单、缩略图共用的样子：浅色的液态玻璃（着色器见 LiquidGlass 文件夹），不跟着系统变深。
// - 一组按钮一块胶囊形的玻璃，组和组之间空开，不画分隔线
// - 图标和文字是深灰色；选中的是一小块透明的玻璃（GlassBead）+ 深杏色图标，两头的圆弧和玻璃条的同心，换选中项时变成透镜滑过去，不回弹
// - 只有「完成」（杏色）、「开始录制」「停止」（珊瑚红）带颜色

// MARK: - 配色

/// 全部颜色。设置窗口、翻译窗口（SwiftUI）里的同名颜色也取自这里（见 GlassViews.swift 的 Color 扩展）
enum Palette {
    /// 杏色：「完成」、选区、拉条、开着的开关
    static let accent = NSColor(srgbRed: 0.96, green: 0.58, blue: 0.36, alpha: 1)
    /// 深一点的杏色：浅色玻璃上选中的图标和文字
    static let accentInk = NSColor(srgbRed: 0.68, green: 0.27, blue: 0.06, alpha: 1)
    /// 珊瑚红：「开始录制」「停止」、录屏的选区
    static let hot = NSColor(srgbRed: 0.93, green: 0.37, blue: 0.30, alpha: 1)

    /// 玻璃自己的白：后面是深色画面时，深灰的图标和文字也看得清
    static let glass = NSColor(white: 1, alpha: 0.5)
    /// 图标和文字
    static let ink = NSColor(srgbRed: 0.114, green: 0.114, blue: 0.122, alpha: 1)
    static let secondaryInk = NSColor(srgbRed: 0.114, green: 0.114, blue: 0.122, alpha: 0.64)
    static let disabledInk = NSColor(srgbRed: 0.114, green: 0.114, blue: 0.122, alpha: 0.28)
    /// 鼠标悬停、按下的底色
    static let hover = NSColor(white: 0, alpha: 0.06)
    static let pressed = NSColor(white: 0, alpha: 0.12)
    /// 分隔线、拉条的轨道
    static let separator = NSColor(white: 0, alpha: 0.14)
}

/// 圆润的字体（数字、字母用 SF Rounded；中文自动回落到苹方）
/// - Parameter monospacedDigits: 数字等宽（坐标、尺寸这类不断变化的数字不会左右跳动）
func roundedFont(ofSize size: CGFloat, weight: NSFont.Weight, monospacedDigits: Bool = false) -> NSFont {
    let base = monospacedDigits ? NSFont.monospacedDigitSystemFont(ofSize: size, weight: weight)
                                : NSFont.systemFont(ofSize: size, weight: weight)
    guard let descriptor = base.fontDescriptor.withDesign(.rounded) else { return base }
    return NSFont(descriptor: descriptor, size: size) ?? base
}

extension NSAppearance {
    /// Velos 的窗口都用这个：只有浅色一种，不跟随系统
    static let velos = NSAppearance(named: .aqua)
}

// MARK: - 玻璃

/// 一块玻璃。只是底，不接收鼠标，控件盖在它上面。三种画法，同一套光和影（见 LiquidGlassShader）：
/// - 带颜色的（「完成」「停止」、设置里的按钮）：自己的颜色
/// - 后面的画面是 Velos 自己的（截图界面、缩略图）：边缘把画面弯进来
/// - 浮在别的 App 上面：拿不到后面的画面，弯折交给系统玻璃，光和影叠在上面
/// - 设置、翻译、编辑窗口里的卡片、按钮和工具栏：后面是平的，没什么可弯，只有白色、光和影
final class GlassPlate: NSView {
    private let metal = LiquidGlassRenderer.makeLayer()
    /// 系统玻璃和垫在它下面的颜色，用到时才建
    private var system: (base: NSView, glass: NSView)?
    private let blending: NSVisualEffectView.BlendingMode?
    var color: NSColor { didSet { if color != oldValue { redraw() } } }
    /// nil 表示胶囊形（圆角 = 高度的一半）
    var cornerRadius: CGFloat? { didSet { if cornerRadius != oldValue { redraw() } } }
    /// 上次画的时候在哪、多大：没变就不重画
    private var drawn: (place: CGRect, scale: CGFloat)?

    /// - Parameter blending: 截图界面用 .withinWindow，浮在别的 App 上面的用 .behindWindow；nil = 后面是平的，不用磨砂
    init(color: NSColor = Palette.glass, cornerRadius: CGFloat? = nil, blending: NSVisualEffectView.BlendingMode?) {
        self.color = color
        self.cornerRadius = cornerRadius
        self.blending = blending
        super.init(frame: .zero)
        wantsLayer = true
        layer?.masksToBounds = false
        metal.zPosition = 1
        layer?.addSublayer(metal)
        appearance = .velos
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    /// 整扇窗的底（设置、翻译、编辑窗口）。不用圆角：窗口自己会裁（全屏时窗口也没有圆角）。
    /// 比工具栏白一点：后面是深色画面时，字多的窗口也不发灰
    static func window() -> GlassPlate { GlassPlate(color: NSColor(white: 1, alpha: 0.62), cornerRadius: 0, blending: .behindWindow) }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        redraw()
        // 工具栏、标签是整个移动的，自己的 frame 不变，要盯着外面几层
        NotificationCenter.default.removeObserver(self)
        guard window != nil else { return }
        var view: NSView? = superview
        while let current = view, !(current is GlassBackdrop) {
            current.postsFrameChangedNotifications = true
            NotificationCenter.default.addObserver(self, selector: #selector(moved), name: NSView.frameDidChangeNotification, object: current)
            view = current.superview
        }
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        redraw()
    }

    override func viewDidUnhide() {
        super.viewDidUnhide()
        redraw()
    }

    @objc private func moved() { if backdrop != nil { needsLayout = true } }

    /// 颜色或后面的画面变了：下次布局时重画
    func redraw() {
        drawn = nil
        needsLayout = true
    }

    private var backdrop: GlassBackdrop? {
        guard blending == .withinWindow else { return nil }
        var view = superview
        while let current = view {
            if let found = current as? GlassBackdrop { return found }
            view = current.superview
        }
        return nil
    }

    private var isTinted: Bool { color.alphaComponent == 1 }

    override func layout() {
        super.layout()
        guard bounds.width > 1, bounds.height > 1, let window, !isHiddenOrHasHiddenAncestor else { return }
        let backdrop = isTinted ? nil : backdrop
        layoutSystemGlass(needed: LiquidGlassRenderer.shared == nil || (!isTinted && blending != nil && backdrop == nil))
        guard let renderer = LiquidGlassRenderer.shared else { return }
        let scale = window.backingScaleFactor
        let place = backdrop.map { convert(bounds, to: $0) } ?? bounds
        if let drawn, drawn == (place, scale) { return }
        drawn = (place, scale)

        // 高的面板（菜单、调色盘）按一排按钮的高度算光和弯折，不然边缘会宽得过分
        let unit = min(bounds.height, GlassPanel.barHeight) / 120
        let side = ceil(max(10, unit * 40)), above = side, below = ceil(max(12, unit * 90))
        let canvas = CGRect(x: -side, y: -below, width: bounds.width + side * 2, height: bounds.height + above + below)
        let pixels = CGSize(width: (canvas.width * scale).rounded(), height: (canvas.height * scale).rounded())
        let radius = min(cornerRadius ?? .greatestFiniteMagnitude, bounds.width / 2 - 0.5, bounds.height / 2 - 0.5) / unit

        var u = LiquidGlassUniforms()
        let space = backdrop?.glassColorSpace ?? CGColorSpace(name: CGColorSpace.sRGB)!
        u.color = color.glassVector
        u.surface = SIMD4(0.93, 0.93, 0.93, 1)   // 浅灰：带颜色的玻璃边缘淡进它
        u.size = SIMD2(Float(pixels.width), Float(pixels.height))
        u.center = SIMD2(Float((side + bounds.width / 2) / unit), Float((above + bounds.height / 2) / unit))
        u.half = SIMD2(Float(bounds.width / 2 / unit), Float(bounds.height / 2 / unit))
        u.unit = Float(unit * scale)
        u.radius = Float(radius)
        if cornerRadius != nil {
            u.bevel = max(min(u.bevel, Float(radius) * 1.2), 2)
            u.band = 50.4 * 0.35
        }
        u.fieldRadius = min(max(u.radius, u.band), Float((min(bounds.width, bounds.height) / 2 - 0.5) / unit))
        u.blurShift = Float(log2(max(unit * scale / 2.27, 1e-3)))

        var back: MTLTexture?
        if let backdrop {
            u.mode = 1
            u.refract = 44
            u.dispersion = 0.12
            u.blurCenter = 0.35
            u.blurEdge = 2.2
            // 磨砂：后面是密密麻麻的字时图标也认得清；边缘少糊一点，看得出弯折
            u.blur = Float(4 / unit)
            u.blurRim = 0.3
            u.frost = Float(color.alphaComponent)
            let source = convert(canvas, to: backdrop)
            back = renderer.texture(size: pixels, space: space) { context in
                context.scaleBy(x: scale, y: scale)
                context.translateBy(x: -source.minX, y: -source.minY)
                backdrop.drawGlassBackdrop(source, in: context)
            }
        } else if !isTinted {
            u.mode = 2
            if blending == nil { u.frost = Float(color.alphaComponent) }   // 没有系统玻璃垫着，白色自己画
        }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        metal.colorspace = space
        metal.contentsScale = scale
        metal.frame = canvas
        metal.drawableSize = pixels
        renderer.draw(u, back: back, in: metal)
        CATransaction.commit()
    }

    /// 系统的液态玻璃，下面垫一层颜色；macOS 26 以前是毛玻璃（会把颜色糊掉，颜色要放在它上面）
    private func layoutSystemGlass(needed: Bool) {
        system?.base.isHidden = !needed
        system?.glass.isHidden = !needed
        guard needed else { return }
        if system == nil {
            let base = NSView()
            base.wantsLayer = true
            base.layer?.cornerCurve = .continuous
            let glass: NSView
            if #available(macOS 26, *) {
                glass = NSGlassEffectView()
            } else {
                let effect = NSVisualEffectView()
                effect.material = .popover
                effect.blendingMode = blending ?? .withinWindow
                effect.state = .active   // 窗口不是焦点时也保持通透
                effect.wantsLayer = true
                effect.layer?.masksToBounds = true
                effect.layer?.cornerCurve = .continuous
                glass = effect
            }
            // 几乎不透的（设置、翻译窗口的底）颜色也放上面：系统玻璃会把后面的颜色提得很重，字多的窗口显脏
            let colorOnTop = glass is NSVisualEffectView || color.alphaComponent > 0.75
            for view in colorOnTop ? [glass, base] : [base, glass] { addSubview(view) }
            system = (base, glass)
        }
        guard let system else { return }
        let radius = cornerRadius ?? bounds.height / 2
        system.base.layer?.backgroundColor = color.cgColor
        system.base.layer?.cornerRadius = radius
        system.base.frame = bounds
        system.glass.frame = bounds
        if #available(macOS 26, *), let glass = system.glass as? NSGlassEffectView {
            glass.cornerRadius = radius
        } else {
            system.glass.layer?.cornerRadius = radius
        }
    }
}

/// 玻璃面板：控件直接加为它的子视图。
/// 工具栏从左往右一组一组地加（addGroup、addButton），一组按钮一块玻璃，中间空开
final class GlassPanel: NSView {
    /// 一排按钮的高度，和按钮、间距。按钮比高宽一点：选中时是一块胶囊，离玻璃的上下和两头一样远
    static let barHeight: CGFloat = 42
    static let controlHeight: CGFloat = 34
    static let buttonWidth: CGFloat = 40
    static let padding: CGFloat = (barHeight - controlHeight) / 2
    static let spacing: CGFloat = 2
    /// 组和组之间、上下两排之间空多少
    static let gap: CGFloat = 8

    private let blending: NSVisualEffectView.BlendingMode?
    /// nil 表示胶囊形（圆角 = 高度的一半）
    var cornerRadius: CGFloat? { didSet { for plate in plates { plate.cornerRadius = cornerRadius } } }
    private var plates: [GlassPlate] = []
    /// 玻璃分成哪几块；空着就是整个面板一块
    var pieces: [CGRect] = [] { didSet { needsLayout = true } }

    init(cornerRadius: CGFloat? = nil, blending: NSVisualEffectView.BlendingMode?) {
        self.cornerRadius = cornerRadius
        self.blending = blending
        super.init(frame: .zero)
        wantsLayer = true
        appearance = .velos   // 面板里的输入框、文字也用浅色的
        layer?.masksToBounds = false
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func layout() {
        super.layout()
        let frames = pieces.isEmpty ? [bounds] : pieces
        while plates.count < frames.count {
            let plate = GlassPlate(cornerRadius: cornerRadius, blending: blending)
            addSubview(plate, positioned: .below, relativeTo: nil)
            plates.append(plate)
        }
        for (plate, frame) in zip(plates, frames) { plate.frame = frame }
    }

    /// 在右边加一组控件：一块玻璃
    func addGroup(_ controls: [(view: NSView, width: CGFloat)]) {
        let start = nextX
        var x = start + Self.padding
        for (view, width) in controls {
            view.frame = CGRect(x: x, y: Self.padding, width: width, height: Self.controlHeight)
            addSubview(view)
            x += width + Self.spacing
        }
        let end = x - Self.spacing + Self.padding
        pieces.append(CGRect(x: start, y: 0, width: end - start, height: Self.barHeight))
        setFrameSize(CGSize(width: end, height: Self.barHeight))
    }

    /// 在右边加一个带颜色的按钮：它自己就是一块玻璃
    func addButton(_ button: PillButton) {
        button.frame = CGRect(x: nextX, y: 0, width: button.fittingWidth, height: Self.barHeight)
        addSubview(button)
        setFrameSize(CGSize(width: button.frame.maxX, height: Self.barHeight))
    }

    private var nextX: CGFloat { frame.width == 0 ? 0 : frame.width + Self.gap }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    /// 面板上没有控件的地方也吞掉点击（不要穿透到下面的遮罩，否则会误触框选）
    override func mouseDown(with event: NSEvent) {}
}

/// 面板里的细分隔线
final class PanelSeparator: NSView {
    override func draw(_ dirtyRect: NSRect) {
        Palette.separator.setFill()
        NSBezierPath(roundedRect: bounds, xRadius: bounds.width / 2, yRadius: bounds.width / 2).fill()
    }
}

/// 不接收鼠标、只按闭包画东西的透明层（盖在玻璃上面写字）
final class OverlayDrawing: NSView {
    var drawing: (() -> Void)?
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
    override func draw(_ dirtyRect: NSRect) { drawing?() }
}
