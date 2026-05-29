import SwiftUI

struct ViewfinderView: View {
    @ObservedObject var model: ViewfinderModel
    @State private var showError = false

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            if let img = model.displayImage {
                Image(decorative: img, scale: 1, orientation: .up)
                    .resizable()
                    .scaledToFit()
            } else {
                // Fail-closed: show nothing recognisable until a processed (safe) frame exists.
                ProgressView().tint(.white)
            }
            VStack {
                Spacer()
                Button {
                    Task { await model.shutter() }
                } label: {
                    Circle().fill(.white).frame(width: 72, height: 72)
                        .overlay(Circle().stroke(.black.opacity(0.2), lineWidth: 2))
                }
                .padding(.bottom, 40)
            }
        }
        .onAppear { model.start() }
        .onDisappear { model.stop() }
        .onChange(of: model.lastError) { _, newValue in showError = (newValue != nil) }
        .alert("Capture failed", isPresented: $showError) {
            Button("OK") { model.lastError = nil }
        } message: {
            Text(model.lastError ?? "")
        }
    }
}
