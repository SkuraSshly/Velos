// 截图、晾衣绳的声音照 Tendedero 的网站（https://tendedero.app，js/util.js 的 sound；作者 Alejandro Buján，
// Tendedero 以 MIT 许可证开源，见 THIRD_PARTY_NOTICES.md）：不用声音文件，当场合成——
// 快门是两小段滤过的噪声，「叮」是两个高音，拿下 / 删除是一段低沉的噪声加一个低音，发给别的 App 是两个上扬的音。
// 什么时候响也照网站：截图「咔嚓」后马上挂上绳「叮」；取下、删除、拖到废纸篓都是同一声；拖进别的 App「嗖」，拖进访达不响。
// 录屏倒计时、开始 / 结束（网站上没有）用系统的提示音。

import AVFoundation

/// 操作时的小声音（设置 › 通用 › 声音，默认开）。
///
/// 截图和晾衣绳的声音在第一次用到时合成（存在内存里重复用），录屏的用系统自带的声音；不打包任何音频文件。没开声音时什么都不做。
///
/// 用一个常驻的音频引擎放：每一声都新开一个播放的话，蓝牙耳机闲着时系统会让它的音频通道歇着，
/// 新开播放要先把通道叫醒，声音会晚好几百毫秒。所以引擎在要响之前就打开（warmUp：截图界面出来、
/// 放下晾衣绳、录屏倒计时开始时），一直开到闲了 10 秒再关；剩下的只有蓝牙本身的 0.15～0.3 秒。
/// 只放声音、不用麦克风，不会把耳机切到通话模式。引擎的操作都在一条后台队列上，不卡主线程的动画。
@MainActor
enum SoundEffects {
    enum Effect: CaseIterable {
        /// 截图完成：「咔嚓」
        case shutter
        /// 挂到晾衣绳上、撤销放回、钉在绳上：「叮」
        case hang
        /// 从晾衣绳上取下（✕、Delete、全部取下）
        case takeDown
        /// 删除文件、拖到程序坞的废纸篓上
        case trash
        /// 从绳上拖进别的 App（发过去）
        case send
        /// 录屏倒计时的每一秒（3、2、1）
        case countdown
        /// 开始录屏、结束录屏（这两声和倒计时不会出现在视频里）
        case recordStart, recordStop

        /// 合成的声音（48kHz 单声道采样）；系统自带的声音（倒计时、开始 / 结束录屏）是 nil
        fileprivate var samples: [Float]? {
            switch self {
            case .shutter: SynthesizedSound.shutter
            case .hang: SynthesizedSound.tink
            case .takeDown, .trash: SynthesizedSound.trash
            case .send: SynthesizedSound.send
            case .countdown, .recordStart, .recordStop: nil
            }
        }

        /// 系统自带的声音文件和音量
        fileprivate var systemFile: (path: String, volume: Float)? {
            let systemSounds = "/System/Library/Components/CoreAudio.component/Contents/SharedSupport/SystemSounds/system/"
            switch self {
            case .shutter, .hang, .takeDown, .trash, .send: return nil
            case .countdown: return ("/System/Library/Sounds/Morse.aiff", 0.3)
            case .recordStart: return (systemSounds + "begin_record.caf", 0.6)
            case .recordStop: return (systemSounds + "end_record.caf", 0.6)
            }
        }
    }

    /// 放了一声合成的声音（48kHz 单声道采样）。录屏时由录屏接上，把这一声混进音轨，录完摘掉
    static var onSynthesizedSound: (([Float]) -> Void)?

    static func play(_ effect: Effect) {
        guard Preferences.shared.soundEffects else { return }
        let samples = SoundPlayer.shared.play(effect)
        if let samples { onSynthesizedSound?(samples) }
    }

    /// 马上可能要响了：先把音频通道打开（蓝牙耳机不用等它醒）。没开声音时什么都不做
    static func warmUp() {
        guard Preferences.shared.soundEffects else { return }
        SoundPlayer.shared.warmUp()
    }
}

/// 常驻的音频引擎：每种声音一个播放器（几声能叠着放），声音第一次用到时准备好，之后重复用
private final class SoundPlayer: @unchecked Sendable {
    static let shared = SoundPlayer()

