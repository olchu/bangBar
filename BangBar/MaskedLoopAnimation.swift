import AVFoundation
import AppKit
import SwiftUI

/// A short looping clip of a light figure on black, played with the black made transparent, so it sits on any
/// panel material. The clip is decoded once into small frames that Core Animation cycles, with no player running.
struct MaskedLoopAnimation: NSViewRepresentable {
    let resourceName: String
    /// The side it is shown at; frames are decoded at twice that, for Retina.
    let pointSize: CGFloat
    let isPlaying: Bool

    func makeNSView(context: Context) -> AnimationView {
        let view = AnimationView()
        if let url = Bundle.main.url(forResource: resourceName, withExtension: "mp4") {
            Task { @MainActor in
                view.frames = await MaskedLoopFrames.frames(for: url, pixelSide: Int(pointSize * 2))
            }
        }
        return view
    }

    func updateNSView(_ view: AnimationView, context: Context) {
        view.isPlaying = isPlaying
    }

    final class AnimationView: NSView {
        var frames: [CGImage] = [] {
            didSet { updateAnimation() }
        }

        var isPlaying = false {
            didSet {
                guard isPlaying != oldValue else { return }
                updateAnimation()
            }
        }

        private let frameLayer = CALayer()

        override init(frame frameRect: NSRect) {
            super.init(frame: frameRect)
            wantsLayer = true
            // A standalone layer animates every change implicitly: it would grow into place and cross-fade on pause.
            frameLayer.actions = ["contents": NSNull(), "bounds": NSNull(), "position": NSNull()]
            frameLayer.contentsGravity = .resizeAspect
            layer?.addSublayer(frameLayer)
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) {
            nil
        }

        override func layout() {
            super.layout()
            frameLayer.frame = bounds
        }

        private func updateAnimation() {
            frameLayer.removeAnimation(forKey: "frames")
            frameLayer.contents = frames.first
            guard isPlaying, frames.count > 1 else { return }

            let animation = CAKeyframeAnimation(keyPath: "contents")
            animation.values = frames
            animation.calculationMode = .discrete
            animation.duration = Double(frames.count) / MaskedLoopFrames.framesPerSecond
            animation.repeatCount = .infinity
            frameLayer.add(animation, forKey: "frames")
        }
    }
}

nonisolated enum MaskedLoopFrames {
    static let framesPerSecond = 30.0
    /// The figure is mid grey; brightness is stretched so it turns fully opaque.
    private static let alphaGain = 2.2

    @MainActor private static var cache: [String: [CGImage]] = [:]

    @MainActor
    static func frames(for url: URL, pixelSide: Int) async -> [CGImage] {
        let key = "\(url.path)@\(pixelSide)"
        if let cached = cache[key] { return cached }
        let frames = await Task.detached(priority: .utility) { await decode(url, pixelSide: pixelSide) }.value
        // A failed decode is not cached, so the next showing tries again.
        if !frames.isEmpty { cache[key] = frames }
        return frames
    }

    /// Every frame but the last, which repeats the first and would stutter the loop.
    private static func decode(_ url: URL, pixelSide: Int) async -> [CGImage] {
        let asset = AVURLAsset(url: url)
        guard let duration = try? await asset.load(.duration).seconds, duration > 0 else { return [] }
        let count = max(Int((duration * framesPerSecond).rounded()) - 1, 1)
        let times = (0..<count).map { CMTime(seconds: Double($0) / framesPerSecond, preferredTimescale: 600) }

        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: pixelSide, height: pixelSide)
        generator.requestedTimeToleranceBefore = .zero
        generator.requestedTimeToleranceAfter = .zero

        var frames: [CGImage] = []
        for await result in generator.images(for: times) {
            if let image = try? result.image, let masked = maskedFrame(image) {
                frames.append(masked)
            }
        }
        return frames
    }

    /// The frame's own grey where it is bright, transparent where it is black, so it keeps the brightness it had on
    /// black; the view tints it afterwards.
    private static func maskedFrame(_ image: CGImage) -> CGImage? {
        let width = image.width
        let height = image.height
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        return pixels.withUnsafeMutableBytes { buffer -> CGImage? in
            guard let sRGB = CGColorSpace(name: CGColorSpace.sRGB),
                  let context = CGContext(
                    data: buffer.baseAddress, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                    space: sRGB, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
                  ) else { return nil }
            context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
            for offset in stride(from: 0, to: buffer.count, by: 4) {
                let luminance = (Double(buffer[offset]) + Double(buffer[offset + 1]) + Double(buffer[offset + 2])) / (3 * 255)
                // Premultiplied: the grey stays as it was, and it never exceeds the alpha it sits under.
                let grey = UInt8(luminance * 255)
                buffer[offset] = grey
                buffer[offset + 1] = grey
                buffer[offset + 2] = grey
                buffer[offset + 3] = UInt8(min(luminance * alphaGain, 1) * 255)
            }
            return context.makeImage()
        }
    }
}
