import SwiftUI
import AVFoundation

/// Colors that adapt to light and dark mode.
private func adaptive(_ light: UIColor, _ dark: UIColor) -> Color {
    Color(UIColor { $0.userInterfaceStyle == .dark ? dark : light })
}

private func rgb(_ hex: UInt32, _ alpha: CGFloat = 1) -> UIColor {
    UIColor(red: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255,
            blue: CGFloat(hex & 0xFF) / 255, alpha: alpha)
}

enum Theme {
    static let bg = adaptive(rgb(0xF4F3F7), UIColor(red: 0.05, green: 0.05, blue: 0.07, alpha: 1))
    static let panel = adaptive(.white, UIColor(red: 0.09, green: 0.09, blue: 0.12, alpha: 1))
    static let raised = adaptive(rgb(0xF0EFF4), UIColor(red: 0.15, green: 0.15, blue: 0.19, alpha: 1))
    /// Cards on the home screen: white with a shadow in light mode, raised grey in dark mode.
    static let card = adaptive(.white, UIColor(red: 0.15, green: 0.15, blue: 0.19, alpha: 1))
    static let cardShadow = adaptive(rgb(0x000000, 0.07), .clear)
    static let ink = adaptive(rgb(0x17171D), rgb(0xF2F2F5))
    static let inkSecondary = adaptive(rgb(0x63636E), rgb(0xFFFFFF, 0.65))
    static let inkFaint = adaptive(rgb(0x9A9AA4), rgb(0xFFFFFF, 0.6))
    static let hairline = adaptive(rgb(0x000000, 0.12), rgb(0xFFFFFF, 0.25))
    static let thumbCell = adaptive(rgb(0xC9C8D1), rgb(0xFFFFFF, 0.78))
    static let placeholderFill = adaptive(rgb(0xE7E6EC), rgb(0x8E8E93, 0.28))
    static let placeholderCircle = adaptive(rgb(0x17171D, 0.10), rgb(0x000000, 0.28))
    static let canvasShadow = adaptive(rgb(0x000000, 0.16), rgb(0x000000, 0.55))
    static let canvasOutline = adaptive(rgb(0x000000, 0.06), .clear)
    static let handleOutline = adaptive(rgb(0x000000, 0.25), .clear)
    static let trackFill = adaptive(rgb(0x000000, 0.045), rgb(0xFFFFFF, 0.04))
    static let accent = adaptive(rgb(0xD3304A), rgb(0xFF6173))
    static let accent2 = adaptive(rgb(0xF7873A), rgb(0xFF9E4D))
    static let gradient = LinearGradient(colors: [adaptive(rgb(0xF2495F), rgb(0xFF6173)), accent2],
                                         startPoint: .topLeading, endPoint: .bottomTrailing)
    static let videoTint = adaptive(rgb(0x3D6FE0), rgb(0x5C8FFF))
    static let musicTint = adaptive(rgb(0x1E9E6A), rgb(0x38C78C))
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
    var background: Color = Theme.raised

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
                         with: .color(selected ? Theme.accent : Theme.thumbCell))
            }
        }
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(background))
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
                .foregroundStyle(selected ? Color.white : Theme.inkSecondary)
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
            .foregroundStyle(role == .destructive ? Color.red : (active ? Theme.accent : Theme.ink))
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
