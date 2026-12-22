import AVFoundation
import Foundation
import Testing
@testable import SeseragiKit

// MARK: - Helpers

private func temporaryDirectory() throws -> URL {
    let url = URL.temporaryDirectory.appending(path: "SeseragiTests-\(UUID().uuidString)", directoryHint: .isDirectory)
    try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    return url
}

/// A quiet mono sine wave, cheap to write even when long.
private func writeTone(seconds: Double, sampleRate: Double = 8_000, to url: URL) throws {
    let format = AVAudioFormat(standardFormatWithSampleRate: sampleRate, channels: 1)!
    let frames = AVAudioFrameCount(seconds * sampleRate)
    let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frames)!
    buffer.frameLength = frames
    let samples = buffer.floatChannelData![0]
    for i in 0..<Int(frames) {
        samples[i] = 0.1 * sin(2 * .pi * 220 * Float(i) / Float(sampleRate))
    }
    let file = try AVAudioFile(forWriting: url, settings: format.settings)
    try file.write(from: buffer)
}

// MARK: - Links

struct LinkKindTests {
    @Test func youTubeLinksGoToYTDLP() {
        let url = URL(string: "https://www.youtube.com/watch?v=jNQXAC9IVRw")!
        #expect(LinkKind(url.absoluteString) == .video(url))
    }

    @Test func linksWithoutSchemeGetHTTPS() {
        #expect(LinkKind("  youtu.be/jNQXAC9IVRw \n")?.url.absoluteString == "https://youtu.be/jNQXAC9IVRw")
    }

    @Test func audioFileLinksAreDownloadedDirectly() {
        let url = URL(string: "https://example.com/sounds/Rain.MP3?dl=1")!
        #expect(LinkKind(url.absoluteString) == .directAudio(url))
    }

    @Test(arguments: ["", "rain", "ftp://example.com/rain.mp3", "rain sounds 10 hours", "file:///tmp/rain.mp3"])
    func rejectsThingsThatAreNotWebLinks(_ text: String) {
        #expect(LinkKind(text) == nil)
    }
}

// MARK: - Loop seam

struct LoopBufferTests {
    @Test func crossfadeHidesTheSeam() throws {
        // A rising ramp jumps from 1 back to 0 at the loop point: the worst-case click.
        let format = AVAudioFormat(standardFormatWithSampleRate: 1_000, channels: 1)!
        let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 1_000)!
        buffer.frameLength = 1_000
        let samples = buffer.floatChannelData![0]
        for i in 0..<1_000 { samples[i] = Float(i) / 1_000 }

        LoopBuffer.applySeamCrossfade(to: buffer, frames: 100)

        #expect(buffer.frameLength == 900)
        #expect(abs(samples[0] - samples[899]) < 0.01, "wrap-around from last to first sample")
        var largestStep: Float = 0
        for i in 1..<900 { largestStep = max(largestStep, abs(samples[i] - samples[i - 1])) }
        #expect(largestStep < 0.025, "no sample-to-sample jump anywhere in the loop")
    }

    @Test func fadeIsCappedAtAQuarterOfTheClip() {
        let format = AVAudioFormat(standardFormatWithSampleRate: 1_000, channels: 1)!
        let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 100)!
        buffer.frameLength = 100
        LoopBuffer.applySeamCrossfade(to: buffer, frames: 1_000)
        #expect(buffer.frameLength == 75)
    }

    @Test func decodedNoiseLoopIsTrimmedByTheCrossfade() throws {
        let url = try temporaryDirectory().appending(path: "brown.wav")
        try NoiseGenerator.write(.brown, to: url)

        let buffer = try LoopBuffer.make(from: url)

        let fullLength = AVAudioFrameCount(NoiseGenerator.duration * 44_100)
        let fade = AVAudioFrameCount(LoopBuffer.crossfadeDuration(forLoopOf: NoiseGenerator.duration) * 44_100)
        #expect(buffer.format.channelCount == 2)
        #expect(buffer.frameLength == fullLength - fade)
    }
}

// MARK: - Noise

struct NoiseGeneratorTests {
    @Test(arguments: NoiseColor.allCases)
    func staysInRangeAndIsNotSilent(_ color: NoiseColor) {
        var random = SplitMix64(seed: 42)
        var samples = [Float](repeating: 0, count: 44_100)
        samples.withUnsafeMutableBufferPointer { pointer in
            NoiseGenerator.render(color, into: pointer.baseAddress!, count: pointer.count, random: &random)
        }
        let rms = (samples.reduce(0) { $0 + $1 * $1 } / Float(samples.count)).squareRoot()
        #expect(samples.allSatisfy { (-1...1).contains($0) })
        #expect(rms > 0.03 && rms < 0.4, "rms \(rms)")
    }
}

// MARK: - Sound Studio

struct SoundscapeTests {
    private static let frames = Int(4 * SoundscapeRenderer.sampleRate)

    private static func only(_ layer: SoundscapeLayer, seed: UInt32 = 7) -> Soundscape {
        var scape = Soundscape(seed: seed)
        scape[layer] = LayerSettings(isOn: true, volume: 1, density: 0.5, tone: 0.5)
        return scape
    }

    @Test(arguments: SoundscapeLayer.allCases)
    func everyLayerMakesSoundAndStaysFinite(_ layer: SoundscapeLayer) {
        let buffer = SoundscapeRenderer.render(Self.only(layer), frames: Self.frames)
        let samples = buffer.left + buffer.right
        #expect(samples.allSatisfy { $0.isFinite && (-1...1).contains($0) })
        #expect(samples.contains { abs($0) > 0.005 }, "\(layer) is silent")
    }

    @Test(arguments: SoundscapeLayer.allCases)
    func synthesizerStillCoversEveryLayerWithoutRecordings(_ layer: SoundscapeLayer) {
        let buffer = SoundscapeRenderer.renderLayer(layer, of: Self.only(layer), frames: Self.frames, library: nil)
        let samples = buffer.left + buffer.right
        #expect(samples.allSatisfy { $0.isFinite })
        #expect(samples.contains { abs($0) > 0.005 }, "\(layer) is silent")
    }

    @Test func everyLayerHasRecordingsThatDecode() throws {
        let library = try #require(SampleLibrary.shared, "no recordings: run assets/sounds/fetch-sounds.py, or open the Sound Studio once to download them")
        for layer in SoundscapeLayer.allCases {
            #expect(library.has(layer), "no recordings for \(layer)")
        }
        for entry in library.entries where entry.kind == .shot {
            #expect(library.shot(entry).count > 1000, "\(entry.file) didn't decode")
        }
    }

