import AVFoundation
import Testing
@testable import Velos

/// 系统把麦克风的声音按声卡原来的样子交给录屏：有几个输入口、采样率多少，各种各样
struct MicrophoneFormatTests {
    /// 一段麦克风声音，value 给出第几个采样、第几个口的音量
    private func sample(frames: Int, channels: Int = 1, rate: Double = 48_000, value: (Int, Int) -> Float) throws -> CMSampleBuffer {
        var stream = AudioStreamBasicDescription(mSampleRate: rate, mFormatID: kAudioFormatLinearPCM,
                                                 mFormatFlags: kAudioFormatFlagIsFloat | kAudioFormatFlagIsPacked,
                                                 mBytesPerPacket: UInt32(4 * channels), mFramesPerPacket: 1, mBytesPerFrame: UInt32(4 * channels),
                                                 mChannelsPerFrame: UInt32(channels), mBitsPerChannel: 32, mReserved: 0)
        var format: CMAudioFormatDescription?
        CMAudioFormatDescriptionCreate(allocator: nil, asbd: &stream, layoutSize: 0, layout: nil, magicCookieSize: 0, magicCookie: nil,
                                       extensions: nil, formatDescriptionOut: &format)
        let samples: [Float] = (0..<frames * channels).map { value($0 / channels, $0 % channels) }
        let block = try CMBlockBuffer(length: samples.count * 4, flags: .assureMemoryNow)
        try samples.withUnsafeBytes { try block.replaceDataBytes(with: $0) }
        return try CMSampleBuffer(dataBuffer: block, formatDescription: try #require(format), numSamples: frames,
                                  presentationTimeStamp: .zero, packetDescriptions: [])
    }

    /// 录一段，返回左右声道
    private func record(seconds: Double, _ feed: (AudioMixer) throws -> Void) throws -> (left: [Float], right: [Float]) {
        var mixed: [Float] = []
        let mixer = try AudioMixer(startTime: .zero, sources: [.microphone]) { buffer in
            try? buffer.withAudioBufferList { list, _ in
                for part in list { mixed += UnsafeRawBufferPointer(start: part.mData, count: Int(part.mDataByteSize)).bindMemory(to: Float.self) }
            }
        }
        try feed(mixer)
        mixer.flush(final: true, until: CMTime(seconds: seconds, preferredTimescale: 48_000))
        return (stride(from: 0, to: mixed.count, by: 2).map { mixed[$0] }, stride(from: 1, to: mixed.count, by: 2).map { mixed[$0] })
    }

    /// 外接声卡常有 4 个、18 个输入口：第 1、2 个口录成左右声道，后面的（常是电脑自己的声音）不混进来
    @Test(arguments: [1, 2, 4, 18]) func 几个输入口的声卡都录得进去(channels: Int) throws {
        let volumes: [Float] = [0.1, 0.2] + Array(repeating: 0.9, count: 16)
        let (left, right) = try record(seconds: 1024 / 48_000) { mixer in
            mixer.add(try sample(frames: 1024, channels: channels) { _, channel in volumes[channel] }, from: .microphone, at: .zero)
        }
        #expect(left.count == 1024)
        #expect(left.allSatisfy { abs($0 - 0.1) < 0.001 })
        #expect(right.allSatisfy { abs($0 - (channels == 1 ? 0.1 : 0.2)) < 0.001 })
    }

    /// 一段接一段地录一个平滑的音：相邻两个采样只会差一点点；接缝处空一个、叠一个就会突然跳一下
    @Test(arguments: [48_000.0, 44_100, 96_000, 24_000, 16_000], [0.0, 60, -60])
    func 一段段接起来没有哒哒声(rate: Double, driftPPM: Double) throws {
        for frames in [160, 480, 512, 1024] {
            let (left, _) = try record(seconds: 1) { mixer in
                for index in stride(from: 0, to: Int(rate), by: frames) {
                    let part = try sample(frames: frames, rate: rate) { i, _ in Float(sin(Double(index + i) / rate * 2 * .pi * 220) * 0.5) }
                    // 声卡的钟和电脑的不会完全一样快
                    let time = Double(index) / rate * (1 + driftPPM / 1_000_000)
                    mixer.add(part, from: .microphone, at: CMTime(seconds: time, preferredTimescale: 1_000_000_000))
                }
            }
            let jump = zip(left[4800..<45_000], left[4801...45_000]).map { abs($0 - $1) }.max() ?? 1
            #expect(jump < 0.04, "一段 \(frames) 个采样")   // 这个音本身相邻最多差 0.0144
        }
    }
}
