import CoreImage
import ImageIO
import Photos
import UIKit

nonisolated enum PhotoSaver {
    private static let context = CIContext()

    /// Crops and grades the captured image, saves it (with the DNG alongside when shot in RAW),
    /// and returns a small thumbnail.
    static func save(_ photo: CapturedPhoto, look: Look, intensity: Double, grade: ColorGrade, aspect: AspectRatio, portrait: Bool) async throws -> UIImage? {
        let status = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
        guard status == .authorized || status == .limited else { throw SaveError.notAuthorized }

        var image = grade.apply(to: look.apply(to: aspect.crop(photo.image, portrait: portrait), intensity: intensity))
        // Pixels are already upright; make sure the file doesn't rotate them again.
        var properties = photo.image.properties
        properties[kCGImagePropertyOrientation as String] = 1
        if var tiff = properties[kCGImagePropertyTIFFDictionary as String] as? [String: Any] {
            tiff[kCGImagePropertyTIFFOrientation as String] = 1
            properties[kCGImagePropertyTIFFDictionary as String] = tiff
        }
        image = image.settingProperties(properties)

        let colorSpace = CGColorSpace(name: CGColorSpace.displayP3) ?? CGColorSpaceCreateDeviceRGB()
        guard let data = context.heifRepresentation(of: image, format: .RGBA8, colorSpace: colorSpace, options: [:])
            ?? context.jpegRepresentation(of: image, colorSpace: colorSpace, options: [:]) else {
            throw SaveError.encodingFailed
        }

        try await PHPhotoLibrary.shared().performChanges {
            let request = PHAssetCreationRequest.forAsset()
            request.addResource(with: .photo, data: data, options: nil)
            if let raw = photo.rawData {
                request.addResource(with: .alternatePhoto, data: raw, options: nil)
            }
        }

        let thumbScale = 240 / max(image.extent.width, image.extent.height)
        let thumb = image.transformed(by: CGAffineTransform(scaleX: thumbScale, y: thumbScale))
        return context.createCGImage(thumb, from: thumb.extent).map { UIImage(cgImage: $0) }
    }

    enum SaveError: LocalizedError {
        case notAuthorized, encodingFailed

        var errorDescription: String? {
            switch self {
            case .notAuthorized: "ไม่ได้รับสิทธิ์บันทึกลงคลังรูปภาพ"
            case .encodingFailed: "แปลงไฟล์ภาพไม่สำเร็จ"
            }
        }
    }
}
