import Foundation
import ImageIO

/// Decodes an image already scaled down, so a large cover, og:image or screenshot is never kept or drawn at full size.
/// Blocks on decoding; call off the main thread where the source can be large.
nonisolated enum ImageThumbnail {
    /// About twice the largest artwork or preview on screen.
    private static let maxPixelSize = 320

    static func make(from data: Data) -> CGImage? {
        CGImageSourceCreateWithData(data as CFData, nil).flatMap(make)
    }

    /// Reads the file through ImageIO, which can decode a JPEG at reduced scale instead of loading it whole.
    static func make(contentsOf url: URL) -> CGImage? {
        CGImageSourceCreateWithURL(url as CFURL, nil).flatMap(make)
    }

    private static func make(_ source: CGImageSource) -> CGImage? {
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixelSize
        ]
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
    }
}
