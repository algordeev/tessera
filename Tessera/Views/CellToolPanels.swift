import SwiftUI

/// Free rotation for the selected cell. The dial fine-tunes ±90° around the current quarter turn
/// (set with the −90°/+90° buttons), so at 0° it covers −90°…90° and at 90° it covers 0°…180°.
struct RotatePanel: View {
    @Bindable var model: EditorModel
    let index: Int
    @State private var dragBase: Double?

    /// Splits an angle into a quarter turn (toward zero) and a fine part within ±90°.
    static func split(_ rotation: Double) -> (base: Double, fine: Double) {
        let base = (rotation / 90).rounded(.towardZero) * 90
        return (base, CollageGeometry.normalizedAngle(rotation - base))
    }

    var body: some View {
        let cell = model.doc.cells[index]
        VStack(spacing: 10) {
            HStack {
                Label(cell.isVideo ? "Rotate · Video \(index + 1)" : "Rotate · Photo \(index + 1)", systemImage: "rotate.right")
                    .font(.subheadline.weight(.semibold))
                Spacer()
                Button("Done") { model.cellTool = nil }
                    .font(.subheadline.bold())
                    .foregroundStyle(Theme.accent)
            }
            .padding(.horizontal, 16)

            let base = dragBase ?? Self.split(cell.rotation).base
            let fine = CollageGeometry.normalizedAngle(cell.rotation - base)
            VStack(spacing: 2) {
                Text(formatAngle(cell.rotation))
                    .font(.system(size: 28, weight: .bold).monospacedDigit())
                Text(base == 0 ? " " : "\(formatAngle(base)) turn \(fine < 0 ? "−" : "+") \(formatAngle(abs(fine)))")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
            }

            dial(base: base, fine: fine)
                .padding(.horizontal, 16)

            HStack(spacing: 0) {
                tool("−90°", icon: "rotate.left") { model.rotateBy(index, -90) }
                tool("+90°", icon: "rotate.right") { model.rotateBy(index, 90) }
                tool("Center", icon: "scope") { model.centerContent(index) }
                tool(cell.autoFill ? "Fill: on" : "Fill: off", icon: "arrow.up.left.and.arrow.down.right",
                     active: cell.autoFill && !cell.fit) { model.toggleAutoFill(index) }
                    .disabled(cell.fit)
                    .opacity(cell.fit ? 0.4 : 1)
                tool("Reset", text: "0°") { model.resetRotation(index) }
            }
            .padding(.horizontal, 8)
        }
        .padding(.top, 12)
    }

    private func dial(base: Double, fine: Double) -> some View {
        VStack(spacing: 4) {
            GeometryReader { geo in
                let w = geo.size.width
                ZStack(alignment: .leading) {
                    // One tick every 5°; taller at every 15° and 45°.
                    HStack(spacing: 0) {
                        ForEach(0..<37, id: \.self) { i in
                            let deg = i * 5
                            let major = deg % 45 == 0, mid = deg % 15 == 0
                            Rectangle()
                                .fill(Color.white.opacity(major ? 0.8 : (mid ? 0.45 : 0.25)))
                                .frame(width: 1, height: major ? 24 : (mid ? 16 : 9))
                            if i < 36 { Spacer(minLength: 0) }
                        }
                    }
                    .frame(maxHeight: .infinity)
                    RoundedRectangle(cornerRadius: 2)
                        .fill(Theme.accent)
                        .frame(width: 4, height: 44)
                        .shadow(color: Theme.accent.opacity(0.5), radius: 4)
                        .offset(x: CGFloat((min(max(fine, -90), 90) + 90) / 180) * w - 2)
                }
                .contentShape(Rectangle())
                .gesture(
                    DragGesture(minimumDistance: 0)
                        .onChanged { value in
                            if dragBase == nil {
                                // Hold the quarter turn fixed for the whole drag so the dial never jumps.
                                dragBase = base
                                model.checkpoint()
                            }
                            let fraction = min(max(value.location.x / max(w, 1), 0), 1)
                            let offset = (Double(fraction) * 180 - 90).rounded()
                            if model.setRotation(index, (dragBase ?? 0) + offset) { Haptics.snap() }
                        }
                        .onEnded { _ in
                            dragBase = nil
                            withAnimation(.spring(duration: 0.25)) { model.reclampOffset(index) }
                        }
                )
                .accessibilityElement()
                .accessibilityLabel("Rotation angle")
                .accessibilityValue(formatAngle(model.doc.cells[index].rotation))
                .accessibilityAdjustableAction { direction in
                    model.checkpoint()
                    let step: Double = direction == .increment ? 1 : -1
                    model.setRotation(index, model.doc.cells[index].rotation + step)
                }
            }
            .frame(height: 48)

            HStack {
                Text("−90°"); Spacer(); Text("−45°"); Spacer(); Text("0°"); Spacer(); Text("45°"); Spacer(); Text("90°")
            }
            .font(.caption2.monospacedDigit())
            .foregroundStyle(.secondary)
            Text("Drag to fine-tune · snaps at 0° and ±90°")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    private func tool(_ title: String, icon: String? = nil, text: String? = nil, active: Bool = false,
                      action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 6) {
                Group {
                    if let icon { Image(systemName: icon).font(.system(size: 18, weight: .medium)) }
                    else { Text(text ?? "").font(.system(size: 14, weight: .bold)) }
                }
                .frame(width: 46, height: 40)
                .background(RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(active ? Theme.accent.opacity(0.22) : Theme.raised))
                Text(title).font(.caption2.weight(.medium))
            }
            .foregroundStyle(active ? Theme.accent : Color.white)
            .frame(maxWidth: .infinity)
        }
        .buttonStyle(.plain)
    }
}

