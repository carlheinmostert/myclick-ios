import CoreGraphics

/// One detected face, in the source image's pixel coordinates with a top-left origin.
public struct FaceBox: Equatable, Sendable {
    public let rect: CGRect
    public init(rect: CGRect) { self.rect = rect }
}
