import AppKit
import SwiftUI

// 玻璃在 SwiftUI 里的写法（设置窗口、翻译结果窗口用）：颜色、按钮和卡片的底、开关、分段选择、下拉、窗口背景。
// 样子和 AppKit 那边的工具栏是同一套，画玻璃的也是同一份（见 GlassStyle.swift）

// MARK: - 配色

/// 设置窗口、翻译结果窗口（SwiftUI）的配色，和 AppKit 界面共用 Palette
extension Color {
    /// 杏色：开着的开关、主按钮
    static let accent = Color(nsColor: Palette.accent)
    /// 深一点的杏色：选中的图标和文字
    static let accentInk = Color(nsColor: Palette.accentInk)
    /// 珊瑚红：有问题的状态
    static let hot = Color(nsColor: Palette.hot)
    /// 文字和图标
    static let ink = Color(nsColor: Palette.ink)
    static let inkSecondary = Color(nsColor: Palette.secondaryInk)
    static let hover = Color(nsColor: Palette.hover)
    /// 卡片里的分隔线
    static let hairline = Color(white: 0, opacity: 0.07)
    /// 还没译好时占位的灰条
    static let track = Color(white: 0, opacity: 0.07)
}

// MARK: - 玻璃

extension View {
    /// 按钮的底：一块带颜色的胶囊玻璃，按下时暗一点（和工具栏的「完成」一样）
    func glassButton(_ color: NSColor, isPressed: Bool) -> some View {
        background(CapsulePlate(color: isPressed ? color.blended(withFraction: 0.18, of: .black) ?? color : color))
    }

    /// 卡片：一块鼓起来的玻璃，斜边、高光和影子跟工具栏一样
    func glassCard(cornerRadius: CGFloat) -> some View { background(CardGlass(cornerRadius: cornerRadius)) }

    /// 输入框、分段选择的轨道、小标签的底：淡淡的灰色玻璃。cornerRadius 是 nil 时是胶囊形
    func glassWell(cornerRadius: CGFloat? = nil) -> some View { background(WellGlass(cornerRadius: cornerRadius)) }
}

private struct WellGlass: NSViewRepresentable {
    let cornerRadius: CGFloat?
    func makeNSView(context: Context) -> GlassBead { GlassBead(color: GlassTrack.gray, frost: GlassBead.wellFrost, cornerRadius: cornerRadius) }
    func updateNSView(_ view: GlassBead, context: Context) {}
}

private struct CardGlass: NSViewRepresentable {
    let cornerRadius: CGFloat
    func makeNSView(context: Context) -> GlassPlate { GlassPlate(cornerRadius: cornerRadius, blending: nil) }
    func updateNSView(_ view: GlassPlate, context: Context) {}
}

private struct CapsulePlate: NSViewRepresentable {
    let color: NSColor
    func makeNSView(context: Context) -> GlassPlate { GlassPlate(color: color, blending: nil) }
    func updateNSView(_ view: GlassPlate, context: Context) { view.color = color }
}

// MARK: - 控件

/// 开关（LiquidSwitch）
struct GlassSwitchStyle: ToggleStyle {
    func makeBody(configuration: Configuration) -> some View {
        GlassSwitch(isOn: configuration.$isOn)
    }
}

private struct GlassSwitch: NSViewRepresentable {
    @Binding var isOn: Bool

    func makeNSView(context: Context) -> LiquidSwitch {
        let view = LiquidSwitch()
        view.set(isOn, animated: false)
        return view
    }

    func updateNSView(_ view: LiquidSwitch, context: Context) {
        view.action = { isOn.toggle() }
        view.isEnabled = context.environment.isEnabled
        view.set(isOn, animated: view.window != nil)
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: LiquidSwitch, context: Context) -> CGSize? { LiquidSwitch.size }
}

/// 分段选择：凹下去的轨道上，选中的那一段是会滑动的玻璃 + 杏色的字（和工具栏里选中的工具一样）
struct GlassSegmented<Value: Hashable>: View {
    let options: [(value: Value, title: String)]
    @Binding var selection: Value
    /// 每一段的宽度（让同一页里的分段控件对齐）
    var segmentWidth: CGFloat = 62

    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        Segments(titles: options.map(\.title), index: options.firstIndex { $0.value == selection } ?? 0) { selection = options[$0].value }
            .frame(width: segmentWidth * CGFloat(options.count) - 4, height: 22)
            .padding(2)
            .glassWell()
            .opacity(isEnabled ? 1 : 0.45)
    }
}

private struct Segments: NSViewRepresentable {
    let titles: [String]
    let index: Int
    let onSelect: (Int) -> Void

    func makeNSView(context: Context) -> SegmentedPill {
        let view = SegmentedPill(titles: titles, help: nil, font: .systemFont(ofSize: 12, weight: .medium))
        view.selectedIndex = index
        return view
    }

    func updateNSView(_ view: SegmentedPill, context: Context) {
        view.onSelect = onSelect
        view.isEnabled = context.environment.isEnabled
        view.selectedIndex = index
    }
}

/// 玻璃胶囊按钮；prominent 为杏色
struct CapsuleButtonStyle: ButtonStyle {
    var prominent = false
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 12, weight: .medium))
            .foregroundStyle(prominent ? Color.white : Color.ink)
            .padding(.horizontal, 12)
            .frame(height: 24)
            .glassButton(prominent ? Palette.accent : Palette.glass, isPressed: configuration.isPressed)
            .opacity(isEnabled ? 1 : 0.45)
            .contentShape(Capsule())
    }
}

/// 下拉选择：玻璃胶囊上写着现在选的，点开是系统菜单
struct GlassPopup<Items: View>: View {
    let title: String
    @ViewBuilder var items: Items

    var body: some View {
        Menu {
            items
        } label: {
            HStack(spacing: 5) {
                Text(title).lineLimit(1)
                Image(systemName: "chevron.down").font(.system(size: 8, weight: .bold)).foregroundStyle(Color.inkSecondary)
            }
        }
        .menuStyle(.button)
        .buttonStyle(CapsuleButtonStyle())
        .menuIndicator(.hidden)
        .fixedSize()
    }
}

// MARK: - 窗口

/// 窗口背景：一整块浅色玻璃（设置窗口、翻译结果窗口；编辑窗口直接用 GlassPlate.window）
struct GlassWindowBackground: View {
    var body: some View {
        WindowPlate()
            .ignoresSafeArea()
            .allowsHitTesting(false)
    }
}

private struct WindowPlate: NSViewRepresentable {
    func makeNSView(context: Context) -> GlassPlate { .window() }
    func updateNSView(_ view: GlassPlate, context: Context) {}
}