/// Speed presets, a fine slider, the keep-pitch switch and the resulting length.
struct SpeedControls: View {
    let speed: Double
    let sourceLength: Double
    @Binding var keepPitch: Bool
    var onBegin: () -> Void
    var onChange: (Double) -> Void

    private let presets: [Double] = [0.25, 0.5, 1, 1.5, 2, 3, 4]

    var body: some View {
        VStack(spacing: 10) {
            HStack(spacing: 6) {
                ForEach(presets, id: \.self) { p in
                    let selected = abs(p - speed) < 0.001
                    Button {
                        onBegin()
                        onChange(p)
                    } label: {
                        Text(formatSpeed(p))
                            .font(.caption.weight(.bold))
                            .frame(maxWidth: .infinity)
                            .frame(height: 34)
                            .background(Capsule().fill(selected ? AnyShapeStyle(Theme.gradient) : AnyShapeStyle(Theme.raised)))
                            .foregroundStyle(selected ? Color.white : Color.white.opacity(0.8))
                    }
                    .buttonStyle(.plain)
                }
            }
            HStack(spacing: 10) {
                Text("0.25×").font(.caption).foregroundStyle(.secondary)
                Slider(value: Binding(get: { speed }, set: { onChange(($0 * 20).rounded() / 20) }),
                       in: EditorModel.speedRange) { editing in if editing { onBegin() } }
                Text("4×").font(.caption).foregroundStyle(.secondary)
                Text(formatSpeed(speed))
                    .font(.subheadline.weight(.bold).monospacedDigit())
                    .frame(width: 52, height: 30)
                    .background(RoundedRectangle(cornerRadius: 8).fill(Theme.raised))
            }
            HStack {
                Toggle("Keep original pitch", isOn: $keepPitch)
                    .font(.footnote)
                    .tint(Theme.accent)
                    .fixedSize()
                Spacer()
                Text("\(String(format: "%.1f", sourceLength)) s → \(String(format: "%.1f", sourceLength / speed)) s")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
        }
    }
}

/// Speed for every clip of the selected video cell, opened from the cell toolbar.
struct CellSpeedPanel: View {
    @Bindable var model: EditorModel
    let index: Int

    var body: some View {
        let cell = model.doc.cells[index]
        VStack(spacing: 12) {
            HStack {
                Label("Speed · Video \(index + 1)", systemImage: "gauge.with.dots.needle.67percent")
                    .font(.subheadline.weight(.semibold))
                Spacer()
                Button("Done") { model.cellTool = nil }
                    .font(.subheadline.bold())
                    .foregroundStyle(Theme.accent)
            }
            SpeedControls(speed: cell.uniformSpeed ?? 1,
                          sourceLength: cell.clips.map(\.sourceDuration).reduce(0, +),
                          keepPitch: Binding(get: { model.doc.keepPitch }, set: { model.checkpoint(); model.doc.keepPitch = $0 }),
                          onBegin: { model.checkpoint() },
                          onChange: { model.setSpeed($0, forCell: index) })
            if cell.uniformSpeed == nil {
                Text("Clips in this video have different speeds; choosing one applies it to all of them.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, 12)
    }
}
