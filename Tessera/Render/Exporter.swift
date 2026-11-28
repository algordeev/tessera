import AVFoundation
import CoreImage
import Photos
import UIKit

enum PhotoFormat: String, CaseIterable, Identifiable {
    case heic, jpeg, png
    var id: String { rawValue }
    var title: String { rawValue.uppercased() }
}

struct ExportOption: Hashable {
    let title: String
    let size: CGSize
}

enum ExportError: LocalizedError {
    case noPhotoAccess
    case renderFailed
    case exportFailed

    var errorDescription: String? {
        switch self {
        case .noPhotoAccess: return "Allow Tessera to add to your Photos library in Settings."
        case .renderFailed: return "The collage couldn't be rendered."
        case .exportFailed: return "The video couldn't be exported."
        }
    }
}

enum Exporter {
    // MARK: Sizing

    /// The canvas size at which the most detailed cell shows its media at 1:1 pixels.
    static func originalSize(doc: CollageDocument, video: Bool) -> CGSize {
        let reference = CGSize(width: 1000, height: 1000 / doc.format.ratio)
        let frames = CollageGeometry.cellFrames(layout: doc.layout, size: reference, inner: doc.innerSpacing, outer: doc.outerPadding)
        var scale: CGFloat = 0
        for (i, frame) in frames.enumerated() where i < doc.cells.count {
            let cell = doc.cells[i]
            guard let media = cell.media else { continue }
            let place = CollageGeometry.placement(cell: frame, mediaSize: media.pixelSize, state: cell)
            if place.size.width > 0 { scale = max(scale, media.pixelSize.width / place.size.width) }
        }
        if scale == 0 { scale = 2.048 }
        return clamp(CGSize(width: reference.width * scale, height: reference.height * scale), video: video)
    }

    static func clamp(_ size: CGSize, video: Bool) -> CGSize {
        var s = size
        func scaled(_ k: CGFloat) { s = CGSize(width: s.width * k, height: s.height * k) }
        let maxLong: CGFloat = video ? 3840 : 6144
        let long = max(s.width, s.height)
        if long > maxLong { scaled(maxLong / long) }
        if long < 1080 { scaled(1080 / long) }
        if video {
            // Stay within what the hardware encoder handles (about 4K UHD pixel count).
            let maxPixels: CGFloat = 3840 * 2160
            let pixels = s.width * s.height
            if pixels > maxPixels { scaled((maxPixels / pixels).squareRoot()) }
        }
        let q: CGFloat = video ? 4 : 2
        return CGSize(width: (s.width / q).rounded(.down) * q, height: (s.height / q).rounded(.down) * q)
    }

    static func options(for doc: CollageDocument) -> [ExportOption] {
        let video = doc.hasTimedMedia
        let original = originalSize(doc: doc, video: video)
        var list = [ExportOption(title: "Original", size: original)]
        let presets: [(String, CGFloat)] = video
            ? [("4K", 3840), ("1080p", 1920), ("720p", 1280)]
            : [("Large", 4096), ("Medium", 2048), ("Small", 1080)]
        let ratio = doc.format.ratio
        for (title, long) in presets where long < max(original.width, original.height) - 8 {
            let raw = ratio >= 1 ? CGSize(width: long, height: long / ratio) : CGSize(width: long * ratio, height: long)
            let size = clamp(raw, video: video)
            if !list.contains(where: { $0.size == size }) { list.append(ExportOption(title: title, size: size)) }
        }
        return list
    }

    static func suggestedFPS(_ doc: CollageDocument) -> Int {
        let top = doc.activeCells.compactMap { $0.media?.kind == .video ? $0.media?.frameRate : nil }.max() ?? 30
        if top > 50 { return 60 }
        if top > 0, top < 26 { return 24 }
        return 30
    }

    // MARK: Photo

    static func renderPhoto(doc: CollageDocument, size: CGSize, format: PhotoFormat) async throws -> Data {
        var images: [Int: CIImage] = [:]
        for (i, cell) in doc.activeCells.enumerated() {
            guard let media = cell.media else { continue }
            if media.kind == .photo {
                images[i] = CIImage(contentsOf: media.url, options: [.applyOrientationProperty: true])
            } else if let cg = media.preview.cgImage {
                images[i] = CIImage(cgImage: cg)
            }
        }
        let scene = RenderScene(doc: doc, sources: [])
        let image = CollageRenderer.compose(scene: scene, size: size) { images[$0] }

        let context = CIContext()
        let space = CGColorSpace(name: CGColorSpace.displayP3) ?? CGColorSpaceCreateDeviceRGB()
        let quality = [CIImageRepresentationOption(rawValue: kCGImageDestinationLossyCompressionQuality as String): 0.95]
        let data: Data?
        switch format {
        case .heic: data = context.heifRepresentation(of: image, format: .RGBA8, colorSpace: space, options: quality)
        case .jpeg: data = context.jpegRepresentation(of: image, colorSpace: space, options: quality)
        case .png: data = context.pngRepresentation(of: image, format: .RGBA8, colorSpace: space, options: [:])
        }
        guard let data else { throw ExportError.renderFailed }
        return data
    }

    // MARK: Video

    static func exportVideo(doc: CollageDocument, size: CGSize, fps: Int, progress: @escaping @Sendable (Double) -> Void) async throws -> URL {
        let bundle = try await CompositionBuilder.exportBundle(doc: doc, renderSize: size, fps: fps)
        let url = MediaStore.tempURL(ext: "mov")
        guard let session = AVAssetExportSession(asset: bundle.composition, presetName: AVAssetExportPresetHEVCHighestQuality)
                ?? AVAssetExportSession(asset: bundle.composition, presetName: AVAssetExportPresetHighestQuality) else {
            throw ExportError.exportFailed
        }
        session.videoComposition = bundle.videoComposition
        session.audioMix = bundle.audioMix
        session.audioTimePitchAlgorithm = CompositionBuilder.pitchAlgorithm(keepPitch: doc.keepPitch)

        let watcher = Task {
            for await state in session.states(updateInterval: 0.15) {
                if case let .exporting(p) = state { progress(p.fractionCompleted) }
            }
        }
        defer { watcher.cancel() }
        try await session.export(to: url, as: .mov)
        return url
    }

    // MARK: Photos library

    static func requestAccess() async -> Bool {
        let status = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
        return status == .authorized || status == .limited
    }

    static func savePhoto(_ data: Data) async throws {
        try await PHPhotoLibrary.shared().performChanges {
            PHAssetCreationRequest.forAsset().addResource(with: .photo, data: data, options: nil)
        }
    }

    static func saveVideo(_ url: URL) async throws {
        try await PHPhotoLibrary.shared().performChanges {
            PHAssetCreationRequest.forAsset().addResource(with: .video, fileURL: url, options: nil)
        }
        try? FileManager.default.removeItem(at: url)
    }
}
