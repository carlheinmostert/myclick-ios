// MyClick/Review/DiscardShatter.swift
import SwiftUI
import CoreImage
import CoreImage.CIFilterBuiltins

/// The dramatic discard animation: the photo lifts up, pixelates, a red glow blooms, and the
/// mosaic tiles burst apart-and-up while fading - the photo being anonymised and destroyed.
/// The image is pixelated ONCE on appear (single shared CIContext); the tiles only animate
/// transforms on that pre-rendered image, so there is no per-frame Core Image work. ~300ms.
struct DiscardShatter: View {
    let image: CGImage
    let onComplete: () -> Void

    @State private var progress: CGFloat = 0   // 0 -> 1 over the animation
    @State private var pix: CGImage?           // pixelated once on appear, reused every frame
    private let tiles = 8                       // grid resolution of the burst, tune on device

    /// One shared context for the whole app - building a fresh CIContext per call is expensive.
    private static let ctx = CIContext()

    var body: some View {
        GeometryReader { geo in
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
            pix = Self.pixelated(image, scale: 24)   // chunky mosaic, computed once
            withAnimation(.easeIn(duration: 0.28)) { progress = 1 }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.30) { onComplete() }
        }
        .allowsHitTesting(false)
    }

    private func tile(_ idx: Int, image: CGImage, in size: CGSize) -> some View {
        let col = idx % tiles, row = idx / tiles
        let tw = size.width / CGFloat(tiles), th = size.height / CGFloat(tiles)
        // each tile drifts outward from centre and is biased upward, so it reads as the photo
        // lifting up and bursting apart.
        let dx = (CGFloat(col) - CGFloat(tiles - 1) / 2) * progress * 30
        let dy = (CGFloat(row) - CGFloat(tiles - 1) / 2) * progress * 30 - progress * 120
        return Image(decorative: image, scale: 1, orientation: .up)
            .resizable().scaledToFill()
            .frame(width: size.width, height: size.height)
            .mask(Rectangle().frame(width: tw, height: th)
                .position(x: tw * (CGFloat(col) + 0.5), y: th * (CGFloat(row) + 0.5)))
            .offset(x: dx, y: dy)
            .opacity(1 - progress)
    }

    private static func pixelated(_ image: CGImage, scale: CGFloat) -> CGImage? {
        let ci = CIImage(cgImage: image)
        let f = CIFilter.pixellate(); f.inputImage = ci; f.scale = Float(scale)
        f.center = CGPoint(x: ci.extent.midX, y: ci.extent.midY)
        guard let out = f.outputImage else { return nil }
        return ctx.createCGImage(out, from: ci.extent)
    }
}
