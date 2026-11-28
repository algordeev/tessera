import AVFoundation
import CoreImage

enum CompositionBuilder {
    static func cm(_ seconds: Double) -> CMTime {
        CMTime(seconds: seconds, preferredTimescale: 600)
    }

    /// Lays clips onto a composition track at their timeline positions, filling gaps with empty edits
    /// and stretching or squeezing each clip by its speed.
    static func insert(clips: [Clip], source: AVAssetTrack, into track: AVMutableCompositionTrack, sourceDuration: Double) throws {
        var cursor = CMTime.zero
        for clip in clips.sorted(by: { $0.timelineStart < $1.timelineStart }) {
            let s = max(0, clip.sourceStart)
            let e = min(clip.sourceEnd, sourceDuration)
            guard e - s > 0.02 else { continue }
            let at = cm(clip.timelineStart)
            if at > cursor {
                track.insertEmptyTimeRange(CMTimeRange(start: cursor, end: at))
                cursor = at
            }
            let range = CMTimeRange(start: cm(s), end: cm(e))
            try track.insertTimeRange(range, of: source, at: cursor)
            var placed = range.duration
            if abs(clip.speed - 1) > 0.001 {
                placed = CMTime(seconds: range.duration.seconds / clip.speed, preferredTimescale: 6000)
                track.scaleTimeRange(CMTimeRange(start: cursor, duration: range.duration), toDuration: placed)
            }
            cursor = CMTimeAdd(cursor, placed)
        }
    }

    static func pitchAlgorithm(keepPitch: Bool) -> AVAudioTimePitchAlgorithm {
        keepPitch ? .spectral : .varispeed
    }

    static func end(of track: AVAssetTrack, fallback: Double) async throws -> Double {
        let range = try await track.load(.timeRange)
        let end = range.end.seconds
        return end.isFinite ? min(fallback, end) : fallback
    }

    // MARK: Preview

    /// A player item for one cell, laid out on the collage timeline (time 0 = collage start).
    @MainActor static func previewItem(for cell: CellState, keepPitch: Bool) async throws -> AVPlayerItem? {
        guard let media = cell.media, media.kind == .video, !cell.clips.isEmpty else { return nil }
        let asset = AVURLAsset(url: media.url)
        let comp = AVMutableComposition()
        guard let srcV = try await asset.loadTracks(withMediaType: .video).first,
              let vt = comp.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid) else {
            return nil
        }
        try insert(clips: cell.clips, source: srcV, into: vt, sourceDuration: try await end(of: srcV, fallback: media.duration))
        vt.preferredTransform = try await srcV.load(.preferredTransform)

