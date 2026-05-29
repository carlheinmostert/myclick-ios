// MyClick/Review/DiscardShatter.swift
import SwiftUI
import CoreImage
import CoreImage.CIFilterBuiltins

/// The dramatic discard animation: the photo pixelates, a red glow blooms, and the mosaic tiles
/// burst apart and fade - the photo being anonymised and destroyed. ~350ms, tune on device.
struct DiscardShatter: View {
    let image: CGImage
    let onComplete: () -> Void

    @State private var progress: CGFloat = 0   // 0 -> 1 over the animation
    private let tiles = 8                       // grid resolution of the burst, tune on device

    var body: some View {
        GeometryReader { geo in
            let pix = pixelated(image, scale: 6 + progress * 30)   // grows chunkier as it dies
            ZStack {
                if let pix {
                    ForEach(0..<(tiles * tiles), id: \.self) { idx in
                        tile(idx, image: pix, in: geo.size)
                    }
                }
            }
            .overlay(Color.red.opacity(0.35 * sin(progress * CGFloat.pi)))   // red glow blooms then fades
        }
        .onAppear {
            withAnimation(.easeIn(duration: 0.35)) { progress = 1 }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.36) { onComplete() }
        }
        .allowsHitTesting(false)
    }

    private func tile(_ idx: Int, image: CGImage, in size: CGSize) -> some View {
        let col = idx % tiles, row = idx / tiles
        let tw = size.width / CGFloat(tiles), th = size.height / CGFloat(tiles)
        // each tile drifts outward from centre and fades
        let dx = (CGFloat(col) - CGFloat(tiles - 1) / 2) * progress * 26
        let dy = (CGFloat(row) - CGFloat(tiles - 1) / 2) * progress * 26
        return Image(decorative: image, scale: 1, orientation: .up)
            .resizable().scaledToFill()
            .frame(width: size.width, height: size.height)
            .mask(Rectangle().frame(width: tw, height: th)
                .position(x: tw * (CGFloat(col) + 0.5), y: th * (CGFloat(row) + 0.5)))
            .offset(x: dx, y: dy)
            .opacity(1 - progress)
    }

    private func pixelated(_ image: CGImage, scale: CGFloat) -> CGImage? {
        let ci = CIImage(cgImage: image)
        let f = CIFilter.pixellate(); f.inputImage = ci; f.scale = Float(scale)
        f.center = CGPoint(x: ci.extent.midX, y: ci.extent.midY)
        guard let out = f.outputImage else { return nil }
        return CIContext().createCGImage(out, from: ci.extent)
    }
}
