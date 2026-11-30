import Foundation

/// A sound or a piece of music the DM imported. The file itself stays on the DM's phone (never iCloud: music is
/// big and the free iCloud tier is small); this is its record in the library.
public struct AudioClip: Codable, Identifiable, Hashable, Sendable {
    public enum Kind: String, Codable, CaseIterable, Sendable {
        /// Short, played over everything: a door slam, a dragon's roar.
        case effect
        /// Background music or ambience, played in playlists.
        case music

        public var title: String { self == .effect ? "Sound effect" : "Music" }
    }

    public var id: UUID
    public var title: String
    public var kind: Kind
    /// The file's name inside the app's table audio folder, e.g. "<id>.mp3".
    public var fileName: String
    public var seconds: Double

    public init(id: UUID = UUID(), title: String, kind: Kind, fileName: String, seconds: Double) {
        self.id = id
        self.title = title
        self.kind = kind
        self.fileName = fileName
        self.seconds = seconds
    }

    /// How sounds and playlists refer to it, e.g. "custom-1B2C…". Built-in sounds use their own names.
    public var soundID: String { AudioClip.soundID(id) }

    public static func soundID(_ id: UUID) -> String { "custom-\(id.uuidString)" }

    /// The clip's id inside a sound id, or nil for a built-in sound.
    public static func clipID(fromSoundID soundID: String) -> UUID? {
        guard soundID.hasPrefix("custom-") else { return nil }
        return UUID(uuidString: String(soundID.dropFirst("custom-".count)))
    }

    /// A title from a file name: "dark_forest-ambience.mp3" → "Dark forest ambience".
    public static func title(fromFileName name: String) -> String {
        // Drop the extension, even from a name that is only an extension like ".mp3".
        let stem = name.lastIndex(of: ".").map { String(name[..<$0]) } ?? name
        let base = stem
            .replacingOccurrences(of: "_", with: " ")
            .replacingOccurrences(of: "-", with: " ")
            .split(separator: " ").joined(separator: " ")
        guard let first = base.first else { return "Untitled" }
        return first.uppercased() + base.dropFirst()
    }
}

/// Music for a mood: tracks played in order or shuffled, looping by default.
public struct Playlist: Codable, Identifiable, Hashable, Sendable {
    public var id: UUID
    public var name: String
    /// Sound ids: imported music (`AudioClip.soundID`) or built-in beds (e.g. "music-tavern").
    public var trackIDs: [String]
    public var shuffles: Bool
    public var loops: Bool

    public init(id: UUID = UUID(), name: String, trackIDs: [String] = [], shuffles: Bool = false, loops: Bool = true) {
        self.id = id
        self.name = name
        self.trackIDs = trackIDs
        self.shuffles = shuffles
        self.loops = loops
    }
}

/// Plays a playlist's tracks one after another.
public struct PlaylistQueue: Hashable, Sendable {
    public let playlist: Playlist
    public private(set) var order: [String]
    public private(set) var position: Int

    /// `seed` picks the shuffle, so tests can predict it.
    public init(_ playlist: Playlist, seed: UInt64 = UInt64.random(in: 1...UInt64.max)) {
        self.playlist = playlist
        var generator = SeededGenerator(seed: seed)
        self.order = playlist.shuffles ? playlist.trackIDs.shuffled(using: &generator) : playlist.trackIDs
        self.position = 0
        self.seed = seed
    }

    private var seed: UInt64

    public var current: String? { order.indices.contains(position) ? order[position] : nil }

    /// Moves to the next track and returns it, or nil when a non-looping playlist has finished.
    /// A looping, shuffled playlist reshuffles each time round, never repeating the last track straight away.
    public mutating func advance() -> String? {
        guard !order.isEmpty else { return nil }
        if position + 1 < order.count {
            position += 1
            return current
        }
        guard playlist.loops else {
            position = order.count
            return nil
        }
        if playlist.shuffles, order.count > 1 {
            let last = order.last
            seed = seed &* 6364136223846793005 &+ 1442695040888963407
            var generator = SeededGenerator(seed: seed)
            var next = playlist.trackIDs.shuffled(using: &generator)
            if next.first == last, let index = next.indices.last { next.swapAt(0, index) }
            order = next
        }
        position = 0
        return current
    }
}

