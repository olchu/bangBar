import AppKit

@main
struct ArtworkPaletteTests {
    static func main() {
        let red = image(CGColor(srgbRed: 0.85, green: 0.1, blue: 0.12, alpha: 1))
        expect(hue(of: red).map { $0 < 0.03 || $0 > 0.97 } ?? false, "a red cover gives a red accent")

        let blueBand = image(CGColor(gray: 0.05, alpha: 1),
                             patch: (CGColor(srgbRed: 0.1, green: 0.3, blue: 0.9, alpha: 1), CGRect(x: 0, y: 0, width: 64, height: 16)))
        expect(hue(of: blueBand).map { abs($0 - 0.62) < 0.05 } ?? false, "a blue band on black is found")

        let dimGreen = ArtworkPalette.accent(from: image(CGColor(srgbRed: 0.05, green: 0.3, blue: 0.08, alpha: 1)))
        expect((dimGreen?.usingColorSpace(.sRGB)?.brightnessComponent ?? 0) >= ArtworkPalette.liftedBrightness - 0.001,
               "a dim color is lifted to read on black")

        let blackAndWhite = image(CGColor(gray: 0.5, alpha: 1),
                                  patch: (CGColor(gray: 0.9, alpha: 1), CGRect(x: 0, y: 0, width: 32, height: 64)))
        expect(ArtworkPalette.accent(from: blackAndWhite) == nil, "black and white artwork has no accent")

        let speck = image(CGColor(gray: 0.1, alpha: 1),
                          patch: (CGColor(srgbRed: 1, green: 0.8, blue: 0, alpha: 1), CGRect(x: 0, y: 0, width: 2, height: 2)))
        expect(ArtworkPalette.accent(from: speck) == nil, "a speck of color is not enough")
        let context = CGContext(data: nil, width: 64, height: 64, bitsPerComponent: 8, bytesPerRow: 0,
                                space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        for (color, x, width) in [
            (CGColor(srgbRed: 1, green: 0, blue: 0.09, alpha: 1), 0, 21),
            (CGColor(srgbRed: 1, green: 0.09, blue: 0, alpha: 1), 21, 21),
            (CGColor(srgbRed: 1, green: 0.55, blue: 0, alpha: 1), 42, 22),
        ] {
            context.setFillColor(color)
            context.fill(CGRect(x: x, y: 0, width: width, height: 64))
        }
        let straddlingRed = hue(of: context.makeImage()!)
        expect(straddlingRed.map { $0 < 0.04 || $0 > 0.96 } ?? false,
               "red on both sides of 0° beats a smaller orange, got \(String(describing: straddlingRed))")
        print("PASS: artwork palette")
    }

    static func image(_ background: CGColor, patch: (CGColor, CGRect)? = nil) -> CGImage {
        let context = CGContext(data: nil, width: 64, height: 64, bitsPerComponent: 8, bytesPerRow: 0,
                                space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.setFillColor(background)
        context.fill(CGRect(x: 0, y: 0, width: 64, height: 64))
        if let (color, rect) = patch {
            context.setFillColor(color)
            context.fill(rect)
        }
        return context.makeImage()!
    }

    static func hue(of image: CGImage) -> CGFloat? {
        ArtworkPalette.accent(from: image)?.usingColorSpace(.sRGB)?.hueComponent
    }

    static func expect(_ condition: Bool, _ message: String) {
        guard !condition else { return }
        print("FAIL: \(message)")
        exit(1)
    }
}