        if let srcA = try await asset.loadTracks(withMediaType: .audio).first,
           let at = comp.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid) {
            try insert(clips: cell.clips, source: srcA, into: at, sourceDuration: try await end(of: srcA, fallback: media.duration))
        }
        let item = AVPlayerItem(asset: comp)
        item.audioTimePitchAlgorithm = pitchAlgorithm(keepPitch: keepPitch)
        return item
    }

    @MainActor static func musicPreviewItem(_ music: MusicTrack, keepPitch: Bool) async throws -> AVPlayerItem? {
        let comp = AVMutableComposition()
        guard let params = try await addMusic(music, to: comp) else { return nil }
        let item = AVPlayerItem(asset: comp)
        item.audioTimePitchAlgorithm = pitchAlgorithm(keepPitch: keepPitch)
        let mix = AVMutableAudioMix()
        mix.inputParameters = [params]
        item.audioMix = mix
        return item
    }

    static func addMusic(_ music: MusicTrack, to comp: AVMutableComposition) async throws -> AVMutableAudioMixInputParameters? {
        guard !music.clips.isEmpty else { return nil }
        let asset = AVURLAsset(url: music.url)
        guard let src = try await asset.loadTracks(withMediaType: .audio).first,
              let track = comp.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid) else {
            return nil
        }
        try insert(clips: music.clips, source: src, into: track, sourceDuration: try await end(of: src, fallback: music.duration))

        let params = AVMutableAudioMixInputParameters(track: track)
        let v = music.volume
        params.setVolume(v, at: .zero)
        let start = music.clips.map(\.timelineStart).min() ?? 0
        let end = music.clips.map(\.timelineEnd).max() ?? 0
        let length = max(end - start, 0)
        if music.fadeIn > 0, length > 0 {
            let d = min(music.fadeIn, length / 2)
            params.setVolumeRamp(fromStartVolume: 0, toEndVolume: v, timeRange: CMTimeRange(start: cm(start), duration: cm(d)))
        }
        if music.fadeOut > 0, length > 0 {
            let d = min(music.fadeOut, length / 2)
            params.setVolumeRamp(fromStartVolume: v, toEndVolume: 0, timeRange: CMTimeRange(start: cm(end - d), duration: cm(d)))
        }
        return params
    }

    // MARK: Export

    struct ExportBundle {
        let composition: AVMutableComposition
        let videoComposition: AVMutableVideoComposition
        let audioMix: AVAudioMix
    }

    static func orientation(for t: CGAffineTransform) -> CGImagePropertyOrientation {
        func eq(_ a: CGFloat, _ b: CGFloat) -> Bool { abs(a - b) < 0.01 }
        if eq(t.a, 0), eq(t.b, 1), eq(t.c, -1), eq(t.d, 0) { return .right }
        if eq(t.a, 0), eq(t.b, -1), eq(t.c, 1), eq(t.d, 0) { return .left }
        if eq(t.a, -1), eq(t.b, 0), eq(t.c, 0), eq(t.d, -1) { return .down }
        return .up
    }

    static func exportBundle(doc: CollageDocument, renderSize: CGSize, fps: Int) async throws -> ExportBundle {
        let comp = AVMutableComposition()
        var mixParams: [AVMutableAudioMixInputParameters] = []
        var trackIDs: [CMPersistentTrackID] = []
        var sources: [RenderCell.Source] = []
        let frames = CollageGeometry.cellFrames(layout: doc.layout, size: renderSize, inner: doc.innerSpacing, outer: doc.outerPadding)
        let context = CIContext()

        for (i, cell) in doc.activeCells.enumerated() {
            guard let media = cell.media else { sources.append(.none); continue }

            if media.kind == .photo {
                // Pre-scale each photo once to its on-canvas size instead of resampling it every frame.
                guard var image = CIImage(contentsOf: media.url, options: [.applyOrientationProperty: true]) else {
                    sources.append(.none); continue
                }
                let place = CollageGeometry.placement(cell: frames[i], mediaSize: media.pixelSize, state: cell)
                let scale = place.size.width / image.extent.width
                if scale < 1 {
                    image = image.applyingFilter("CILanczosScaleTransform", parameters: [kCIInputScaleKey: scale, kCIInputAspectRatioKey: 1])
                }
                if let cg = context.createCGImage(image, from: image.extent) {
                    sources.append(.photo(CIImage(cgImage: cg)))
                } else {
                    sources.append(.none)
                }
                continue
            }

            guard !cell.clips.isEmpty else { sources.append(.none); continue }
            let asset = AVURLAsset(url: media.url)
            guard let srcV = try await asset.loadTracks(withMediaType: .video).first,
                  let vt = comp.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid) else {
                sources.append(.none); continue
            }
            let transform = try await srcV.load(.preferredTransform)
            try insert(clips: cell.clips, source: srcV, into: vt, sourceDuration: try await end(of: srcV, fallback: media.duration))
            trackIDs.append(vt.trackID)

            // Full-resolution frame shown before the first clip begins.
            let generator = AVAssetImageGenerator(asset: asset)
            generator.appliesPreferredTrackTransform = true
            generator.requestedTimeToleranceBefore = .zero
            generator.requestedTimeToleranceAfter = .zero
            let firstClip = cell.clips.min { $0.timelineStart < $1.timelineStart }
            var poster: CIImage?
            if let (cg, _) = try? await generator.image(at: cm(firstClip?.sourceStart ?? 0)) {
                poster = CIImage(cgImage: cg)
            }
            sources.append(.video(trackID: vt.trackID, orientation: orientation(for: transform), poster: poster))

            if !cell.muted, cell.volume > 0,
               let srcA = try await asset.loadTracks(withMediaType: .audio).first,
               let at = comp.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid) {
                try insert(clips: cell.clips, source: srcA, into: at, sourceDuration: try await end(of: srcA, fallback: media.duration))
                let p = AVMutableAudioMixInputParameters(track: at)
                p.setVolume(cell.volume, at: .zero)
                mixParams.append(p)
            }
        }

        if let music = doc.music, let p = try await addMusic(music, to: comp) {
            mixParams.append(p)
        }

        // Photo-only collages with music still need a video track to drive the compositor.
        if trackIDs.isEmpty {
            let blank = AVURLAsset(url: try await BlankVideo.url())
            if let src = try await blank.loadTracks(withMediaType: .video).first,
               let bt = comp.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid) {
                let srcDuration = try await blank.load(.duration)
                try bt.insertTimeRange(CMTimeRange(start: .zero, duration: srcDuration), of: src, at: .zero)
                bt.scaleTimeRange(CMTimeRange(start: .zero, duration: srcDuration), toDuration: cm(max(doc.duration, 1)))
                trackIDs.append(bt.trackID)
            }
        }

        let videoComposition = AVMutableVideoComposition()
        videoComposition.customVideoCompositorClass = CollageCompositor.self
        videoComposition.renderSize = renderSize
        videoComposition.frameDuration = CMTime(value: 1, timescale: CMTimeScale(fps))
        let scene = RenderScene(doc: doc, sources: sources)
        videoComposition.instructions = [
            CollageInstruction(scene: scene, timeRange: CMTimeRange(start: .zero, duration: comp.duration), trackIDs: trackIDs)
        ]

        let mix = AVMutableAudioMix()
        mix.inputParameters = mixParams
        return ExportBundle(composition: comp, videoComposition: videoComposition, audioMix: mix)
    }
}