    /// 闲了这么久就关掉引擎（不一直占着耳机、不费电）
    private static let idleTimeout: TimeInterval = 10

    private let engine = AVAudioEngine()
    private let queue = DispatchQueue(label: "local.velos.sounds", qos: .userInitiated)
    /// 每种声音：播放器（叠着放时轮流用）和它的声音
    private var voices: [SoundEffects.Effect: (players: [AVAudioPlayerNode], buffer: AVAudioPCMBuffer, next: Int)] = [:]
    /// 合成声音的采样（录屏时混进音轨用）；只在主线程读写
    @MainActor private var synthesized: [SoundEffects.Effect: [Float]] = [:]
    private var stopWork: DispatchWorkItem?

    /// 放一声；返回合成声音的采样（系统声音返回 nil）
    @MainActor func play(_ effect: SoundEffects.Effect) -> [Float]? {
        var samples = synthesized[effect]
        if samples == nil, let made = effect.samples {
            samples = made
            synthesized[effect] = made
        }
        let source = samples
        queue.async { self.start(effect, samples: source) }
        return samples
    }

    @MainActor func warmUp() {
        queue.async {
            self.ensureRunning()
            self.scheduleStop()
        }
    }

    // MARK: - 后台队列

    private func start(_ effect: SoundEffects.Effect, samples: [Float]?) {
        guard var voice = voices[effect] ?? makeVoice(effect, samples: samples) else { return }
        guard ensureRunning() else { return }
        let player = voice.players[voice.next]
        voice.next = (voice.next + 1) % voice.players.count
        voices[effect] = voice
        player.stop()
        player.scheduleBuffer(voice.buffer, at: nil)
        player.play()
        scheduleStop()
    }

    /// 准备一种声音：读进内存，接上三个播放器（同一声连着响时轮流用，互不打断）
    private func makeVoice(_ effect: SoundEffects.Effect, samples: [Float]?) -> (players: [AVAudioPlayerNode], buffer: AVAudioPCMBuffer, next: Int)? {
        var volume: Float = 1
        let buffer: AVAudioPCMBuffer
        if let samples {
            guard let format = AVAudioFormat(standardFormatWithSampleRate: SynthesizedSound.sampleRate, channels: 1),
                  let pcm = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(samples.count)) else { return nil }
            pcm.frameLength = pcm.frameCapacity
            samples.withUnsafeBufferPointer { pcm.floatChannelData![0].update(from: $0.baseAddress!, count: samples.count) }
            buffer = pcm
        } else if let system = effect.systemFile {
            guard let file = try? AVAudioFile(forReading: URL(fileURLWithPath: system.path)),
                  let pcm = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(file.length)),
                  (try? file.read(into: pcm)) != nil else { return nil }
            buffer = pcm
            volume = system.volume
        } else {
            return nil
        }
        let players = (0..<3).map { _ in
            let player = AVAudioPlayerNode()
            engine.attach(player)
            engine.connect(player, to: engine.mainMixerNode, format: buffer.format)
            player.volume = volume
            return player
        }
        let voice = (players: players, buffer: buffer, next: 0)
        voices[effect] = voice
        return voice
    }

    /// 引擎开着（换了耳机、蓝牙断开重连后系统会把它停掉，这里再开）
    @discardableResult
    private func ensureRunning() -> Bool {
        if engine.isRunning { return true }
        _ = engine.mainMixerNode   // 没有任何播放器时也要有输出，才开得起来
        do {
            try engine.start()
            return true
        } catch {
            Log.capture.error("声音：打开音频引擎失败 \(error.localizedDescription, privacy: .public)")
            return false
        }
    }

    /// 最后一次用到后 10 秒关掉引擎
    private func scheduleStop() {
        stopWork?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.engine.pause() }
        stopWork = work
        queue.asyncAfter(deadline: .now() + Self.idleTimeout, execute: work)
    }
}

/// 照 Tendedero 网站的 Web Audio 做法合成的声音：同样的频率、长短、音量和滤波，算成 48kHz 单声道的采样
///（放的时候交给 SoundPlayer；录屏时同样的采样直接混进音轨）
enum SynthesizedSound {
    static let sampleRate = 48_000.0   // 和浏览器里 Web Audio 默认的一样

