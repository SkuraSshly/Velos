import AppKit
import SwiftUI

// 设置窗口的样子：和截图工具栏同一套浅色的玻璃（见 GlassStyle.swift）。
// - 整扇窗是一块浅色玻璃，设置分组是上面一块块鼓起来的玻璃卡片，按钮、开关、分段选择是小块的玻璃（都在 GlassViews.swift）
// - 选中的是一小块透明的玻璃 + 杏色的图标和字，换位置时变成透镜滑过去，不回弹；开着的开关、主按钮是杏色
// - 每行左边标题、右边控件，不写说明文字（看不懂就改布局）。标题自己说得清楚，分组就不用小标题
// - 字体用系统默认的：设置里几乎都是中文，圆体没有中文字，混在一起时数字和英文会显得是另一种字
// 注意：只装了命令行工具时没有 SwiftUI 的宏插件，不能用 @State，界面状态一律放在 ObservableObject 里。

// MARK: - 面板骨架

/// 所有设置面板的统一外观：一列分组卡片，放在设置窗口右侧（可滚动）
struct SettingsPane<Content: View>: View {
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            content
        }
        .padding(.horizontal, 24)
        .padding(.top, 2)
        .padding(.bottom, 24)
    }
}

/// 一组设置：圆角卡片，需要时上面有小标题。行与行之间的分隔线自动画（第一行上面不画）
struct SettingsSection<Content: View>: View {
    var title: String? = nil
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            if let title {
                Text(title)
                    .font(.system(size: 12))
                    .foregroundStyle(Color.inkSecondary)
                    .padding(.leading, 14)
            }
            VStack(spacing: 0) {
                Group(subviews: content) { rows in
                    ForEach(Array(rows.enumerated()), id: \.element.id) { index, row in
                        if index > 0 {
                            // 1 点宽：在 1x 屏上也对齐像素，不会时有时无
                            Rectangle().fill(Color.hairline).frame(height: 1).padding(.horizontal, 13)
                        }
                        row
                    }
                }
            }
            .glassCard(cornerRadius: 20)
        }
    }
}

/// 卡片里的一行：左边标题，右边控件。caption 在下面占一整行，只用来显示状态或出错原因，不写说明
struct SettingsRow<Accessory: View>: View {
    let title: String
    var caption: String? = nil
    @ViewBuilder var accessory: Accessory

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 10) {
                Text(title)
                    .font(.system(size: 13))
                    .foregroundStyle(Color.ink)
                    .fixedSize()
                Spacer(minLength: 2)
                accessory
            }
            if let caption {
                Text(caption)
                    .font(.system(size: 11))
                    .foregroundStyle(Color.inkSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.leading, 14)
        .padding(.trailing, 13)
        .padding(.vertical, 9)
        .frame(minHeight: 44)
    }
}

/// 一行里只有开关
struct SwitchRow: View {
    let title: String
    var caption: String? = nil
    @Binding var isOn: Bool

    var body: some View {
        SettingsRow(title: title, caption: caption) {
            Toggle("", isOn: $isOn).toggleStyle(GlassSwitchStyle()).labelsHidden()
        }
    }
}

// MARK: - 侧栏的列表、滚动条

/// 从上往下一行行、选中一行的列表：选中的那行下面垫着和工具栏一样的滑块（SlidingSelection）
struct SelectionList<Rows: View>: NSViewRepresentable {
    let rowHeight: CGFloat
    let index: Int
    @ViewBuilder let rows: Rows

    func makeNSView(context: Context) -> SelectionListView<Rows> { SelectionListView(rows: rows, rowHeight: rowHeight, index: index) }
    func updateNSView(_ view: SelectionListView<Rows>, context: Context) { view.update(rows: rows, index: index) }
}

final class SelectionListView<Rows: View>: NSView {
    private let host: NSHostingView<Rows>
    private let selection = SlidingSelection()
    private let rowHeight: CGFloat
    private var index: Int

    init(rows: Rows, rowHeight: CGFloat, index: Int) {
        host = NSHostingView(rootView: rows)
        self.rowHeight = rowHeight
        self.index = index
        super.init(frame: .zero)
        wantsLayer = true
        layer?.masksToBounds = false
        addSubview(selection)
        addSubview(host)
        selection.contents = { [weak self] in self.map { [$0.host] } ?? [] }
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    /// 从上往下第 index 行（滑块要求父视图的坐标是从下往上的）
    private var slot: CGRect {
        CGRect(x: 0, y: bounds.maxY - CGFloat(index + 1) * rowHeight, width: bounds.width, height: rowHeight).insetBy(dx: 0, dy: 1)
    }

    func update(rows: Rows, index: Int) {
        host.rootView = rows
        guard index != self.index else { return }
        self.index = index
        host.layoutSubtreeIfNeeded()   // 滑块经过时放大的是换好颜色的字
        selection.move(to: slot)
    }

    override func layout() {
        super.layout()
        guard host.frame != bounds else { return }
        host.frame = bounds
        selection.move(to: slot, animated: false)
    }
}

/// 放在滚动内容的背景里：滚动条只在滚动时浮出来一根细条。
/// 接着鼠标时系统默认一直显示一条带底色的粗滚动条，压在玻璃上很突兀
struct OverlayScrollers: NSViewRepresentable {
    func makeNSView(context: Context) -> NSView { Probe() }
    func updateNSView(_ view: NSView, context: Context) {}

    private final class Probe: NSView {
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            NotificationCenter.default.removeObserver(self)
            guard window != nil else { return }
            apply()
            // 插拔鼠标、窗口刚打开时系统会改回粗的：等它改完再设一次
            NotificationCenter.default.addObserver(self, selector: #selector(applyLater),
                                                   name: NSScroller.preferredScrollerStyleDidChangeNotification, object: nil)
            applyLater()
        }

        @objc private func applyLater() { DispatchQueue.main.async { [weak self] in self?.apply() } }
        private func apply() { enclosingScrollView?.scrollerStyle = .overlay }
    }
}
