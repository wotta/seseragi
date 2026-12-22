import Accelerate
import AVFoundation
import Foundation
import os

/// The Sound Studio's recordings: downloaded on first use (`SoundPack`), or `assets/sounds` in
/// the repository once `fetch-sounds.py` has run. `sounds.json` (written by that script) says
/// what each file is.
public struct SampleLibrary: Sendable {
    public struct Entry: Codable, Sendable, Hashable {
        public enum Kind: String, Codable, Sendable {
            /// A continuous texture, stitched into a loop from random slices.
            case bed
            /// A single event, scattered over the loop.
            case shot
        }

        public let file: String
        public let layer: String
        public let kind: Kind
        public let tags: [String]
        /// The note it plays, as a MIDI number, when that was measured beforehand.
        public var midi: Float?
    }

    private struct Manifest: Codable {
        let sounds: [Entry]
    }

    public let directory: URL
    public let entries: [Entry]

    public init?(directory: URL) {
        guard let data = try? Data(contentsOf: directory.appending(path: "sounds.json")),
              let manifest = try? JSONDecoder().decode(Manifest.self, from: data) else { return nil }
        self.directory = directory
        // Only what's actually there: a half-fetched folder still works.
        entries = manifest.sounds.filter {
            FileManager.default.fileExists(atPath: directory.appending(path: $0.file).path(percentEncoded: false))
        }
    }

    /// The recordings to use, or nil before they're downloaded (the studio then synthesizes).
    public static var shared: SampleLibrary? {
        current.withLock { $0 }
    }

    /// Looks again, after `SoundPack.install` put new recordings in place.
    static func reload() {
        let found = find()
        current.withLock { $0 = found }
    }

    private static let current = OSAllocatedUnfairLock(initialState: find())

    /// `$SESERAGI_SOUNDS_DIR`, then the downloaded pack (`SoundPack`), then the repository's
    /// `assets/sounds` once `fetch-sounds.py` has filled it (for `swift run` and tests).
    private static func find() -> SampleLibrary? {
        var candidates: [URL] = []
        if let override = ProcessInfo.processInfo.environment["SESERAGI_SOUNDS_DIR"], !override.isEmpty {
            candidates.append(URL(filePath: override, directoryHint: .isDirectory))
        }
        if let store = try? SoundStore.standard() {
            candidates.append(SoundPack.directory(in: store))
        }
        // Started through the ~/.local/bin/seseragi symlink, Bundle.main isn't the app.
        if let executable = Bundle.main.executableURL?.resolvingSymlinksInPath() {
            let contents = executable.deletingLastPathComponent().deletingLastPathComponent()
            candidates.append(contents.appending(path: "Resources/Sounds", directoryHint: .isDirectory))
        }
        // Sources/SeseragiKit/SampleLibrary.swift → the repository root, five folders up.
        var root = URL(filePath: #filePath)
        for _ in 0..<5 { root.deleteLastPathComponent() }
        candidates.append(root.appending(path: "assets/sounds", directoryHint: .isDirectory))
        return candidates.lazy.compactMap(SampleLibrary.init(directory:)).first { !$0.entries.isEmpty }
    }

    public func entries(for layer: SoundscapeLayer, _ kind: Entry.Kind, tagged tag: String? = nil) -> [Entry] {
        entries.filter { $0.layer == layer.rawValue && $0.kind == kind && (tag == nil || $0.tags.contains(tag!)) }
    }

    public func has(_ layer: SoundscapeLayer) -> Bool {
        entries.contains { $0.layer == layer.rawValue }
    }

    func url(for entry: Entry) -> URL {
        directory.appending(path: entry.file)
    }

    // MARK: Reading

    /// A one-shot, decoded to mono at 44.1 kHz. Kept in memory: they're short and reused a lot.
    func shot(_ entry: Entry) -> [Float] {
        let url = url(for: entry)
        if let cached = SampleCache.shared.shot(url) { return cached }
        let samples = Self.read(url, from: 0, count: nil)?.left ?? []
        SampleCache.shared.store(samples, for: url)
        return samples
    }

    /// Frames in a file, at 44.1 kHz.
    func length(of entry: Entry) -> Int {
        guard let file = try? AVAudioFile(forReading: url(for: entry)) else { return 0 }
        return Int(Double(file.length) * SoundscapeRenderer.sampleRate / file.processingFormat.sampleRate)
    }

    /// `count` frames from `start` (everything when nil). Mono files come back with both sides
    /// equal. Textures are read like this per render instead of being held in memory.
    func read(_ entry: Entry, from start: Int, count: Int) -> StereoBuffer? {
        Self.read(url(for: entry), from: start, count: count)
    }

    private static func read(_ url: URL, from start: Int, count: Int?) -> StereoBuffer? {
        guard let file = try? AVAudioFile(forReading: url) else { return nil }
        let format = file.processingFormat
        // The fetch script writes 44.1 kHz; anything else is read at its own rate (the pitch
        // would be off, but nothing breaks).
        let available = max(Int(file.length) - start, 0)
        let frames = min(count ?? available, available)
        guard frames > 0,
              let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(frames)) else { return nil }
        file.framePosition = AVAudioFramePosition(start)
        guard (try? file.read(into: buffer, frameCount: AVAudioFrameCount(frames))) != nil,
              let channels = buffer.floatChannelData else { return nil }
        let read = Int(buffer.frameLength)
        var out = StereoBuffer(count: read)
        let left = UnsafeBufferPointer(start: channels[0], count: read)
        let right = UnsafeBufferPointer(start: channels[format.channelCount > 1 ? 1 : 0], count: read)
        out.left = Array(left)
        out.right = Array(right)
        return out
    }
}

