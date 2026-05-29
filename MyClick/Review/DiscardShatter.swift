// MyClick/Review/DiscardShatter.swift
import SwiftUI
import CoreImage
import CoreImage.CIFilterBuiltins

/// The gentle discard animation: the photo stays at its displayed (card) size, pixelates in
/// place, then the whole pixelated image floats upward while shrinking and fading out -
/// dematerialising into the ether like a body in a sci-fi transporter. No full-screen blow-up,
/// no toward-viewer burst, no red glow. The image is pixelated ONCE on appear (single shared
/// CIContext); the tiles only animate transforms on that pre-rendered image, so there is no
/// per-frame Core Image work. ~0.6s.
struct DiscardShatter: View {
    let image: CGImage
    /// The size the photo occupied in the review card. The dematerialise renders at this size,
    /// centred, so it lifts away from exactly where the photo was (not full-screen).
    let displaySize: CGSize
    let onComplete: () -> Void

    @State private var progress: CGFloat = 0   // 0 -> 1 over the animation
    @State private var pix: CGImage?           // pixelated once on appear, reused every frame
    private let tiles = 10                      // grid resolution of the dissolve, tune on device
    private let duration: Double = 0.6          // a gentle float, not a snap

    /// One shared context for the whole app - building a fresh CIContext per call is expensive.
    private static let ctx = CIContext()

    var body: some View {
        // Card-sized tile group, centred in the screen, lifting up + shrinking + fading as one.
        ZStack {
            if let pix {
                ForEach(0..<(tiles * tiles), id: \.self) { idx in
                    tile(idx, image: pix)
                }
            }
        }
        .frame(width: displaySize.width, height: displaySize.height)
        .scaleEffect(1 - progress * 0.65)                       // 1 -> ~0.35
        .offset(y: -displaySize.height * 0.55 * progress)        // drift upward off the top
        .opacity(1 - progress)                                   // fade into the ether
        .frame(maxWidth: .infinity, maxHeight: .infinity)        // centre the card-sized group
        .onAppear {
            pix = Self.pixelated(image, scale: 22)   // chunky mosaic, computed once
            withAnimation(.easeOut(duration: duration)) { progress = 1 }
            DispatchQueue.main.asyncAfter(deadline: .now() + duration) { onComplete() }
        }
        .allowsHitTesting(false)
    }

    private func tile(_ idx: Int, image: CGImage) -> some View {
        let col = idx % tiles, row = idx / tiles
        let size = displaySize
        let tw = size.width / CGFloat(tiles), th = size.height / CGFloat(tiles)
        // A SMALL per-tile drift gives the dissolve a soft particle texture: each tile nudges
        // gently up and slightly outward from centre. Kept tiny (<=18pt) so the dominant motion
        // is the whole group rising and shrinking, not the tiles flying apart.
        let dx = (CGFloat(col) - CGFloat(tiles - 1) / 2) / CGFloat(tiles) * progress * 18
        let dy = (CGFloat(row) - CGFloat(tiles - 1) / 2) / CGFloat(tiles) * progress * 18 - progress * 18
        // Render the pre-pixelated image at the card's size the same way the card shows it
        // (scaledToFit), masked to this tile's cell.
        return Image(decorative: image, scale: 1, orientation: .up)
            .resizable().scaledToFit()
            .frame(width: size.width, height: size.height)
            .mask(Rectangle().frame(width: tw, height: th)
                .position(x: tw * (CGFloat(col) + 0.5), y: th * (CGFloat(row) + 0.5)))
            .offset(x: dx, y: dy)
    }

    private static func pixelated(_ image: CGImage, scale: CGFloat) -> CGImage? {
        let ci = CIImage(cgImage: image)
        let f = CIFilter.pixellate(); f.inputImage = ci; f.scale = Float(scale)
        f.center = CGPoint(x: ci.extent.midX, y: ci.extent.midY)
        guard let out = f.outputImage else { return nil }
        return ctx.createCGImage(out, from: ci.extent)
    }
}
