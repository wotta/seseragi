import Foundation

/// One thing you can switch on in the Sound Studio: built from the recordings in `assets/sounds`,
/// or synthesized when those aren't there.
public enum SoundscapeLayer: String, CaseIterable, Codable, Sendable, Identifiable {
    case rain, thunder, wind, ocean, stream, fire, leaves, birds, crickets
    case windChimes, bells, singingBowl, guitar, drums
    case city
    // New layers go at the end: a layer's place decides its randomness (see `seedSalt`), so
    // moving one would rearrange every sound people have saved.
    case crossing, railCrossing, station, cicadas, uguisu, furin, shishiOdoshi, shrine
    case koto, shamisen, shakuhachi, taiko, matsuri
    case footsteps, tokyoStreets, oldKyoto
    case newYork

    public enum Group: String, CaseIterable, Sendable, Identifiable {
        case nature = "Nature"
        case instruments = "Instruments"
        case places = "Places"
        case japan = "Japan"

        public var id: String { rawValue }
        public var layers: [SoundscapeLayer] { SoundscapeLayer.allCases.filter { $0.group == self } }
    }

    public var id: String { rawValue }

    public var group: Group {
        switch self {
        case .rain, .thunder, .wind, .ocean, .stream, .fire, .leaves, .birds, .crickets: .nature
        case .windChimes, .bells, .singingBowl, .guitar, .drums: .instruments
        case .city, .footsteps, .newYork: .places
        case .crossing, .railCrossing, .station, .cicadas, .uguisu, .furin, .shishiOdoshi, .shrine, .koto, .shamisen, .shakuhachi, .taiko, .matsuri, .tokyoStreets, .oldKyoto: .japan
        }
    }

    public var title: String {
        switch self {
        case .rain: "Rain"
        case .thunder: "Thunder"
        case .wind: "Wind"
        case .ocean: "Ocean Waves"
        case .stream: "Stream"
        case .fire: "Campfire"
        case .leaves: "Falling Leaves"
        case .birds: "Birds"
        case .crickets: "Crickets"
        case .windChimes: "Wind Chimes"
        case .bells: "Temple Bells"
        case .singingBowl: "Singing Bowl"
        case .guitar: "Guitar"
        case .drums: "Hand Drums"
        case .city: "City"
        case .crossing: "Crossing Signal"
        case .railCrossing: "Rail Crossing"
        case .station: "Train Station"
        case .cicadas: "Cicadas"
        case .uguisu: "Bush Warbler"
        case .furin: "Fūrin"
        case .shishiOdoshi: "Shishi-odoshi"
        case .shrine: "Shrine"
        case .koto: "Koto"
        case .shamisen: "Shamisen"
        case .shakuhachi: "Shakuhachi"
        case .taiko: "Taiko"
        case .matsuri: "Matsuri"
        case .footsteps: "Footsteps"
        case .tokyoStreets: "Tokyo Streets"
        case .oldKyoto: "Old Kyoto"
        case .newYork: "New York"
        }
    }

    public var symbolName: String {
        switch self {
        case .rain: "cloud.rain"
        case .thunder: "cloud.bolt"
        case .wind: "wind"
        case .ocean: "water.waves"
        case .stream: "drop"
        case .fire: "flame"
        case .leaves: "leaf"
        case .birds: "bird"
        case .crickets: "moon.stars"
        case .windChimes: "sparkles"
        case .bells: "bell"
        case .singingBowl: "smallcircle.filled.circle"
        case .guitar: "guitars"
        case .drums: "metronome"
        case .city: "building.2"
        case .crossing: "figure.walk"
        case .railCrossing: "light.beacon.max"
        case .station: "tram"
        case .cicadas: "sun.max"
        case .uguisu: "bird.fill"
        case .furin: "bell.and.waves.left.and.right"
        case .shishiOdoshi: "drop.triangle"
        case .shrine: "building.columns"
        case .koto: "music.quarternote.3"
        case .shamisen: "guitars.fill"
        case .shakuhachi: "music.note"
        case .taiko: "circle.circle"
        case .matsuri: "party.popper"
        case .footsteps: "shoeprints.fill"
        case .tokyoStreets: "building.2.fill"
        case .oldKyoto: "house.lodge"
        case .newYork: "car.2.fill"
        }
    }