    /// 快门：一小段 2600 Hz 附近的噪声，75 毫秒后再一段 1800 Hz 附近的
    static var shutter: [Float] {
        make(length: 0.16) { mix in
            mix.noise(duration: 0.05, gain: 0.22, frequency: 2600)
            mix.noise(duration: 0.07, gain: 0.18, frequency: 1800, at: 0.075)
        }
    }

    /// 叮：E7（2637 Hz）加上高五度的泛音
    static var tink: [Float] {
        make(length: 0.25) { mix in
            mix.tone(frequency: 2637, duration: 0.22, gain: 0.05)
            mix.tone(frequency: 3951, duration: 0.12, gain: 0.018)
        }
    }

    /// 拿下、删除：一段 900 Hz 附近的噪声，稍后一个低沉的三角波
    static var trash: [Float] {
        make(length: 0.3) { mix in
            mix.noise(duration: 0.28, gain: 0.12, frequency: 900)
            mix.tone(frequency: 180, duration: 0.2, gain: 0.03, wave: .triangle, at: 0.04)
        }
    }

    /// 发过去：两个上扬的音（A5、E6）
    static var send: [Float] {
        make(length: 0.2) { mix in
            mix.tone(frequency: 880, duration: 0.08, gain: 0.04)
            mix.tone(frequency: 1320, duration: 0.12, gain: 0.035, at: 0.06)
        }
    }

    // MARK: - 合成

    enum Wave { case sine, triangle }

    struct Mix {
        var samples: [Float]
        /// 固定种子的噪声：每次合成出来的都一样
        var seed: UInt64 = 0x5EED

        /// 一个音：4 毫秒升到 gain，再按指数衰减，duration 秒时降到万分之一
        mutating func tone(frequency: Double, duration: Double, gain: Double, wave: Wave = .sine, at start: Double = 0) {
            let attack = 0.004
            let first = Int(start * sampleRate)
            let count = Int((duration + 0.02) * sampleRate)
            for i in 0..<count where first + i < samples.count {
                let t = Double(i) / sampleRate
                let level: Double
                if t < attack {
                    level = gain * t / attack
                } else if t < duration {
                    level = gain * pow(0.0001 / gain, (t - attack) / (duration - attack))
                } else {
                    level = 0.0001
                }
                let phase = frequency * t
                let value: Double = switch wave {
                case .sine: sin(2 * .pi * phase)
                case .triangle: 4 * abs(phase - (phase + 0.5).rounded(.down)) - 1
                }
                samples[first + i] += Float(value * level)
            }
        }

        /// 一段噪声：越往后越轻（(1 - 进度)³），再经过 frequency 附近的带通滤波（Q 0.9）
        mutating func noise(duration: Double, gain: Double, frequency: Double, at start: Double = 0) {
            let count = Int((sampleRate * duration).rounded(.up))
            let first = Int(start * sampleRate)
            // 带通滤波器的系数（和 Web Audio 的 BiquadFilter「bandpass」同一种）
            let w0 = 2 * Double.pi * frequency / sampleRate
            let alpha = sin(w0) / (2 * 0.9)
            let a0 = 1 + alpha
            let b0 = alpha / a0, b2 = -alpha / a0, a1 = -2 * cos(w0) / a0, a2 = (1 - alpha) / a0
            var x1 = 0.0, x2 = 0.0, y1 = 0.0, y2 = 0.0
            // 噪声放完以后滤波器还会响一小会儿，一起算进去
            for i in 0..<(count + Int(0.03 * sampleRate)) where first + i < samples.count {
                var x = 0.0
                if i < count {
                    seed = seed &* 6364136223846793005 &+ 1442695040888963407
                    let random = Double(seed >> 11) / Double(1 << 53) * 2 - 1
                    x = random * pow(1 - Double(i) / Double(count), 3)
                }
                let y = b0 * x + b2 * x2 - a1 * y1 - a2 * y2
                x2 = x1; x1 = x; y2 = y1; y1 = y
                samples[first + i] += Float(y * gain)
            }
        }
    }

    private static func make(length: Double, _ build: (inout Mix) -> Void) -> [Float] {
        var mix = Mix(samples: [Float](repeating: 0, count: Int(length * sampleRate)))
        build(&mix)
        return mix.samples
    }
}