    /// A layer's place decides its randomness: moving one rearranges every saved sound.
    @Test func newLayersGoAtTheEnd() {
        let names = SoundscapeLayer.allCases.map(\.rawValue)
        #expect(names.prefix(15) == [
            "rain", "thunder", "wind", "ocean", "stream", "fire", "leaves", "birds", "crickets",
            "windChimes", "bells", "singingBowl", "guitar", "drums", "city",
        ])
        #expect(names.dropFirst(15).prefix(17) == [
            "crossing", "railCrossing", "station", "cicadas", "uguisu", "furin", "shishiOdoshi", "shrine",
            "koto", "shamisen", "shakuhachi", "taiko", "matsuri", "footsteps", "tokyoStreets", "oldKyoto", "newYork",
        ])
    }

    /// The renderer asks for beds by tag, so one without a tag would silently never play.
    @Test func everyJapaneseBedIsLightOrHeavy() throws {
        let library = try #require(SampleLibrary.shared)
        for layer in SoundscapeLayer.Group.japan.layers {
            #expect(library.entries(for: layer, .bed).allSatisfy { $0.tags.contains("light") || $0.tags.contains("heavy") }, "\(layer)")
        }
    }

    @Test func recordedNotesKnowTheirPitch() throws {
        let library = try #require(SampleLibrary.shared)
        for layer in [SoundscapeLayer.koto, .shamisen, .shakuhachi, .furin] {
            #expect(library.entries(for: layer, .shot).allSatisfy { $0.midi != nil }, "\(layer)")
        }
    }

    @Test func brightMoodSharesTheScaleOfTheOtherInstruments() {
        for key in 0..<12 {
            let bright = SoundscapeRenderer.japaneseScale(mood: 0.5, key: key)
            for step in bright.steps {
                let note = Float(60 + bright.root + step)
                #expect(SoundscapeRenderer.nearestScaleNote(to: note, key: key) == note)
            }
        }
        // C's dark scale is A B C E F: only white keys.
        let dark = SoundscapeRenderer.japaneseScale(mood: 0.2, key: 0)
        #expect(dark.steps.map { ($0 + dark.root + 12) % 12 } == [9, 11, 0, 4, 5])
    }

    @Test func pitchIsFoundAndSnappedToTheScale() {
        // A plucked-string-like tone at 220 Hz: fundamental plus decaying harmonics.
        let samples = (0..<44_100).map { i -> Float in
            let t = Float(i) / 44_100
            return (1...6).reduce(0) { sum, h in sum + sin(2 * .pi * 220 * Float(h) * t) / Float(h) } * exp(-t * 2)
        }
        let hz = PitchEstimator.estimate(samples) ?? 0
        #expect(abs(hz - 220) < 2, "estimated \(hz)")
        // C major pentatonic: C D E G A. F♯ (66) is equally near E and G; F (65) snaps to E (64).
        #expect(SoundscapeRenderer.nearestScaleNote(to: 65, key: 0) == 64)
        #expect(SoundscapeRenderer.nearestScaleNote(to: 70.4, key: 0) == 69)
        // In D the scale is D E F♯ A B.
        #expect(SoundscapeRenderer.nearestScaleNote(to: 66.2, key: 2) == 66)
    }

    @Test func varispeedChangesLengthAndPitch() {
        let tone = (0..<44_100).map { sin(2 * Float.pi * 440 * Float($0) / 44_100) }
        let octaveUp = SoundscapeRenderer.resample(tone, speed: 2)
        #expect(abs(octaveUp.count - 22_049) <= 2)
        #expect(abs((PitchEstimator.estimate(octaveUp) ?? 0) - 880) < 4)
    }

    @Test func sameSeedSameSoundAndLayersDontDisturbEachOther() {
        var scape = Self.only(.windChimes)
        let first = SoundscapeRenderer.renderLayer(.windChimes, of: scape, frames: Self.frames)
        // Another layer, the volume and the key of a non-tonal layer don't touch this render.
        scape[.rain] = LayerSettings(isOn: true, density: 0.9)
        scape[.windChimes].volume = 0.2
        #expect(SoundscapeRenderer.renderLayer(.windChimes, of: scape, frames: Self.frames) == first)
        scape.seed &+= 1
        #expect(SoundscapeRenderer.renderLayer(.windChimes, of: scape, frames: Self.frames) != first)
    }

    @Test func savedLoopPlaysBackAsTheSeamlessRender() throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        var scape = Self.only(.wind)
        scape[.bells] = LayerSettings(isOn: true, volume: 0.8, density: 1, tone: 0.5)
        let url = directory.appending(path: "studio.wav")
        try SoundscapeRenderer.writeLoop(scape, duration: 30, to: url)

        // LoopBuffer crossfades the file's last second into its first and drops it; what's left
        // must be the periodic render itself, so the loop has no seam at all.
        let played = try LoopBuffer.make(from: url)
        let period = Int(played.frameLength)
        #expect(period == Int((30 - 1) * SoundscapeRenderer.sampleRate))
        let expected = SoundscapeRenderer.render(scape, frames: period)
        let left = played.floatChannelData![0]
        var worst: Float = 0
        for i in 0..<period {
            worst = max(worst, abs(left[i] - expected.left[i]))
        }
        #expect(worst < 0.001, "largest difference \(worst)")
    }

    @Test func recipeSurvivesTheLibraryAndSkipsUnknownLayers() throws {
        let scape = SoundscapePreset.all[1].soundscape
        let sound = Sound(id: UUID(), title: "Storm", fileName: "a.wav", origin: .generated, duration: 90, recipe: scape)
        let decoded = try JSONDecoder().decode(Sound.self, from: JSONEncoder().encode(sound))
        #expect(decoded.recipe == scape)

        let future = #"{"layers":{"rain":{"isOn":true,"volume":0.5,"density":0.5,"tone":0.5},"didgeridoo":{"isOn":true,"volume":1,"density":1,"tone":1}},"key":2,"seed":9}"#
        let recipe = try JSONDecoder().decode(Soundscape.self, from: Data(future.utf8))
        #expect(recipe.activeLayers == [.rain])
        #expect(recipe.key == 2)
    }

    @MainActor
    @Test func previewRendersPlaysAndFollowsChanges() async throws {
        let preview = SoundscapePreview()
        preview.volume = 0
        var scape = Self.only(.wind)
        preview.play(scape)
        #expect(preview.isPlaying)
        // Debug builds render recordings far slower than the app does, so give it time.
        try await waitUntilRendered(preview)

        scape[.windChimes] = LayerSettings(isOn: true)
        preview.update(scape)
        try await Task.sleep(for: .milliseconds(60))
        #expect(preview.isPlaying)
        try await waitUntilRendered(preview)

        preview.stop()
        #expect(!preview.isPlaying)
        try await Task.sleep(for: .milliseconds(500))
    }

    @MainActor
    private func waitUntilRendered(_ preview: SoundscapePreview) async throws {
        try await Task.sleep(for: .milliseconds(200))
        for _ in 0..<150 where preview.isRendering {
            try await Task.sleep(for: .milliseconds(100))
        }
        #expect(!preview.isRendering)
    }

    @Test func titleNamesTheLoudestLayers() {
        var scape = Soundscape()
        #expect(scape.suggestedTitle == "New Sound")
        scape[.rain] = LayerSettings(isOn: true, volume: 0.9)
        scape[.windChimes] = LayerSettings(isOn: true, volume: 0.5)
        scape[.wind] = LayerSettings(isOn: true, volume: 0.7)
        scape[.birds] = LayerSettings(isOn: true, volume: 0.1)
        #expect(scape.suggestedTitle == "Rain, Wind & Wind Chimes")
    }
}

