import SwiftUI

/// Coral trim that rides ON the shutter's TOP contour (CHANGE 3). Instead of a full 180deg
/// semicircle through the shutter's equator, it draws a concentric CAP over the top: the flat lines
/// run in from the screen edges to two endpoints sitting ABOVE the shutter centre (near the top),
/// then a concentric arc caps over the top between them. The flat lines are tangent near the top, so
/// the line hugs the upper contour rather than cutting across the middle. Drawn as a Shape so it can
/// be stroked as an overlay with `.allowsHitTesting(false)`; it never blocks the shutter tap.
///
/// Geometry is device-tunable (exact placement is dialled in on device):
/// - `center` is the shutter centre (rect midX, midY from the resolved anchor).
/// - `radius` is the shutter's radius (rect.width / 2).
/// - `gap` is a small concentric offset above the shutter rim (~6).
/// - `capHalfAngle` is how far around the top the cap spans from vertical (~55deg); larger = wider cap.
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
    var center: CGPoint
    var radius: CGFloat
    var gap: CGFloat = 6
    var capHalfAngle: CGFloat = 55   // degrees from vertical that the cap spans on each side

    func path(in rect: CGRect) -> Path {
        var p = Path()
        let ringR = radius + gap
        let capRad = capHalfAngle * .pi / 180
        // Cap endpoints sit ABOVE the centre, near the shutter top: y = center.y - ringR*cos(half),
        // x = center.x -/+ ringR*sin(half). The flat lines run from the screen edges to these
        // endpoints at that (raised) height, so they ride near the top contour, not the equator.
        let flatY = center.y - ringR * cos(capRad)
        let leftEnd = CGPoint(x: center.x - ringR * sin(capRad), y: flatY)
        let rightEnd = CGPoint(x: center.x + ringR * sin(capRad), y: flatY)
        // Left flat segment from the screen edge to the left cap endpoint.
        p.move(to: CGPoint(x: rect.minX, y: flatY))
        p.addLine(to: leftEnd)
        // Concentric cap over the TOP between the endpoints. In SwiftUI's y-down space, sweeping with
        // clockwise=false from (180 + capHalfAngle) to (-capHalfAngle) passes over the top (through
        // 270deg = the topmost point, y < center.y), so the cap bulges UP and hugs the shutter top.
        p.addArc(center: center,
                 radius: ringR,
                 startAngle: .degrees(180 + Double(capHalfAngle)),
                 endAngle: .degrees(-Double(capHalfAngle)),
                 clockwise: false)
        // Right flat segment from the right cap endpoint to the screen edge.
        p.move(to: rightEnd)
        p.addLine(to: CGPoint(x: rect.maxX, y: flatY))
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
        // Coral trim that caps over the shutter's TOP contour (CHANGE 3). Anchored to the shutter
        // Button's ACTUAL frame (resolved from ShutterCenterKey into the overlay's coordinate space)
        // rather than a guessed offset, so the cap hugs the real shutter on any device. Non-hit-testing
        // so it never intercepts the shutter tap; the flat lines ride near the top contour and the
        // concentric cap bulges over the top, rather than crossing the shutter's middle. Geometry
        // constants are device-tunable.
        .overlayPreferenceValue(ShutterCenterKey.self) { anchor in
            GeometryReader { proxy in
                if let anchor {
                    let rect = proxy[anchor]
                    ShutterTrim(center: CGPoint(x: rect.midX, y: rect.midY),
                                radius: rect.width / 2)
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
