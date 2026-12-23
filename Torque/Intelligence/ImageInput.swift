import Foundation
import ImageIO
import UniformTypeIdentifiers

/// Bereitet Bilder für die Cloud vor: verkleinert, gedreht und neu gespeichert, damit Ort und Kameradaten nicht mitgehen.
enum ImageInput {
    static let maxCount = 6
    private static let maxPixels = 1568

    static func jpegs(_ urls: [URL]) async throws -> [Data] {
        try await Task.detached(priority: .userInitiated) {
            try urls.prefix(maxCount).map { url in
                try Task.checkCancellation()
                return try jpeg(url)
            }
        }.value
    }

    private static func jpeg(_ url: URL) throws -> Data {
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixels,
        ]
        guard url.isFileURL, let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { throw BrainError.badImage }
        let data = NSMutableData()
        guard let target = CGImageDestinationCreateWithData(data, UTType.jpeg.identifier as CFString, 1, nil) else { throw BrainError.badImage }
        CGImageDestinationAddImage(target, image, [kCGImageDestinationLossyCompressionQuality: 0.8] as CFDictionary)
        guard CGImageDestinationFinalize(target) else { throw BrainError.badImage }
        return data as Data
    }
}