/// What the room's music should do when the fight state changes. Remembers what was playing before the fight
/// so it can go back to it.
public struct MusicDirector: Hashable, Sendable {
    public enum AfterFight: Codable, Hashable, Sendable {
        /// Back to whatever played before the fight.
        case resume
        case stop
        case play(UUID)
    }

    public enum Change: Hashable, Sendable {
        case play(UUID)
        case stop
    }

    /// Played when a fight starts; nil leaves the music alone.
    public var fightPlaylistID: UUID?
    public var afterFight: AfterFight

    public private(set) var activeFightID: UUID?
    /// What was playing when the fight began.
    public private(set) var beforeFight: UUID?
    private var hasBaseline = false

    public init(fightPlaylistID: UUID? = nil, afterFight: AfterFight = .resume) {
        self.fightPlaylistID = fightPlaylistID
        self.afterFight = afterFight
    }

    /// Call with the campaign's current fight (nil when none) and the playlist playing now. Returns what to do,
    /// if anything. The first call only notes the state, so opening the app mid-fight doesn't restart music.
    public mutating func update(activeFightID fight: UUID?, playing: UUID?) -> Change? {
        defer {
            activeFightID = fight
            hasBaseline = true
        }
        guard hasBaseline, fight != activeFightID else { return nil }
        if fight != nil, activeFightID == nil {
            guard let fightPlaylistID, fightPlaylistID != playing else { return nil }
            beforeFight = playing
            return .play(fightPlaylistID)
        }
        if fight == nil {
            defer { beforeFight = nil }
            switch afterFight {
            case .resume:
                guard fightPlaylistID != nil else { return nil }
                return beforeFight.map(Change.play) ?? .stop
            case .stop:
                return .stop
            case .play(let id):
                return .play(id)
            }
        }
        return nil
    }
}

/// Everything the DM set up for the table's sound and lights, kept on their phone as one JSON file.
public struct TableAudioLibrary: Codable, Hashable, Sendable {
    public var clips: [AudioClip]
    public var playlists: [Playlist]
    /// Music-only fight setting from before cut scenes; cut scenes (`fightSceneID`) replace it.
    public var fightPlaylistID: UUID?
    public var afterFight: MusicDirector.AfterFight
    /// The DM's own sound for a spell, attack or ability, by `SoundBoard.key(for:)`.
    public var cueOverrides: [String: String]
    /// Music loudness, 0...1.
    public var musicVolume: Double
    /// How far music dips while an effect plays, 0 (not at all)...1 (silent).
    public var duckDepth: Double
    /// The DM's dashboard buttons: music + lights + a sting.
    public var cutScenes: [CutScene]
    /// The cut scene that runs by itself when a fight starts.
    public var fightSceneID: UUID?
    public var afterFightScene: SceneDirector.AfterFight
    /// The HomeKit lights in the room where the table plays, which cut scene colours apply to.
    public var roomLightIDs: [String]

    public init(clips: [AudioClip] = [], playlists: [Playlist] = [], fightPlaylistID: UUID? = nil,
                afterFight: MusicDirector.AfterFight = .resume, cueOverrides: [String: String] = [:],
                musicVolume: Double = 0.6, duckDepth: Double = 0.35, cutScenes: [CutScene] = [],
                fightSceneID: UUID? = nil, afterFightScene: SceneDirector.AfterFight = .previousScene,
                roomLightIDs: [String] = []) {
        self.clips = clips
        self.playlists = playlists
        self.fightPlaylistID = fightPlaylistID
        self.afterFight = afterFight
        self.cueOverrides = cueOverrides
        self.musicVolume = musicVolume
        self.duckDepth = duckDepth
        self.cutScenes = cutScenes
        self.fightSceneID = fightSceneID
        self.afterFightScene = afterFightScene
        self.roomLightIDs = roomLightIDs
    }

