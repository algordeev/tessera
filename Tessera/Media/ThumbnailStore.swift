import UIKit
import AVFoundation
import Observation

/// Timeline thumbnails for videos and waveforms for music, generated in the background.
@MainActor
@Observable
final class ThumbnailStore {
    struct Strip {
        let interval: Double
        let images: [UIImage]
    }

    nonisolated static let waveRate: Double = 20   // waveform samples per second

    private(set) var strips: [UUID: Strip] = [:]
    private(set) var waveforms: [UUID: [Float]] = [:]
    @ObservationIgnored private var pending = Set<UUID>()

    func request(_ media: MediaItem) {
        guard media.kind == .video, strips[media.id] == nil, !pending.contains(media.id) else { return }
        pending.insert(media.id)
        let url = media.url, duration = media.duration, id = media.id
        Task {
            let strip = await Self.makeStrip(url: url, duration: duration)
            self.strips[id] = strip
        }
    }

    func requestWaveform(_ music: MusicTrack) {
        guard waveforms[music.id] == nil, !pending.contains(music.id) else { return }
        pending.insert(music.id)
        let url = music.url, id = music.id
        Task {
            let wave = await Task.detached { await Self.makeWaveform(url: url) }.value
            self.waveforms[id] = wave
        }
    }

    func image(for media: MediaItem, at t: Double) -> UIImage? {
        guard let strip = strips[media.id], !strip.images.isEmpty else { return nil }
        let i = min(max(Int(t / strip.interval), 0), strip.images.count - 1)
        return strip.images[i]
    }

    nonisolated static func makeStrip(url: URL, duration: Double) async -> Strip {
        let interval = max(0.5, duration / 80)
        let generator = AVAssetImageGenerator(asset: AVURLAsset(url: url))
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: 160, height: 160)
        let tolerance = CMTime(seconds: interval / 2, preferredTimescale: 600)
        generator.requestedTimeToleranceBefore = tolerance
        generator.requestedTimeToleranceAfter = tolerance

        var times: [CMTime] = []
        var t = 0.0
        while t < max(duration, 0.01) {
            times.append(CMTime(seconds: t, preferredTimescale: 600))
            t += interval
        }

        var pairs: [(Double, UIImage)] = []
        for await result in generator.images(for: times) {
            switch result {
            case let .success(requestedTime: requested, image: image, actualTime: _):
                pairs.append((requested.seconds, UIImage(cgImage: image)))
            case .failure:
                continue
            }
        }
        pairs.sort { $0.0 < $1.0 }
        return Strip(interval: interval, images: pairs.map(\.1))
    }

    /// Peak amplitude per 1/20 s, normalised to 0...1.
    nonisolated static func makeWaveform(url: URL) async -> [Float] {
        let asset = AVURLAsset(url: url)
        let track = try? await asset.loadTracks(withMediaType: .audio).first
        guard let track, let reader = try? AVAssetReader(asset: asset) else { return [] }

        let settings: [String: Any] = [
            AVFormatIDKey: kAudioFormatLinearPCM,
            AVLinearPCMBitDepthKey: 16,
            AVLinearPCMIsFloatKey: false,
            AVLinearPCMIsBigEndianKey: false,
            AVLinearPCMIsNonInterleaved: false,
        ]
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: settings)
        output.alwaysCopiesSampleData = false
        guard reader.canAdd(output) else { return [] }
        reader.add(output)
        guard reader.startReading() else { return [] }

        var result: [Float] = []
        var peak: Float = 0
        var counted = 0
        var window = 0

        while let buffer = output.copyNextSampleBuffer() {
            if window == 0,
               let desc = CMSampleBufferGetFormatDescription(buffer),
               let asbd = CMAudioFormatDescriptionGetStreamBasicDescription(desc)?.pointee {
                let channels = max(Int(asbd.mChannelsPerFrame), 1)
                window = max(Int(asbd.mSampleRate / waveRate) * channels, 1)
            }
            guard let block = CMSampleBufferGetDataBuffer(buffer) else { continue }
            let length = CMBlockBufferGetDataLength(block)
            var samples = [Int16](repeating: 0, count: length / 2)
            samples.withUnsafeMutableBytes { raw in
                _ = CMBlockBufferCopyDataBytes(block, atOffset: 0, dataLength: length, destination: raw.baseAddress!)
            }
            for s in samples {
                peak = max(peak, abs(Float(s)) / 32768)
                counted += 1
                if counted >= window {
                    result.append(peak)
                    peak = 0
                    counted = 0
                }
            }
        }
        if counted > 0 { result.append(peak) }
        let top = result.max() ?? 1
        return top > 0 ? result.map { $0 / top } : result
    }
}
