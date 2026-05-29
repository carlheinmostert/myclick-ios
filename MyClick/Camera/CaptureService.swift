import Photos
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers
import RecognitionKit

protocol PhotoSaving {
    func save(_ image: CGImage) async throws
}

/// Writes a CGImage to the Photos library as a JPEG. Used for the obscured output only.
struct PhotoLibrarySaver: PhotoSaving {
    struct SaveError: Error {}
    func save(_ image: CGImage) async throws {
        let data = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(
            data, UTType.jpeg.identifier as CFString, 1, nil) else { throw SaveError() }
        CGImageDestinationAddImage(dest, image, nil)
        guard CGImageDestinationFinalize(dest) else { throw SaveError() }
        try await PHPhotoLibrary.shared().performChanges {
            let req = PHAssetCreationRequest.forAsset()
            req.addResource(with: .photo, data: data as Data, options: nil)
        }
    }
}

/// Shutter path: run the rigorous capture pipeline on the in-memory original, save ONLY the
/// obscured result, fail-closed. The original is never written to disk.
struct CaptureService {
    struct ProcessingFailed: Error {}
    let processor: CaptureProcessor
    let saver: PhotoSaving

    @discardableResult
    func capture(original: CGImage, roster: [EnrolledPerson]) async throws -> Int {
        guard let result = processor.process(original, roster: roster) else {
            throw ProcessingFailed()
        }
        try await saver.save(result.image)
        return result.faces.count
    }
}
