import AVFoundation
import Synchronization
import Testing
@testable import Velos

/// 录屏结尾画面静止时，那一段也要有画面；导出 GIF 不在录屏旁边留半成品
struct RecordingEndTests {
    private func seconds(_ value: Double) -> CMTime { CMTime(seconds: value, preferredTimescale: 600) }

    @Test func 结尾静止时补一帧_放在结尾前一帧() throws {
        let time = try #require(ScreenRecorder.closingFrameTime(last: seconds(1.6), end: seconds(6.6), fps: 60))
        #expect(abs(time.seconds - (6.6 - 1.0 / 60)) < 0.001)
    }

    @Test func 刚写过一帧就停_不补() {
        #expect(ScreenRecorder.closingFrameTime(last: seconds(1.6), end: seconds(1.62), fps: 60) == nil)
        #expect(ScreenRecorder.closingFrameTime(last: seconds(1.6), end: seconds(1.5), fps: 60) == nil)
    }

    /// 一段 64×64 的录屏：在这几个时刻各有一帧
    private func record(to url: URL, frames: [CMTime], end: CMTime) async throws {
        let writer = try AVAssetWriter(outputURL: url, fileType: .mp4)
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [AVVideoCodecKey: AVVideoCodecType.h264,
                                                                           AVVideoWidthKey: 64, AVVideoHeightKey: 64])
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: nil)
        writer.add(input)
        #expect(writer.startWriting())
        writer.startSession(atSourceTime: .zero)
        var buffer: CVPixelBuffer?
        CVPixelBufferCreate(nil, 64, 64, kCVPixelFormatType_32BGRA, nil, &buffer)
        let pixels = try #require(buffer)
        for time in frames {
            while !input.isReadyForMoreMediaData { try await Task.sleep(for: .milliseconds(5)) }
            #expect(adaptor.append(pixels, withPresentationTime: time))
        }
        input.markAsFinished()
        writer.endSession(atSourceTime: end)
        await writer.finishWriting()
    }

    /// 只靠 endSession 时系统不会把最后一帧延长到结尾；补一帧就会。系统哪天改了，这里会知道
    @Test func 补了一帧_画面和声音一样长() async throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("velos-end-\(UUID().uuidString).mp4")
        defer { try? FileManager.default.removeItem(at: url) }
        let end = seconds(5), closing = try #require(ScreenRecorder.closingFrameTime(last: seconds(0.1), end: end, fps: 60))
        try await record(to: url, frames: [seconds(0), seconds(0.1), closing], end: end)
        let track = try #require(try await AVURLAsset(url: url).loadTracks(withMediaType: .video).first)
        #expect(abs(try await track.load(.timeRange).duration.seconds - 5) < 0.02)
    }

    /// 导出到一半 App 被关掉的话，录屏旁边会留下一个谁都不认识的隐藏文件：所以半成品一直放在别处
    @Test func 导出GIF时_录屏旁边没有半成品() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("velos-gif-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let video = folder.appendingPathComponent("录屏.mp4")
        try await record(to: video, frames: (0..<20).map { seconds(Double($0) / 10) }, end: seconds(2))
        let seen = Mutex<Set<String>>([])
        let gif = try await GIFExporter.export(video: video) { _ in
            let names = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
            seen.withLock { $0.formUnion(names) }
        }
        #expect(seen.withLock { $0 } == ["录屏.mp4"])
        #expect(try FileManager.default.contentsOfDirectory(atPath: folder.path).sorted() == ["录屏.gif", "录屏.mp4"])
        #expect(gif.lastPathComponent == "录屏.gif")
    }
}
