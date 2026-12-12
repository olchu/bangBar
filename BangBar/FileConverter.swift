import AVFoundation
import Foundation
import ImageIO
import UniformTypeIdentifiers

nonisolated enum ConversionKind: Sendable {
    case image
    case audio
    case video

    var pluralTitle: String {
        switch self {
        case .image: "images"
        case .audio: "audio files"
        case .video: "videos"
        }
    }

    /// By the file extension alone, so shelf cards can ask on every render without touching the disk.
    static func of(_ url: URL) -> ConversionKind? {
        let fileExtension = url.pathExtension.lowercased()
        if let type = UTType(filenameExtension: fileExtension) {
            if type.conforms(to: .image) { return .image }
            if type.conforms(to: .audio) { return .audio }
            if type.conforms(to: .movie) { return .video }
        }
        // Matroska and some other containers have no system type at all.
        switch fileExtension {
        case "mkv", "webm", "avi", "flv", "wmv", "ts", "m2ts": return .video
        case "ogg", "oga", "opus", "wma", "ape", "wv": return .audio
        default: return nil
        }
    }
}

/// A target format with up to two ways to make it: natively, and through ffmpeg. The preferred one runs first;
/// the other takes over when the first cannot read the source.
nonisolated struct ConversionFormat: Hashable, Identifiable, Sendable {
    enum NativeRecipe: Hashable, Sendable {
        case image(typeIdentifier: String)
        case audio(AudioEncoding)
        case videoExport(preset: String, fileType: AVFileType)
        case videoGIF
    }

    enum AudioEncoding: Hashable, Sendable {
        case aac, alac, wav, aiff, flac
    }

    struct FFmpegRecipe: Hashable, Sendable {
        let arguments: [String]
        let encoders: Set<String>
    }

    let title: String
    let fileExtension: String
    var native: NativeRecipe?
    var ffmpeg: FFmpegRecipe?
    var prefersFFmpeg = false
    var needsAudioTrack = false

    var id: String { title }

    func isAvailable(with ffmpeg: FFmpeg?) -> Bool {
        native != nil || canUseFFmpeg(ffmpeg)
    }

    func canUseFFmpeg(_ ffmpeg: FFmpeg?) -> Bool {
        guard let recipe = self.ffmpeg, let ffmpeg else { return false }
        return recipe.encoders.isSubset(of: ffmpeg.encoders)
    }

    static func catalog(for kind: ConversionKind) -> [ConversionFormat] {
        switch kind {
        case .image: imageCatalog
        case .audio: audioCatalog
        case .video: videoCatalog
        }
    }

    private static let imageCatalog = [
        image("JPEG", "jpg", UTType.jpeg.identifier), image("PNG", "png", UTType.png.identifier),
        image("HEIC", "heic", UTType.heic.identifier), image("AVIF", "avif", "public.avif"),
        image("TIFF", "tiff", UTType.tiff.identifier), image("GIF", "gif", UTType.gif.identifier),
        image("PDF", "pdf", UTType.pdf.identifier),
        ConversionFormat(title: "WebP", fileExtension: "webp",
                         ffmpeg: recipe(["-c:v", "libwebp", "-quality", "90", "-frames:v", "1"], "libwebp")),
    ].filter { format in
        guard case .image(let typeIdentifier) = format.native else { return true }
        return writableImageTypes.contains(typeIdentifier)
    }

    private static let audioCatalog = [
        ConversionFormat(title: "M4A", fileExtension: "m4a", native: .audio(.aac),
                         ffmpeg: recipe(["-vn", "-c:a", "aac", "-b:a", "256k"], "aac")),
        ConversionFormat(title: "M4A Lossless", fileExtension: "m4a", native: .audio(.alac),
                         ffmpeg: recipe(["-vn", "-c:a", "alac"], "alac")),
        ConversionFormat(title: "WAV", fileExtension: "wav", native: .audio(.wav),
                         ffmpeg: recipe(["-vn", "-c:a", "pcm_s16le"], "pcm_s16le")),
        ConversionFormat(title: "AIFF", fileExtension: "aiff", native: .audio(.aiff),
                         ffmpeg: recipe(["-vn", "-c:a", "pcm_s16be"], "pcm_s16be")),
        ConversionFormat(title: "FLAC", fileExtension: "flac", native: .audio(.flac),
                         ffmpeg: recipe(["-vn", "-c:a", "flac"], "flac")),
        ConversionFormat(title: "MP3", fileExtension: "mp3",
                         ffmpeg: recipe(["-vn", "-c:a", "libmp3lame", "-q:a", "0"], "libmp3lame")),
        ConversionFormat(title: "Opus", fileExtension: "opus",
                         ffmpeg: recipe(["-vn", "-c:a", "libopus", "-b:a", "160k"], "libopus")),
    ]

    private static let videoCatalog = [
        ConversionFormat(title: "MP4", fileExtension: "mp4",
                         native: .videoExport(preset: AVAssetExportPresetHighestQuality, fileType: .mp4),
                         ffmpeg: recipe(h264 + ["-vf", "scale=trunc(iw/2)*2:trunc(ih/2)*2"], "libx264", "aac")),
        ConversionFormat(title: "MOV HEVC", fileExtension: "mov",
                         native: .videoExport(preset: AVAssetExportPresetHEVCHighestQuality, fileType: .mov),
                         ffmpeg: recipe([
                             "-map", "0:v:0?", "-map", "0:a:0?", "-c:v", "hevc_videotoolbox", "-q:v", "65",
                             "-tag:v", "hvc1", "-c:a", "aac", "-b:a", "192k",
                         ], "hevc_videotoolbox", "aac")),
        ConversionFormat(title: "MP4 720p", fileExtension: "mp4",
                         native: .videoExport(preset: AVAssetExportPreset1280x720, fileType: .mp4),
                         ffmpeg: recipe(h264 + ["-vf", "scale=-2:'trunc(min(720,ih)/2)*2'"], "libx264", "aac")),
        // ffmpeg's palette makes far better GIFs than ImageIO's fixed quantizer.
        ConversionFormat(title: "GIF", fileExtension: "gif", native: .videoGIF, ffmpeg: recipe([
            "-t", "\(Int(GIF.maximumSeconds))", "-vf",
            "fps=\(Int(GIF.framesPerSecond)),scale='min(\(Int(GIF.maximumWidth)),iw)':-2:flags=lanczos,split[a][b];"
                + "[a]palettegen=stats_mode=diff[p];[b][p]paletteuse=dither=sierra2_4a:diff_mode=rectangle",
            "-loop", "0",
        ], "gif"), prefersFFmpeg: true),
        ConversionFormat(title: "Audio M4A", fileExtension: "m4a",
                         native: .videoExport(preset: AVAssetExportPresetAppleM4A, fileType: .m4a),
                         ffmpeg: recipe(["-map", "0:a:0", "-vn", "-c:a", "aac", "-b:a", "256k"], "aac"),
                         needsAudioTrack: true),
        ConversionFormat(title: "WebM", fileExtension: "webm", ffmpeg: recipe([
            "-map", "0:v:0?", "-map", "0:a:0?", "-c:v", "libvpx-vp9", "-crf", "32", "-b:v", "0", "-row-mt", "1",
            "-pix_fmt", "yuv420p", "-c:a", "libopus",
        ], "libvpx-vp9", "libopus")),
        ConversionFormat(title: "Audio MP3", fileExtension: "mp3",
                         ffmpeg: recipe(["-map", "0:a:0", "-vn", "-c:a", "libmp3lame", "-q:a", "0"], "libmp3lame"),
                         needsAudioTrack: true),
    ]

    /// yuv420p needs even dimensions, so each H.264 recipe adds a scale filter that guarantees them.
    private static let h264 = [
        "-map", "0:v:0?", "-map", "0:a:0?", "-c:v", "libx264", "-crf", "20", "-preset", "medium", "-pix_fmt", "yuv420p",
        "-c:a", "aac", "-b:a", "192k", "-movflags", "+faststart",
    ]

    private static let writableImageTypes = Set(CGImageDestinationCopyTypeIdentifiers() as? [String] ?? [])

    private static func image(_ title: String, _ fileExtension: String, _ typeIdentifier: String) -> ConversionFormat {
        ConversionFormat(title: title, fileExtension: fileExtension, native: .image(typeIdentifier: typeIdentifier))
    }

    private static func recipe(_ arguments: [String], _ encoders: String...) -> FFmpegRecipe {
        FFmpegRecipe(arguments: arguments, encoders: Set(encoders))
    }
}

