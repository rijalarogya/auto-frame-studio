@preconcurrency import AVFoundation
import FrameCore
import FrameEngine
import Testing

struct LayerExportTests {
  @Test func independentLiftKeepsDurationAndMutesOnlyMatchingAudio() async throws {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".afstudio")
    defer { try? FileManager.default.removeItem(at: url) }
    var (pkg, manifest) = try await SyntheticTakeGenerator.createTake(in: url, flashTimes: [0.25, 1.25])
    var timeline = manifest.loadTimeline()
    var layers = timeline.layers
    layers.linked = false
    layers.split(.camera, at: 1, in: timeline)
    layers.toggleLift(layers.clips(.camera, in: timeline)[0], in: timeline)
    timeline.layers = layers
    manifest.saveTimeline(timeline)
    try pkg.saveManifest(manifest)
    let rendered = try await ExportEngine().export(package: pkg, manifest: pkg.loadManifest(), request: ExportRequest(resolution: .p720))
    let asset = AVURLAsset(url: rendered.outputURL)
    let duration = try await asset.load(.duration)
    #expect(abs(duration.seconds - 2) < 0.1)
    let reader = try AVAssetReader(asset: asset)
    let tracks = try await asset.loadTracks(withMediaType: .audio)
    let output = AVAssetReaderTrackOutput(track: try #require(tracks.first), outputSettings: [
      AVFormatIDKey: kAudioFormatLinearPCM, AVLinearPCMBitDepthKey: 16,
      AVLinearPCMIsFloatKey: false, AVLinearPCMIsNonInterleaved: false
    ])
    reader.add(output)
    try #require(reader.startReading())
    var peaks = [0, 0]
    while let sample = output.copyNextSampleBuffer(), let data = sample.dataBuffer {
      let t = sample.presentationTimeStamp.seconds
      guard abs(t - 0.25) < 0.15 || abs(t - 1.25) < 0.15 else { continue }
      var pcm = [Int16](repeating: 0, count: data.dataLength / 2)
      _ = pcm.withUnsafeMutableBytes { CMBlockBufferCopyDataBytes(data, atOffset: 0, dataLength: data.dataLength, destination: $0.baseAddress!) }
      let i = t < 1 ? 0 : 1
      peaks[i] = max(peaks[i], pcm.map { abs(Int($0)) }.max() ?? 0)
    }
    #expect(peaks[0] < 100)
    #expect(peaks[1] > 1000)
    let first = try await SyntheticScreenRecorder.extractFrame(from: rendered.outputURL, at: 0.5)
    let second = try await SyntheticScreenRecorder.extractFrame(from: rendered.outputURL, at: 1.5)
    func blue(_ frame: CGImage) throws -> Int {
      let patch = try #require(frame.cropping(to: CGRect(x: 100, y: 1180, width: 4, height: 4)))
      var pixel = [UInt8](repeating: 0, count: 4)
      let context = try #require(CGContext(data: &pixel, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
        space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
      context.draw(patch, in: CGRect(x: 0, y: 0, width: 1, height: 1))
      return Int(pixel[2])
    }
    #expect(try blue(first) < 45)
    #expect(try blue(second) > 65)
  }
}
