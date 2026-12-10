import AppKit
import Carbon.HIToolbox
import SwiftUI

/// 开始录制前的 3 秒倒计时：录制区域中央只显示一个大数字 3 → 2 → 1，没有底板。
/// 粗圆体、杏色到珊瑚色的渐变，带柔和的投影，在深色、浅色的画面上都看得清；
/// 每个数字从小弹出来、稍微冲过头再回来，上一个放大淡出。
/// - Esc、录屏快捷键或点一下数字：取消
/// - Enter / 空格：跳过倒计时立即开始
/// 倒计时窗口在开始录制前就关闭，而且属于 Velos，不会出现在视频里。
@MainActor
final class RecordingCountdown: NSPanel {
    enum Outcome { case finished, cancelled }

    private let number = CountdownNumber()
    private var remaining: Int
    private var timer: Timer?
    private var completion: ((Outcome) -> Void)?
    private let hotkey: Hotkey
    private static let numberSize = CGSize(width: 220, height: 220)   // 留够旧数字放大淡出的地方
    /// 数字周围留出画投影的空间：要比投影的范围大，否则投影被窗口边缘截断
    private static let shadowInset: CGFloat = 30

    init(seconds: Int, region: CGRect, hotkey: Hotkey, completion: @escaping (Outcome) -> Void) {
        remaining = seconds
        self.hotkey = hotkey
        self.completion = completion
        let size = Self.numberSize
        let inset = Self.shadowInset
        let frame = CGRect(x: (region.midX - size.width / 2 - inset).rounded(), y: (region.midY - size.height / 2 - inset).rounded(),
                           width: size.width + inset * 2, height: size.height + inset * 2)
        super.init(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        level = .screenSaver
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle, .stationary]
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
        animationBehavior = .none

        let root = NSView(frame: CGRect(origin: .zero, size: frame.size))
        contentView = root
        let host = NSHostingView(rootView: CountdownNumberView(model: number) { [weak self] in self?.finish(.cancelled) })
        host.frame = root.bounds
        host.autoresizingMask = [.width, .height]
        root.addSubview(host)
    }

    override var canBecomeKey: Bool { true }

    /// 显示并开始倒数
    func run() {
        SoundEffects.warmUp()   // 第一声「3」不用等蓝牙耳机醒
        makeKeyAndOrderFront(nil)
        orderFrontRegardless()
        show(remaining)
        timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
    }

    private func tick() {
        remaining -= 1
        if remaining <= 0 {
            finish(.finished)
        } else {
            show(remaining)
        }
    }

    private func show(_ number: Int) {
        withAnimation(.spring(response: 0.42, dampingFraction: 0.58)) { self.number.value = number }
        SoundEffects.play(.countdown)   // 3、2、1 每个数字一声
    }

    /// 结束倒计时（完成或取消），关闭窗口后回调
    func finish(_ outcome: Outcome) {
        guard let completion else { return }
        self.completion = nil
        timer?.invalidate()
        timer = nil
        orderOut(nil)
        close()
        completion(outcome)
    }

    override func keyDown(with event: NSEvent) {
        let modifiers = event.modifierFlags.intersection([.control, .option, .shift, .command])
        switch Int(event.keyCode) {
        case kVK_Escape:
            finish(.cancelled)
        case kVK_Return, kVK_ANSI_KeypadEnter:
            finish(.finished)
        case kVK_Space where modifiers.isEmpty:
            finish(.finished)
        default:
            if hotkey.matches(event), !event.isARepeat { finish(.cancelled) }
        }
    }

    override func mouseDown(with event: NSEvent) {
        finish(.cancelled)
    }

    #if DEBUG
    var debugNumber: String { number.value.map(String.init) ?? "" }
    #endif
}

/// 倒计时现在显示几（nil：还没开始）
@MainActor
final class CountdownNumber: ObservableObject {
    @Published var value: Int?
}

/// 倒计时的数字：换数字时新的从小弹出来，旧的放大淡出
struct CountdownNumberView: View {
    @ObservedObject var model: CountdownNumber
    let onTap: () -> Void

    var body: some View {
        ZStack {
            if let value = model.value {
                Text("\(value)")
                    .font(.system(size: 128, weight: .heavy, design: .rounded))
                    .foregroundStyle(LinearGradient(colors: [Color(nsColor: WarmPalette.accent), Color(nsColor: WarmPalette.hot)],
                                                    startPoint: .top, endPoint: .bottom))
                    .shadow(color: .black.opacity(0.28), radius: 12, y: 4)
                    .id(value)
                    .transition(.asymmetric(insertion: .scale(scale: 0.4).combined(with: .opacity),
                                            removal: .scale(scale: 1.35).combined(with: .opacity)))
                    .onTapGesture(perform: onTap)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
