#if DEBUG
import AVFoundation
import CoreImage
import UIKit

/// Debug-only helpers: launch with `-demo` to open the editor with generated media,
/// or `-selftest` to also run photo + video exports and write a report to Documents/selftest.txt.
enum DemoContent {
    static var isDemo: Bool { ProcessInfo.processInfo.arguments.contains("-demo") || isSelfTest }
    static var isSelfTest: Bool { ProcessInfo.processInfo.arguments.contains("-selftest") }
    static var isPersistTest: Bool { ProcessInfo.processInfo.arguments.contains("-persisttest") }
    static var isFeatureTest: Bool { ProcessInfo.processInfo.arguments.contains("-featuretest") }

    /// Speed + free rotation checks. Report: Documents/featuretest.txt, plus rotated.jpg and speed frames.
    @MainActor
    static func runFeatureTest() async {
        var r: [String] = []
        defer { try? r.joined(separator: "\n").write(to: documents.appendingPathComponent("featuretest.txt"), atomically: true, encoding: .utf8) }
        let store = ProjectStore.shared

        // 1. Projects saved before this change still load.
        let loaded = store.projects.compactMap { store.load($0.id) }
        r.append("legacy load: \(loaded.count)/\(store.projects.count) rotation=\(loaded.first?.document.cells.first?.rotation ?? -1) speed=\(loaded.first?.document.cells.first?.clips.first?.speed ?? -1)")

        guard let model = await makeModel() else { r.append("DEMO FAIL"); return }
        // 2. Speed: video 1 is 4 s, video 3 is 2.5 s.
        model.setSpeed(2, forCell: 0)
        r.append("speed 2x: cell0 timeline=\(model.doc.cells[0].clips[0].duration) doc.duration=\(model.doc.duration) (expect 2.0 / 2.5)")
        model.setSpeed(0.5, forCell: 0)
        r.append("speed 0.5x: doc.duration=\(model.doc.duration) (expect 8.0)")
        let ref = ClipRef(owner: .cell(model.doc.cells[0].id), clipID: model.doc.cells[0].clips[0].id)
        model.setSpeed(2, for: ref)
        model.selectedClip = ref
        await Task.yield()
        // split at 1.0 s timeline = 2.0 s source at 2x
        model.engine.sync(with: model.doc)
        try? await Task.sleep(for: .milliseconds(400))
        model.engine.seek(to: 1.0)
        model.splitAtPlayhead()
        let parts = model.doc.cells[0].clips.map { "src \($0.sourceStart)-\($0.sourceEnd) @\($0.timelineStart) x\($0.speed)" }
        r.append("split at 1.0s: " + parts.joined(separator: " | "))

        // 3. Rotation + clamping on the photo cell.
        model.setRotation(1, 30)
        model.doc.cells[1].offset = CGSize(width: 0.6, height: 0.6)
        model.reclampOffset(1)
        r.append("rotate 30 autofill: clamped offset=\(model.doc.cells[1].offset)")
        r.append("snap 89 -> \(CollageGeometry.snappedAngle(89)), 181 -> \(CollageGeometry.normalizedAngle(181)), -180 -> \(CollageGeometry.normalizedAngle(-180))")

        // 4. Round trip.
        await model.saveNow()
        if let file = store.load(model.id) {
            r.append("roundtrip equal=\(file.document == model.doc) rotation=\(file.document.cells[1].rotation) speeds=\(file.document.cells[0].clips.map(\.speed))")
        }

        // 5. Photo render with rotation.
        var photoDoc = model.doc
        for i in photoDoc.cells.indices where photoDoc.cells[i].isVideo { photoDoc.cells[i].clear() }
        if let data = try? await Exporter.renderPhoto(doc: photoDoc, size: CGSize(width: 800, height: 1000), format: .jpeg) {
            try? data.write(to: documents.appendingPathComponent("rotated.jpg"))
            r.append("rotated photo bytes=\(data.count)")
        }

        // 6. Video export with speed.
        do {
            let url = try await Exporter.exportVideo(doc: model.doc, size: CGSize(width: 480, height: 600), fps: 30) { _ in }
            let dur = try await AVURLAsset(url: url).load(.duration).seconds
            r.append("video export duration=\(String(format: "%.2f", dur)) expected=\(String(format: "%.2f", model.doc.duration))")
            try? FileManager.default.removeItem(at: documents.appendingPathComponent("speed.mov"))
            try? FileManager.default.copyItem(at: url, to: documents.appendingPathComponent("speed.mov"))
        } catch {
            r.append("VIDEO FAIL \(error)")
        }
        store.delete(model.id)
        r.append("DONE")
    }

