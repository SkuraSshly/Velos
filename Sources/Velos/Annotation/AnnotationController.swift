import AppKit

/// 画标注的图层：内容由 AnnotationController 绘制
final class AnnotationLayer: CALayer {
    weak var controller: AnnotationController?

    override func draw(in ctx: CGContext) {
        MainActor.assumeIsolated {
            controller?.render(in: ctx)
        }
    }

    /// 关闭所有隐式动画，重绘即时生效
    override func action(forKey event: String) -> CAAction? { nil }
}

/// 直接在图上打字的输入框。用输入法打字时，还没选定的字不会触发 textDidChange，要另外盯着
private final class InlineTextView: NSTextView {
    var onEdit: (() -> Void)?

    override func setMarkedText(_ string: Any, selectedRange: NSRange, replacementRange: NSRange) {
        super.setMarkedText(string, selectedRange: selectedRange, replacementRange: replacementRange)
        onEdit?()
    }

    override func didChangeText() {
        super.didChangeText()
        onEdit?()
    }
}

/// 标注的交互：拖拽画形状、单击放序号、文字输入、选中已有标注后拖动 / 删除，以及撤销 / 重做。
/// 截图界面和重新编辑窗口共用。所有坐标都是画布坐标（见 Annotation）。
@MainActor
final class AnnotationController: NSObject, NSTextViewDelegate {
    let document = AnnotationDocument()
    let renderer: AnnotationRenderer
    let layer = AnnotationLayer()

    /// 文字输入框放在这个视图里（与画布坐标一致的视图）
    weak var hostView: NSView?

    /// 当前工具；nil 表示没有选工具（截图界面里此时鼠标用来调整选区）
    var tool: AnnotationTool? {
        didSet {
            if tool != oldValue {
                endTextEditing()
                // 换工具：换成这个工具上次用的颜色、粗细和不透明度
                if let tool { style = ToolStyleMemory.style(for: tool) }
            }
            onChange?()
        }
    }
    var style = AnnotationStyle() {
        didSet {
            applyStyleToTextView()
            onChange?()
        }
    }
    /// 状态变化（撤销可用性、工具等）时通知界面刷新
    var onChange: (() -> Void)?

    /// 允许画标注的范围（截图界面里是选区，全屏模式是整块屏幕）。标注只显示、只能点中这里面的部分，
    /// 和输出的图片一致；选区缩小后露在外面的部分看不见，再放大选区就又出现了（标注本身不会被删改）
    var canvasBounds: CGRect = .zero { didSet { if canvasBounds != oldValue { redraw() } } }
    /// 屏幕上 1 点对应多少画布单位（重新编辑窗口把大图缩小显示时大于 1）：控制点的大小和点中范围按屏幕计算
    var canvasUnitsPerPoint: CGFloat = 1

    private var inProgress: Annotation?
    private var dragStart: CGPoint?
    /// 选中的标注（有控制点的显示控制点；可拖动、按 Delete 删除、方向键微移）
    private(set) var selectedID: UUID?
    /// 正在拖动的标注：起点、拖动前的样子、是否已记撤销点
    private var moving: (start: CGPoint, original: Annotation, recordedUndo: Bool)?
    /// 正在拖选中标注的控制点调整大小：哪个控制点、拖动前的样子、是否已记撤销点
    private var resizing: (handle: Annotation.ResizeHandle, original: Annotation, recordedUndo: Bool)?
    private var textView: InlineTextView?
    private var textTopLeft: CGPoint = .zero
    /// 正在改的是哪段写好的文字（双击它打开的）；新写的为 nil
    private var editedTextID: UUID?

    var isEditingText: Bool { textView != nil }
    /// 正在打字的输入框上（指针是 I 形）
    func isOverTextEditor(_ point: CGPoint) -> Bool { textView?.frame.contains(point) == true }

