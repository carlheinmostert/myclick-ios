// MyClick/Review/DiscardShatter.swift
import SwiftUI
import CoreImage
import CoreImage.CIFilterBuiltins

/// The discard animation plays in two distinct beats, ~0.9 s total.
///
/// Beat 1 (~0.35 s, held at full size): the sharp photo cross-fades into chunky pixel blocks
/// in place. The pixelation scale is computed relative to image width (~24 blocks across) so
/// the blocks are clearly visible regardless of photo resolution. No movement during this beat.
///
/// Beat 2 (~0.55 s): the now-blocky image floats upward, shrinks, and fades into the ether.
/// A gentle per-tile drift adds soft particle texture.
///
/// The pre-pixelated image is rendered once on appear (single shared CIContext); no per-frame
/// Core Image work occurs during either beat.
struct DiscardShatter: View {
    let image: CGImage
    /// The size the photo occupied in the review card. The animation renders at this size,
    /// centred, so it lifts away from exactly where the photo was.
    let displaySize: CGSize
    let onComplete: () -> Void

    // Beat 1: cross-fade sharp -> pixelated, in place.
    @State private var pixelateProgress: CGFloat = 0
    // Beat 2: float up + shrink + fade.
    @State private var dissolveProgress: CGFloat = 0
    @State private var pix: CGImage?

    private let tiles = 10   // grid resolution of the tile drift in beat 2; tune on device

    /// One shared context for the whole app — building a fresh CIContext per call is expensive.
    private static let ctx = CIContext()

    var body: some View {
        ZStack {
            // Beat 1 layer A: sharp original, fades OUT as pixelateProgress rises.
            Image(decorative: image, scale: 1, orientation: .up)
                .resizable()
                .scaledToFit()
                .frame(width: displaySize.width, height: displaySize.height)
                .opacity(1 - pixelateProgress)

            // Beat 1 layer B / Beat 2 source: the chunky-pixelated version, tiled for drift.
            if let pix {
                ForEach(0..<(tiles * tiles), id: \.self) { idx in
                    tile(idx, image: pix)
                }
                .opacity(pixelateProgress)   // fades IN during beat 1; stays opaque through beat 2
            }
        }
        .frame(width: displaySize.width, height: displaySize.height)
        // Beat 2 group transforms — no effect while dissolveProgress == 0 (during beat 1).
        .scaleEffect(1 - dissolveProgress * 0.65)
        .offset(y: -displaySize.height * 0.55 * dissolveProgress)
        .opacity(1 - dissolveProgress)
        .frame(maxWidth: .infinity, maxHeight: .infinity)   // centre the card-sized group
        .onAppear {
            // Compute block size relative to image width: ~24 blocks across, so the mosaic
            // reads clearly at any resolution (avoids the "sub-pixel tiles" failure mode).
            let blockScale = CGFloat(image.width) / 24
            pix = Self.pixelated(image, scale: blockScale)

            // Beat 1: cross-fade in place.
            withAnimation(.easeOut(duration: 0.35)) { pixelateProgress = 1 }

            // Beat 2: dissolve — starts immediately after beat 1 settles.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
                withAnimation(.easeIn(duration: 0.55)) { dissolveProgress = 1 }
            }

            // Notify caller once the full sequence is done (~0.90 s total).
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.90) { onComplete() }
        }
        .allowsHitTesting(false)
    }

    private func tile(_ idx: Int, image: CGImage) -> some View {
        let col = idx % tiles, row = idx / tiles
        let size = displaySize
        let tw = size.width / CGFloat(tiles), th = size.height / CGFloat(tiles)
        // Small per-tile drift during beat 2 gives the dissolve a soft particle texture.
        // Each tile nudges gently up and slightly outward from centre. Kept tiny (<=18 pt) so
        // the dominant motion is the whole group rising and shrinking, not tiles flying apart.
        let dx = (CGFloat(col) - CGFloat(tiles - 1) / 2) / CGFloat(tiles) * dissolveProgress * 18
        let dy = (CGFloat(row) - CGFloat(tiles - 1) / 2) / CGFloat(tiles) * dissolveProgress * 18
              - dissolveProgress * 18
        // Render the pre-pixelated image at card size (matching how the card shows it),
        // masked to this tile's cell.
        return Image(decorative: image, scale: 1, orientation: .up)
            .resizable()
            .scaledToFit()
            .frame(width: size.width, height: size.height)
            .mask(
                Rectangle()
                    .frame(width: tw, height: th)
                    .position(x: tw * (CGFloat(col) + 0.5), y: th * (CGFloat(row) + 0.5))
            )
            .offset(x: dx, y: dy)
    }

    private static func pixelated(_ image: CGImage, scale: CGFloat) -> CGImage? {
        let ci = CIImage(cgImage: image)
        let f = CIFilter.pixellate()
        f.inputImage = ci
        f.scale = Float(scale)
        f.center = CGPoint(x: ci.extent.midX, y: ci.extent.midY)
        guard let out = f.outputImage else { return nil }
        return ctx.createCGImage(out, from: ci.extent)
    }
}