// MARK: - MCP

struct MixMeterTests {
    @Test func countsMomentsOnceUntilTheySinkBack() {
        let reading = MixMeter.reading(.thunder, own: [1, 10, 10, 2, 10, 0.5, 10, 1], others: .init(repeating: 1, count: 8))
        #expect(reading.clearMoments == 2)
        #expect(reading.onTop == 5.0 / 8)
    }

    @Test func bassCountsForLess() {
        func tone(_ hertz: Float) -> StereoBuffer {
            var buffer = StereoBuffer(count: 44_100)
            buffer.left = (0..<44_100).map { sin(2 * .pi * hertz * Float($0) / 44_100) }
            buffer.right = buffer.left
            return buffer
        }
        #expect(MixMeter.energy(tone(2000))[1] > 300 * MixMeter.energy(tone(50))[1])
    }
}

struct MCPCommandTests {
    private func server(_ sounds: [Sound] = []) throws -> MCPCommand {
        let store = SoundStore(root: try temporaryDirectory())
        try store.prepare()
        try store.save(sounds)
        var server = MCPCommand(store: store)
        server.loopDuration = 4
        server.notifyApp = {}
        return server
    }

    private func send(_ server: MCPCommand, _ method: String, _ params: JSONValue = [:]) throws -> JSONValue {
        let request: JSONValue = ["jsonrpc": "2.0", "id": 7, "method": .string(method), "params": params]
        let reply = try #require(server.reply(to: request.text()))
        #expect(!reply.contains("\n"), "one message per line")
        let value = try JSONDecoder().decode(JSONValue.self, from: Data(reply.utf8))
        #expect(value["id"] == 7)
        return value
    }

    private func call(_ server: MCPCommand, _ tool: String, _ arguments: JSONValue = [:]) throws -> (value: JSONValue, text: String, isError: Bool) {
        let result = try #require(try send(server, "tools/call", ["name": .string(tool), "arguments": arguments])["result"])
        let text = try #require(result["content"]?.array?.first?["text"]?.string)
        return ((try? JSONDecoder().decode(JSONValue.self, from: Data(text.utf8))) ?? .null, text, result["isError"] == true)
    }

    private var storm: Sound {
        var scape = Soundscape(key: 2, seed: 4_000_000_000)
        scape[.thunder] = LayerSettings(isOn: true, volume: 0.55, density: 0.99, tone: 0.25)
        scape[.fire] = LayerSettings(isOn: true, volume: 0.7)
        return Sound(id: UUID(), title: "Storm", fileName: "storm.wav", origin: .generated, duration: 90, recipe: scape)
    }

    @Test func shakesHandsAndListsTools() throws {
        let server = try server()
        #expect(try send(server, "initialize", ["protocolVersion": "2025-06-18"])["result"]?["protocolVersion"] == "2025-06-18")
        #expect(try send(server, "initialize", ["protocolVersion": "1999-01-01"])["result"]?["protocolVersion"] == "2025-11-25")
        #expect(try send(server, "ping")["result"] == [:])
        let names = try send(server, "tools/list")["result"]?["tools"]?.array?.compactMap { $0["name"]?.string }
        #expect(names == ["list_sounds", "get_mix", "list_layers", "measure_mix", "save_mix"])
        #expect(try call(server, "list_layers").value["layers"]?.array?.count == SoundscapeLayer.allCases.count)
    }

    @Test func answersBadMessagesAndIgnoresNotifications() throws {
        let server = try server()
        #expect(server.reply(to: "") == nil)
        #expect(server.reply(to: #"{"jsonrpc":"2.0","method":"notifications/initialized"}"#) == nil)
        #expect(try #require(server.reply(to: "nope")).contains("-32700"))
        #expect(try #require(server.reply(to: "[]")).contains("-32600"))
        #expect(try send(server, "resources/list")["error"]?["code"] == .number(-32601))
        #expect(try send(server, "tools/call", ["name": "format_disk"])["error"]?["code"] == .number(-32602))
    }

    @Test func savingAChangeAddsASoundAndLeavesTheOriginal() throws {
        let original = storm
        let server = try server([original])
        let mix = try call(server, "get_mix", ["sound": "storm"]).value["mix"]
        #expect(mix?["layers"]?["thunder"] == ["volume": 55, "density": 99, "tone": 25])

        let saved = try call(server, "save_mix", [
            "sound": .string(original.id.uuidString), "title": "Louder", "layers": ["thunder": ["volume": 85], "fire": ["on": false]],
        ])
        #expect(!saved.isError, "\(saved.text)")
        let sounds = try server.store.load()
        #expect(sounds.map(\.title) == ["Louder", "Storm"])
        #expect(sounds[1].recipe == original.recipe)
        let recipe = try #require(sounds[0].recipe)
        #expect(recipe[.thunder] == LayerSettings(isOn: true, volume: 0.85, density: 0.99, tone: 0.25))
        #expect(recipe.activeLayers == [.thunder])
        #expect(recipe.key == 2)
        #expect(recipe.seed == original.recipe?.seed)
        #expect(Importer.playableDuration(of: server.store.fileURL(for: sounds[0])) == 4)
    }

    @Test func measuringSavesNothing() throws {
        let server = try server([storm])
        let measured = try call(server, "measure_mix", ["sound": "Storm"])
        #expect(measured.value["layers"]?.array?.compactMap { $0["name"]?.string } == ["thunder", "fire"], "\(measured.text)")
        #expect(measured.value["mix"]?["seed"] == .number(4_000_000_000))
        #expect(try server.store.load().count == 1)
        #expect(try FileManager.default.contentsOfDirectory(atPath: server.store.soundsDirectory.path(percentEncoded: false)).isEmpty)
    }

