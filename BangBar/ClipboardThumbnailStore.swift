import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// Small copies of clipboard images on disk: decoding a full-size screenshot for a card takes tens of milliseconds.
nonisolated struct ClipboardThumbnailStore: Sendable {
    let imagesDirectory: URL
    let thumbnailsDirectory: URL

    /// Blocks; call off the main thread. A missing thumbnail is made from the image and stored.
    func load(_ fileName: String) -> CGImage? {
        if let stored = ImageThumbnail.make(contentsOf: thumbnailURL(fileName)) { return stored }
        return make(fileName)
    }

    @discardableResult
    func make(_ fileName: String) -> CGImage? {
        let imageURL = imagesDirectory.appendingPathComponent(fileName)
        guard let image = ImageThumbnail.make(contentsOf: imageURL) else { return nil }
        let url = thumbnailURL(fileName)
        try? Self.encoded(image)?.write(to: url, options: .atomic)
        // The item may have been deleted while its thumbnail was being made.
        if !FileManager.default.fileExists(atPath: imageURL.path) {
            try? FileManager.default.removeItem(at: url)
        }
        return image
    }

    func remove(_ fileName: String) {
        try? FileManager.default.removeItem(at: thumbnailURL(fileName))
    }

    /// Named like the image whatever the encoding: ImageIO goes by the content, and cleanup matches names.
    private func thumbnailURL(_ fileName: String) -> URL {
        thumbnailsDirectory.appendingPathComponent(fileName)
    }

    private static func encoded(_ image: CGImage) -> Data? {
        let isOpaque = [.none, .noneSkipFirst, .noneSkipLast].contains(image.alphaInfo)
        let type: UTType = isOpaque ? .jpeg : .png
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(data, type.identifier as CFString, 1, nil) else {
            return nil
        }
        CGImageDestinationAddImage(destination, image, [kCGImageDestinationLossyCompressionQuality: 0.9] as CFDictionary)
        return CGImageDestinationFinalize(destination) ? data as Data : nil
    }
}
