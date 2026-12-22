import Foundation

/// `seseragi mcp`: the Sound Studio as an MCP server, so an assistant can read a mix, measure what
/// you'd actually hear, change it and save the result. Speaks JSON-RPC over stdin and stdout, one
/// message per line. It only ever adds sounds; changing or deleting one stays in the app.
public struct MCPCommand {
    public static let usage = """
        Usage: seseragi mcp

        Runs the Sound Studio's MCP server on stdin and stdout, for assistants such as Claude Code:

          claude mcp add --scope user seseragi -- seseragi mcp

        Tools: list_sounds, get_mix, list_layers, measure_mix and save_mix.
        """

    /// Newest first. A client asking for anything else is offered the newest.
    static let protocolVersions = ["2025-11-25", "2025-06-18", "2025-03-26", "2024-11-05"]

    struct Failure: Error {
        let message: String
        init(_ message: String) { self.message = message }
    }

    let store: SoundStore
    /// Tests use something shorter.
    var loopDuration = SoundscapeRenderer.loopDuration
    /// Tests replace this too.
    var hasRecordings: () -> Bool = { SampleLibrary.shared != nil }
    /// Tells a running Seseragi to reload the library.
    var notifyApp: () -> Void = {
        DistributedNotificationCenter.default().postNotificationName(
            SoundStore.didChangeNotification, object: nil, userInfo: nil, deliverImmediately: true
        )
    }

    init(store: SoundStore) {
        self.store = store
    }

    /// `Seseragi mcp`. Serves until stdin closes, and returns the exit status.
    public static func main(_ arguments: [String]) -> Int32 {
        guard arguments.isEmpty else {
            let isHelp = ["help", "--help", "-h"].contains(arguments[0])
            (isHelp ? FileHandle.standardOutput : .standardError).write(Data((usage + "\n").utf8))
            return isHelp ? 0 : 2
        }
        do {
            let server = MCPCommand(store: try SoundStore.standard())
            while let line = readLine() {
                if let reply = server.reply(to: line) {
                    try FileHandle.standardOutput.write(contentsOf: Data((reply + "\n").utf8))
                }
            }
            return 0
        } catch {
            FileHandle.standardError.write(Data("Seseragi's MCP server stopped: \(error.localizedDescription)\n".utf8))
            return 1
        }
    }

    // MARK: Protocol

    /// The answer to one message, or nil when it doesn't get one (notifications, blank lines).
    func reply(to line: String) -> String? {
        guard !line.allSatisfy(\.isWhitespace) else { return nil }
        guard let message = try? JSONDecoder().decode(JSONValue.self, from: Data(line.utf8)) else {
            return Self.error(-32700, "That isn't valid JSON.", id: .null)
        }
        guard case .object(let fields) = message else {
            return Self.error(-32600, "Expected a single JSON-RPC request.", id: .null)
        }
        guard let method = fields["method"]?.string else {
            // A stray response needs no answer; anything else is malformed.
            if fields["result"] != nil || fields["error"] != nil { return nil }
            return Self.error(-32600, "The request has no method.", id: fields["id"] ?? .null)
        }
        guard let id = fields["id"] else { return nil }
        let parameters = fields["params"] ?? [:]

        switch method {
        case "initialize":
            let wanted = parameters["protocolVersion"]?.string ?? ""
            return Self.result([
                "protocolVersion": .string(Self.protocolVersions.contains(wanted) ? wanted : Self.protocolVersions[0]),
                "capabilities": ["tools": [:]],
                "serverInfo": ["name": "seseragi", "title": "Seseragi Sound Studio", "version": .string(Self.version)],
                "instructions": .string(Self.instructions),
            ], id: id)
        case "ping":
            return Self.result([:], id: id)
        case "tools/list":
            return Self.result(["tools": Self.tools], id: id)
        case "tools/call":
            let name = parameters["name"]?.string ?? ""
            let arguments: [String: JSONValue]
            switch parameters["arguments"] {
            case .object(let object)?: arguments = object
            case nil, .null?: arguments = [:]
            default: return Self.error(-32602, "arguments must be an object.", id: id)
            }
            do {
                guard let output = try call(name, arguments) else {
                    return Self.error(-32602, "There's no tool named “\(name)”.", id: id)
                }
                return Self.result(["content": [["type": "text", "text": .string(output.text(pretty: true))]]], id: id)
            } catch {
                let message = (error as? Failure)?.message ?? error.localizedDescription
                return Self.result(["content": [["type": "text", "text": .string(message)]], "isError": true], id: id)
            }
        default:
            return Self.error(-32601, "Unknown method “\(method)”.", id: id)
        }
    }

