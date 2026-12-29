import Accelerate
import CoreAudio
import Foundation
import OSLog

nonisolated final class AudioLevelMonitor: @unchecked Sendable {
    typealias LevelHandler = @MainActor @Sendable ([Double]) -> Void

    private static let logger = Logger(subsystem: "BangBar", category: "AudioLevelMonitor")
    private static let updateIntervalNanoseconds: UInt64 = 80_000_000
    private static let sampleStride = 2
    /// About 23 wake-ups a second at 48 kHz instead of ~94 with the device default. The 80 ms gate now lands on
    /// every second buffer, so levels publish at ~11.7 Hz (48 kHz) or ~10.8 Hz (44.1 kHz).
    private static let bufferFrameSize: UInt32 = 2_048
    private static let bandFrequencies: [[Double]] = [
        [80, 140, 220],
        [320, 500, 760],
        [1_050, 1_600, 2_400],
        [3_400, 5_000, 7_000]
    ]
    private static let bandGainDecibels = [0.0, 2.5, 5.0, 8.0]

    private let audioQueue = DispatchQueue(
        label: "com.ochurkin.BangBar.audio-levels",
        qos: .utility
    )
    private let levelHandler: LevelHandler

    private var tap: ProcessAudioTap?
    private var currentBundleIdentifier: String?
    private var effectiveSampleRate = 24_000.0
    private var probes: BandProbes?

    private var sampleWindow: [Float] = []
    private var lastUpdateTime: UInt64 = 0
    private var smoothedBands = [0.0, 0.0, 0.0, 0.0]

    init(levelHandler: @escaping LevelHandler) {
        self.levelHandler = levelHandler
        sampleWindow.reserveCapacity(2_400)
    }

    deinit {
        stop()
    }

    func start(bundleIdentifier: String) {
        guard currentBundleIdentifier != bundleIdentifier else { return }
        stop()

        do {
            let tap = try ProcessAudioTap(
                bundleIdentifier: bundleIdentifier,
                name: "BangBar Music Levels",
                queue: audioQueue,
                bufferFrameSize: Self.bufferFrameSize
            ) {
                [weak self] in self?.process($0)
            }
            effectiveSampleRate = tap.sampleRate / Double(Self.sampleStride)
            self.tap = tap
            currentBundleIdentifier = bundleIdentifier
        } catch {
            Self.logger.error("Audio level capture failed: \(error.localizedDescription, privacy: .public)")
            stop()
        }
    }

    func stop() {
        tap = nil
        currentBundleIdentifier = nil
        sampleWindow.removeAll(keepingCapacity: true)
        lastUpdateTime = 0
        smoothedBands = [0.0, 0.0, 0.0, 0.0]
    }

    private func process(_ samples: ProcessAudioTap.Samples) {
        samples.forEach(stride: Self.sampleStride) { sampleWindow.append(Float($0)) }

        let now = DispatchTime.now().uptimeNanoseconds
        guard lastUpdateTime == 0
                || now - lastUpdateTime >= Self.updateIntervalNanoseconds else {
            return
        }
        lastUpdateTime = now

        guard sampleWindow.count >= 128 else { return }
        let levels = measuredBands(from: sampleWindow)
        sampleWindow.removeAll(keepingCapacity: true)
        Task { @MainActor [levelHandler] in
            levelHandler(levels)
        }
    }

    private func measuredBands(from samples: [Float]) -> [Double] {
        if probes?.sampleRate != effectiveSampleRate || probes?.capacity ?? 0 < samples.count {
            probes = BandProbes(bands: Self.bandFrequencies, sampleRate: effectiveSampleRate, capacity: max(samples.count, 2_400))
        }
        for (index, energy) in (probes?.energies(of: samples) ?? []).enumerated() {
            guard let energy else {
                smoothedBands[index] = 0
                continue
            }
            let decibels = 20 * log10(max(sqrt(energy), 0.000_001)) + Self.bandGainDecibels[index]
            let normalized = min(max((decibels + 58) / 46, 0), 1)
            let contrasted = pow(normalized, 1.15)
            let smoothing = contrasted > smoothedBands[index] ? 0.72 : 0.28
            smoothedBands[index] += (contrasted - smoothedBands[index]) * smoothing
        }
        return smoothedBands
    }
}

/// Measures how strong a few frequencies are in a run of samples, against waves computed once.
nonisolated struct BandProbes {
    let sampleRate: Double
    let capacity: Int
    /// The cosine and sine waves of every audible frequency, by band.
    private let bands: [[(cosine: [Float], sine: [Float])]]

    init(bands: [[Double]], sampleRate: Double, capacity: Int) {
        self.sampleRate = sampleRate
        self.capacity = capacity
        self.bands = bands.map { frequencies in
            frequencies.filter { $0 < sampleRate * 0.48 }.map { frequency in
                let step = 2 * Double.pi * frequency / sampleRate
                return (
                    (0..<capacity).map { Float(cos(step * Double($0))) },
                    (0..<capacity).map { Float(sin(step * Double($0))) }
                )
            }
        }
    }

    /// The mean squared magnitude of each band's frequencies, nil for a band above what the sample rate can carry.
    func energies(of samples: [Float]) -> [Double?] {
        bands.map { waves in
            guard !waves.isEmpty, !samples.isEmpty else { return nil }
            let power = waves.reduce(0.0) { partial, wave in
                let real = Double(Self.dotProduct(samples, wave.cosine))
                let imaginary = Double(Self.dotProduct(samples, wave.sine))
                return partial + real * real + imaginary * imaginary
            }
            let scale = 2 / Double(samples.count)
            return power * scale * scale / Double(waves.count)
        }
    }

    private static func dotProduct(_ samples: [Float], _ wave: [Float]) -> Float {
        var result: Float = 0
        vDSP_dotpr(samples, 1, wave, 1, &result, vDSP_Length(samples.count))
        return result
    }
}