    @Test(arguments: [
        #"{"layers":{"didgeridoo":{}}}"#, #"{"layers":{"rain":{"volume":101}}}"#, #"{"layers":{"rain":{"volume":true}}}"#,
        #"{"layers":{"rain":{"loudness":5}}}"#, #"{"layers":{"rain":{"on":false}}}"#, #"{"sound":"nothing like it"}"#,
        #"{"sound":"Storm","preset":"Campfire"}"#, #"{"preset":"Moon"}"#, #"{"preset":"Campfire","seed":-1}"#,
        #"{"preset":"Campfire","key":"H"}"#, "{}",
    ])
    func refusesMixesItCannotMake(_ arguments: String) throws {
        let server = try server([storm])
        let result = try call(server, "save_mix", try JSONDecoder().decode(JSONValue.self, from: Data(arguments.utf8)))
        #expect(result.isError, "\(result.text)")
        #expect(try server.store.load().count == 1)
    }

    @Test func saysSoWhenTheRecordingsAreMissing() throws {
        var server = try server([storm])
        server.hasRecordings = { false }
        for tool in ["measure_mix", "save_mix"] {
            let result = try call(server, tool, ["sound": "Storm"])
            #expect(result.isError)
            #expect(result.text.contains("Create a Sound"))
        }
        #expect(try server.store.load().count == 1)
    }

    @Test func leavesTheFirstRunToTheApp() throws {
        let server = MCPCommand(store: SoundStore(root: try temporaryDirectory()))
        #expect(try call(server, "save_mix", ["preset": "Campfire"]).isError)
        #expect(!server.store.hasLibrary)
    }
}

// MARK: - Store

struct SoundStoreTests {
    @Test func savesAndLoadsTheLibrary() throws {
        let store = SoundStore(root: try temporaryDirectory())
        try store.prepare()
        let sound = Sound(
            id: UUID(), title: "Rain", fileName: "rain.m4a", origin: .video,
            sourceURL: URL(string: "https://youtu.be/x"), duration: 3600,
            addedAt: Date(timeIntervalSince1970: 1_700_000_000)
        )
        try store.save([sound])
        #expect(try store.load() == [sound])
    }

    @Test func cleansUpFailedImportsAndOrphans() throws {
        let store = SoundStore(root: try temporaryDirectory())
        try store.prepare()
        let keep = Sound(id: UUID(), title: "Keep", fileName: "keep.wav", origin: .file, duration: 1)
        let failed = UUID()
        for name in ["keep.wav", "\(failed.uuidString).webm.part", "\(failed.uuidString)-aac.m4a", "stray.mp3"] {
            FileManager.default.createFile(atPath: store.soundsDirectory.appending(path: name).path(percentEncoded: false), contents: Data([1]))
        }

        store.discardFiles(for: failed)
        let afterDiscard = try FileManager.default.contentsOfDirectory(atPath: store.soundsDirectory.path(percentEncoded: false))
        #expect(Set(afterDiscard) == ["keep.wav", "stray.mp3"])

        store.removeOrphans(keeping: [keep])
        let afterOrphans = try FileManager.default.contentsOfDirectory(atPath: store.soundsDirectory.path(percentEncoded: false))
        #expect(afterOrphans == ["keep.wav"])
    }

    @Test func firstRunIsDetectedFromTheLibraryFileNotUserDefaults() throws {
        let store = SoundStore(root: try temporaryDirectory())
        try store.prepare()
        #expect(!store.hasLibrary)
        try store.save([]) // Removing every sound must not count as a first run again.
        #expect(store.hasLibrary)
    }

    @Test func simultaneousChangesAreAllKept() async throws {
        let store = SoundStore(root: try temporaryDirectory())
        await withTaskGroup(of: Void.self) { group in
            for n in 0..<40 {
                group.addTask {
                    try? store.update { $0.append(Sound(id: UUID(), title: "\(n)", fileName: "\(n).wav", origin: .file, duration: 1)) }
                }
            }
        }
        #expect(Set(try store.load().map(\.title)) == Set((0..<40).map(String.init)))
    }

    @Test func onlyOneProcessCanHoldTheStore() throws {
        let lock = try temporaryDirectory().appending(path: ".lock")
        #expect(InstanceLock.acquire(at: lock))
        // flock locks belong to the open file, so a second open conflicts even within one process.
        #expect(!InstanceLock.acquire(at: lock))
    }

    @Test func unreadableLibraryIsMovedAsideNotOverwritten() throws {
        let store = SoundStore(root: try temporaryDirectory())
        try store.prepare()
        try Data("not json".utf8).write(to: store.libraryURL)

        #expect(throws: (any Error).self) { try store.load() }
        let files = try FileManager.default.contentsOfDirectory(atPath: store.root.path(percentEncoded: false))
        #expect(files.contains { $0.hasPrefix("library-unreadable-") })
        #expect(try store.load().isEmpty)
    }
}

// MARK: - Processes

struct ProcessRunnerTests {
    @Test func capturesBothStreamsAndExitCode() async throws {
        let lines = LineCollector()
        let output = try await ProcessRunner.run(
            URL(filePath: "/bin/sh"),
            arguments: ["-c", "echo one; echo two; echo oops >&2; exit 3"],
            onLine: { lines.append($0) }
        )
        #expect(output.status == 3)
        #expect(output.stdout == ["one", "two"])
        #expect(output.stderr == ["oops"])
        #expect(Set(lines.all) == ["one", "two", "oops"])
    }

    @Test func cancellingTheTaskKillsTheProcess() async throws {
        let task = Task { try await ProcessRunner.run(URL(filePath: "/bin/sleep"), arguments: ["30"]) }
        try await Task.sleep(for: .milliseconds(300))
        let start = ContinuousClock.now
        task.cancel()
        await #expect(throws: CancellationError.self) { try await task.value }
        #expect(ContinuousClock.now - start < .seconds(5))
    }
}

private final class LineCollector: @unchecked Sendable {
    private let lock = NSLock()
    private var lines: [String] = []
    func append(_ line: String) { lock.withLock { lines.append(line) } }
    var all: [String] { lock.withLock { lines } }
}

// MARK: - yt-dlp

struct YTDLPTests {
    @Test func parsesOurTaggedOutput() {
        #expect(YTDLP.Event(line: "SFTITLE Rain on a tent: 10 hours") == .title("Rain on a tent: 10 hours"))
        #expect(YTDLP.Event(line: "SFFILE /tmp/a b.m4a") == .file("/tmp/a b.m4a"))
        #expect(YTDLP.Event(line: "SFPROG 512 2048 12") == .progress(received: 512, total: 2048, secondsLeft: 12))
        #expect(YTDLP.Event(line: "SFPROG 512 2048 NA") == .progress(received: 512, total: 2048, secondsLeft: nil))
        #expect(YTDLP.Event(line: "SFPROG 1024 8945229.7 3.0") == .progress(received: 1024, total: 8_945_229, secondsLeft: 3))
        #expect(YTDLP.Event(line: "SFPROG 512 NA NA") == nil, "no total yet: nothing to show a bar for")
        #expect(YTDLP.Event(line: "SFPOST started ExtractAudio") == .postprocessing("ExtractAudio"))
        #expect(YTDLP.Event(line: "SFPOST finished ExtractAudio") == nil)
        #expect(YTDLP.Event(line: "[youtube] Extracting URL") == nil)
    }