    private enum CodingKeys: String, CodingKey {
        case clips, playlists, fightPlaylistID, afterFight, cueOverrides, musicVolume, duckDepth
        case cutScenes, fightSceneID, afterFightScene, roomLightIDs
    }

    /// Reads libraries saved by older versions too: anything missing gets its default, and a library from before
    /// cut scenes gets starter cut scenes, with its fight music turned into the fight cut scene.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        clips = try c.decodeIfPresent([AudioClip].self, forKey: .clips) ?? []
        playlists = try c.decodeIfPresent([Playlist].self, forKey: .playlists) ?? []
        fightPlaylistID = try c.decodeIfPresent(UUID.self, forKey: .fightPlaylistID)
        afterFight = try c.decodeIfPresent(MusicDirector.AfterFight.self, forKey: .afterFight) ?? .resume
        cueOverrides = try c.decodeIfPresent([String: String].self, forKey: .cueOverrides) ?? [:]
        musicVolume = try c.decodeIfPresent(Double.self, forKey: .musicVolume) ?? 0.6
        duckDepth = try c.decodeIfPresent(Double.self, forKey: .duckDepth) ?? 0.35
        fightSceneID = try c.decodeIfPresent(UUID.self, forKey: .fightSceneID)
        afterFightScene = try c.decodeIfPresent(SceneDirector.AfterFight.self, forKey: .afterFightScene) ?? .previousScene
        roomLightIDs = try c.decodeIfPresent([String].self, forKey: .roomLightIDs) ?? []
        if let scenes = try c.decodeIfPresent([CutScene].self, forKey: .cutScenes) {
            cutScenes = scenes
        } else {
            cutScenes = Self.starterCutScenes(for: playlists)
            if let fight = fightPlaylistID {
                fightSceneID = cutScenes.first { $0.music == .playlist(fight) }?.id
                fightPlaylistID = nil
            }
        }
    }

    public func clip(_ id: UUID) -> AudioClip? { clips.first { $0.id == id } }
    public func playlist(_ id: UUID?) -> Playlist? { id.flatMap { id in playlists.first { $0.id == id } } }
    public func clips(_ kind: AudioClip.Kind) -> [AudioClip] { clips.filter { $0.kind == kind } }

    /// Removes a clip and every use of it in playlists, spell sounds and cut scene stings.
    public mutating func removeClip(_ id: UUID) {
        clips.removeAll { $0.id == id }
        let soundID = AudioClip.soundID(id)
        for index in playlists.indices {
            playlists[index].trackIDs.removeAll { $0 == soundID }
        }
        cueOverrides = cueOverrides.filter { $0.value != soundID }
        for index in cutScenes.indices where cutScenes[index].stingID == soundID {
            cutScenes[index].stingID = nil
        }
    }

    /// Removes a playlist and clears the fight settings and cut scenes that pointed at it.
    public mutating func removePlaylist(_ id: UUID) {
        playlists.removeAll { $0.id == id }
        if fightPlaylistID == id { fightPlaylistID = nil }
        if afterFight == .play(id) { afterFight = .resume }
        for index in cutScenes.indices where cutScenes[index].music == .playlist(id) {
            cutScenes[index].music = .keep
        }
    }

    /// The music volume while an effect is playing.
    public var duckedMusicVolume: Double { musicVolume * (1 - min(max(duckDepth, 0), 1)) }
}

/// A small predictable random generator (SplitMix64), for shuffles tests can repeat.
public struct SeededGenerator: RandomNumberGenerator, Sendable {
    private var state: UInt64
    public init(seed: UInt64) { state = seed }
    public mutating func next() -> UInt64 {
        state &+= 0x9E3779B97F4A7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58476D1CE4E5B9
        z = (z ^ (z >> 27)) &* 0x94D049BB133111EB
        return z ^ (z >> 31)
    }
}
