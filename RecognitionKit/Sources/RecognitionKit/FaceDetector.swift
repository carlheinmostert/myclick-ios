import Vision
import CoreGraphics

public struct FaceDetector {
    public init() {}

    /// Throws if Vision fails. Callers treat a throw as "cannot decide" and fail closed;
    /// a genuine no-face image returns an empty array (not a throw).
    public func detectFaces(in image: CGImage) throws -> [FaceBox] {
        let request = VNDetectFaceRectanglesRequest()
        request.revision = VNDetectFaceRectanglesRequestRevision3   // provides yaw/pitch/roll
        let handler = VNImageRequestHandler(cgImage: image, orientation: .up, options: [:])
        try handler.perform([request])
        let w = CGFloat(image.width), h = CGFloat(image.height)
        return (request.results ?? []).map { obs in
            // Vision boundingBox is normalised [0,1] with a bottom-left origin;
            // FaceBox uses image-pixel coordinates with a top-left origin.
            let bb = obs.boundingBox
            let rect = CGRect(x: bb.minX * w,
                              y: (1 - bb.maxY) * h,
                              width: bb.width * w,
                              height: bb.height * h)
            return FaceBox(rect: rect.integral.intersection(CGRect(x: 0, y: 0, width: w, height: h)),
                           yaw: obs.yaw?.doubleValue,
                           pitch: obs.pitch?.doubleValue,
                           roll: obs.roll?.doubleValue)
        }
    }
}