    /// What the second slider changes.
    public var densityLabel: String {
        switch self {
        case .rain: "Intensity"
        case .thunder: "Storms"
        case .wind: "Gusts"
        case .ocean: "Waves"
        case .stream: "Flow"
        case .fire: "Crackle"
        case .leaves: "Amount"
        case .birds: "Activity"
        case .crickets: "Crickets"
        case .windChimes: "Breeze"
        case .bells, .singingBowl: "Strikes"
        case .guitar: "Notes"
        case .drums: "Tempo"
        case .city: "Traffic"
        case .crossing: "Signals"
        case .railCrossing: "Trains"
        case .station: "Bustle"
        case .cicadas: "Cicadas"
        case .uguisu: "Songs"
        case .furin: "Breeze"
        case .shishiOdoshi: "Flow"
        case .shrine: "Visitors"
        case .koto, .shamisen, .shakuhachi: "Notes"
        case .taiko: "Tempo"
        case .matsuri: "Crowd"
        case .footsteps: "People"
        case .tokyoStreets: "Bustle"
        case .oldKyoto: "Visitors"
        case .newYork: "Traffic"
        }
    }

    /// What the third slider changes.
    public var toneLabel: String {
        switch self {
        case .thunder, .city, .crossing, .railCrossing, .station, .cicadas, .uguisu, .shrine, .matsuri, .tokyoStreets, .oldKyoto, .newYork: "Closeness"
        // Pavement on the left, gravel on the right.
        case .footsteps: "Gravel"
        case .furin, .shishiOdoshi, .taiko: "Pitch"
        // Left of the middle a darker, very Japanese scale; from the middle on, a brighter one.
        case .koto, .shamisen, .shakuhachi: "Mood"
        case .wind, .stream, .birds, .crickets, .windChimes, .bells, .singingBowl, .drums: "Pitch"
        case .rain, .ocean, .fire, .leaves, .guitar: "Brightness"
        }
    }

    /// Plays notes, so the key matters.
    public var isTonal: Bool {
        switch self {
        case .windChimes, .bells, .singingBowl, .guitar, .furin, .koto, .shamisen, .shakuhachi: true
        default: false
        }
    }

    /// Keeps each layer's randomness its own: changing one layer never reshuffles another.
    var seedSalt: UInt64 {
        UInt64(Self.allCases.firstIndex(of: self)! + 1) &* 0x9E37_79B9_7F4A_7C15
    }
}

public struct LayerSettings: Codable, Hashable, Sendable {
    public var isOn: Bool
    public var volume: Double
    public var density: Double
    public var tone: Double

    public init(isOn: Bool = false, volume: Double = 0.7, density: Double = 0.5, tone: Double = 0.5) {
        self.isOn = isOn
        self.volume = volume
        self.density = density
        self.tone = tone
    }
}

/// The recipe for a generated sound: which layers, how they're set, the key, and the seed that
/// fixes where every drop, chime and bird lands.
public struct Soundscape: Codable, Hashable, Sendable {
    public var layers: [SoundscapeLayer: LayerSettings]
    /// Semitones above C for the instruments, which play a major pentatonic scale.
    public var key: Int
    public var seed: UInt32

    public init(layers: [SoundscapeLayer: LayerSettings] = [:], key: Int = 0, seed: UInt32 = .random(in: .min ... .max)) {
        self.layers = layers
        self.key = key
        self.seed = seed
    }

    public subscript(layer: SoundscapeLayer) -> LayerSettings {
        get { layers[layer] ?? LayerSettings() }
        set { layers[layer] = newValue }
    }

    /// Switched on and audible, in a fixed order.
    public var activeLayers: [SoundscapeLayer] {
        SoundscapeLayer.allCases.filter { self[$0].isOn && self[$0].volume > 0 }
    }

    public static let keyNames = ["C", "C♯", "D", "E♭", "E", "F", "F♯", "G", "A♭", "A", "B♭", "B"]

    /// "Rain, Wind & Wind Chimes", loudest first.
    public var suggestedTitle: String {
        let names = activeLayers
            .sorted { self[$0].volume > self[$1].volume }
            .prefix(3)
            .map(\.title)
        switch names.count {
        case 0: return "New Sound"
        case 1: return names[0]
        default: return names.dropLast().joined(separator: ", ") + " & " + names.last!
        }
    }

    // Decoded by hand so a layer from a newer version is skipped instead of failing the whole
    // library.json this recipe sits in.
    private enum CodingKeys: String, CodingKey {
        case layers, key, seed
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let raw = (try? container.decode([String: LayerSettings].self, forKey: .layers)) ?? [:]
        layers = Dictionary(uniqueKeysWithValues: raw.compactMap { name, settings in
            SoundscapeLayer(rawValue: name).map { ($0, settings) }
        })
        key = (try? container.decode(Int.self, forKey: .key)) ?? 0
        seed = (try? container.decode(UInt32.self, forKey: .seed)) ?? 0
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        let raw = Dictionary(uniqueKeysWithValues: layers.map { ($0.key.rawValue, $0.value) })
        try container.encode(raw, forKey: .layers)
        try container.encode(key, forKey: .key)
        try container.encode(seed, forKey: .seed)
    }
}

// MARK: - Presets