/// Decoded one-shots and their estimated pitches, shared by every render.
final class SampleCache: @unchecked Sendable {
    static let shared = SampleCache()

    private let lock = NSLock()
    private var shots: [URL: [Float]] = [:]
    private var pitches: [URL: Float] = [:]

    func shot(_ url: URL) -> [Float]? {
        lock.withLock { shots[url] }
    }

    func store(_ samples: [Float], for url: URL) {
        lock.withLock { shots[url] = samples }
    }

    func pitch(for url: URL, estimate: () -> Float) -> Float {
        if let known = lock.withLock({ pitches[url] }) { return known }
        let value = estimate()
        lock.withLock { pitches[url] = value }
        return value
    }
}

// MARK: - Pitch

enum PitchEstimator {
    /// The strongest pitch in a struck or plucked sound, in Hz: the peak of a harmonic sum over
    /// the spectrum of the ring just after the attack. Bells may come out an octave low (the
    /// hum); that's fine, the pitch is only used to snap to a scale.
    static func estimate(_ samples: [Float], sampleRate: Float = Float(SoundscapeRenderer.sampleRate)) -> Float? {
        let log2n = 15
        let n = 1 << log2n
        guard samples.count > 2048, let fft = vDSP.FFT(log2n: vDSP_Length(log2n), radix: .radix2, ofType: DSPSplitComplex.self) else { return nil }

        let peak = Int(vDSP.indexOfMaximumMagnitude(samples).0)
        let afterAttack = peak + Int(0.04 * sampleRate)
        let start = min(afterAttack, max(samples.count - 2048, 0))
        var frame = [Float](repeating: 0, count: n)
        let available = min(n, samples.count - start)
        let window = vDSP.window(ofType: Float.self, usingSequence: .hanningDenormalized, count: available, isHalfWindow: false)
        for i in 0..<available {
            frame[i] = samples[start + i] * window[i]
        }

        var real = [Float](repeating: 0, count: n / 2)
        var imaginary = [Float](repeating: 0, count: n / 2)
        var magnitudes = [Float](repeating: 0, count: n / 2)
        real.withUnsafeMutableBufferPointer { realPointer in
            imaginary.withUnsafeMutableBufferPointer { imaginaryPointer in
                var split = DSPSplitComplex(realp: realPointer.baseAddress!, imagp: imaginaryPointer.baseAddress!)
                frame.withUnsafeBufferPointer { input in
                    input.baseAddress!.withMemoryRebound(to: DSPComplex.self, capacity: n / 2) {
                        vDSP_ctoz($0, 2, &split, 1, vDSP_Length(n / 2))
                    }
                }
                fft.forward(input: split, output: &split)
                vDSP.absolute(split, result: &magnitudes)
            }
        }

        let binWidth = sampleRate / Float(n)
        let low = Int(65 / binWidth)
        let high = min(Int(1500 / binWidth), magnitudes.count / 3 - 1)
        guard high > low else { return nil }
        var best = low
        var bestScore: Float = 0
        for k in low...high {
            let score = magnitudes[k] + 0.6 * magnitudes[2 * k] + 0.4 * magnitudes[3 * k]
            if score > bestScore {
                bestScore = score
                best = k
            }
        }
        guard bestScore > 0 else { return nil }
        // Parabolic interpolation between bins.
        let a = magnitudes[best - 1], b = magnitudes[best], c = magnitudes[best + 1]
        let denominator = a - 2 * b + c
        let offset = denominator == 0 ? 0 : 0.5 * (a - c) / denominator
        return (Float(best) + max(-0.5, min(0.5, offset))) * binWidth
    }
}
