//
//  SceneRecorder.swift
//  wallhaven
//
//  「转为视频」时录制原生引擎的画面：逐帧向引擎要原始像素，按实际到达时间写成 HEVC。
//

import AVFoundation
import CoreVideo

/// 编码和内存拷贝都在自己的队列上，不占用主线程
nonisolated final class SceneRecorder: @unchecked Sendable {
    private let queue = DispatchQueue(label: "com.roayc.wallhaven.scene-recorder", qos: .userInitiated)
    private let writer: AVAssetWriter
    private var input: AVAssetWriterInput?
    private var adaptor: AVAssetWriterInputPixelBufferAdaptor?
    private var lastTime = CMTime.negativeInfinity
    private(set) var frameCount = 0

    init(output: URL) throws {
        try? FileManager.default.removeItem(at: output)
        writer = try AVAssetWriter(outputURL: output, fileType: .mp4)
    }

    /// seconds：相对录制开始的时间。编码跟不上时丢掉这一帧，返回 false
    func append(_ frame: SceneFrame, at seconds: Double) async throws -> Bool {
        try await withCheckedThrowingContinuation { continuation in
            queue.async { continuation.resume(with: Result { try self.write(frame, at: seconds) }) }
        }
    }

    private func write(_ frame: SceneFrame, at seconds: Double) throws -> Bool {
        if input == nil { try start(width: frame.width, height: frame.height) }
        guard writer.status == .writing, let input, let pool = adaptor?.pixelBufferPool else { throw writer.error ?? WallpaperBaker.BakeError.recording }
        let time = CMTime(seconds: seconds, preferredTimescale: 600)
        guard input.isReadyForMoreMediaData, time > lastTime else { return false }
        var created: CVPixelBuffer?
        guard CVPixelBufferPoolCreatePixelBuffer(nil, pool, &created) == kCVReturnSuccess, let buffer = created,
              CVPixelBufferGetWidth(buffer) == frame.width, CVPixelBufferGetHeight(buffer) == frame.height else { throw WallpaperBaker.BakeError.recording }
        CVPixelBufferLockBaseAddress(buffer, [])
        defer { CVPixelBufferUnlockBaseAddress(buffer, []) }
        guard let base = CVPixelBufferGetBaseAddress(buffer) else { throw WallpaperBaker.BakeError.recording }
        let stride = CVPixelBufferGetBytesPerRow(buffer), row = frame.width * 4
        frame.pixels.withUnsafeBytes { source in
            for line in 0..<frame.height { memcpy(base + line * stride, source.baseAddress! + line * row, row) }
        }
        guard adaptor?.append(buffer, withPresentationTime: time) == true else { throw writer.error ?? WallpaperBaker.BakeError.recording }
        lastTime = time
        frameCount += 1
        return true
    }

    private func start(width: Int, height: Int) throws {
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.hevc, AVVideoWidthKey: width, AVVideoHeightKey: height,
            AVVideoCompressionPropertiesKey: [AVVideoAverageBitRateKey: 40_000_000, AVVideoExpectedSourceFrameRateKey: 30]
        ])
        input.expectsMediaDataInRealTime = true
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String: width, kCVPixelBufferHeightKey as String: height
        ])
        writer.add(input)
        guard writer.startWriting() else { throw writer.error ?? WallpaperBaker.BakeError.recording }
        writer.startSession(atSourceTime: .zero)
        self.input = input
        self.adaptor = adaptor
    }

    func finish() async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            queue.async {
                guard let input = self.input, self.frameCount > 1 else {
                    self.writer.cancelWriting()
                    continuation.resume(throwing: WallpaperBaker.BakeError.recording)
                    return
                }
                input.markAsFinished()
                self.writer.finishWriting {
                    continuation.resume(with: self.writer.status == .completed ? .success(()) : .failure(self.writer.error ?? WallpaperBaker.BakeError.recording))
                }
            }
        }
    }

    func cancel() { queue.async { if self.writer.status == .writing { self.writer.cancelWriting() } } }
}

/// 引擎交回的一帧，BGRA，行间没有填充
nonisolated struct SceneFrame: Sendable {
    let pixels: Data
    let width: Int
    let height: Int

    init?(info: [AnyHashable: Any]?) {
        guard let pixels = info?["pixels"] as? Data, let width = info?["width"] as? Int, let height = info?["height"] as? Int,
              info?["bgra"] as? Bool == true, width > 0, height > 0, pixels.count >= width * height * 4 else { return nil }
        self.pixels = pixels
        self.width = width
        self.height = height
    }
}