    init(base: BaseImage) {
        renderer = AnnotationRenderer(base: base)
        super.init()
        layer.controller = self
        layer.contentsScale = base.scale
        layer.needsDisplayOnBoundsChange = true
    }

    // MARK: - 绘制

    func render(in ctx: CGContext) {
        ctx.saveGState()
        if !canvasBounds.isEmpty { ctx.clip(to: PixelGrid(ctx).align(canvasBounds)) }
        renderer.draw(document.annotations.filter { $0.id != editedTextID }, in: ctx)   // 正在改的文字由输入框显示
        if let inProgress {
            renderer.draw(inProgress, in: ctx)
        }
        if let textView, textStyle.filled {
            let style = textStyle, size = textView.frame.size
            let text = CGRect(x: textTopLeft.x, y: textTopLeft.y - size.height, width: size.width - Self.caretRoom, height: size.height)
            renderer.drawTextBackground(behind: text, fontSize: style.size, color: style.color.withAlphaComponent(style.opacity).cgColor, in: ctx)
        }
        ctx.restoreGState()
        // 控制点：只画在屏幕上，不进入输出的图片
        if let selectedID, let selected = document.annotation(withID: selectedID) {
            drawSelection(of: selected, in: ctx)
        }
    }

    /// 选中的标注：
    /// - 矩形、椭圆：控制点直接画在形状的框上
    /// - 马赛克、模糊：本身没有边线，画一圈玻璃框再加控制点
    /// - 直线、箭头：两个端点上各一个控制点
    /// - 画笔、荧光笔、文字、序号：不画任何框（只能移动）
    private func drawSelection(of selected: Annotation, in ctx: CGContext) {
        let u = canvasUnitsPerPoint
        guard !selected.resizeHandles.isEmpty else { return }
        let handles = visibleResizeHandles(of: selected)
        ctx.saveGState()
        defer { ctx.restoreGState() }
        // 下面都按屏幕上的点算，图片缩小显示时框和控制点还是一样大
        ctx.scaleBy(x: u, y: u)
        let toScreen = CGAffineTransform(scaleX: 1 / u, y: 1 / u)
        switch selected.shape {
        case .mosaic(let rect), .blur(let rect):
            let visible = (canvasBounds.isEmpty ? rect : rect.intersection(canvasBounds)).applying(toScreen)
            GlassImage.drawFrame(around: visible.insetBy(dx: -1.5, dy: -1.5), thickness: 3, color: OverlayAccent.screenshot, in: ctx)
        default:
            break
        }
        // 控制点和截图选区的一样
        let size = GlassImage.handleSize
        for (_, point) in handles {
            let center = point.applying(toScreen)
            GlassImage.drawPill(around: CGRect(x: center.x - size / 2, y: center.y - size / 2, width: size, height: size),
                                frost: GlassImage.handleFrost, in: ctx)
        }
    }

    private func redraw() {
        layer.setNeedsDisplay()
    }

    /// 合成输出：底图区域 + 所有标注
    func composite(cropping rect: CGRect) -> CGImage? {
        renderer.composite(document.annotations, cropping: rect)
    }

    // MARK: - 撤销 / 重做

    func undo() {
        endTextEditing()
        if document.undo() { dropStaleSelection(); redraw(); onChange?() }
    }

    func redo() {
        endTextEditing()
        if document.redo() { dropStaleSelection(); redraw(); onChange?() }
    }

    /// 撤销后选中的标注可能已经不存在了
    private func dropStaleSelection() {
        lastStyleEdit = nil
        if let selectedID, document.annotation(withID: selectedID) == nil { self.selectedID = nil }
    }

    // MARK: - 选中、移动、删除

    /// 鼠标正好在其上的标注（有重叠时取最上面的）。范围外看不见的部分点不中
    func annotation(at point: CGPoint) -> Annotation? {
        guard canvasBounds.isEmpty || canvasBounds.contains(point) else { return nil }
        return document.annotations.last { $0.id != editedTextID && $0.contains(point) }
    }

