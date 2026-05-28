import Vision
import CoreGraphics

public struct FaceDetector {
    public init() {}

    public func detectFaces(in image: CGImage) -> [FaceBox] {
        let request = VNDetectFaceRectanglesRequest()
        let handler = VNImageRequestHandler(cgImage: image, orientation: .up, options: [:])
        do {
            try handler.perform([request])
        } catch {
            return []  // fail-closed: no boxes rather than a wrong frame; the caller decides
        }
        let w = CGFloat(image.width), h = CGFloat(image.height)
        return (request.results ?? []).map { obs in
            // Vision boundingBox is normalised [0,1] with a bottom-left origin;
            // FaceBox uses image-pixel coordinates with a top-left origin.
            let bb = obs.boundingBox
            let rect = CGRect(x: bb.minX * w,
                              y: (1 - bb.maxY) * h,
                              width: bb.width * w,
                              height: bb.height * h)
            return FaceBox(rect: rect.integral.intersection(CGRect(x: 0, y: 0, width: w, height: h)))
        }
    }
}
