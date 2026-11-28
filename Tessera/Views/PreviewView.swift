import SwiftUI

/// Full-screen preview of the collage.
struct PreviewView: View {
    @Bindable var model: EditorModel
    @Environment(\.dismiss) private var dismiss
    @State private var showControls = true

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            GeometryReader { geo in
                let size = fitSize(ratio: model.doc.format.ratio, in: geo.size)
                CollageCanvas(model: model, size: size, interactive: false, showDividers: false)
                    .position(x: geo.size.width / 2, y: geo.size.height / 2)
            }
            .contentShape(Rectangle())
            .onTapGesture { withAnimation(.easeInOut(duration: 0.2)) { showControls.toggle() } }

            if showControls {
                VStack {
                    HStack {
                        Spacer()
                        Button { dismiss() } label: {
                            Image(systemName: "xmark")
                                .font(.system(size: 16, weight: .bold))
                                .frame(width: 38, height: 38)
                                .background(.ultraThinMaterial, in: Circle())
                        }
                        .foregroundStyle(.white)
                    }
                    Spacer()
                    if model.doc.hasTimedMedia {
                        TransportBar(engine: model.engine)
                            .padding(.vertical, 6)
                            .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
                    }
                }
                .padding(16)
                .transition(.opacity)
            }
        }
        .statusBarHidden()
        .environment(\.colorScheme, .dark)
        .onAppear { if model.doc.hasTimedMedia && !model.engine.isPlaying { model.engine.play() } }
    }
}