    @Test func extractsToM4AWhenFFmpegIsAround() {
        let url = URL(string: "https://youtu.be/abc")!
        let args = YTDLP.arguments(
            for: url, outputTemplate: "/cache/ID.%(ext)s",
            ffmpeg: URL(filePath: "/opt/homebrew/bin/ffmpeg"),
            jsRuntime: .init(name: "node", url: URL(filePath: "/usr/local/bin/node"))
        )
        #expect(args.suffix(2) == ["--", url.absoluteString])
        #expect(args.contains("-x"))
        #expect(args.contains("/opt/homebrew/bin/ffmpeg"))
        #expect(args.contains("node:/usr/local/bin/node"))
        #expect(args.contains("/cache/ID.%(ext)s"))
    }

    @Test func sticksToNativeFormatsWithoutFFmpeg() {
        let args = YTDLP.arguments(for: URL(string: "https://youtu.be/abc")!, outputTemplate: "x", ffmpeg: nil, jsRuntime: nil)
        #expect(!args.contains("-x"))
        #expect(!args.contains("--js-runtimes"))
        #expect(args.contains("bestaudio[ext=m4a]/best[ext=mp4]"))
    }

    @Test func passesCookiesOnlyWhenChosen() {
        let url = URL(string: "https://youtu.be/abc")!
        let none = YTDLP.arguments(for: url, outputTemplate: "x", ffmpeg: nil, jsRuntime: nil)
        #expect(!none.contains("--cookies-from-browser") && !none.contains("--cookies"))

        let browser = YTDLP.arguments(for: url, outputTemplate: "x", ffmpeg: nil, jsRuntime: nil, cookies: .browser(.chrome))
        #expect(browser.firstRange(of: ["--cookies-from-browser", "chrome"]) != nil)
        #expect(browser.suffix(2) == ["--", url.absoluteString])

        let file = YTDLP.arguments(for: url, outputTemplate: "x", ffmpeg: nil, jsRuntime: nil, cookies: .file(URL(filePath: "/tmp/c ookies.txt")))
        #expect(file.firstRange(of: ["--cookies", "/tmp/c ookies.txt"]) != nil)
    }

    @Test func recognisesProblemsTheUserCanFix() {
        let botCheck = [
            "WARNING: [youtube] abc: Some formats may be missing",
            "ERROR: [youtube] abc: Sign in to confirm you’re not a bot. Use --cookies-from-browser or --cookies for the authentication.",
        ]
        #expect(YTDLP.failure(botCheck, status: 1) == .signInRequired)
        #expect(YTDLP.failure(["ERROR: [youtube] abc: Sign in to confirm your age. This video may be inappropriate"], status: 1) == .signInRequired)
        #expect(YTDLP.failure(["ERROR: could not find firefox cookies database in /Users/x/Library"], status: 1)
            == .cookiesUnreadable("could not find firefox cookies database in /Users/x/Library"))
        #expect(YTDLP.failure(["ERROR: [youtube] abc: Video unavailable"], status: 1) == .toolFailed("Video unavailable"))
    }

    @Test func onlySafariNeedsAFileSystemCheck() {
        for browser in CookieBrowser.allCases where browser != .safari {
            #expect(browser.access == .available)
        }
        // Safari depends on this process's Full Disk Access; it must never claim cookies are there when they're not.
        let safari = CookieBrowser.safari.access
        #expect([.available, .needsFullDiskAccess, .noCookies].contains(safari))
    }

    @Test func cookieSourceSurvivesARoundTripThroughDefaults() throws {
        for source in [CookieSource.browser(.brave), .file(URL(filePath: "/tmp/cookies.txt"))] {
            let data = try JSONEncoder().encode(source)
            #expect(try JSONDecoder().decode(CookieSource.self, from: data) == source)
        }
    }

    @Test func summarisesErrors() {
        let stderr = ["WARNING: something", "ERROR: [youtube] jNQXAC9IVRw: Video unavailable. This video is private"]
        #expect(YTDLP.errorSummary(stderr, status: 1) == "Video unavailable. This video is private")
        #expect(YTDLP.errorSummary(["ERROR: Unsupported URL: https://example.com"], status: 1) == "Unsupported URL: https://example.com")
        #expect(YTDLP.errorSummary([], status: 2) == "yt-dlp stopped with exit code 2.")
    }
}

// MARK: - Importing

struct ImporterTests {
    private func makeImporter() throws -> Importer {
        let store = SoundStore(root: try temporaryDirectory())
        try store.prepare()
        // No search directories: behave as if neither yt-dlp nor ffmpeg is installed.
        return Importer(store: store, tools: ExternalTools(managedDirectory: store.toolsDirectory, searchDirectories: []))
    }

    @Test func copiesPlayableFilesIntoTheCache() async throws {
        let importer = try makeImporter()
        let source = try temporaryDirectory().appending(path: "Soft Rain.wav")
        try writeTone(seconds: 3, to: source)
        let id = UUID()

        let imported = try await importer.importFile(at: source, id: id)

        #expect(imported.title == "Soft Rain")
        #expect(imported.fileName == "\(id.uuidString).wav")
        #expect(abs(imported.duration - 3) < 0.01)
        #expect(FileManager.default.fileExists(atPath: importer.store.soundsDirectory.appending(path: imported.fileName).path(percentEncoded: false)))
    }

    @Test func rejectsUnplayableFilesWhenFFmpegIsMissing() async throws {
        let importer = try makeImporter()
        let source = try temporaryDirectory().appending(path: "notes.ogg")
        try Data("definitely not audio".utf8).write(to: source)

        await #expect(throws: SeseragiError.unsupportedFormat("ogg")) {
            try await importer.importFile(at: source, id: UUID())
        }
        let leftovers = try FileManager.default.contentsOfDirectory(atPath: importer.store.soundsDirectory.path(percentEncoded: false))
        #expect(leftovers.isEmpty)
    }

    @Test func convertsWithFFmpegWhenAvailable() async throws {
        let store = SoundStore(root: try temporaryDirectory())
        try store.prepare()
        let tools = ExternalTools(managedDirectory: store.toolsDirectory)
        try #require(tools.ffmpeg() != nil, "ffmpeg not installed")
        let importer = Importer(store: store, tools: tools)

        // WebM/Opus (YouTube's usual audio format) is something AVAudioFile can't open, so this has to go through ffmpeg.
        let source = try temporaryDirectory().appending(path: "tone.webm")
        let result = try await ProcessRunner.run(tools.ffmpeg()!, arguments: [
            "-nostdin", "-loglevel", "error", "-f", "lavfi", "-i", "sine=frequency=440:duration=2",
            "-c:a", "libopus", source.path(percentEncoded: false),
        ])
        try #require(result.status == 0, "ffmpeg can't write opus: \(result.stderr)")

        let id = UUID()
        let imported = try await importer.importFile(at: source, id: id)
        #expect(imported.fileName == "\(id.uuidString)-aac.m4a")
        #expect(abs(imported.duration - 2) < 0.1)
    }

    @Test func generatesNoise() async throws {
        let importer = try makeImporter()
        let imported = try await importer.generateNoise(.pink, id: UUID())
        #expect(imported.title == "Pink Noise")
        #expect(Importer.playableDuration(of: importer.store.soundsDirectory.appending(path: imported.fileName)) == NoiseGenerator.duration)
    }
}

