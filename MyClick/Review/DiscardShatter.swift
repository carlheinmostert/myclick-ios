// MyClick/Review/DiscardShatter.swift
import SwiftUI
import CoreImage
import CoreImage.CIFilterBuiltins

/// The discard exit continues SEAMLESSLY from the live card the user just released (CHANGE 3).
///
/// The live review card already pixelates progressively as it is dragged down (the drag-preview
/// overlay in ReviewView), so by the time the user releases past the discard threshold the card
/// is fully blocky and sitting at some drag offset. DiscardShatter therefore starts ALREADY
/// pixelated (pixelateProgress = 1, no cross-fade / no beat 1) and starts its group at exactly
/// that release offset (`initialOffset`), so the swap from live card to shatter is invisible.
///
/// It then plays a single beat (~0.28 s): the blocky mosaic pours from `initialOffset` down to the
/// trash glyph's real on-screen centre (`trashCenter`), shrinking and fading as it lands. Per-tile
/// drift is biased downward so the mosaic reads as falling/pouring into the bin. Because the
/// drag-preview and the pour use the SAME pixels (DiscardShatter.pixelated), the hand-off has no
/// visible reset to full-size centre and no pixelation restart.
///
/// The pre-pixelated image is rendered once on appear (single shared CIContext); no per-frame
/// Core Image work occurs during the pour.
struct DiscardShatter: View {
    let image: CGImage
    /// The size the photo occupied in the review card. The animation renders at this size so it
    /// pours away from exactly where the photo was.
    let displaySize: CGSize
    /// The trash glyph's on-screen centre in full-screen (ignoresSafeArea) coordinates. The pour
    /// ends here so the blocks land exactly on the trash at the bottom edge (CHANGE 2 / CHANGE 3).
    let trashCenter: CGPoint
    /// The card's drag translation at the moment of the discard commit. The group starts here so
    /// the swap from the live (dragged, pixelated) card to the shatter is seamless (CHANGE 3).
    let initialOffset: CGSize
    let onComplete: () -> Void

    // Already pixelated on appear (no beat 1): the live card handed over a fully blocky frame.
    @State private var pixelateProgress: CGFloat = 1
    // The pour: from the release offset down to the trash, shrinking + fading.
    @State private var dissolveProgress: CGFloat = 0
    @State private var pix: CGImage?

    private let tiles = 10   // grid resolution of the tile drift in the pour; tune on device

    /// One shared context for the whole app — building a fresh CIContext per call is expensive.
    private static let ctx = CIContext()

    var body: some View {
        GeometryReader { geo in
            // The pour vector: from the card's resting centre PLUS the release offset (where the
            // user let go) to the trash glyph's real on-screen centre (CHANGE 3). The group rests
            // centred (maxWidth/maxHeight: .infinity), so the resting centre is geo.size/2; the
            // start point is that centre + initialOffset. Falls back to a downward constant if the
            // trash centre hasn't resolved yet.
            let restCenter = CGPoint(x: geo.size.width / 2, y: geo.size.height / 2)
            let startPoint = CGPoint(x: restCenter.x + initialOffset.width,
                                     y: restCenter.y + initialOffset.height)
            let endPoint = (trashCenter.x > 0 || trashCenter.y > 0)
                ? trashCenter
                : CGPoint(x: restCenter.x, y: max(0, restCenter.y + geo.size.height / 2 - 120))
            // Group offset relative to its resting (centred) position: starts at initialOffset
            // (dissolveProgress 0), ends so the group centre sits on the trash (dissolveProgress 1).
            let pourDX = (endPoint.x - startPoint.x)
            let pourDY = (endPoint.y - startPoint.y)
            ZStack {
                // Sharp original — invisible from the first frame (pixelateProgress starts at 1),
                // kept only so the layer structure matches the live card it replaces.
                Image(decorative: image, scale: 1, orientation: .up)
                    .resizable()
                    .scaledToFit()
                    .frame(width: displaySize.width, height: displaySize.height)
                    .opacity(1 - pixelateProgress)

                // The chunky-pixelated version, tiled for drift — opaque throughout the pour.
                if let pix {
                    ForEach(0..<(tiles * tiles), id: \.self) { idx in
                        tile(idx, image: pix)
                    }
                    .opacity(pixelateProgress)
                }
            }
            .frame(width: displaySize.width, height: displaySize.height)
            // Pour group transforms. At dissolveProgress 0 the group sits at initialOffset (exactly
            // matching the released card); at 1 it has slid onto the trash, shrunk and faded.
            .scaleEffect(1 - dissolveProgress * 0.7)
            .offset(x: initialOffset.width + pourDX * dissolveProgress,
                    y: initialOffset.height + pourDY * dissolveProgress)
            .opacity(1 - dissolveProgress * 0.9)
            .frame(maxWidth: .infinity, maxHeight: .infinity)   // centre the card-sized group
        }
        .onAppear {
            // Compute block size relative to image width: ~24 blocks across, so the mosaic
            // reads clearly at any resolution (avoids the "sub-pixel tiles" failure mode). This is
            // the SAME scale the drag-preview used, so the pixels match exactly (CHANGE 3).
            let blockScale = CGFloat(image.width) / 24
            pix = Self.pixelated(image, scale: blockScale)

            // No beat 1: the live card already handed over a fully pixelated frame at this offset.
            // Pour straight away (~0.28 s) from the release offset down into the trash.
            withAnimation(.easeIn(duration: 0.28)) { dissolveProgress = 1 }

            // Notify caller once the pour lands.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.28) { onComplete() }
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

    /// Chunky-pixelate `image` at `scale` block size, using the shared CIContext. Exposed (not
    /// private) so the drag-preview in ReviewView (CHANGE 3) and the pour here use the SAME pixels,
    /// which is what makes the live-card -> pour hand-off invisible.
    static func pixelated(_ image: CGImage, scale: CGFloat) -> CGImage? {
        let ci = CIImage(cgImage: image)
        let f = CIFilter.pixellate()
        f.inputImage = ci
        f.scale = Float(scale)
        f.center = CGPoint(x: ci.extent.midX, y: ci.extent.midY)
        guard let out = f.outputImage else { return nil }
        return ctx.createCGImage(out, from: ci.extent)
    }
}
