// MyClick/Review/DiscardShatter.swift
import SwiftUI
import CoreImage
import CoreImage.CIFilterBuiltins

/// The discard animation plays in two distinct beats, ~0.46 s total (sped up ~50%, CHANGE 2).
///
/// Beat 1 (~0.18 s, held at full size): the sharp photo cross-fades into chunky pixel blocks
/// in place. The pixelation scale is computed relative to image width (~24 blocks across) so
/// the blocks are clearly visible regardless of photo resolution. No movement during this beat.
///
/// Beat 2 (~0.28 s): the now-blocky image pours DOWNWARD toward the trash can at the bottom edge,
/// converging toward centre, shrinking and fading as the blocks reach the bin. Per-tile drift is
/// biased downward so the mosaic reads as falling/pouring into the trash rather than dissolving.
/// The pour terminates exactly at the trash glyph's on-screen centre (trashCenterY), which the
/// caller resolves from the trash control's real position.
///
/// The pre-pixelated image is rendered once on appear (single shared CIContext); no per-frame
/// Core Image work occurs during either beat.
struct DiscardShatter: View {
    let image: CGImage
    /// The size the photo occupied in the review card. The animation renders at this size,
    /// centred, so it pours away from exactly where the photo was.
    let displaySize: CGSize
    /// The trash glyph's on-screen centre Y in full-screen (ignoresSafeArea) coordinates. The
    /// pour ends here so the blocks land exactly on the trash at the bottom edge (CHANGE 2).
    let trashCenterY: CGFloat
    let onComplete: () -> Void

    // Beat 1: cross-fade sharp -> pixelated, in place.
    @State private var pixelateProgress: CGFloat = 0
    // Beat 2: pour down + shrink + fade toward the bottom trash.
    @State private var dissolveProgress: CGFloat = 0
    @State private var pix: CGImage?

    private let tiles = 10   // grid resolution of the tile drift in beat 2; tune on device

    /// One shared context for the whole app — building a fresh CIContext per call is expensive.
    private static let ctx = CIContext()

    var body: some View {
        GeometryReader { geo in
            // How far the group travels downward in beat 2: from the centred card to the trash
            // glyph's real on-screen centre at the bottom edge (CHANGE 2). The group rests centred
            // (maxHeight: .infinity), so the resting centre is geo.size.height/2; the pour distance
            // is the gap from there to trashCenterY. Falls back to the old constant if the trash
            // centre hasn't resolved yet.
            let restCenterY = geo.size.height / 2
            let pourDistance = trashCenterY > 0
                ? max(0, trashCenterY - restCenterY)
                : max(0, geo.size.height / 2 - 120)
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
            // The whole mosaic shrinks and slides DOWN toward the trash at the bottom.
            .scaleEffect(1 - dissolveProgress * 0.7)
            .offset(y: pourDistance * dissolveProgress)
            .opacity(1 - dissolveProgress * 0.9)
            .frame(maxWidth: .infinity, maxHeight: .infinity)   // centre the card-sized group
        }
        .onAppear {
            // Compute block size relative to image width: ~24 blocks across, so the mosaic
            // reads clearly at any resolution (avoids the "sub-pixel tiles" failure mode).
            let blockScale = CGFloat(image.width) / 24
            pix = Self.pixelated(image, scale: blockScale)

            // Beat 1: cross-fade in place (~0.18 s, ~50% faster — CHANGE 2).
            withAnimation(.easeOut(duration: 0.18)) { pixelateProgress = 1 }

            // Beat 2: pour down (~0.28 s) — starts immediately after beat 1 settles.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.18) {
                withAnimation(.easeIn(duration: 0.28)) { dissolveProgress = 1 }
            }

            // Notify caller once the full sequence is done (~0.46 s total).
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.46) { onComplete() }
        }
        .allowsHitTesting(false)
    }

    private func tile(_ idx: Int, image: CGImage) -> some View {
        let col = idx % tiles, row = idx / tiles
        let size = displaySize
        let tw = size.width / CGFloat(tiles), th = size.height / CGFloat(tiles)
        // Per-tile drift during beat 2 makes the mosaic read as pouring into the bin: each tile
        // narrows horizontally toward centre and is biased DOWNWARD, so the blocks funnel into the
        // trash rather than dissolving in place. Kept modest so the dominant motion is still the
        // whole group sliding down and shrinking.
        let dx = -(CGFloat(col) - CGFloat(tiles - 1) / 2) / CGFloat(tiles) * dissolveProgress * 22
        let dy = (CGFloat(row) - CGFloat(tiles - 1) / 2) / CGFloat(tiles) * dissolveProgress * 14
              + dissolveProgress * 22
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