    /// 在范围内（含边上）的控制点：范围外的看不见，不画也点不中
    private func visibleResizeHandles(of annotation: Annotation) -> [(handle: Annotation.ResizeHandle, point: CGPoint)] {
        guard !canvasBounds.isEmpty else { return annotation.resizeHandles }
        let area = canvasBounds.insetBy(dx: -1, dy: -1)
        return annotation.resizeHandles.filter { area.contains($0.point) }
    }

    /// 按下去能拖动的标注：要正好按在画出来的地方（选中的也一样；空心方框里面不算）
    func grabbableAnnotation(at point: CGPoint) -> Annotation? {
        annotation(at: point)
    }

    /// 鼠标下面的、选中标注的控制点（按屏幕上 7 点的范围判断）
    func resizeHandle(at point: CGPoint) -> Annotation.ResizeHandle? {
        guard let selected = selectedAnnotation else { return nil }
        let radius = 7 * canvasUnitsPerPoint
        return visibleResizeHandles(of: selected)
            .map { ($0.handle, hypot(point.x - $0.point.x, point.y - $0.point.y)) }
            .filter { $0.1 <= radius }
            .min { $0.1 < $1.1 }?.0
    }

    /// 控制点上（或正在拖控制点）时的光标：调整大小的双向箭头；不在控制点上时为 nil
    func resizeCursor(at point: CGPoint) -> NSCursor? {
        let current = resizing.map { ($0.handle, $0.original) } ?? resizeHandle(at: point).flatMap { handle in
            selectedAnnotation.map { (handle, $0) }
        }
        guard let (handle, annotation) = current else { return nil }
        switch (handle, annotation.shape) {
        case (.frame(let h), _):
            return h.cursor
        case (.start, .arrow(let a, let b)), (.start, .line(let a, let b)):
            return Self.cursor(pointing: a, from: b)
        case (.end, .arrow(let a, let b)), (.end, .line(let a, let b)):
            return Self.cursor(pointing: b, from: a)
        default:
            return nil
        }
    }

    /// 端点的光标：按端点相对另一端的方向，取最接近的那种调整大小箭头（朝外的小三角深、朝里的浅，和选区的控制点一样）
    private static func cursor(pointing p: CGPoint, from other: CGPoint) -> NSCursor {
        NSCursor.warmResize(angle: atan2(p.y - other.y, p.x - other.x), outward: true)
    }

    var hasSelection: Bool { selectedID != nil }
    var selectedAnnotation: Annotation? { selectedID.flatMap { document.annotation(withID: $0) } }

    /// 属性栏显示的样式：有选中标注时显示它的颜色 / 粗细 / 不透明度
    var displayedStyle: AnnotationStyle {
        guard let selected = selectedAnnotation else { return style }
        var shown = style
        if selected.tool.usesColor { shown.color = selected.color }
        shown.size = selected.size
        if selected.allowsOpacity { shown.opacity = selected.opacity }
        shown.filled = selected.filled
        return shown
    }

    /// 上次改样式的标注和时间：连续拖滑块 / 调色盘时合并成一次撤销
    private var lastStyleEdit: (id: UUID, time: Date)?

