// Writes a ~60 MB 1080p H.264 video (noisy frames keep the bitrate high) so the
// "Large Videos" category and the compressor can be QA'd on the simulator.
//   swift tools/make-large-video.swift <out.mp4>
import AVFoundation
import CoreVideo
import Foundation

let out = URL(fileURLWithPath: CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "large.mp4")
try? FileManager.default.removeItem(at: out)

let w = 1920, h = 1080, fps: Int32 = 30, seconds = 40
let writer = try! AVAssetWriter(outputURL: out, fileType: .mp4)
let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
    AVVideoCodecKey: AVVideoCodecType.h264,
    AVVideoWidthKey: w,
    AVVideoHeightKey: h,
    AVVideoCompressionPropertiesKey: [AVVideoAverageBitRateKey: 14_000_000],
])
let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
    kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
    kCVPixelBufferWidthKey as String: w,
    kCVPixelBufferHeightKey as String: h,
])
writer.add(input)
writer.startWriting()
writer.startSession(atSourceTime: .zero)

var seed: UInt32 = 12345
for frame in 0..<(Int(fps) * seconds) {
    while !input.isReadyForMoreMediaData { usleep(1000) }
    var pb: CVPixelBuffer?
    CVPixelBufferPoolCreatePixelBuffer(nil, adaptor.pixelBufferPool!, &pb)
    let buffer = pb!
    CVPixelBufferLockBaseAddress(buffer, [])
    let base = CVPixelBufferGetBaseAddress(buffer)!.assumingMemoryBound(to: UInt32.self)
    let stride = CVPixelBufferGetBytesPerRow(buffer) / 4
    for y in 0..<h {
        for x in 0..<w {
            seed = seed &* 1664525 &+ 1013904223
            let band = UInt32((x + frame * 8) % 255)
            base[y * stride + x] = (seed & 0x003F3F3F) | (band << 16) | 0xFF000000
        }
    }
    CVPixelBufferUnlockBaseAddress(buffer, [])
    adaptor.append(buffer, withPresentationTime: CMTime(value: CMTimeValue(frame), timescale: fps))
}
input.markAsFinished()
let done = DispatchSemaphore(value: 0)
writer.finishWriting { done.signal() }
done.wait()
let size = (try? FileManager.default.attributesOfItem(atPath: out.path)[.size] as? Int) ?? 0
print("wrote \(out.path) \(size / 1_000_000) MB status=\(writer.status.rawValue)")