/// GIF limits shared by both GIF paths. 10 fps because GIF frame delays are in hundredths of a second.
nonisolated enum GIF {
    static let framesPerSecond = 10.0
    static let maximumWidth = 480.0
    static let maximumSeconds = 15.0
}

/// An ffmpeg binary from Homebrew and the encoders its build has; macOS cannot encode MP3, Opus, WebM or WebP itself.
nonisolated struct FFmpeg: Sendable {
    let path: String
    let encoders: Set<String>

    static func locate() -> FFmpeg? {
        let path = ["/opt/homebrew/bin/ffmpeg", "/usr/local/bin/ffmpeg"]
            .first { FileManager.default.isExecutableFile(atPath: $0) }
        guard let path, let output = run(path, ["-hide_banner", "-encoders"]) else { return nil }

        // Lines look like " A....D libmp3lame           libmp3lame MP3 (MPEG audio layer 3) (codec mp3)".
        let encoders = output.split(separator: "\n").compactMap { line -> String? in
            let fields = line.split(separator: " ", omittingEmptySubsequences: true)
            guard fields.count >= 2, fields[0].count == 6 else { return nil }
            return String(fields[1])
        }
        return FFmpeg(path: path, encoders: Set(encoders))
    }

    private var probePath: String {
        URL(fileURLWithPath: path).deletingLastPathComponent().appendingPathComponent("ffprobe").path
    }

    /// The duration ffprobe reports; for containers AVFoundation cannot open, such as MKV and WebM.
    func duration(of url: URL) -> Double? {
        let output = Self.run(probePath, [
            "-v", "error", "-show_entries", "format=duration", "-of", "default=noprint_wrappers=1:nokey=1", url.path,
        ])
        return output.flatMap { Double($0.trimmingCharacters(in: .whitespacesAndNewlines)) }
    }

    /// Whether ffprobe finds a sound track; nil when it cannot tell.
    func hasAudioStream(_ url: URL) -> Bool? {
        Self.run(probePath, ["-v", "error", "-select_streams", "a", "-show_entries", "stream=index", "-of", "csv=p=0", url.path])
            .map { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    }

    private static func run(_ path: String, _ arguments: [String]) -> String? {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: path)
        process.arguments = arguments
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        guard (try? process.run()) != nil else { return nil }
        let output = String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        process.waitUntilExit()
        return process.terminationStatus == 0 ? output : nil
    }
}