    /// Saves the demo project, reloads it, and exercises duplicate / rename / delete / media cleanup.
    /// Leaves the original project saved so it shows on the home screen. Report: Documents/persisttest.txt.
    @MainActor
    static func runPersistenceTest() async {
        var r: [String] = []
        let store = ProjectStore.shared
        func mediaFiles() -> Int { (try? FileManager.default.contentsOfDirectory(atPath: MediaStore.directory.path).count) ?? -1 }
        defer {
            try? r.joined(separator: "\n").write(to: documents.appendingPathComponent("persisttest.txt"), atomically: true, encoding: .utf8)
        }
        guard let model = await makeModel() else { r.append("DEMO FAIL"); return }
        let before = store.projects.count
        await model.saveNow()
        r.append("saved: projects \(before)->\(store.projects.count), thumbnail=\(store.projects.first?.thumbnail?.size ?? .zero)")
        guard let file = store.load(model.id) else { r.append("LOAD FAIL"); return }
        r.append("roundtrip: docEqual=\(file.document == model.doc) layout=\(file.document.layout == model.doc.layout) " +
                 "corner=\(file.document.cornerRadius) clips=\(file.document.cells.map(\.clips.count)) name=\(file.name)")
        PreviewCacheProbe.flush()
        let restored = EditorModel(project: file)
        r.append("previews from disk: " + restored.doc.activeCells.compactMap { $0.media?.preview.size }
            .map { "\(Int($0.width))x\(Int($0.height))" }.joined(separator: ", "))
        r.append("media files on disk: \(mediaFiles())")

        store.duplicate(model.id)
        guard let copy = store.projects.first, copy.id != model.id else { r.append("DUPLICATE FAIL"); return }
        store.rename(copy.id, to: "Renamed copy")
        r.append("duplicate+rename: count=\(store.projects.count) name=\(store.projects.first { $0.id == copy.id }?.name ?? "-")")
        store.delete(copy.id)
        r.append("delete copy: count=\(store.projects.count) media files=\(mediaFiles()) (shared media must survive)")
        store.reload()
        r.append("reload: count=\(store.projects.count) first=\(store.projects.first?.name ?? "-")")
        r.append("DONE")
    }

    @MainActor
    static func makeModel() async -> EditorModel? {
        do {
            let v1 = try await MediaImporter.makeVideo(url: try await makeVideo(seconds: 4, size: CGSize(width: 1280, height: 720), hue: 0.95))
            let v2 = try await MediaImporter.makeVideo(url: try await makeVideo(seconds: 2.5, size: CGSize(width: 720, height: 1280), hue: 0.55))
            let p1 = try MediaImporter.makePhoto(url: try makePhoto(size: CGSize(width: 3000, height: 2000), hue: 0.12))
            let model = EditorModel(template: LayoutCatalog.best(for: 3), format: AspectFormat.all[1])
            model.doc.cells[0].assign(v1)
            model.doc.cells[1].assign(p1)
            model.doc.cells[2].assign(v2)
            model.doc.cornerRadius = 0.03
            [v1, v2].forEach { model.thumbnails.request($0) }
            return model
        } catch {
            print("Demo failed: \(error)")
            return nil
        }
    }