    /// 在属性栏改了样式。有选中标注时改它（可撤销），并记作它那种工具上次用的样式；
    /// 没有选中时改当前工具的样式，作为之后新画标注的样式
    func applyStyle(_ newStyle: AnnotationStyle) {
        guard var selected = selectedAnnotation else {
            style = newStyle
            if let tool { ToolStyleMemory.remember(newStyle, for: tool) }
            return
        }
        ToolStyleMemory.remember(newStyle, for: selected.tool)
        if tool == selected.tool { style = newStyle }
        var changed = selected
        if selected.tool.usesColor { changed.color = newStyle.color }
        changed.size = newStyle.size
        if selected.allowsOpacity { changed.opacity = newStyle.opacity }
        if selected.tool.supportsFill { changed.filled = newStyle.filled }
        guard changed.color != selected.color || changed.size != selected.size || changed.opacity != selected.opacity
            || changed.filled != selected.filled else { return }
        let now = Date()
        if lastStyleEdit?.id != selected.id || now.timeIntervalSince(lastStyleEdit!.time) > 1 {
            document.recordUndo()
        }
        lastStyleEdit = (selected.id, now)
        selected = changed
        document.replace(selected)
        applyStyleToTextView()
        redraw()
        onChange?()
    }
    var isMovingAnnotation: Bool { moving != nil || resizing != nil }

    /// 取消选中；原来有选中的返回 true
    @discardableResult
    func deselect() -> Bool {
        guard selectedID != nil else { return false }
        selectedID = nil
        redraw()
        onChange?()
        return true
    }

    /// 删除选中的标注（可撤销）
    @discardableResult
    func deleteSelection() -> Bool {
        guard let selectedID, document.remove(id: selectedID) else { return false }
        self.selectedID = nil
        redraw()
        onChange?()
        return true
    }

    /// 方向键微移选中的标注（每按一次可单独撤销）
    @discardableResult
    func moveSelection(dx: CGFloat, dy: CGFloat) -> Bool {
        guard let selectedID, let selected = document.annotation(withID: selectedID) else { return false }
        let offset = clampedOffset(CGVector(dx: dx, dy: dy), for: selected)
        guard offset.dx != 0 || offset.dy != 0 else { return true }
        document.recordUndo()
        lastStyleEdit = nil
        document.replace(selected.moved(by: offset))
        redraw()
        onChange?()
        return true
    }

    /// 移动后仍留在可画范围内（标注比范围还大时不限制）
    private func clampedOffset(_ offset: CGVector, for annotation: Annotation) -> CGVector {
        guard !canvasBounds.isEmpty else { return offset }
        let b = annotation.bounds
        func clamp(_ value: CGFloat, _ low: CGFloat, _ high: CGFloat) -> CGFloat {
            low <= high ? min(max(value, low), high) : value
        }
        return CGVector(dx: clamp(offset.dx, canvasBounds.minX - b.minX, canvasBounds.maxX - b.maxX),
                        dy: clamp(offset.dy, canvasBounds.minY - b.minY, canvasBounds.maxY - b.maxY))
    }

    // MARK: - 鼠标

    /// 返回 true 表示这次按下由标注处理
    /// - Parameter clicks: 连着点的第几下（双击写好的文字：接着改）
    @discardableResult
    func mouseDown(at point: CGPoint, shift: Bool, clicks: Int = 1) -> Bool {
        // 正在输入文字时点别处：先确认这段文字
        if isEditingText {
            endTextEditing()
            if tool == .text { return true }
        }
        // 选中标注的控制点：调整大小（控制点可能在形状外面一点，先判断它）
        if let handle = resizeHandle(at: point), let selected = selectedAnnotation {
            resizing = (handle, selected, false)
            return true
        }
        // 按在任何标注上（正好在画出来的地方，鼠标是四向移动光标）：不管选没选绘图工具，
        // 按下就选中它，直接拖就是移动，不用先单击选中；只单击一下就是选中
        if let hit = annotation(at: point) {
            selectedID = hit.id
            lastStyleEdit = nil
            if clicks == 2, case .text(let string, let topLeft) = hit.shape {
                beginTextEditing(at: topLeft, replacing: (hit.id, string), caret: point)
                redraw()
                return true
            }
            moving = (point, hit, false)
            redraw()
            onChange?()
            return true
        }
        deselect()
        guard let tool, canvasBounds.contains(point) else { return false }

        switch tool {
        case .text:
            beginTextEditing(at: point)
        case .counter:
            let annotation = Annotation(shape: .counter(document.nextCounterNumber, center: point),
                                        color: style.color, size: style.size, opacity: style.opacity)
            document.add(annotation)
            redraw()
            onChange?()
        default:
            dragStart = point
            inProgress = makeAnnotation(tool: tool, from: point, to: point, shift: shift)
            redraw()
        }
        return true
    }

