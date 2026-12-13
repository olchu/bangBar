import AppKit

nonisolated enum ArtworkPalette {
    static let sampleSide = 32
    static let hueBinCount = 36
    /// Pixels greyer or darker than this are background, not color.
    static let minimumSaturation = 0.25
    static let minimumBrightness = 0.2
    /// The winning hue's weight (saturation × brightness per pixel) must reach this share of the pixel count,
    /// so a speck of color is not an accent.
    static let minimumCoverage = 0.02
    /// The accent is lifted to at least these, so it reads on the black panel.
    static let liftedSaturation = 0.45
    static let liftedBrightness = 0.75

    /// The most vivid hue that covers a fair part of the image, made bright enough to read on black;
    /// nil for artwork without one (black and white, near-grey, near-black).
    static func accent(from image: CGImage) -> NSColor? {
        let side = sampleSide
        var pixels = [UInt8](repeating: 0, count: side * side * 4)
        guard let sRGB = CGColorSpace(name: CGColorSpace.sRGB) else { return nil }
        // The context writes through the pointer when drawing, so it must not outlive the buffer access.
        let didDraw = pixels.withUnsafeMutableBytes { buffer in
            guard let context = CGContext(
                data: buffer.baseAddress, width: side, height: side, bitsPerComponent: 8, bytesPerRow: side * 4,
                space: sRGB, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            ) else { return false }
            context.interpolationQuality = .medium
            context.draw(image, in: CGRect(x: 0, y: 0, width: side, height: side))
            return true
        }
        guard didDraw else { return nil }

        var weights = [Double](repeating: 0, count: hueBinCount)
        var sums = [(red: Double, green: Double, blue: Double)](repeating: (0, 0, 0), count: hueBinCount)
        for offset in stride(from: 0, to: pixels.count, by: 4) {
            let alpha = Double(pixels[offset + 3]) / 255
            guard alpha > 0.5 else { continue }
            let red = Double(pixels[offset]) / 255 / alpha
            let green = Double(pixels[offset + 1]) / 255 / alpha
            let blue = Double(pixels[offset + 2]) / 255 / alpha
            let (hue, saturation, brightness) = hsb(red, green, blue)
            guard saturation > minimumSaturation, brightness > minimumBrightness else { continue }

            let bin = min(Int(hue * Double(hueBinCount)), hueBinCount - 1)
            let weight = saturation * brightness
            weights[bin] += weight
            sums[bin].red += red * weight
            sums[bin].green += green * weight
            sums[bin].blue += blue * weight
        }

        // Each bin counts with its neighbours, around the circle, so a color whose hues straddle a bin edge
        // (red, at 0°) is not split in two and beaten by a smaller color that fits one bin.
        let neighbourhoods = weights.indices.map { bin in
            [(bin + hueBinCount - 1) % hueBinCount, bin, (bin + 1) % hueBinCount]
        }
        let scores = neighbourhoods.map { $0.reduce(0) { $0 + weights[$1] } }
        guard let best = scores.indices.max(by: { scores[$0] < scores[$1] }),
              scores[best] >= Double(side * side) * minimumCoverage else { return nil }
        let total = neighbourhoods[best].reduce((red: 0.0, green: 0.0, blue: 0.0)) { total, bin in
            (total.red + sums[bin].red, total.green + sums[bin].green, total.blue + sums[bin].blue)
        }
        let (hue, saturation, brightness) = hsb(
            total.red / scores[best], total.green / scores[best], total.blue / scores[best]
        )
        return NSColor(
            colorSpace: .sRGB,
            hue: hue,
            saturation: max(saturation, liftedSaturation),
            brightness: max(brightness, liftedBrightness),
            alpha: 1
        )
    }

    /// By hand rather than through NSColor: it runs for every sampled pixel.
    private static func hsb(_ red: Double, _ green: Double, _ blue: Double) -> (Double, Double, Double) {
        let maximum = max(red, green, blue)
        let delta = maximum - min(red, green, blue)
        guard delta > 0 else { return (0, 0, maximum) }
        var hue = switch maximum {
        case red: (green - blue) / delta
        case green: (blue - red) / delta + 2
        default: (red - green) / delta + 4
        }
        hue /= 6
        if hue < 0 { hue += 1 }
        return (hue, delta / maximum, maximum)
    }
}