/// A one-second black clip, generated once, used as a timing source for photo + music exports.
enum BlankVideo {
    static func url() async throws -> URL {
        let url = MediaStore.tempDirectory.appendingPathComponent("blank.mov")
        if FileManager.default.fileExists(atPath: url.path) { return url }

        let writer = try AVAssetWriter(outputURL: url, fileType: .mov)
        let settings: [String: Any] = [AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: 64, AVVideoHeightKey: 64]
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: settings)
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String: 64,
            kCVPixelBufferHeightKey as String: 64,
        ])
        writer.add(input)
        writer.startWriting()
        writer.startSession(atSourceTime: .zero)

        for i in 0..<30 {
            while !input.isReadyForMoreMediaData { try await Task.sleep(for: .milliseconds(5)) }
            var buffer: CVPixelBuffer?
            if let pool = adaptor.pixelBufferPool {
                CVPixelBufferPoolCreatePixelBuffer(nil, pool, &buffer)
            }
            if let buffer {
                CVPixelBufferLockBaseAddress(buffer, [])
                if let base = CVPixelBufferGetBaseAddress(buffer) {
                    memset(base, 0, CVPixelBufferGetDataSize(buffer))
                }
                CVPixelBufferUnlockBaseAddress(buffer, [])
                adaptor.append(buffer, withPresentationTime: CMTime(value: CMTimeValue(i), timescale: 30))
            }
        }
        input.markAsFinished()
        await writer.finishWriting()
        if writer.status != .completed { throw writer.error ?? ImportError.unreadable }
        return url
    }
}
