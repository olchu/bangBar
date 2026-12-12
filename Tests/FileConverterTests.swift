import AVFoundation
import Foundation
import ImageIO
import UniformTypeIdentifiers

@main
struct FileConverterTests {
    static func main() async {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("file-converter-tests-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }

        let png = directory.appendingPathComponent("transparent.png")
        writeTransparentPNG(to: png)
        expect(ConversionKind.of(png) == .image, "a PNG is an image")
        for format in ConversionFormat.catalog(for: .image) where format.native != nil {
            let output = await convert(png, format, in: directory)
            expect(CGImageSourceCreateWithURL(output as CFURL, nil).map(CGImageSourceGetCount) ?? 0 > 0,
                   "the \(format.title) output is a readable image")
        }
        let jpeg = directory.appendingPathComponent("transparent-JPEG.jpg")
        expect(cornerBrightness(of: jpeg) > 0.95, "transparency turns white in a JPEG, not black")
        print("PASS: images")

        let wav = directory.appendingPathComponent("tone.wav")
        writeTone(to: wav)
        expect(ConversionKind.of(wav) == .audio, "a WAV is audio")
        for format in ConversionFormat.catalog(for: .audio) where format.native != nil {
            let output = await convert(wav, format, in: directory)
            let file = try? AVAudioFile(forReading: output)
            let seconds = file.map { Double($0.length) / $0.fileFormat.sampleRate } ?? 0
            expect(abs(seconds - 1) < 0.1, "the \(format.title) output holds the second of audio, got \(seconds)")
        }
        let hiRes = directory.appendingPathComponent("hires.wav")
        writeTone(to: hiRes, sampleRate: 96_000)
        let resampled = await convert(hiRes, format(.audio, "M4A"), in: directory)
        let resampledFile = try? AVAudioFile(forReading: resampled)
        expect(resampledFile?.fileFormat.sampleRate == 48_000, "96 kHz audio is resampled to 48 kHz for AAC")
        let deep = directory.appendingPathComponent("deep.wav")
        writeTone(to: deep, bitDepth: 24)
        let deepFLAC = await convert(deep, format(.audio, "FLAC"), in: directory)
        let deepWAV = await convert(deepFLAC, format(.audio, "WAV"), in: directory)
        let deepFile = try? AVAudioFile(forReading: deepWAV)
        let deepBits = deepFile.map { $0.fileFormat.streamDescription.pointee.mBitsPerChannel }
        expect(deepBits == 24, "a 24-bit FLAC stays 24-bit in a WAV, got \(String(describing: deepBits))")
        print("PASS: audio")

        let movie = directory.appendingPathComponent("clip.mov")
        await writeMovie(to: movie)
        expect(ConversionKind.of(movie) == .video, "a MOV is video")
        for title in ["MP4", "MOV HEVC", "GIF"] {
            let format = format(.video, title)
            _ = await convert(movie, format, in: directory)
        }
        let gif = directory.appendingPathComponent("clip-GIF.gif")
        let frames = CGImageSourceCreateWithURL(gif as CFURL, nil).map(CGImageSourceGetCount) ?? 0
        expect(frames == 10, "the GIF has one frame per tenth of a second, got \(frames)")
        let audioTrack = format(.video, "Audio M4A")
        do {
            try await FileConverter.convert(movie, to: audioTrack, destination: directory.appendingPathComponent("silent.m4a"),
                                            ffmpeg: nil) { _ in }
            expect(false, "a video without sound has no audio to extract")
        } catch {
            expect(error.localizedDescription.contains("no audio track"), "the error names the missing audio track: \(error)")
        }
        print("PASS: video")

        if let ffmpeg = FFmpeg.locate(), ffmpeg.encoders.contains("libmp3lame") {
            let mp3 = format(.audio, "MP3")
            let output = await convert(wav, mp3, in: directory, ffmpeg: ffmpeg)
            expect((try? AVAudioFile(forReading: output)) != nil, "the MP3 from ffmpeg is readable")
            let matroska = directory.appendingPathComponent("clip.mkv")
            let remux = Process()
            remux.executableURL = URL(fileURLWithPath: ffmpeg.path)
            remux.arguments = ["-loglevel", "error", "-i", movie.path, "-c", "copy", matroska.path]
            try? remux.run()
            remux.waitUntilExit()
            expect(ConversionKind.of(matroska) == .video, "an MKV is video, by its extension")
            let mp4 = format(.video, "MP4")
            let fromMatroska = await convert(matroska, mp4, in: directory, ffmpeg: ffmpeg)
            expect(AVURLAsset(url: fromMatroska).tracks(withMediaType: .video).count == 1, "an MKV converts to MP4 through ffmpeg")
            let gifFormat = format(.video, "GIF")
            let paletteGIF = directory.appendingPathComponent("palette.gif")
            try? await FileConverter.convert(movie, to: gifFormat, destination: paletteGIF, ffmpeg: ffmpeg) { _ in }
            let paletteFrames = CGImageSourceCreateWithURL(paletteGIF as CFURL, nil).map(CGImageSourceGetCount) ?? 0
            expect(paletteFrames >= 9, "ffmpeg's palette GIF has its frames, got \(paletteFrames)")
            let oddMatroska = directory.appendingPathComponent("odd.mkv")
            let encode = Process()
            encode.executableURL = URL(fileURLWithPath: ffmpeg.path)
            encode.arguments = ["-loglevel", "error", "-f", "lavfi", "-i", "testsrc=size=65x49:rate=10", "-t", "1",
                                "-c:v", "libx264", "-pix_fmt", "yuv444p", oddMatroska.path]
            try? encode.run()
            encode.waitUntilExit()
            _ = await convert(oddMatroska, mp4, in: directory, ffmpeg: ffmpeg)
            do {
                try await FileConverter.convert(oddMatroska, to: format(.video, "Audio MP3"),
                                                destination: directory.appendingPathComponent("odd.mp3"), ffmpeg: ffmpeg) { _ in }
                expect(false, "a silent MKV has no audio to extract")
            } catch {
                expect(error.localizedDescription.contains("no audio track"), "a silent MKV names the missing audio track: \(error)")
            }
            print("PASS: ffmpeg")
        } else {
            print("SKIP: ffmpeg with libmp3lame not installed")
        }

        let missing = directory.appendingPathComponent("missing.wav")
        let failed = directory.appendingPathComponent("missing.m4a")
        do {
            try await FileConverter.convert(missing, to: format(.audio, "M4A"), destination: failed, ffmpeg: nil) { _ in }
            expect(false, "converting a missing file fails")
        } catch {
            expect(!FileManager.default.fileExists(atPath: failed.path), "a failed conversion leaves no output")
        }
        let taken = directory.appendingPathComponent("taken.m4a")
        FileManager.default.createFile(atPath: taken.path, contents: Data("keep".utf8))
        do {
            try await FileConverter.convert(wav, to: format(.audio, "M4A"), destination: taken, ffmpeg: nil) { _ in }
            expect(false, "a conversion never replaces an existing file")
        } catch {
            expect((try? Data(contentsOf: taken)) == Data("keep".utf8), "a file already at the destination is left alone")
        }
        print("PASS: failure")
    }

    static func format(_ kind: ConversionKind, _ title: String) -> ConversionFormat {
        ConversionFormat.catalog(for: kind).first { $0.title == title }!
    }

    static func convert(_ source: URL, _ format: ConversionFormat, in directory: URL, ffmpeg: FFmpeg? = nil) async -> URL {
        let stem = source.deletingPathExtension().lastPathComponent
        let output = directory.appendingPathComponent("\(stem)-\(format.title.replacingOccurrences(of: " ", with: "-"))")
            .appendingPathExtension(format.fileExtension)
        try? FileManager.default.removeItem(at: output)
        do {
            try await FileConverter.convert(source, to: format, destination: output, ffmpeg: ffmpeg) { _ in }
        } catch {
            expect(false, "\(source.lastPathComponent) to \(format.title) failed: \(error.localizedDescription)")
        }
        return output
    }

    static func writeTransparentPNG(to url: URL) {
        let context = CGContext(data: nil, width: 32, height: 32, bitsPerComponent: 8, bytesPerRow: 0,
                                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.setFillColor(CGColor(red: 1, green: 0, blue: 0, alpha: 1))
        context.fill(CGRect(x: 8, y: 8, width: 16, height: 16))
        let destination = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil)!
        CGImageDestinationAddImage(destination, context.makeImage()!, nil)
        CGImageDestinationFinalize(destination)
    }

    static func cornerBrightness(of url: URL) -> Double {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else { return 0 }
        var pixel = [UInt8](repeating: 0, count: 4)
        let context = CGContext(data: &pixel, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        return Double(pixel[0]) / 255
    }

    static func writeTone(to url: URL, sampleRate: Double = 44_100, bitDepth: Int = 16) {
        let frames = AVAudioFrameCount(sampleRate)
        let format = AVAudioFormat(standardFormatWithSampleRate: sampleRate, channels: 2)!
        let file = try! AVAudioFile(forWriting: url, settings: [
            AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: sampleRate, AVNumberOfChannelsKey: 2,
            AVLinearPCMBitDepthKey: bitDepth, AVLinearPCMIsFloatKey: false,
        ])
        let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frames)!
        buffer.frameLength = frames
        for channel in 0..<2 {
            for frame in 0..<Int(frames) {
                buffer.floatChannelData![channel][frame] = Float(sin(Double(frame) * 2 * .pi * 440 / sampleRate) * 0.2)
            }
        }
        try! file.write(from: buffer)
    }

    static func writeMovie(to url: URL) async {
        let writer = try! AVAssetWriter(outputURL: url, fileType: .mov)
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: 64, AVVideoHeightKey: 64,
        ])
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA, kCVPixelBufferWidthKey as String: 64,
            kCVPixelBufferHeightKey as String: 64,
        ])
        writer.add(input)
        writer.startWriting()
        writer.startSession(atSourceTime: .zero)
        for frame in 0..<24 {
            while !input.isReadyForMoreMediaData { try? await Task.sleep(for: .milliseconds(5)) }
            var buffer: CVPixelBuffer?
            CVPixelBufferPoolCreatePixelBuffer(nil, adaptor.pixelBufferPool!, &buffer)
            CVPixelBufferLockBaseAddress(buffer!, [])
            memset(CVPixelBufferGetBaseAddress(buffer!), Int32(frame * 10), CVPixelBufferGetDataSize(buffer!))
            CVPixelBufferUnlockBaseAddress(buffer!, [])
            adaptor.append(buffer!, withPresentationTime: CMTime(value: CMTimeValue(frame), timescale: 24))
        }
        input.markAsFinished()
        await writer.finishWriting()
    }

    static func expect(_ condition: Bool, _ message: String) {
        guard !condition else { return }
        print("FAIL: \(message)")
        exit(1)
    }
}
