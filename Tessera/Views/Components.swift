import SwiftUI
import AVFoundation

enum Theme {
    static let bg = Color(red: 0.05, green: 0.05, blue: 0.07)
    static let panel = Color(red: 0.09, green: 0.09, blue: 0.12)
    static let raised = Color(red: 0.15, green: 0.15, blue: 0.19)
    static let accent = Color(red: 1.0, green: 0.38, blue: 0.45)
    static let accent2 = Color(red: 1.0, green: 0.62, blue: 0.30)
    static let gradient = LinearGradient(colors: [accent, accent2], startPoint: .topLeading, endPoint: .bottomTrailing)
    static let videoTint = Color(red: 0.36, green: 0.56, blue: 1.0)
    static let musicTint = Color(red: 0.22, green: 0.78, blue: 0.55)
}

func fitSize(ratio: CGFloat, in box: CGSize) -> CGSize {
    guard box.width > 0, box.height > 0, ratio > 0 else { return .zero }
    if box.width / box.height > ratio {
        return CGSize(width: box.height * ratio, height: box.height)
    }
    return CGSize(width: box.width, height: box.width / ratio)
}

func formatTime(_ t: Double, tenths: Bool = true) -> String {
    let safe = max(0, t.isFinite ? t : 0)
    let minutes = Int(safe) / 60
    let seconds = Int(safe) % 60
    if tenths {
        let d = Int((safe * 10).rounded(.down)) % 10
        return String(format: "%d:%02d.%d", minutes, seconds, d)
    }
    return String(format: "%d:%02d", minutes, seconds)
}

struct TemplateThumb: View {
    let layout: LayoutNode
    let ratio: CGFloat
    var selected = false

    var body: some View {
        Canvas { ctx, size in
            let box = fitSize(ratio: ratio, in: CGSize(width: size.width - 12, height: size.height - 12))
            let origin = CGPoint(x: (size.width - box.width) / 2, y: (size.height - box.height) / 2)
            for r in layout.cellRects() {
                let rect = CGRect(x: origin.x + r.minX * box.width,
                                  y: origin.y + r.minY * box.height,
                                  width: r.width * box.width,
                                  height: r.height * box.height).insetBy(dx: 1.2, dy: 1.2)
                ctx.fill(Path(roundedRect: rect, cornerRadius: 2.5),
                         with: .color(selected ? Theme.accent : Color.white.opacity(0.78)))
            }
        }
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Theme.raised))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous)
            .strokeBorder(selected ? Theme.accent : Color.clear, lineWidth: 2))
    }
}

struct Chip: View {
    let title: String
    let selected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.subheadline.weight(.semibold))
                .padding(.horizontal, 14)
                .padding(.vertical, 7)
                .background(Capsule().fill(selected ? AnyShapeStyle(Theme.gradient) : AnyShapeStyle(Theme.raised)))
                .foregroundStyle(selected ? Color.white : Color.white.opacity(0.75))
        }
        .buttonStyle(.plain)
    }
}

struct ToolButton: View {
    let title: String
    let icon: String
    var active = false
    var role: ButtonRole?
    let action: () -> Void

    var body: some View {
        Button(role: role, action: action) {
            VStack(spacing: 6) {
                Image(systemName: icon)
                    .font(.system(size: 19, weight: .medium))
                    .frame(width: 46, height: 40)
                    .background(RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(active ? Theme.accent.opacity(0.25) : Theme.raised))
                Text(title).font(.caption2.weight(.medium))
            }
            .foregroundStyle(role == .destructive ? Color.red.opacity(0.9) : (active ? Theme.accent : Color.white))
            .frame(minWidth: 52)
        }
        .buttonStyle(.plain)
    }
}

struct LabeledSlider: View {
    let title: String
    @Binding var value: CGFloat
    let range: ClosedRange<CGFloat>
    var onBegin: () -> Void = {}

    var body: some View {
        HStack(spacing: 12) {
            Text(title).font(.subheadline).frame(width: 74, alignment: .leading)
            Slider(value: $value, in: range) { editing in if editing { onBegin() } }
            Text("\(Int(((value - range.lowerBound) / (range.upperBound - range.lowerBound) * 100).rounded()))")
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
                .frame(width: 30, alignment: .trailing)
        }
    }
}

final class PlayerUIView: UIView {
    override class var layerClass: AnyClass { AVPlayerLayer.self }
    var playerLayer: AVPlayerLayer { layer as! AVPlayerLayer }
}

struct PlayerLayerView: UIViewRepresentable {
    let player: AVPlayer

    func makeUIView(context: Context) -> PlayerUIView {
        let view = PlayerUIView()
        view.playerLayer.videoGravity = .resize
        view.playerLayer.player = player
        view.isUserInteractionEnabled = false
        view.backgroundColor = .clear
        return view
    }

    func updateUIView(_ view: PlayerUIView, context: Context) {
        if view.playerLayer.player !== player { view.playerLayer.player = player }
    }
}

func formatSpeed(_ speed: Double) -> String {
    let rounded = (speed * 100).rounded() / 100
    return (rounded == rounded.rounded() ? String(Int(rounded)) : String(format: "%g", rounded)) + "×"
}

func formatAngle(_ degrees: Double) -> String {
    let rounded = degrees.rounded()
    return "\(Int(rounded))°"
}
