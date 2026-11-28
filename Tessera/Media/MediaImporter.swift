import SwiftUI
import PhotosUI
import AVFoundation
import ImageIO
import UniformTypeIdentifiers

enum ImportError: LocalizedError {
    case unreadable
    case noVideoTrack
    case noAudioTrack

    var errorDescription: String? {
        switch self {
        case .unreadable: return "The file couldn't be read."
        case .noVideoTrack: return "This video has no picture track."
        case .noAudioTrack: return "This file has no audio."
        }
    }
}

enum MediaStore {
    /// Permanent library of imported originals, shared by all saved projects.
    /// Excluded from iCloud backup: these are copies of the user's own Photos/Files items.
    static let directory: URL = {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        var dir = base.appendingPathComponent("Media", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? dir.setResourceValues(values)
        return dir
    }()

    /// Scratch space for export output and generated helper files.
    static let tempDirectory: URL = {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("TesseraTemp", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }()

    static let previewSuffix = ".preview.jpg"

    static func newURL(ext: String) -> URL {
        directory.appendingPathComponent(UUID().uuidString).appendingPathExtension(ext)
    }

    static func tempURL(ext: String) -> URL {
        tempDirectory.appendingPathComponent(UUID().uuidString).appendingPathExtension(ext)
    }

    static func previewURL(for fileName: String) -> URL {
        directory.appendingPathComponent(fileName + previewSuffix)
    }
}

/// In-memory + on-disk cache of the downsampled preview images used by the editor UI.
final class PreviewCache: @unchecked Sendable {
    static let shared = PreviewCache()
    private let cache = NSCache<NSString, UIImage>()

    private init() { cache.countLimit = 150 }

    func removeAllFromMemory() { cache.removeAllObjects() }

    func store(_ image: UIImage, for fileName: String) {
        cache.setObject(image, forKey: fileName as NSString)
        if let data = image.jpegData(compressionQuality: 0.85) {
            try? data.write(to: MediaStore.previewURL(for: fileName), options: .atomic)
        }
    }

    func image(for media: MediaItem) -> UIImage {
        let key = media.fileName as NSString
        if let cached = cache.object(forKey: key) { return cached }
        var image = UIImage(contentsOfFile: MediaStore.previewURL(for: media.fileName).path)
        if image == nil, media.kind == .photo, let regenerated = MediaImporter.thumbnail(url: media.url, maxPixel: 2048) {
            store(regenerated, for: media.fileName)
            image = regenerated
        }
        guard let image else { return UIImage() }
        cache.setObject(image, forKey: key)
        return image
    }
}

/// Receives the original movie file from the photo picker without re-encoding.
struct MovieFile: Transferable {
    let url: URL

    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(importedContentType: .movie) { received in
            let ext = received.file.pathExtension.isEmpty ? "mov" : received.file.pathExtension
            let dest = MediaStore.newURL(ext: ext)
            try FileManager.default.copyItem(at: received.file, to: dest)
            return MovieFile(url: dest)
        }
    }
}

enum MediaImporter {
    static func load(_ item: PhotosPickerItem) async throws -> MediaItem {
        if item.supportedContentTypes.contains(where: { $0.conforms(to: .movie) }) {
            guard let movie = try await item.loadTransferable(type: MovieFile.self) else { throw ImportError.unreadable }
            return try await makeVideo(url: movie.url)
        }
        guard let data = try await item.loadTransferable(type: Data.self) else { throw ImportError.unreadable }
        let ext = item.supportedContentTypes.first?.preferredFilenameExtension ?? "jpg"
        let url = MediaStore.newURL(ext: ext)
        try data.write(to: url)
        return try makePhoto(url: url)
    }

    static func makePhoto(url: URL) throws -> MediaItem {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any] else {
            throw ImportError.unreadable
        }
        var w = (props[kCGImagePropertyPixelWidth] as? NSNumber)?.doubleValue ?? 0
        var h = (props[kCGImagePropertyPixelHeight] as? NSNumber)?.doubleValue ?? 0
        let orientation = (props[kCGImagePropertyOrientation] as? NSNumber)?.intValue ?? 1
        if orientation >= 5 { swap(&w, &h) }

        guard let preview = thumbnail(source: source, maxPixel: 2048) else { throw ImportError.unreadable }
        if w == 0 || h == 0 { w = Double(preview.size.width); h = Double(preview.size.height) }
        PreviewCache.shared.store(preview, for: url.lastPathComponent)
        return MediaItem(id: UUID(), kind: .photo, url: url, pixelSize: CGSize(width: w, height: h),
                         duration: 0, frameRate: 0)
    }

    static func thumbnail(url: URL, maxPixel: Int) -> UIImage? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        return thumbnail(source: source, maxPixel: maxPixel)
    }

    private static func thumbnail(source: CGImageSource, maxPixel: Int) -> UIImage? {
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixel,
        ]
        guard let cg = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
        return UIImage(cgImage: cg)
    }

    static func makeVideo(url: URL) async throws -> MediaItem {
        let asset = AVURLAsset(url: url)
        let duration = try await asset.load(.duration).seconds
        guard let track = try await asset.loadTracks(withMediaType: .video).first else { throw ImportError.noVideoTrack }
        let (size, transform, fps) = try await track.load(.naturalSize, .preferredTransform, .nominalFrameRate)
        let oriented = size.applying(transform)
        let pixelSize = CGSize(width: abs(oriented.width), height: abs(oriented.height))

        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: 1280, height: 1280)
        if let (cg, _) = try? await generator.image(at: .zero) {
            PreviewCache.shared.store(UIImage(cgImage: cg), for: url.lastPathComponent)
        }
        return MediaItem(id: UUID(), kind: .video, url: url, pixelSize: pixelSize,
                         duration: duration, frameRate: fps)
    }

    static func loadMusic(from url: URL) async throws -> MusicTrack {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        let dest = MediaStore.newURL(ext: url.pathExtension.isEmpty ? "m4a" : url.pathExtension)
        try FileManager.default.copyItem(at: url, to: dest)
        let asset = AVURLAsset(url: dest)
        let duration = try await asset.load(.duration).seconds
        let tracks = try await asset.loadTracks(withMediaType: .audio)
        guard !tracks.isEmpty, duration > 0 else { throw ImportError.noAudioTrack }
        return MusicTrack(url: dest, title: url.deletingPathExtension().lastPathComponent, duration: duration)
    }
}