    private static func result(_ result: JSONValue, id: JSONValue) -> String {
        JSONValue.object(["jsonrpc": "2.0", "id": id, "result": result]).text()
    }

    private static func error(_ code: Int, _ message: String, id: JSONValue) -> String {
        JSONValue.object(["jsonrpc": "2.0", "id": id, "error": ["code": .number(Double(code)), "message": .string(message)]]).text()
    }

    private static var version: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "development"
    }

    // MARK: Tools

    private func call(_ name: String, _ arguments: [String: JSONValue]) throws -> JSONValue? {
        switch name {
        case "list_sounds":
            try Self.allow([], in: arguments)
            return .array(try store.load().map { sound in
                ["id": .string(sound.id.uuidString), "title": .string(sound.title),
                 "seconds": .number(sound.duration.rounded()), "hasMix": .bool(sound.recipe != nil)]
            })
        case "get_mix":
            try Self.allow(["sound"], in: arguments)
            guard let selector = arguments["sound"]?.string else { throw Failure("get_mix needs a sound: its id or title.") }
            let sound = try find(selector)
            return ["id": .string(sound.id.uuidString), "title": .string(sound.title), "mix": Self.describe(try Self.recipe(of: sound))]
        case "list_layers":
            try Self.allow([], in: arguments)
            return [
                "layers": .array(SoundscapeLayer.allCases.map { layer in
                    ["name": .string(layer.rawValue), "title": .string(layer.title), "group": .string(layer.group.rawValue),
                     "density": .string(layer.densityLabel), "tone": .string(layer.toneLabel)]
                }),
                "presets": .array(SoundscapePreset.all.map { .string($0.name) }),
                "keys": .array(Soundscape.keyNames.map { .string($0) }),
            ]
        case "measure_mix":
            try Self.allow(Self.mixArguments, in: arguments)
            let scape = try mix(arguments)
            try requireRecordings()
            let readings = MixMeter.measure(scape, frames: SoundscapeRenderer.loopPeriod(duration: loopDuration))
            return [
                "mix": Self.describe(scape),
                "loopSeconds": .number(loopDuration),
                "layers": .array(readings.map { reading in
                    ["name": .string(reading.layer.rawValue), "level": .number((reading.level * 10).rounded() / 10),
                     "percentOnTop": .number((reading.onTop * 100).rounded()), "clearMoments": .number(Double(reading.clearMoments))]
                }),
            ]
        case "save_mix":
            try Self.allow(Self.mixArguments + ["title"], in: arguments)
            let scape = try mix(arguments)
            try requireRecordings()
            let title = try Self.string("title", in: arguments)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let sound = try save(scape, title: title.isEmpty ? scape.suggestedTitle : title)
            return ["id": .string(sound.id.uuidString), "title": .string(sound.title),
                    "seconds": .number(sound.duration), "mix": Self.describe(scape)]
        default:
            return nil
        }
    }

    /// The app downloads the recordings when the studio first opens. Synthesizing instead, without a
    /// word, would measure and save something quite different from what was asked for.
    private func requireRecordings() throws {
        if hasRecordings() { return }
        SampleLibrary.reload() // They may have arrived since this server started.
        guard hasRecordings() else {
            throw Failure("The Sound Studio's recordings aren't here yet. Open Seseragi, choose + › Create a Sound…, and try again once they've downloaded.")
        }
    }

    private func save(_ scape: Soundscape, title: String) throws -> Sound {
        // The app adds its built-in noises when there's no library yet; making one here would skip that.
        guard store.hasLibrary else { throw Failure("There's no Seseragi library yet. Open Seseragi once, then try again.") }
        let id = UUID()
        let fileName = "\(id.uuidString).wav"
        // Rendered elsewhere: an app that's just starting clears files the library doesn't mention.
        let draft = FileManager.default.temporaryDirectory.appending(path: fileName)
        defer { try? FileManager.default.removeItem(at: draft) }
        try SoundscapeRenderer.writeLoop(scape, duration: loopDuration, to: draft)

        let sound = Sound(id: id, title: title, fileName: fileName, origin: .generated, duration: loopDuration, recipe: scape)
        try store.prepare()
        try store.update { sounds in
            try FileManager.default.moveItem(at: draft, to: store.fileURL(for: sound))
            sounds.insert(sound, at: 0)
        }
        notifyApp()
        return sound
    }

    // MARK: Arguments

    private static let mixArguments = ["sound", "preset", "layers", "key", "seed"]

    /// A saved sound's mix, a preset or an empty mix, with the requested changes on top.
    private func mix(_ arguments: [String: JSONValue]) throws -> Soundscape {
        let selector = try Self.string("sound", in: arguments)
        let presetName = try Self.string("preset", in: arguments)
        guard selector == nil || presetName == nil else { throw Failure("Start from a sound or a preset, not both.") }

        var scape = Soundscape()
        if let selector {
            scape = try Self.recipe(of: try find(selector))
        } else if let presetName {
            guard let preset = SoundscapePreset.all.first(where: { $0.name.caseInsensitiveCompare(presetName) == .orderedSame }) else {
                throw Failure("There's no preset “\(presetName)”. Presets: \(SoundscapePreset.all.map(\.name).joined(separator: ", ")).")
            }
            scape = preset.soundscape
            scape.seed = .random(in: .min ... .max)
        }

        if let changes = arguments["layers"] {
            guard case .object(let layers) = changes else { throw Failure("layers must be an object, such as {\"rain\": {\"volume\": 60}}.") }
            for (name, change) in layers {
                guard let layer = SoundscapeLayer(rawValue: name) else {
                    throw Failure("There's no layer “\(name)”. Layers: \(SoundscapeLayer.allCases.map(\.rawValue).joined(separator: ", ")).")
                }
                guard case .object(let settings) = change else { throw Failure("\(name) must be an object, such as {\"volume\": 60}.") }
                try Self.allow(["on", "volume", "density", "tone"], in: settings)
                switch settings["on"] {
                case nil: scape[layer].isOn = true
                case .bool(let isOn)?: scape[layer].isOn = isOn
                default: throw Failure("\(name).on must be true or false.")
                }
                scape[layer].volume = try Self.percentage("volume", of: name, in: settings) ?? scape[layer].volume
                scape[layer].density = try Self.percentage("density", of: name, in: settings) ?? scape[layer].density
                scape[layer].tone = try Self.percentage("tone", of: name, in: settings) ?? scape[layer].tone
            }
        }
        if let key = try Self.string("key", in: arguments) {
            guard let index = Soundscape.keyNames.firstIndex(of: key) else {
                throw Failure("There's no key “\(key)”. Keys: \(Soundscape.keyNames.joined(separator: ", ")).")
            }
            scape.key = index
        }
        if let value = arguments["seed"] {
            guard case .number(let number) = value, let seed = UInt32(exactly: number) else {
                throw Failure("seed must be a whole number from 0 to \(UInt32.max).")
            }
            scape.seed = seed
        }
        guard !scape.activeLayers.isEmpty else { throw Failure("This mix is silent: switch on at least one layer with a volume above 0.") }
        return scape
    }

    private static func allow(_ names: [String], in arguments: [String: JSONValue]) throws {
        let unknown = arguments.keys.filter { !names.contains($0) }.sorted()
        guard unknown.isEmpty else {
            throw Failure("Unknown: \(unknown.joined(separator: ", ")). Allowed: \(names.isEmpty ? "nothing" : names.joined(separator: ", ")).")
        }
    }

    private static func string(_ name: String, in arguments: [String: JSONValue]) throws -> String? {
        guard let value = arguments[name] else { return nil }
        guard let string = value.string else { throw Failure("\(name) must be text.") }
        return string
    }

    private static func percentage(_ name: String, of layer: String, in settings: [String: JSONValue]) throws -> Double? {
        guard let value = settings[name] else { return nil }
        guard case .number(let percent) = value, (0...100).contains(percent) else {
            throw Failure("\(layer).\(name) must be a percentage from 0 to 100.")
        }
        return percent / 100
    }

    /// By id, full title, or a part of the title that fits only one sound.
    private func find(_ selector: String) throws -> Sound {
        let sounds = try store.load()
        if let id = UUID(uuidString: selector), let sound = sounds.first(where: { $0.id == id }) { return sound }
        let options: String.CompareOptions = [.caseInsensitive, .diacriticInsensitive]
        let exact = sounds.filter { $0.title.compare(selector, options: options) == .orderedSame }
        let matches = exact.isEmpty ? sounds.filter { $0.title.range(of: selector, options: options) != nil } : exact
        switch matches.count {
        case 0: throw Failure("No sound matches “\(selector)”. See list_sounds.")
        case 1: return matches[0]
        default:
            let list = matches.map { "\($0.id.uuidString)  \($0.title)" }.joined(separator: "\n")
            throw Failure("“\(selector)” fits \(matches.count) sounds. Use the id:\n\(list)")
        }
    }

    private static func recipe(of sound: Sound) throws -> Soundscape {
        guard let recipe = sound.recipe else { throw Failure("“\(sound.title)” wasn't made in the Sound Studio, so it has no mix.") }
        return recipe
    }

    /// A mix as the Studio shows it: percentages, and only the layers that are on.
    private static func describe(_ scape: Soundscape) -> JSONValue {
        func percent(_ value: Double) -> JSONValue { .number((value * 100).rounded()) }
        let layers = SoundscapeLayer.allCases.filter { scape[$0].isOn }.map { layer in
            let settings = scape[layer]
            return (layer.rawValue, JSONValue.object([
                "volume": percent(settings.volume), "density": percent(settings.density), "tone": percent(settings.tone),
            ]))
        }
        let key = ((scape.key % 12) + 12) % 12
        return ["layers": .object(Dictionary(uniqueKeysWithValues: layers)),
                "key": .string(Soundscape.keyNames[key]), "seed": .number(Double(scape.seed))]
    }

    // MARK: Descriptions

    private static let instructions = """
        Seseragi loops background sounds; its Sound Studio mixes them from layers. Every layer has three sliders, \
        0 to 100: volume, density (how much is going on) and tone (its character). The app labels density and tone \
        differently per layer (thunder: Storms and Closeness; koto: Notes and Mood, darker and more traditional below 48); use those labels with the user, see list_layers.
        To change a sound, try changes with measure_mix first, then save_mix once. save_mix always adds a new sound \
        and never touches the original. Keep the seed measure_mix returns, so the saved sound is the one you measured.
        """

    private static let tools: JSONValue = {
        let slider: JSONValue = ["type": "number", "minimum": 0, "maximum": 100]
        let layer: JSONValue = [
            "type": "object", "additionalProperties": false,
            "properties": ["on": ["type": "boolean", "description": "Defaults to true."], "volume": slider, "density": slider, "tone": slider],
        ]
        let mix: [String: JSONValue] = [
            "sound": ["type": "string", "description": "Start from this saved sound's mix: its id or title."],
            "preset": ["type": "string", "description": "Or start from a preset. Without either, start empty."],
            "layers": [
                "type": "object", "additionalProperties": false,
                "description": "Changes by layer name. Sliders and layers you leave out stay as they were.",
                "properties": .object(Dictionary(uniqueKeysWithValues: SoundscapeLayer.allCases.map { ($0.rawValue, layer) })),
            ],
            "key": ["type": "string", "enum": .array(Soundscape.keyNames.map { .string($0) }), "description": "For bells, bowl, chimes and guitar."],
            "seed": ["type": "integer", "minimum": 0, "maximum": .number(Double(UInt32.max)),
                     "description": "Fixes where every strike and chirp lands. A saved sound keeps its own unless you change it."],
        ]
        func tool(_ name: String, _ description: String, _ properties: [String: JSONValue], required: [JSONValue] = [], readOnly: Bool = true) -> JSONValue {
            ["name": .string(name), "description": .string(description),
             "inputSchema": ["type": "object", "properties": .object(properties), "required": .array(required), "additionalProperties": false],
             "annotations": ["readOnlyHint": .bool(readOnly), "destructiveHint": false, "openWorldHint": false]]
        }
        return [
            tool("list_sounds", "The sounds in the Seseragi library. Those with hasMix were made in the Sound Studio and can be changed.", [:]),
            tool("get_mix", "The layers and slider positions (percent) of a Sound Studio sound.",
                 ["sound": ["type": "string", "description": "Its id or title."]], required: ["sound"]),
            tool("list_layers", "Every layer with what its density and tone sliders are called in the app, plus the presets and keys.", [:]),
            tool("measure_mix", """
                Renders a mix without saving it and reports how well each layer is heard: level (dB, bass discounted because ears \
                do; compare layers, ignore the absolute number), percentOnTop (share of the loop where it's louder than all other \
                layers together) and clearMoments (how often it rises 6 dB above them, such as thunderclaps you'd notice). \
                An estimate: it can't tell whether the mix is pleasant.
                """, mix),
            tool("save_mix", "Renders a mix as a new 90-second loop in the library (about 16 MB). A running Seseragi shows it right away.",
                 mix.merging(["title": ["type": "string", "description": "Defaults to the loudest layers' names."]]) { $1 }, readOnly: false),
        ]
    }()
}