    func mouseDragged(to point: CGPoint, shift: Bool) {
        if var resizing {
            let changed = resizing.original.resized(resizing.handle, to: point.clamped(to: canvasBounds), keepRatio: shift)
            // 拖得太小（看不见、点不中）时停在上一个大小
            guard isMeaningful(changed) else { return }
            if !resizing.recordedUndo {
                document.recordUndo()
                lastStyleEdit = nil
                resizing.recordedUndo = true
                self.resizing = resizing
            }
            document.replace(changed)
            redraw()
            return
        }
        if var moving {
            let offset = clampedOffset(CGVector(dx: point.x - moving.start.x, dy: point.y - moving.start.y), for: moving.original)
            // 真的动了才记撤销点（单击选中不算一次修改）
            if !moving.recordedUndo {
                guard hypot(offset.dx, offset.dy) >= 1 else { return }
                document.recordUndo()
                lastStyleEdit = nil
                moving.recordedUndo = true
                self.moving = moving
            }
            document.replace(moving.original.moved(by: offset))
            redraw()
            return
        }
        guard let tool, let start = dragStart, var current = inProgress else { return }
        let p = point.clamped(to: canvasBounds)
        switch (tool, current.shape) {
        case (.pen, .pen(let points)):
            current.shape = .pen(points + [p])
        case (.highlighter, .highlighter(let points)):
            current.shape = .highlighter(points + [p])
        default:
            current = makeAnnotation(tool: tool, from: start, to: p, shift: shift, keepingID: current)
        }
        inProgress = current
        redraw()
    }

    func mouseUp(at point: CGPoint, shift: Bool) {
        if resizing != nil {
            resizing = nil
            onChange?()
            return
        }
        if moving != nil {
            moving = nil
            onChange?()
            return
        }
        guard let annotation = inProgress else { return }
        inProgress = nil
        dragStart = nil
        if isMeaningful(annotation) {
            document.add(annotation)
            onChange?()
        }
        redraw()
    }

    /// 太小的形状视为误触（单击一下不留下东西）
    private func isMeaningful(_ annotation: Annotation) -> Bool {
        switch annotation.shape {
        case .rectangle(let r), .ellipse(let r), .mosaic(let r), .blur(let r):
            return r.width >= 3 && r.height >= 3
        case .arrow(let a, let b), .line(let a, let b):
            return hypot(b.x - a.x, b.y - a.y) >= 4
        case .pen(let points), .highlighter(let points):
            return points.count >= 2
        default:
            return true
        }
    }

