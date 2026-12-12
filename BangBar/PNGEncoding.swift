import Foundation
import ImageIO
import UniformTypeIdentifiers

/// Nonisolated: clipboard capture and file shelf imports encode off the main thread.
nonisolated enum PNGEncoding {
    /// Re-encodes any ImageIO-readable image as PNG without a full bitmap decode.
    static func pngData(from encodedData: Data) -> Data? {
        guard let source = CGImageSourceCreateWithData(encodedData as CFData, nil),
              let output = CFDataCreateMutable(nil, 0),
              let destination = CGImageDestinationCreateWithData(
                output,
                UTType.png.identifier as CFString,
                1,
                nil
              ) else { return nil }

        CGImageDestinationAddImageFromSource(destination, source, 0, nil)
        guard CGImageDestinationFinalize(destination) else { return nil }
        return output as Data
    }

    static func isPNG(_ data: Data) -> Bool {
        data.starts(with: [0x89, 0x50, 0x4E, 0x47])
    }
}