nonisolated enum FileConverterError: LocalizedError {
    case unreadable
    case needsFFmpeg
    case noAudioTrack
    case failed(String)

    var errorDescription: String? {
        switch self {
        case .unreadable: "The file could not be read"
        case .needsFFmpeg: "macOS cannot read this file; installing ffmpeg adds more formats"
        case .noAudioTrack: "This video has no audio track"
        case .failed(let reason): reason
        }
    }
}

nonisolated enum FileConverter {
    private enum Engine {
        case native(ConversionFormat.NativeRecipe)
        case ffmpeg(ConversionFormat.FFmpegRecipe, FFmpeg)
    }

    /// Off the main actor even when awaited from it: image encoding and the audio loop are synchronous work.
    @concurrent
    static func convert(
        _ source: URL,
        to format: ConversionFormat,
        destination: URL,
        ffmpeg: FFmpeg?,
        progress: @escaping @Sendable (Double) -> Void
    ) async throws {
        // Free when it was reserved; a file that appeared there since is not ours to replace or delete.
        guard !FileManager.default.fileExists(atPath: destination.path) else {
            throw FileConverterError.failed("\(destination.lastPathComponent) already exists")
        }
        var succeeded = false
        defer {
            if !succeeded {
                try? FileManager.default.removeItem(at: destination)
            }
        }

        if format.needsAudioTrack, await hasAudioTrack(source, ffmpeg: ffmpeg) == false {
            throw FileConverterError.noAudioTrack
        }

        var engines = [Engine]()
        if let native = format.native { engines.append(.native(native)) }
        if format.canUseFFmpeg(ffmpeg), let recipe = format.ffmpeg, let ffmpeg {
            let engine = Engine.ffmpeg(recipe, ffmpeg)
            if format.prefersFFmpeg { engines.insert(engine, at: 0) } else { engines.append(engine) }
        }

        for engine in engines {
            do {
                try? FileManager.default.removeItem(at: destination)
                try await run(engine, source: source, destination: destination, progress: progress)
                let size = (try? FileManager.default.attributesOfItem(atPath: destination.path)[.size] as? Int) ?? 0
                guard size > 0 else { throw FileConverterError.failed("The conversion produced an empty file") }
                succeeded = true
                progress(1)
                return
            } catch FileConverterError.unreadable {
                continue
            }
        }
        throw format.ffmpeg != nil && ffmpeg == nil ? FileConverterError.needsFFmpeg : FileConverterError.unreadable
    }

    private static func hasAudioTrack(_ source: URL, ffmpeg: FFmpeg?) async -> Bool? {
        if let tracks = try? await AVURLAsset(url: source).loadTracks(withMediaType: .audio) {
            return !tracks.isEmpty
        }
        return ffmpeg?.hasAudioStream(source)
    }

    private static func run(
        _ engine: Engine,
        source: URL,
        destination: URL,
        progress: @escaping @Sendable (Double) -> Void
    ) async throws {
        switch engine {
        case .native(.image(let typeIdentifier)):
            try convertImage(source, typeIdentifier: typeIdentifier, destination: destination)
        case .native(.audio(let encoding)):
            try convertAudio(source, encoding: encoding, destination: destination, progress: progress)
        case .native(.videoExport(let preset, let fileType)):
            try await exportVideo(source, preset: preset, fileType: fileType, destination: destination, progress: progress)
        case .native(.videoGIF):
            try await makeGIF(from: source, destination: destination, progress: progress)
        case .ffmpeg(let recipe, let ffmpeg) where ConversionKind.of(source) == .image:
            try await convertDecodedImage(source, ffmpeg: ffmpeg, arguments: recipe.arguments, destination: destination)
        case .ffmpeg(let recipe, let ffmpeg):
            try await runFFmpeg(ffmpeg, source: source, arguments: recipe.arguments, destination: destination, progress: progress)
        }
    }

    // MARK: - Images

    private static func convertImage(_ source: URL, typeIdentifier: String, destination: URL) throws {
        guard let imageSource = CGImageSourceCreateWithURL(source as CFURL, nil),
              CGImageSourceGetCount(imageSource) > 0 else { throw FileConverterError.unreadable }

        let isGIFToGIF = typeIdentifier == UTType.gif.identifier
            && (CGImageSourceGetType(imageSource) as String?) == UTType.gif.identifier
        let frameCount = isGIFToGIF ? CGImageSourceGetCount(imageSource) : 1
        guard let output = CGImageDestinationCreateWithURL(destination as CFURL, typeIdentifier as CFString, frameCount, nil)
        else { throw FileConverterError.failed("This file cannot be converted to that format") }

        let options = [kCGImageDestinationLossyCompressionQuality: 0.9] as CFDictionary
        if isGIFToGIF, let properties = CGImageSourceCopyProperties(imageSource, nil) {
            CGImageDestinationSetProperties(output, properties)
        }
        if typeIdentifier == UTType.jpeg.identifier, let flattened = flattenedImage(imageSource) {
            // JPEG has no alpha; ImageIO would turn transparent pixels black.
            var properties = CGImageSourceCopyPropertiesAtIndex(imageSource, 0, nil) as? [CFString: Any] ?? [:]
            properties[kCGImageDestinationLossyCompressionQuality] = 0.9
            CGImageDestinationAddImage(output, flattened, properties as CFDictionary)
        } else {
            for index in 0..<frameCount {
                CGImageDestinationAddImageFromSource(output, imageSource, index, options)
            }
        }
        guard CGImageDestinationFinalize(output) else { throw FileConverterError.failed("The image could not be written") }
    }

    /// The first frame drawn over white, when it has transparency; nil when it has none.
    private static func flattenedImage(_ source: CGImageSource) -> CGImage? {
        guard let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else { return nil }
        switch image.alphaInfo {
        case .none, .noneSkipFirst, .noneSkipLast: return nil
        default: break
        }
        guard let sRGB = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(
                data: nil, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: 0,
                space: sRGB, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
              ) else { return nil }
        let rect = CGRect(x: 0, y: 0, width: image.width, height: image.height)
        context.setFillColor(CGColor(gray: 1, alpha: 1))
        context.fill(rect)
        context.draw(image, in: rect)
        return context.makeImage()
    }

    /// ffmpeg ignores EXIF orientation and cannot decode some HEIC, so ImageIO decodes to an upright TIFF first;
    /// uncompressed, because it is read once and thrown away.
    private static func convertDecodedImage(_ source: URL, ffmpeg: FFmpeg, arguments: [String], destination: URL) async throws {
        guard let imageSource = CGImageSourceCreateWithURL(source as CFURL, nil),
              let properties = CGImageSourceCopyPropertiesAtIndex(imageSource, 0, nil) as? [CFString: Any] else {
            throw FileConverterError.unreadable
        }
        let width = properties[kCGImagePropertyPixelWidth] as? Int ?? 0
        let height = properties[kCGImagePropertyPixelHeight] as? Int ?? 0
        let options = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: max(width, height, 1),
        ] as CFDictionary
        guard let upright = CGImageSourceCreateThumbnailAtIndex(imageSource, 0, options) else {
            throw FileConverterError.unreadable
        }

        let decoded = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).tiff")
        defer { try? FileManager.default.removeItem(at: decoded) }
        guard let output = CGImageDestinationCreateWithURL(decoded as CFURL, UTType.tiff.identifier as CFString, 1, nil) else {
            throw FileConverterError.failed("The image could not be decoded")
        }
        CGImageDestinationAddImage(output, upright, nil)
        guard CGImageDestinationFinalize(output) else { throw FileConverterError.failed("The image could not be decoded") }
        try await runFFmpeg(ffmpeg, source: decoded, arguments: arguments, destination: destination, duration: 0) { _ in }
    }

    // MARK: - Audio

    private static func convertAudio(
        _ source: URL,
        encoding: ConversionFormat.AudioEncoding,
        destination: URL,
        progress: (Double) -> Void
    ) throws {
        guard let input = try? AVAudioFile(forReading: source) else { throw FileConverterError.unreadable }
        let inputFormat = input.processingFormat
        guard let output = try? AVAudioFile(
            forWriting: destination,
            settings: audioSettings(for: encoding, input: input),
            commonFormat: inputFormat.commonFormat,
            interleaved: inputFormat.isInterleaved
        ) else { throw FileConverterError.failed("The audio file could not be created") }

        // The converter passes audio through unchanged, and resamples what the output cannot keep (above 48 kHz for AAC).
        guard let converter = AVAudioConverter(from: inputFormat, to: output.processingFormat),
              let inputBuffer = AVAudioPCMBuffer(pcmFormat: inputFormat, frameCapacity: 32_768),
              let outputBuffer = AVAudioPCMBuffer(pcmFormat: output.processingFormat, frameCapacity: 32_768) else {
            throw FileConverterError.failed("The audio could not be converted")
        }
        let length = max(Double(input.length), 1)
        var reachedEnd = false
        while true {
            try Task.checkCancellation()
            var conversionError: NSError?
            let status = converter.convert(to: outputBuffer, error: &conversionError) { _, inputStatus in
                guard !reachedEnd, (try? input.read(into: inputBuffer)) != nil, inputBuffer.frameLength > 0 else {
                    reachedEnd = true
                    inputStatus.pointee = .endOfStream
                    return nil
                }
                inputStatus.pointee = .haveData
                return inputBuffer
            }
            if status == .error {
                throw FileConverterError.failed(conversionError?.localizedDescription ?? "The audio could not be converted")
            }
            if outputBuffer.frameLength > 0 {
                try output.write(from: outputBuffer)
            }
            progress(Double(input.framePosition) / length)
            if status == .endOfStream { break }
        }
    }

    private static func audioSettings(for encoding: ConversionFormat.AudioEncoding, input: AVAudioFile) -> [String: Any] {
        let format = input.processingFormat
        let bitDepth = sourceBitDepth(of: input)
        var settings: [String: Any] = [AVSampleRateKey: format.sampleRate, AVNumberOfChannelsKey: format.channelCount]
        if format.channelCount > 2, let layout = format.channelLayout {
            // AudioChannelLayout ends in a variable-length array that its declared size counts only one entry of.
            let descriptions = Int(layout.layout.pointee.mNumberChannelDescriptions)
            let size = MemoryLayout<AudioChannelLayout>.size
                + max(descriptions - 1, 0) * MemoryLayout<AudioChannelDescription>.size
            settings[AVChannelLayoutKey] = Data(bytes: layout.layout, count: size)
        }
        switch encoding {
        case .aac:
            // AAC tops out at 48 kHz, and a variable bit rate stays within the encoder's limits at any sample rate.
            settings[AVFormatIDKey] = kAudioFormatMPEG4AAC
            settings[AVSampleRateKey] = min(format.sampleRate, 48_000)
            settings[AVEncoderBitRateStrategyKey] = AVAudioBitRateStrategy_Variable
            settings[AVEncoderAudioQualityKey] = AVAudioQuality.max.rawValue
        case .alac:
            settings[AVFormatIDKey] = kAudioFormatAppleLossless
            settings[AVEncoderBitDepthHintKey] = bitDepth
        case .flac:
            settings[AVFormatIDKey] = kAudioFormatFLAC
            settings[AVEncoderBitDepthHintKey] = bitDepth
        case .wav, .aiff:
            settings[AVFormatIDKey] = kAudioFormatLinearPCM
            settings[AVLinearPCMBitDepthKey] = bitDepth
            settings[AVLinearPCMIsFloatKey] = false
            settings[AVLinearPCMIsBigEndianKey] = encoding == .aiff
            settings[AVLinearPCMIsNonInterleaved] = false
        }
        return settings
    }

    /// 16 or 24. FLAC and ALAC leave mBitsPerChannel at 0 and carry the source depth in their format flags.
    private static func sourceBitDepth(of input: AVAudioFile) -> Int {
        let description = input.fileFormat.streamDescription.pointee
        switch description.mFormatID {
        case kAudioFormatFLAC, kAudioFormatAppleLossless:
            return description.mFormatFlags >= kAppleLosslessFormatFlag_20BitSourceData ? 24 : 16
        default:
            return description.mBitsPerChannel > 16 ? 24 : 16
        }
    }

    // MARK: - Video

    private static func exportVideo(
        _ source: URL,
        preset: String,
        fileType: AVFileType,
        destination: URL,
        progress: @escaping @Sendable (Double) -> Void
    ) async throws {
        let asset = AVURLAsset(url: source)
        guard (try? await asset.load(.isReadable)) == true,
              await AVAssetExportSession.compatibility(ofExportPreset: preset, with: asset, outputFileType: fileType),
              let session = AVAssetExportSession(asset: asset, presetName: preset) else {
            throw FileConverterError.unreadable
        }
        session.shouldOptimizeForNetworkUse = true

        let progressTask = Task {
            for await state in session.states(updateInterval: 0.25) {
                if case .exporting(let exportProgress) = state {
                    progress(exportProgress.fractionCompleted)
                }
            }
        }
        defer { progressTask.cancel() }
        do {
            try await session.export(to: destination, as: fileType)
        } catch let error as CancellationError {
            throw error
        } catch {
            throw FileConverterError.failed(error.localizedDescription)
        }
    }

    private static func makeGIF(from source: URL, destination: URL, progress: @Sendable (Double) -> Void) async throws {
        let asset = AVURLAsset(url: source)
        let duration = (try? await asset.load(.duration).seconds) ?? 0
        guard duration > 0 else { throw FileConverterError.unreadable }
        let frameCount = max(Int(min(duration, GIF.maximumSeconds) * GIF.framesPerSecond), 1)
        let times = (0..<frameCount).map { CMTime(seconds: Double($0) / GIF.framesPerSecond, preferredTimescale: 600) }

        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: GIF.maximumWidth, height: 4_096)
        let tolerance = CMTime(seconds: 0.5 / GIF.framesPerSecond, preferredTimescale: 600)
        generator.requestedTimeToleranceBefore = tolerance
        generator.requestedTimeToleranceAfter = tolerance

        guard let output = CGImageDestinationCreateWithURL(destination as CFURL, UTType.gif.identifier as CFString, frameCount, nil)
        else { throw FileConverterError.failed("The GIF could not be created") }
        CGImageDestinationSetProperties(output, [
            kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFLoopCount: 0],
        ] as CFDictionary)
        let frameProperties = [
            kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFDelayTime: 1 / GIF.framesPerSecond],
        ] as CFDictionary

        // One ordered pass decodes forward instead of seeking per frame. Every declared frame must be added for
        // Finalize to succeed, so a frame that fails to decode repeats the previous one.
        var previous: CGImage?
        var added = 0
        for await result in generator.images(for: times) {
            try Task.checkCancellation()
            guard let image = (try? result.image) ?? previous else { throw FileConverterError.unreadable }
            previous = image
            CGImageDestinationAddImage(output, image, frameProperties)
            added += 1
            progress(Double(added) / Double(frameCount))
        }
        guard added == frameCount, CGImageDestinationFinalize(output) else {
            throw FileConverterError.failed("The GIF could not be written")
        }
    }

    // MARK: - ffmpeg

    private static func runFFmpeg(
        _ ffmpeg: FFmpeg,
        source: URL,
        arguments: [String],
        destination: URL,
        duration knownDuration: Double? = nil,
        progress: @escaping @Sendable (Double) -> Void
    ) async throws {
        var duration = knownDuration ?? 0
        if knownDuration == nil {
            duration = (try? await AVURLAsset(url: source).load(.duration).seconds) ?? 0
            if !(duration > 0) {
                duration = ffmpeg.duration(of: source) ?? 0
            }
        }

        let process = Process()
        process.executableURL = URL(fileURLWithPath: ffmpeg.path)
        // -n never overwrites: the destination was picked to be free. Errors only, so the last line is the reason.
        process.arguments = ["-hide_banner", "-nostdin", "-loglevel", "error", "-n", "-i", source.path] + arguments
            + ["-progress", "pipe:1", "-nostats", destination.path]
        let output = Pipe()
        let errors = Pipe()
        process.standardOutput = output
        process.standardError = errors

        let progressLines = PipeText()
        drain(output) { data in
            guard duration > 0 else { return }
            for line in progressLines.completeLines(appending: data) where line.hasPrefix("out_time_us=") {
                if let microseconds = Double(line.dropFirst("out_time_us=".count)) {
                    progress(min(max(microseconds / 1_000_000 / duration, 0), 1))
                }
            }
        }
        // Drained as it comes: a full pipe would stall ffmpeg. Only the tail is kept, for the error message.
        let errorTail = PipeText()
        drain(errors) { errorTail.keepTail(of: $0) }

        try Task.checkCancellation()
        let status: Int32 = try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                process.terminationHandler = { finished in
                    continuation.resume(returning: finished.terminationStatus)
                }
                do {
                    try process.run()
                    // A cancel that came while launching found nothing running to stop.
                    if Task.isCancelled { process.terminate() }
                } catch {
                    process.terminationHandler = nil
                    continuation.resume(throwing: FileConverterError.failed("ffmpeg could not be started"))
                }
            }
        } onCancel: {
            // Process raises on terminate before it has launched.
            if process.isRunning { process.terminate() }
        }
        output.fileHandleForReading.readabilityHandler = nil
        errors.fileHandleForReading.readabilityHandler = nil
        errorTail.keepTail(of: errors.fileHandleForReading.readDataToEndOfFile())
        try Task.checkCancellation()

        guard status == 0 else {
            throw FileConverterError.failed(errorTail.lastLine ?? "ffmpeg failed")
        }
    }

    private static func drain(_ pipe: Pipe, into handle: @escaping @Sendable (Data) -> Void) {
        pipe.fileHandleForReading.readabilityHandler = { fileHandle in
            let data = fileHandle.availableData
            guard !data.isEmpty else {
                fileHandle.readabilityHandler = nil
                return
            }
            handle(data)
        }
    }
}

/// Text arriving in chunks from a pipe: whole lines for progress parsing, or the last few kilobytes for errors.
private nonisolated final class PipeText: @unchecked Sendable {
    private let lock = NSLock()
    private var pending = Data()

    /// The lines this chunk completes; a line cut mid-way waits for the rest.
    func completeLines(appending chunk: Data) -> [Substring] {
        lock.lock()
        defer { lock.unlock() }
        pending.append(chunk)
        guard let lastNewline = pending.lastIndex(of: UInt8(ascii: "\n")) else { return [] }
        let complete = pending[..<lastNewline]
        pending = Data(pending[pending.index(after: lastNewline)...])
        return String(decoding: complete, as: UTF8.self).split(separator: "\n")
    }

    func keepTail(of chunk: Data) {
        lock.lock()
        pending.append(chunk)
        if pending.count > 4_096 {
            pending = Data(pending.suffix(4_096))
        }
        lock.unlock()
    }

    var lastLine: String? {
        lock.lock()
        defer { lock.unlock() }
        return String(decoding: pending, as: UTF8.self)
            .split(separator: "\n")
            .last { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
            .map(String.init)
    }
}
