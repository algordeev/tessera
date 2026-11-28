import AVFoundation
import CoreImage

/// Immutable after init, so it's safe to hand to the compositor's background queue.
final class CollageInstruction: NSObject, AVVideoCompositionInstructionProtocol, @unchecked Sendable {
    let timeRange: CMTimeRange
    let enablePostProcessing = false
    let containsTweening = true
    let requiredSourceTrackIDs: [NSValue]?
    let passthroughTrackID: CMPersistentTrackID = kCMPersistentTrackID_Invalid
    let scene: RenderScene

    init(scene: RenderScene, timeRange: CMTimeRange, trackIDs: [CMPersistentTrackID]) {
        self.scene = scene
        self.timeRange = timeRange
        self.requiredSourceTrackIDs = trackIDs.map { NSNumber(value: $0) }
    }
}

/// Renders every frame of an exported collage with Core Image.
final class CollageCompositor: NSObject, AVVideoCompositing {
    private let queue = DispatchQueue(label: "tessera.compositor")
    private let context = CIContext(options: [.cacheIntermediates: false])
    private let colorSpace = CGColorSpace(name: CGColorSpace.sRGB)!
    private var lastFrames: [CMPersistentTrackID: CIImage] = [:]

    var sourcePixelBufferAttributes: [String: any Sendable]? {
        [kCVPixelBufferPixelFormatTypeKey as String: Int(kCVPixelFormatType_32BGRA)]
    }

    var requiredPixelBufferAttributesForRenderContext: [String: any Sendable] {
        [kCVPixelBufferPixelFormatTypeKey as String: Int(kCVPixelFormatType_32BGRA)]
    }

    func renderContextChanged(_ newRenderContext: AVVideoCompositionRenderContext) {}

    func startRequest(_ request: AVAsynchronousVideoCompositionRequest) {
        queue.async { [self] in
            autoreleasepool {
                guard let instruction = request.videoCompositionInstruction as? CollageInstruction,
                      let output = request.renderContext.newPixelBuffer() else {
                    request.finish(with: NSError(domain: "Tessera", code: -1))
                    return
                }
                let size = request.renderContext.size
                let scene = instruction.scene
                let image = CollageRenderer.compose(scene: scene, size: size) { i in
                    switch scene.cells[i].source {
                    case .none:
                        return nil
                    case let .photo(img):
                        return img
                    case let .video(trackID, orientation, poster):
                        if let buffer = request.sourceFrame(byTrackID: trackID) {
                            let frame = CIImage(cvPixelBuffer: buffer).oriented(orientation)
                            lastFrames[trackID] = frame
                            return frame
                        }
                        // In gaps or after a clip ends, hold the last frame.
                        return lastFrames[trackID] ?? poster
                    }
                }
                context.render(image, to: output, bounds: CGRect(origin: .zero, size: size), colorSpace: colorSpace)
                request.finish(withComposedVideoFrame: output)
            }
        }
    }

    func cancelAllPendingVideoCompositionRequests() {}
}