// MARK: - Playback

/// Drives the real audio engine at zero volume.
@MainActor
@Suite(.serialized, .enabled(if: ProcessInfo.processInfo.environment["CI"] == nil))
struct LoopPlayerTests {
    @Test func loopsShortClipsFromMemory() async throws {
        let url = try temporaryDirectory().appending(path: "short.wav")
        try writeTone(seconds: 5, to: url)
        let player = LoopPlayer()
        player.volume = 0

        try await player.play(url)
        #expect(player.state == .playing)
        #expect(player.currentURL == url)

        await player.pause()
        #expect(player.state == .paused)
        try await player.resume()
        #expect(player.state == .playing)

        await player.stop()
        #expect(player.state == .idle)
        #expect(player.currentURL == nil)
    }

    @Test func streamsLongFilesFromDisk() async throws {
        let url = try temporaryDirectory().appending(path: "long.wav")
        try writeTone(seconds: LoopBuffer.maximumDuration + 10, to: url)
        let player = LoopPlayer()
        player.volume = 0

        try await player.play(url)
        #expect(player.state == .playing)
        await player.stop()
        #expect(player.state == .idle)
    }

    @Test func switchingSoundsKeepsOnlyTheLastOne() async throws {
        let directory = try temporaryDirectory()
        let first = directory.appending(path: "a.wav")
        let second = directory.appending(path: "b.wav")
        try writeTone(seconds: 3, to: first)
        try writeTone(seconds: 3, to: second)
        let player = LoopPlayer()
        player.volume = 0

        // The second request arrives while the first one is still decoding: last request wins.
        let firstRequest = Task { try await player.play(first) }
        await Task.yield()
        try await player.play(second)
        try await firstRequest.value

        #expect(player.state == .playing)
        #expect(player.currentURL == second)
        await player.stop()
    }

    @Test func startsPartWayInAndFreezesWhilePaused() async throws {
        let url = try temporaryDirectory().appending(path: "short.wav")
        try writeTone(seconds: 5, to: url)
        let player = LoopPlayer()
        player.volume = 0

        // Early enough that a slow output (Bluetooth) doesn't carry it past the end of the loop,
        // where the position rightly starts over.
        try await player.play(url, from: 1)
        // play() returns after its fade-in, a bit over half a second in.
        let started = try #require(player.position)
        #expect(started >= 1 && started < 2.5)

        await player.pause()
        let paused = try #require(player.position)
        try await Task.sleep(for: .milliseconds(300))
        #expect(player.position == paused)

        try await player.resume()
        #expect(try #require(player.position) >= paused)

        await player.stop()
        #expect(player.position == nil)
    }

    @Test func streamsPartWayIntoLongFiles() async throws {
        let url = try temporaryDirectory().appending(path: "long.wav")
        try writeTone(seconds: LoopBuffer.maximumDuration + 10, to: url)
        let player = LoopPlayer()
        player.volume = 0

        try await player.play(url, from: 125)
        let position = try #require(player.position)
        #expect(position >= 125 && position < 126.5)
        await player.stop()
    }

    @Test func missingFilesThrowAndLeaveThePlayerIdle() async {
        let player = LoopPlayer()
        await #expect(throws: (any Error).self) {
            try await player.play(URL(filePath: "/nonexistent/sound.wav"))
        }
        #expect(player.state == .idle)
    }
}

// MARK: - Pomodoro

struct PomodoroTests {
    private let start = Date(timeIntervalSince1970: 1_700_000_000)
    private let settings: PomodoroSettings = {
        var settings = PomodoroSettings()
        settings.focusMinutes = 25
        settings.shortBreakMinutes = 5
        settings.longBreakMinutes = 15
        settings.sessionsPerRound = 2
        return settings
    }()

    @Test func focusRunsIntoABreakThenWaitsForYou() {
        var pomodoro = Pomodoro()
        pomodoro.startFocus(at: start, settings: settings)
        #expect(pomodoro.advance(to: start + 24 * 60, settings: settings).isEmpty)
        #expect(pomodoro.remaining(at: start + 24 * 60) == 60)

        let focusEnd = start + 25 * 60
        #expect(pomodoro.advance(to: focusEnd + 1, settings: settings) == [.breakStarted(.shortBreak, at: focusEnd)])
        #expect(pomodoro.state == .running(.shortBreak, until: focusEnd + 5 * 60))

        #expect(pomodoro.advance(to: focusEnd + 5 * 60, settings: settings) == [.breakEnded(at: focusEnd + 5 * 60)])
        #expect(pomodoro.state == .breakOver)
        #expect(pomodoro.advance(to: focusEnd + 3_600, settings: settings).isEmpty, "focus doesn't restart on its own")
    }

    @Test func theLastSessionOfARoundEarnsTheLongBreak() {
        var pomodoro = Pomodoro()
        var now = start
        pomodoro.startFocus(at: now, settings: settings)
        now += 25 * 60
        #expect(pomodoro.advance(to: now, settings: settings) == [.breakStarted(.shortBreak, at: now)])

        pomodoro.startFocus(at: now, settings: settings) // Cuts the short break.
        now += 25 * 60
        #expect(pomodoro.advance(to: now, settings: settings) == [.breakStarted(.longBreak, at: now)])
        #expect(pomodoro.completedSessions == 2)

        pomodoro.startFocus(at: now + 60, settings: settings)
        #expect(pomodoro.completedSessions == 0, "a new round")
    }

    @Test func sleepingThroughABreakCatchesUpInOneGo() {
        var pomodoro = Pomodoro()
        pomodoro.startFocus(at: start, settings: settings)
        let events = pomodoro.advance(to: start + 3 * 3_600, settings: settings)
        #expect(events == [.breakStarted(.shortBreak, at: start + 25 * 60), .breakEnded(at: start + 30 * 60)])
        #expect(pomodoro.state == .breakOver)
    }

