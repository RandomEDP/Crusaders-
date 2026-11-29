import Foundation

/// A colour and brightness for the room's lights, e.g. warm candlelight for a tavern.
public struct LightMood: Codable, Hashable, Sendable {
    /// 0...360 degrees around the colour wheel.
    public var hue: Double
    /// 0...100.
    public var saturation: Double
    /// 0...100. Zero turns the lights off.
    public var brightness: Double

    public init(hue: Double, saturation: Double, brightness: Double) {
        self.hue = min(max(hue, 0), 360)
        self.saturation = min(max(saturation, 0), 100)
        self.brightness = min(max(brightness, 0), 100)
    }

    public var isOff: Bool { brightness <= 0 }

    public static let candlelight = LightMood(hue: 30, saturation: 75, brightness: 55)
    public static let torchlitDark = LightMood(hue: 215, saturation: 60, brightness: 15)
    public static let forestGlade = LightMood(hue: 105, saturation: 55, brightness: 45)
    public static let bloodRed = LightMood(hue: 0, saturation: 90, brightness: 80)
    public static let daylight = LightMood(hue: 45, saturation: 10, brightness: 100)
    public static let off = LightMood(hue: 0, saturation: 0, brightness: 0)

    /// Ready-made moods for the cut scene editor.
    public static let presets: [(name: String, mood: LightMood)] = [
        ("Candlelight", .candlelight), ("Dark dungeon", .torchlitDark), ("Forest", .forestGlade),
        ("Battle red", .bloodRed), ("Daylight", .daylight), ("Lights off", .off)
    ]
}

/// One tap on the DM's dashboard sets the room: music, lights (a HomeKit scene and/or a colour on the room's
/// lights) and an optional sound as it starts, e.g. "Tavern", "Into the crypt", "Ambush!".
public struct CutScene: Codable, Identifiable, Hashable, Sendable {
    public enum Music: Codable, Hashable, Sendable {
        /// Leave whatever is playing.
        case keep
        case stop
        case playlist(UUID)
    }

    public var id: UUID
    public var name: String
    /// An SF Symbol for the dashboard tile.
    public var symbol: String
    public var music: Music
    /// An effect played as the scene starts, e.g. a door creaking open.
    public var stingID: String?
    /// A HomeKit scene to run, by its HomeKit id, and its name for when it can't be found.
    public var homeSceneID: String?
    public var homeSceneName: String?
    /// A colour for the room's lights (`TableAudioLibrary.roomLightIDs`); nil leaves them alone.
    public var lightMood: LightMood?

    public init(id: UUID = UUID(), name: String, symbol: String = "theatermasks", music: Music = .keep,
                stingID: String? = nil, homeSceneID: String? = nil, homeSceneName: String? = nil, lightMood: LightMood? = nil) {
        self.id = id
        self.name = name
        self.symbol = symbol
        self.music = music
        self.stingID = stingID
        self.homeSceneID = homeSceneID
        self.homeSceneName = homeSceneName
        self.lightMood = lightMood
    }

    /// Whether the scene touches the lights at all.
    public var changesLights: Bool { homeSceneID != nil || lightMood != nil }

    /// Symbols offered in the editor.
    public static let symbols = ["theatermasks", "mug", "flame", "tree", "moon.stars", "building.columns", "water.waves",
                                 "cloud.bolt.rain", "bolt", "shield", "crown", "skull", "door.left.hand.open", "sun.max",
                                 "snowflake", "sparkles"]
}

/// What the room does when fights start and end, using cut scenes.
public struct SceneDirector: Hashable, Sendable {
    public enum AfterFight: Codable, Hashable, Sendable {
        /// Back to the cut scene that was on before the fight.
        case previousScene
        /// Leave the fight scene on.
        case stay
        case scene(UUID)
    }

    public var fightSceneID: UUID?
    public var afterFight: AfterFight
    public private(set) var activeFightID: UUID?
    public private(set) var beforeFight: UUID?
    private var hasBaseline = false

    public init(fightSceneID: UUID? = nil, afterFight: AfterFight = .previousScene) {
        self.fightSceneID = fightSceneID
        self.afterFight = afterFight
    }

    /// Call with the campaign's fight (nil when none) and the cut scene on now. Returns the scene to run, if any.
    /// The first call only notes the state, so opening the app mid-fight changes nothing.
    public mutating func update(activeFightID fight: UUID?, currentScene: UUID?) -> UUID? {
        defer {
            activeFightID = fight
            hasBaseline = true
        }
        guard hasBaseline, fight != activeFightID else { return nil }
        if fight != nil, activeFightID == nil {
            guard let fightSceneID, fightSceneID != currentScene else { return nil }
            beforeFight = currentScene
            return fightSceneID
        }
        if fight == nil {
            defer { beforeFight = nil }
            switch afterFight {
            case .previousScene: return fightSceneID == nil ? nil : beforeFight
            case .stay: return nil
            case .scene(let id): return id
            }
        }
        return nil
    }
}

extension TableAudioLibrary {
    /// Cut scenes to start with, one per playlist with a matching mood, and Battle for fights.
    public static func starterCutScenes(for playlists: [Playlist]) -> [CutScene] {
        let looks: [String: (String, LightMood)] = [
            "Tavern": ("mug", .candlelight), "Dungeon": ("building.columns", .torchlitDark),
            "Forest": ("tree", .forestGlade), "Battle": ("flame", .bloodRed)
        ]
        return playlists.compactMap { playlist in
            guard let look = looks[playlist.name] else { return nil }
            return CutScene(name: playlist.name, symbol: look.0, music: .playlist(playlist.id), lightMood: look.1)
        }
    }

    public func cutScene(_ id: UUID?) -> CutScene? { id.flatMap { id in cutScenes.first { $0.id == id } } }

    /// Removes a cut scene and the fight settings that used it.
    public mutating func removeCutScene(_ id: UUID) {
        cutScenes.removeAll { $0.id == id }
        if fightSceneID == id { fightSceneID = nil }
        if afterFightScene == .scene(id) { afterFightScene = .previousScene }
    }
}