public struct SoundscapePreset: Identifiable, Sendable {
    public let name: String
    public let soundscape: Soundscape
    public var id: String { name }

    init(_ name: String, key: Int = 0, _ layers: [(SoundscapeLayer, volume: Double, density: Double, tone: Double)]) {
        self.name = name
        var layerSettings: [SoundscapeLayer: LayerSettings] = [:]
        for (layer, volume, density, tone) in layers {
            layerSettings[layer] = LayerSettings(isOn: true, volume: volume, density: density, tone: tone)
        }
        soundscape = Soundscape(layers: layerSettings, key: key, seed: 1)
    }

    public static let all: [SoundscapePreset] = [
        SoundscapePreset("Forest Rain", [
            (.rain, 0.8, 0.5, 0.45), (.leaves, 0.45, 0.3, 0.5), (.birds, 0.35, 0.2, 0.5), (.thunder, 0.55, 0.1, 0.25),
        ]),
        SoundscapePreset("Thunderstorm", [
            (.rain, 0.85, 0.85, 0.55), (.thunder, 0.9, 0.55, 0.65), (.wind, 0.55, 0.6, 0.4),
        ]),
        SoundscapePreset("Temple Garden", key: 2, [
            (.singingBowl, 0.6, 0.3, 0.4), (.bells, 0.4, 0.15, 0.3), (.stream, 0.55, 0.4, 0.5), (.birds, 0.3, 0.2, 0.6),
        ]),
        SoundscapePreset("Porch at Dusk", key: 7, [
            (.windChimes, 0.55, 0.35, 0.6), (.wind, 0.4, 0.3, 0.5), (.crickets, 0.5, 0.5, 0.5), (.leaves, 0.3, 0.2, 0.5),
        ]),
        SoundscapePreset("Campfire", key: 4, [
            (.fire, 0.8, 0.5, 0.5), (.crickets, 0.4, 0.35, 0.45), (.guitar, 0.5, 0.3, 0.45), (.wind, 0.25, 0.2, 0.3),
        ]),
        SoundscapePreset("Seaside", [
            (.ocean, 0.85, 0.4, 0.5), (.wind, 0.4, 0.45, 0.6), (.windChimes, 0.25, 0.15, 0.4),
        ]),
        SoundscapePreset("City Rain", [
            (.city, 0.65, 0.5, 0.4), (.rain, 0.7, 0.6, 0.6), (.thunder, 0.35, 0.1, 0.2),
        ]),
        SoundscapePreset("Lazy Afternoon", key: 9, [
            (.drums, 0.5, 0.3, 0.4), (.guitar, 0.55, 0.4, 0.55), (.birds, 0.3, 0.3, 0.5), (.wind, 0.25, 0.3, 0.4),
        ]),
        SoundscapePreset("Kyoto Garden", key: 2, [
            (.shishiOdoshi, 0.6, 0.35, 0.5), (.koto, 0.5, 0.25, 0.3), (.uguisu, 0.45, 0.3, 0.4), (.shakuhachi, 0.35, 0.15, 0.3),
        ]),
        SoundscapePreset("Tokyo Summer", [
            (.cicadas, 0.5, 0.45, 0.45), (.crossing, 0.45, 0.4, 0.4), (.railCrossing, 0.4, 0.2, 0.25), (.furin, 0.35, 0.35, 0.5), (.city, 0.4, 0.3, 0.4),
        ]),
        SoundscapePreset("Station Platform", [
            (.station, 0.75, 0.55, 0.6), (.railCrossing, 0.35, 0.2, 0.15),
        ]),
        SoundscapePreset("Shrine at Dawn", key: 2, [
            (.shrine, 0.7, 0.3, 0.5), (.uguisu, 0.4, 0.25, 0.4), (.bells, 0.3, 0.1, 0.25), (.shakuhachi, 0.4, 0.25, 0.3),
        ]),
        SoundscapePreset("Evening Walk in Kyoto", [
            (.oldKyoto, 0.75, 0.25, 0.6), (.footsteps, 0.8, 0.3, 0.8), (.furin, 0.5, 0.25, 0.4),
        ]),
        SoundscapePreset("Tokyo After Dark", [
            (.tokyoStreets, 0.75, 0.3, 0.6), (.footsteps, 0.8, 0.35, 0), (.crossing, 0.6, 0.3, 0.4),
        ]),
        SoundscapePreset("Walking in New York", [
            (.newYork, 0.8, 1, 0.9), (.footsteps, 1, 0.15, 0), (.wind, 0.75, 0.55, 0.4),
        ]),
        SoundscapePreset("Matsuri Night", [
            (.matsuri, 0.7, 0.35, 0.5), (.taiko, 0.55, 0.45, 0.4), (.crickets, 0.25, 0.3, 0.5),
        ]),
    ]
}