    static func runSelfTest(doc: CollageDocument) async {
        var report: [String] = []
        let photoDoc: CollageDocument = {
            var d = doc
            for i in d.cells.indices where d.cells[i].isVideo { d.cells[i].clear() }
            return d
        }()
        do {
            let size = Exporter.originalSize(doc: photoDoc, video: false)
            let data = try await Exporter.renderPhoto(doc: photoDoc, size: size, format: .heic)
            let img = UIImage(data: data)
            report.append("PHOTO OK \(Int(size.width))x\(Int(size.height)) bytes=\(data.count) decoded=\(img?.size ?? .zero)")
            let jpeg = try await Exporter.renderPhoto(doc: photoDoc, size: CGSize(width: 1200, height: 1500), format: .jpeg)
            try jpeg.write(to: documents.appendingPathComponent("photo.jpg"))
        } catch {
            report.append("PHOTO FAIL \(error)")
        }
        do {
            let opts = Exporter.options(for: doc)
            report.append("OPTIONS " + opts.map { "\($0.title)=\(Int($0.size.width))x\(Int($0.size.height))" }.joined(separator: ", "))
            let size = opts.last!.size
            let started = Date()
            let url = try await Exporter.exportVideo(doc: doc, size: size, fps: 30) { _ in }
            let asset = AVURLAsset(url: url)
            let dur = try await asset.load(.duration).seconds
            let track = try await asset.loadTracks(withMediaType: .video).first
            let natural = try await track?.load(.naturalSize) ?? .zero
            report.append("VIDEO OK secs=\(Int(Date().timeIntervalSince(started))) duration=\(String(format: "%.2f", dur)) size=\(natural) expected=\(doc.duration)")
            let gen = AVAssetImageGenerator(asset: asset)
            gen.requestedTimeToleranceBefore = .zero
            gen.requestedTimeToleranceAfter = .zero
            for t in [0.5, 3.0] {
                let (cg, _) = try await gen.image(at: CMTime(seconds: t, preferredTimescale: 600))
                let png = UIImage(cgImage: cg).pngData()
                try png?.write(to: documents.appendingPathComponent("frame_\(t).png"))
            }
            try? FileManager.default.copyItem(at: url, to: documents.appendingPathComponent("out.mov"))
        } catch {
            report.append("VIDEO FAIL \(error)")
        }
        try? report.joined(separator: "\n").write(to: documents.appendingPathComponent("selftest.txt"), atomically: true, encoding: .utf8)
        print(report.joined(separator: "\n"))
    }

    static var documents: URL { FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0] }

    static func makePhoto(size: CGSize, hue: CGFloat) throws -> URL {
        let renderer = UIGraphicsImageRenderer(size: size, format: { let f = UIGraphicsImageRendererFormat(); f.scale = 1; return f }())
        let image = renderer.image { ctx in
            let colors = [UIColor(hue: hue, saturation: 0.7, brightness: 1, alpha: 1).cgColor,
                          UIColor(hue: hue + 0.15, saturation: 0.8, brightness: 0.6, alpha: 1).cgColor] as CFArray
            let g = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors, locations: [0, 1])!
            ctx.cgContext.drawLinearGradient(g, start: .zero, end: CGPoint(x: size.width, y: size.height), options: [])
            let attrs: [NSAttributedString.Key: Any] = [.font: UIFont.boldSystemFont(ofSize: size.height * 0.25), .foregroundColor: UIColor.white]
            NSString(string: "PHOTO").draw(at: CGPoint(x: size.width * 0.1, y: size.height * 0.35), withAttributes: attrs)
        }
        let url = MediaStore.newURL(ext: "jpg")
        try image.jpegData(compressionQuality: 0.9)?.write(to: url)
        return url
    }

    static func makeVideo(seconds: Double, size: CGSize, hue: CGFloat) async throws -> URL {
        let url = MediaStore.newURL(ext: "mov")
        let writer = try AVAssetWriter(outputURL: url, fileType: .mov)
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: size.width, AVVideoHeightKey: size.height,
        ])
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String: size.width, kCVPixelBufferHeightKey as String: size.height,
        ])
        writer.add(input)
        writer.startWriting()
        writer.startSession(atSourceTime: .zero)
        let ctx = CIContext()
        let frames = Int(seconds * 30)
        for i in 0..<frames {
            while !input.isReadyForMoreMediaData { try await Task.sleep(for: .milliseconds(2)) }
            var buffer: CVPixelBuffer?
            CVPixelBufferPoolCreatePixelBuffer(nil, adaptor.pixelBufferPool!, &buffer)
            guard let buffer else { continue }
            let p = CGFloat(i) / CGFloat(frames)
            let bg = CIImage(color: CIColor(color: UIColor(hue: hue, saturation: 0.6, brightness: 0.35 + 0.4 * p, alpha: 1)))
            let dot = CIFilter(name: "CIRadialGradient", parameters: [
                "inputCenter": CIVector(x: size.width * p, y: size.height / 2),
                "inputRadius0": min(size.width, size.height) * 0.12, "inputRadius1": min(size.width, size.height) * 0.14,
                "inputColor0": CIColor.white, "inputColor1": CIColor.clear,
            ])!.outputImage!
            ctx.render(dot.composited(over: bg).cropped(to: CGRect(origin: .zero, size: size)), to: buffer)
            adaptor.append(buffer, withPresentationTime: CMTime(value: CMTimeValue(i), timescale: 30))
        }
        input.markAsFinished()
        await writer.finishWriting()
        return url
    }
}
#endif

#if DEBUG
/// Lets the persistence test prove previews reload from disk rather than memory.
enum PreviewCacheProbe {
    static func flush() { PreviewCache.shared.removeAllFromMemory() }
}
#endif