    /// 根据拖拽的起点和终点生成形状；按住 Shift：矩形 → 正方形、椭圆 → 圆、直线 / 箭头 → 45° 角
    private func makeAnnotation(tool: AnnotationTool, from start: CGPoint, to end: CGPoint, shift: Bool,
                                keepingID existing: Annotation? = nil) -> Annotation {
        var end = end
        func rect() -> CGRect {
            var w = end.x - start.x, h = end.y - start.y
            if shift {
                let side = max(abs(w), abs(h))
                w = w < 0 ? -side : side
                h = h < 0 ? -side : side
            }
            return CGRect(x: min(start.x, start.x + w), y: min(start.y, start.y + h), width: abs(w), height: abs(h))
                .intersection(canvasBounds)
        }
        if shift, tool == .line || tool == .arrow {
            let dx = end.x - start.x, dy = end.y - start.y
            let angle = (atan2(dy, dx) / (.pi / 4)).rounded() * (.pi / 4)
            let length = hypot(dx, dy)
            end = CGPoint(x: start.x + cos(angle) * length, y: start.y + sin(angle) * length).clamped(to: canvasBounds)
        }
        // 差一点点就横平竖直的线拉直：斜得这么少，看起来只是一级一级的台阶
        if tool == .line || tool == .arrow {
            let dx = abs(end.x - start.x), dy = abs(end.y - start.y)
            if dy < dx * 0.012 { end.y = start.y } else if dx < dy * 0.012 { end.x = start.x }
        }
        let shape: Annotation.Shape = switch tool {
        case .rectangle: .rectangle(rect())
        case .ellipse: .ellipse(rect())
        case .mosaic: .mosaic(rect())
        case .blur: .blur(rect())
        case .arrow: .arrow(from: start, to: end)
        case .line: .line(from: start, to: end)
        case .pen: .pen([start])
        case .highlighter: .highlighter([start])
        case .text, .counter: .rectangle(.zero)   // 不经过这里
        }
        if var existing {
            existing.shape = shape
            return existing
        }
        return Annotation(shape: shape, color: style.color, size: style.size, opacity: style.opacity,
                          filled: tool.supportsFill && style.filled)
    }

    // MARK: - 文字输入

    /// - Parameters:
    ///   - old: 改写好的哪一段；新写的为 nil
    ///   - caret: 光标放在离这里最近的字旁边
    private func beginTextEditing(at topLeft: CGPoint, replacing old: (id: UUID, string: String)? = nil, caret: CGPoint? = nil) {
        guard let hostView else { return }
        // 对齐到屏幕的像素：输入框落在半个像素上，里面的字会糊
        let topLeft = old == nil ? aligned(topLeft, in: hostView) : topLeft
        editedTextID = old?.id
        let fontSize = textStyle.size
        let textView = InlineTextView(frame: CGRect(x: topLeft.x, y: topLeft.y - fontSize * 1.3, width: 40, height: fontSize * 1.3))
        textView.delegate = self
        textView.onEdit = { [weak self] in self?.fitTextView() }
        textView.isRichText = false
        textView.importsGraphics = false
        textView.allowsUndo = true
        textView.drawsBackground = false
        // 大小由 fitTextView 定；让它自己变的话会缩到正好贴着字，底色就窄了
        textView.isHorizontallyResizable = false
        textView.isVerticallyResizable = false
        // 与输出时的文字排版完全一致：不留内边距
        textView.textContainerInset = .zero
        textView.textContainer?.lineFragmentPadding = 0
        textView.textContainer?.widthTracksTextView = false
        textView.textContainer?.containerSize = CGSize(width: 10_000, height: 10_000)
        textView.wantsLayer = true
        textView.layer?.borderColor = NSColor.white.withAlphaComponent(0.7).cgColor
        textView.layer?.cornerRadius = 2
        hostView.addSubview(textView)
        self.textView = textView
        textTopLeft = topLeft
        if let old { textView.string = old.string }
        applyStyleToTextView()
        hostView.window?.makeFirstResponder(textView)
        if let caret { textView.setSelectedRange(NSRange(location: textView.characterIndexForInsertion(at: textView.convert(caret, from: hostView)), length: 0)) }
        onChange?()
    }

    private func aligned(_ point: CGPoint, in view: NSView) -> CGPoint {
        guard let window = view.window else { return point }
        let pixel = window.convertPointToBacking(view.convert(point, to: nil))
        return view.convert(window.convertPointFromBacking(CGPoint(x: pixel.x.rounded(), y: pixel.y.rounded())), from: nil)
    }

    /// 输入框里文字的样式：改写好的文字时是它自己的，新写的是文字工具现在的
    private var textStyle: AnnotationStyle {
        guard let old = editedTextID.flatMap({ document.annotation(withID: $0) }) else { return style }
        return AnnotationStyle(color: old.color, size: old.size, opacity: old.opacity, filled: old.filled)
    }