    @Test func pausingKeepsTheTimeLeft() {
        var pomodoro = Pomodoro()
        pomodoro.startFocus(at: start, settings: settings)
        pomodoro.pause(at: start + 10 * 60)
        #expect(pomodoro.advance(to: start + 7_200, settings: settings).isEmpty)
        #expect(pomodoro.remaining(at: start + 7_200) == 900)

        pomodoro.resume(at: start + 7_200)
        #expect(pomodoro.state == .running(.focus, until: start + 7_200 + 15 * 60))
    }

    @Test func doneEarlyStartsTheBreakRightAway() {
        var pomodoro = Pomodoro()
        pomodoro.startFocus(at: start, settings: settings)
        let events = pomodoro.skipToBreak(at: start + 600, settings: settings)
        #expect(events == [.breakStarted(.shortBreak, at: start + 600)])
        #expect(pomodoro.state == .running(.shortBreak, until: start + 600 + 5 * 60))
        #expect(pomodoro.skipToBreak(at: start + 700, settings: settings).isEmpty, "only focus can be skipped")
    }

    @Test func roundTripsThroughJSON() throws {
        var pomodoro = Pomodoro()
        pomodoro.startFocus(at: start, settings: settings)
        _ = pomodoro.advance(to: start + 25 * 60, settings: settings)
        pomodoro.pause(at: start + 26 * 60)
        let decoded = try JSONDecoder().decode(Pomodoro.self, from: JSONEncoder().encode(pomodoro))
        #expect(decoded == pomodoro)
    }

    @Test func screenLockFunctionResolves() {
        // Only looks the function up; calling it would lock the screen. False means the pmset fallback is in use.
        #expect(ScreenLock.locksDirectly)
    }
}

// MARK: - Checklist

struct FocusTaskStoreTests {
    @Test func concurrentUpdatesDontLoseEdits() throws {
        let store = FocusTaskStore(url: try temporaryDirectory().appending(path: "focus-tasks.json"))
        DispatchQueue.concurrentPerform(iterations: 40) { index in
            try? store.update { $0.append(FocusTask(title: "Item \(index)")) }
        }
        #expect(try store.load().count == 40)
    }
}

struct TodoCommandTests {
    private final class Capture {
        var out: [String] = []
        var err: [String] = []
        var notifications = 0
    }

    private func makeStore(_ titles: [(String, Bool)] = []) throws -> FocusTaskStore {
        let store = FocusTaskStore(url: try temporaryDirectory().appending(path: "focus-tasks.json"))
        try store.update { $0 = titles.map { FocusTask(title: $0.0, isDone: $0.1) } }
        return store
    }

    private func run(_ arguments: [String], _ store: FocusTaskStore) -> (status: Int32, capture: Capture) {
        let capture = Capture()
        var command = TodoCommand(store: store)
        command.standardOutput = { capture.out.append($0) }
        command.standardError = { capture.err.append($0) }
        command.notifyApp = { capture.notifications += 1 }
        return (command.run(arguments), capture)
    }

    @Test func addListAndCheckOff() throws {
        let store = try makeStore()
        #expect(run(["add", "Write the release notes", "Review the pull request"], store).status == 0)

        let done = run(["done", "2"], store)
        #expect(done.status == 0)
        #expect(done.capture.out == ["Checked off: Review the pull request"])
        #expect(done.capture.notifications == 1, "the running app is told to reload")

        let list = run([], store)
        #expect(list.capture.out == ["1. [ ] Write the release notes", "2. [x] Review the pull request"])
        #expect(list.capture.notifications == 0)
    }

    @Test func matchesTextAndPrefersTheItemItWouldChange() throws {
        let store = try makeStore([("Release notes", true), ("Tag the release", false)])
        #expect(run(["done", "RELEASE"], store).capture.out == ["Checked off: Tag the release"])
        #expect(run(["done", "release notes"], store).capture.out == ["Already done: Release notes"])
        #expect(run(["undo", "tag"], store).capture.out == ["Unchecked: Tag the release"])
    }

    @Test func anAmbiguousOrUnknownItemChangesNothing() throws {
        let store = try makeStore([("Email Anna", false), ("Email Bob", false)])
        let ambiguous = run(["done", "1", "email"], store)
        #expect(ambiguous.status == 1)
        #expect(ambiguous.capture.err.first?.contains("fits 2 items") == true)
        #expect(ambiguous.capture.notifications == 0)
        #expect(try store.load().allSatisfy { !$0.isDone }, "item 1 stays open too")

        #expect(run(["done", "7"], store).status == 1)
        #expect(run(["done", "dentist"], store).status == 1)
    }

    @Test func removingSeveralUsesTheNumbersFromBefore() throws {
        let store = try makeStore([("A", false), ("B", false), ("C", false), ("D", false)])
        #expect(run(["remove", "1", "3"], store).status == 0)
        #expect(try store.load().map(\.title) == ["B", "D"])
    }

    @Test func listsJSONForTools() throws {
        let store = try makeStore([("Ship it", true)])
        let output = run(["list", "--json"], store).capture.out.joined()
        let items = try JSONDecoder().decode([TodoCommand.ListedItem].self, from: Data(output.utf8))
        #expect(items.map(\.number) == [1])
        #expect(items.map(\.title) == ["Ship it"])
        #expect(items.map(\.done) == [true])
    }

    @Test func usageErrorsExitWithTwo() throws {
        let store = try makeStore()
        for arguments in [["frobnicate"], ["done"], ["add", "  "], ["list", "--yaml"]] {
            #expect(run(arguments, store).status == 2, "\(arguments)")
        }
    }
}

// MARK: - Claude Code skill

struct SkillCommandTests {
    @Test func installsUpdatesAndUninstalls() throws {
        let source = try temporaryDirectory().appending(path: "SKILL.md")
        try Data("---\nname: seseragi\n---\n".utf8).write(to: source)
        let destination = try temporaryDirectory().appending(path: "skills/seseragi", directoryHint: .isDirectory)
        var output: [String] = []
        var command = SkillCommand(source: source, destination: destination)
        command.standardOutput = { output.append($0) }
        command.standardError = { _ in }

        #expect(command.run(["install"]) == 0)
        #expect(output.first?.hasPrefix("Installed") == true)
        #expect(try Data(contentsOf: destination.appending(path: "SKILL.md")) == Data(contentsOf: source))
        #expect(command.run(["install"]) == 0)
        #expect(output.contains { $0.hasPrefix("Updated") })

        #expect(command.run(["uninstall"]) == 0)
        #expect(!FileManager.default.fileExists(atPath: destination.path(percentEncoded: false)))
    }

    @Test func failsClearlyWithoutTheBundledSkill() throws {
        var errors: [String] = []
        var command = SkillCommand(source: nil, destination: try temporaryDirectory())
        command.standardError = { errors.append($0) }
        #expect(command.run(["install"]) == 1)
        #expect(errors.first?.contains("SKILL.md") == true)
        #expect(command.run(["frobnicate"]) == 2)
    }

