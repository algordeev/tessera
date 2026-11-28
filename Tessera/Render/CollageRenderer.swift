import CoreImage
import CoreImage.CIFilterBuiltins
import AVFoundation

struct RenderCell {
    enum Source {
        case none
        case photo(CIImage)
        case video(trackID: CMPersistentTrackID, orientation: CGImagePropertyOrientation, poster: CIImage?)
    }

    var state: CellState
    var source: Source
}

struct RenderScene {
    var layout: LayoutNode
    var inner: CGFloat
    var outer: CGFloat
    var corner: CGFloat
    var background: RGBAColor
    var cells: [RenderCell]

    init(doc: CollageDocument, sources: [RenderCell.Source]) {
        layout = doc.layout
        inner = doc.innerSpacing
        outer = doc.outerPadding
        corner = doc.cornerRadius
        background = doc.background
        cells = doc.activeCells.enumerated().map { i, c in
            RenderCell(state: c, source: i < sources.count ? sources[i] : .none)
        }
    }
}

/// Core Image renderer used for both photo export and each frame of video export.
enum CollageRenderer {
    static func compose(scene: RenderScene, size: CGSize, image: (Int) -> CIImage?) -> CIImage {
        let canvas = CGRect(origin: .zero, size: size)
        var result = CIImage(color: scene.background.ciColor).cropped(to: canvas)
        let frames = CollageGeometry.cellFrames(layout: scene.layout, size: size, inner: scene.inner, outer: scene.outer)

        // Core Image has a bottom-left origin; the layout is top-left.
        func flip(_ r: CGRect) -> CGRect {
            CGRect(x: r.minX, y: size.height - r.maxY, width: r.width, height: r.height)
        }

        for (i, frameTL) in frames.enumerated() where i < scene.cells.count {
            guard let source = image(i), source.extent.width > 0, source.extent.height > 0 else { continue }
            let state = scene.cells[i].state

            var img = source.transformed(by: CGAffineTransform(translationX: -source.extent.minX, y: -source.extent.minY))
            if state.mirrored {
                img = img.transformed(by: CGAffineTransform(scaleX: -1, y: 1).translatedBy(x: -img.extent.width, y: 0))
            }

            let place = CollageGeometry.placement(cell: frameTL, mediaSize: img.extent.size, state: state)
            let scale = place.size.width / img.extent.width
            if scale < 0.999 {
                img = img.applyingFilter("CILanczosScaleTransform", parameters: [kCIInputScaleKey: scale, kCIInputAspectRatioKey: 1])
            } else if scale > 1.001 {
                img = img.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
            }
            // Rotate about the content's centre, then move that centre onto the cell.
            // UI angles are clockwise with y down; Core Image is y up, so the sign flips.
            let centered = img.transformed(by: CGAffineTransform(translationX: -img.extent.midX, y: -img.extent.midY))
            let rotated = abs(place.angle) > 0.001
                ? centered.transformed(by: CGAffineTransform(rotationAngle: -place.angle * .pi / 180))
                : centered
            img = rotated.transformed(by: CGAffineTransform(translationX: place.center.x, y: size.height - place.center.y))

            let cellRect = flip(frameTL)
            let radius = CollageGeometry.cornerRadius(scene.corner, canvas: size, cell: frameTL)
            let clipped = img.cropped(to: cellRect)
            if radius > 0.5 {
                let mask = CIFilter.roundedRectangleGenerator()
                mask.extent = cellRect
                mask.radius = Float(radius)
                mask.color = .white
                if let maskImage = mask.outputImage {
                    result = clipped.applyingFilter("CIBlendWithMask", parameters: [
                        kCIInputBackgroundImageKey: result,
                        kCIInputMaskImageKey: maskImage,
                    ])
                    continue
                }
            }
            result = clipped.composited(over: result)
        }
        return result.cropped(to: canvas)
    }
}