    private func applyStyleToTextView() {
        guard let textView else { return }
        let style = textStyle
        // 看到的就是完成后的样子：有底色时文字自动用白 / 黑字，底色由标注层画（render）
        let foreground = style.filled ? Annotation.textColor(onBackground: style.color) : style.color
        let attributes = Annotation.textAttributes(color: foreground.withAlphaComponent(style.opacity), fontSize: style.size)
        textView.typingAttributes = attributes
        textView.textStorage?.setAttributes(attributes, range: NSRange(location: 0, length: textView.string.utf16.count))
        textView.markedTextAttributes = attributes.merging([.underlineStyle: NSUnderlineStyle.single.rawValue]) { $1 }   // 输入法里还没选定的字：只多一条下划线
        textView.insertionPointColor = foreground
        textView.layer?.borderWidth = style.filled ? 0 : 1   // 没有底色时画一圈细边，看得出输入框在哪
        fitTextView()
    }

    /// 输入框比文字宽出这么多，放光标
    private static let caretRoom: CGFloat = 4

    /// 随输入内容（包括输入法里还没选定的字）调整输入框大小，左上角保持不动。
    /// 大小和完成后画出来的用同一个算法，底色才会一样大
    private func fitTextView() {
        guard let textView else { return }
        // 空的、或刚换行时最后一行还没有字，补一个看不见的占住高度
        let last = textView.string.last
        let string = textView.string + (last == nil || last?.isNewline == true ? "\u{200B}" : "")
        let size = AnnotationRenderer.textSize(NSAttributedString(string: string, attributes: [.font: Annotation.textFont(size: textStyle.size)]))
        textView.frame = CGRect(x: textTopLeft.x, y: textTopLeft.y - size.height, width: size.width + Self.caretRoom, height: size.height)
        redraw()
    }

    /// Enter：确认这段文字（不是完成截图）；Shift+Enter：换行；Esc：结束输入（保留已输入的文字）。
    /// 中文输入法候选词阶段按 Enter 由输入法自己处理，不会走到这里。
    func textView(_ textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        switch selector {
        case #selector(NSResponder.insertNewline(_:)):
            if NSApp.currentEvent?.modifierFlags.contains(.shift) == true {
                textView.insertNewlineIgnoringFieldEditor(nil)
            } else {
                endTextEditing()
            }
            return true
        case #selector(NSResponder.cancelOperation(_:)):
            endTextEditing()
            return true
        default:
            return false
        }
    }

    /// 结束文字输入：新写的有内容就作为标注保存，空的直接丢弃；改写好的就换成新内容，删空了就去掉它
    func endTextEditing() {
        guard let textView else { return }
        self.textView = nil
        let string = textView.string.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "" : textView.string
        let window = textView.window
        textView.delegate = nil
        textView.removeFromSuperview()
        window?.makeFirstResponder(nil)
        if let id = editedTextID {
            editedTextID = nil
            replaceText(of: id, with: string)
        } else if !string.isEmpty {
            document.add(Annotation(shape: .text(string, topLeft: textTopLeft), color: style.color, size: style.size, opacity: style.opacity,
                                    filled: style.filled))
        }
        redraw()
        onChange?()
    }

    private func replaceText(of id: UUID, with string: String) {
        guard var old = document.annotation(withID: id), case .text(let before, let topLeft) = old.shape, before != string else { return }
        guard !string.isEmpty else {
            document.remove(id: id)
            if selectedID == id { selectedID = nil }
            return
        }
        document.recordUndo()
        lastStyleEdit = nil
        old.shape = .text(string, topLeft: topLeft)
        document.replace(old)
    }

    #if DEBUG
    /// 自测用：模拟在输入框里打字
    func debugType(_ text: String) {
        textView?.insertText(text, replacementRange: NSRange(location: NSNotFound, length: 0))
    }
    var debugTextView: NSTextView? { textView }
    #endif
}