    @Test func followsClaudeConfigDir() {
        let custom = SkillCommand.defaultDestination(environment: ["CLAUDE_CONFIG_DIR": "/tmp/claude-config"])
        #expect(custom.path(percentEncoded: false) == "/tmp/claude-config/skills/seseragi/")
        let standard = SkillCommand.defaultDestination(environment: [:])
        #expect(standard.path(percentEncoded: false).hasSuffix("/.claude/skills/seseragi/"))
    }

    @Test func theRepositorySkillIsValid() throws {
        let url = try #require(SkillCommand.bundledSkill())
        let text = try String(contentsOf: url, encoding: .utf8)
        let frontMatter = try #require(text.split(separator: "---", maxSplits: 2).first)
        let fields = Dictionary(uniqueKeysWithValues: frontMatter.split(separator: "\n").compactMap { line -> (String, String)? in
            guard let colon = line.firstIndex(of: ":") else { return nil }
            return (String(line[..<colon]), line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces))
        })
        #expect(text.hasPrefix("---\n"))
        #expect(fields["name"] == "seseragi")
        let description = try #require(fields["description"])
        #expect(!description.isEmpty && description.count <= 1_024)
        #expect(fields["allowed-tools"] == "Bash(seseragi todo:*)")
    }
}

// MARK: - Reordering

struct ChecklistOrderTests {
    private func list(_ titles: String...) -> [FocusTask] { titles.map { FocusTask(title: $0) } }

    @Test func movesToAnIndex() {
        var tasks = list("A", "B", "C", "D")
        tasks.moveTask(id: tasks[0].id, to: 2) // A dragged down two rows
        #expect(tasks.map(\.title) == ["B", "C", "A", "D"])
        tasks.moveTask(id: tasks[3].id, to: 1) // D dragged up two rows
        #expect(tasks.map(\.title) == ["B", "D", "C", "A"])
    }

    @Test func movesToTopAndBottom() {
        var tasks = list("A", "B", "C")
        tasks.moveTask(id: tasks[2].id, to: 0)
        #expect(tasks.map(\.title) == ["C", "A", "B"])
        tasks.moveTask(id: tasks[0].id, to: .max)
        #expect(tasks.map(\.title) == ["A", "B", "C"])
    }

    @Test func unknownItemsChangeNothing() {
        var tasks = list("A", "B")
        tasks.moveTask(id: UUID(), to: 0)
        #expect(tasks.map(\.title) == ["A", "B"])
    }
}

struct LegacyFolderTests {
    @Test func movesTheOldFolderIntoPlace() throws {
        let base = try temporaryDirectory()
        let legacy = base.appending(path: "SoundFocus", directoryHint: .isDirectory)
        let root = base.appending(path: "Seseragi", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: legacy, withIntermediateDirectories: true)
        try Data("[]".utf8).write(to: legacy.appending(path: "library.json"))

        SoundStore.adoptLegacyFolder(legacy, as: root)
        #expect(SoundStore(root: root).hasLibrary)
        #expect(!FileManager.default.fileExists(atPath: legacy.path(percentEncoded: false)))
    }

    @Test func neverReplacesAnExistingFolder() throws {
        let base = try temporaryDirectory()
        let legacy = base.appending(path: "SoundFocus", directoryHint: .isDirectory)
        let root = base.appending(path: "Seseragi", directoryHint: .isDirectory)
        for folder in [legacy, root] {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        }
        try Data("old".utf8).write(to: legacy.appending(path: "library.json"))

        SoundStore.adoptLegacyFolder(legacy, as: root)
        #expect(!SoundStore(root: root).hasLibrary)
        #expect(SoundStore(root: legacy).hasLibrary)
    }
}

struct LoopTimelineTests {
    @Test func followsTheClockAndWrapsAround() {
        let timeline = LoopTimeline(length: 10, startingAt: 4, now: 100)
        #expect(timeline.position(at: 100) == 4)
        #expect(timeline.position(at: 103) == 7)
        #expect(timeline.position(at: 108) == 2)
    }

    @Test func standsStillWhilePaused() {
        var timeline = LoopTimeline(length: 10, now: 0)
        timeline.pause(at: 3)
        #expect(!timeline.isRunning)
        #expect(timeline.position(at: 50) == 3)

        timeline.resume(at: 50)
        #expect(timeline.position(at: 52) == 5)
        timeline.resume(at: 60) // Already running: no jump.
        #expect(timeline.position(at: 61) == 4)
    }

    @Test func startingPointsFoldIntoTheLoop() {
        #expect(LoopTimeline(length: 10, startingAt: 25, now: 0).position(at: 0) == 5)
        #expect(LoopTimeline(length: 10, startingAt: -1, now: 0).position(at: 0) == 9)
        #expect(LoopTimeline(length: 0, startingAt: 5, now: 0).position(at: 3) == 0)
        #expect(LoopTimeline.wrap(.nan, into: 10) == 0)
    }

    @MainActor
    @Test func restOfALoopStartsAtTheRequestedFrame() throws {
        let format = try #require(AVAudioFormat(standardFormatWithSampleRate: 8_000, channels: 2))
        let buffer = try #require(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 10))
        buffer.frameLength = 10
        for channel in 0..<2 {
            for i in 0..<10 { buffer.floatChannelData![channel][i] = Float(channel * 100 + i) }
        }

        let rest = try #require(LoopPlayer.frames(of: buffer, from: 7))
        #expect(rest.frameLength == 3)
        #expect((0..<3).map { rest.floatChannelData![0][$0] } == [7, 8, 9])
        #expect((0..<3).map { rest.floatChannelData![1][$0] } == [107, 108, 109])
        #expect(LoopPlayer.frames(of: buffer, from: 10) == nil)
    }
}

struct RowReorderTests {
    @Test func landsWhereThePointerIsRoundedToARow() {
        var drag = RowReorder(from: 0, count: 4, pitch: 30)
        drag.translation = 14
        #expect(drag.target == 0, "less than half a row: stays")
        drag.translation = 16
        #expect(drag.target == 1)
        drag.translation = 500
        #expect(drag.target == 3, "clamped to the last row")
        drag.translation = -40
        #expect(drag.target == 0, "clamped to the first row")
    }

    @Test func rowsItPassesSlideOutOfTheWay() {
        var down = RowReorder(from: 1, count: 5, pitch: 30, translation: 62) // Lands on 3.
        #expect((0..<5).map { down.offset(ofRowAt: $0) } == [0, 62, -30, -30, 0])
        down.translation = -31 // Lands on 0.
        #expect((0..<5).map { down.offset(ofRowAt: $0) } == [30, -31, 0, 0, 0])
    }
}
