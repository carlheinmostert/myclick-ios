import SwiftUI

/// Coral trim line along the viewport bottom that arcs up and over the shutter (CHANGE 3). It runs
/// the full width and, at the centre, lifts into a tight concentric semicircle over the shutter so
/// the shutter "pokes through" the trim. Drawn as a Shape so it can be stroked as an overlay with
/// `.allowsHitTesting(false)`; it never blocks the shutter tap.
///
/// Geometry is device-tunable (exact placement is dialled in on device):
/// - `centerX` is the shutter centre (width / 2 from the GeometryReader).
/// - `trimY` is the flat-line height (where the straight segments sit).
/// - `arcRadius` is the concentric arc radius (shutterRadius + a small gap).
/// The arc is centred on the shutter centre; the flat lines meet it tangentially at `trimY`.
/// Captures the shutter button's actual on-screen frame so the coral trim can anchor to it rather
/// than a guessed offset (CHANGE 3) — the same anchorPreference -> overlay-coordinate-space pattern
/// ReviewView uses for the folder/trash targets. The shutter Button tags itself with an
/// .anchorPreference(bounds); the overlay resolves it against its own coordinate space.
private struct ShutterCenterKey: PreferenceKey {
    static var defaultValue: Anchor<CGRect>? = nil
    static func reduce(value: inout Anchor<CGRect>?, nextValue: () -> Anchor<CGRect>?) {
        value = nextValue() ?? value
    }
}

private struct ShutterTrim: Shape {
    var centerX: CGFloat
    var trimY: CGFloat
    var arcRadius: CGFloat

    func path(in rect: CGRect) -> Path {
        var p = Path()
        // Horizontal half-extent the arc occupies at the flat-line height: the arc rises from the
        // points where a circle of `arcRadius` (centred at (centerX, trimY)) crosses y = trimY,
        // i.e. exactly +/- arcRadius from centre. So the flat lines run to centerX -/+ arcRadius.
        let leftJoin = centerX - arcRadius
        // Left flat segment, into the left side of the arc.
        p.move(to: CGPoint(x: rect.minX, y: trimY))
        p.addLine(to: CGPoint(x: leftJoin, y: trimY))
        // Concentric semicircle UP and over the shutter (centre at the shutter centre). Sweeping
        // from 180deg to 0deg through the TOP (clockwise=false in SwiftUI's y-down space) lifts the
        // curve above trimY so the shutter pokes through.
        p.addArc(center: CGPoint(x: centerX, y: trimY),
                 radius: arcRadius,
                 startAngle: .degrees(180),
                 endAngle: .degrees(0),
                 clockwise: false)
        // Right flat segment to the right edge.
        p.addLine(to: CGPoint(x: rect.maxX, y: trimY))
        return p
    }
}

struct ViewfinderView: View {
    @ObservedObject var model: ViewfinderModel
    @ObservedObject var queue: ReviewQueue
    @ObservedObject var settings: AppSettings
    @State private var showError = false
    @State private var showReview = false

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
                HStack {
                    Button { model.flipCamera() } label: {
                        Image(systemName: "arrow.triangle.2.circlepath.camera")
                            .font(.title2).foregroundStyle(.white).frame(width: 56, height: 56)
                    }
                    Spacer()
                    Button { model.shutter() } label: {
                        Circle().fill(.white).frame(width: 72, height: 72)
                            .overlay(Circle().stroke(.black.opacity(0.2), lineWidth: 2))
                    }
                    // Publish the shutter's real frame so the coral trim hugs it on any device (CHANGE 3).
                    .anchorPreference(key: ShutterCenterKey.self, value: .bounds) { $0 }
                    Spacer()
                    Color.clear.frame(width: 56, height: 56)   // balances the flip button so the shutter stays centred
                }
                .padding(.horizontal, 28)
                .padding(.bottom, 40)
            }
        }
        // Coral trim line that arcs over the shutter (CHANGE 3). Anchored to the shutter Button's
        // ACTUAL frame (resolved from ShutterCenterKey into the overlay's coordinate space) rather
        // than a guessed offset, so the arc hugs the real shutter on any device. Non-hit-testing so
        // it never intercepts the shutter tap; the flat line runs through the shutter centre and the
        // arc is concentric, hugging the shutter top. Geometry constants are device-tunable.
        .overlayPreferenceValue(ShutterCenterKey.self) { anchor in
            GeometryReader { proxy in
                if let anchor {
                    let rect = proxy[anchor]
                    ShutterTrim(centerX: rect.midX,
                                trimY: rect.midY,                 // flat line through the shutter centre
                                arcRadius: rect.width / 2 + 8)    // concentric, hugging the shutter top
                        .stroke(Color.brandAccent, lineWidth: 2.5)
                }
            }
            .allowsHitTesting(false)
        }
        .overlay(alignment: .bottomTrailing) {
            Text(BuildInfo.label + (model.lastCaptureMs.map { "  \($0)ms" } ?? ""))
                .font(.caption2.monospacedDigit())
                .foregroundStyle(.white.opacity(0.85))
                .padding(.horizontal, 6).padding(.vertical, 3)
                .background(.black.opacity(0.4), in: Capsule())
                .padding(.trailing, 14).padding(.bottom, 52)
        }
        .overlay(alignment: .top) {
            if queue.count > 0 {
                Button {
                    showReview = true
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "tray.full.fill")
                        Text("\(queue.count) to review")
                    }
                    .font(.subheadline.bold())
                    .foregroundStyle(.white)
                    .padding(.horizontal, 14).padding(.vertical, 8)
                    .background(Color.brandAccent, in: Capsule())
                }
                .padding(.top, 8)
            }
        }
        .fullScreenCover(isPresented: $showReview) {
            ReviewView(queue: queue, settings: settings)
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
