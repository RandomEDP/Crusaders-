import AVFoundation
import Foundation
import Observation
import UIKit
import CrusadersKit

/// One of the app's built-in sounds (Crusaders/Resources/Sounds, made by scripts/sounds/generate.py):
/// effects, plus a few music beds that loop.
struct BuiltInSound: Decodable, Identifiable, Hashable {
    let name: String
    let title: String
    let group: String
    /// The table character the sound was made for, if any.
    let character: String?
    let seconds: Double
    var loops: Bool?
    var id: String { name }
    var isMusic: Bool { loops == true }
}

/// The table's sound, on the DM's phone (the one connected to the room's AirPlay speaker):
/// - a sound for every spell, attack and ability anyone rolls, by watching the party chat;
/// - the DM's own imported effects (a soundboard) and music, in playlists;
/// - cut scenes: one tap sets the music, the HomeKit lights and a sting, and the fight scene runs by itself
///   on Start fight, going back to the earlier scene afterwards.
/// Everything here stays on this phone; imported files never go to iCloud.
@MainActor
@Observable
final class TableAudio {
    /// A sound that played for a roll, for the "Just played" list.
    struct Played: Identifiable, Hashable {
        let id = UUID()
        let cue: SoundCue
        let sounds: [String]
        let at: Date
    }

    /// What the music is doing.
    struct NowPlaying: Hashable {
        /// Nil for a single track played on its own.
        var playlistID: UUID?
        var title: String
        var trackID: String
    }

    /// What the hub learns on each check.
    struct TableState {
        var messages: [ChatMessage]
        var activeFightID: UUID?
    }

    /// How often the hub checks the party chat for new rolls while it's on.
    static let checkInterval: Duration = .seconds(2)
    static let crossfade: Double = 2.5

    let builtIn: [BuiltInSound]
    /// The DM's imported sounds, playlists and music settings, saved on this phone.
    private(set) var library: TableAudioLibrary
    /// Picks sounds for rolls: the DM's choice, else the most specific built-in sound.
    private(set) var board: SoundBoard
    /// How loud effects are, 0...1. Kept moderate by default so they sit with the music rather than over it.
    var effectsVolume: Double {
        didSet { defaults.set(effectsVolume, forKey: Keys.effectsVolume) }
    }
    /// Lets music from other apps (Spotify, Apple Music) keep playing under the table's sound.
    var mixesWithOtherApps: Bool {
        didSet {
            defaults.set(mixesWithOtherApps, forKey: Keys.mixesWithOtherApps)
            output.configure(mixWithOtherApps: mixesWithOtherApps)
        }
    }
    /// The campaign whose rolls this phone is playing sounds for, or nil when the hub is off.
    private(set) var hubCampaignCode: String?
    /// Newest first, at most 8.
    private(set) var recentlyPlayed: [Played] = []
    private(set) var nowPlaying: NowPlaying?
    /// The cut scene running now, as far as the app knows.
    private(set) var currentSceneID: UUID?
    private(set) var problem: String?
    /// Set when the lights didn't follow the last cut scene.
    private(set) var lightsProblem: String?
    /// The DM's Home app lights and scenes.
    let lights: HomeLightsService

    private let output: SoundOutput
    private let defaults: UserDefaults
    private let bundle: Bundle
    /// Where imported files and the library live: Application Support/TableAudio, left out of iCloud backups.
    let folder: URL
    private let rules: RulesCatalog
    private var hubTask: Task<Void, Never>?
    private var watcher = TableSoundWatcher()
    private var director = MusicDirector()
    private var sceneDirector = SceneDirector()
    private var queue: PlaylistQueue?

    private enum Keys {
        static let effectsVolume = "tableAudio.effectsVolume"
        static let mixesWithOtherApps = "tableAudio.mixesWithOtherApps"
        static let hubCampaign = "tableAudio.hubCampaign"
    }

    init(output: SoundOutput? = nil, lights: HomeLightsService? = nil, defaults: UserDefaults = .standard,
         bundle: Bundle = .main, folder: URL? = nil, rules: RulesCatalog = .srd) {
        self.output = output ?? EngineSoundOutput()
        self.lights = lights ?? HomeLightsFactory.makeDefault(bundle: bundle)
        self.defaults = defaults
        self.bundle = bundle
        self.rules = rules
        self.folder = folder ?? Self.defaultFolder
        let builtIn = Self.loadManifest(from: bundle)
        self.builtIn = builtIn
        let library = Self.loadLibrary(in: self.folder) ?? Self.starterLibrary(builtIn: builtIn)
        self.library = library
        self.board = Self.makeBoard(builtIn: builtIn, library: library, rules: rules)
        self.effectsVolume = defaults.object(forKey: Keys.effectsVolume) as? Double ?? 0.7
        self.mixesWithOtherApps = defaults.object(forKey: Keys.mixesWithOtherApps) as? Bool ?? false
        director = MusicDirector(fightPlaylistID: library.fightPlaylistID, afterFight: library.afterFight)
        sceneDirector = SceneDirector(fightSceneID: library.fightSceneID, afterFight: library.afterFightScene)
    }

    static var defaultFolder: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return base.appendingPathComponent("TableAudio", isDirectory: true)
    }

    static func loadManifest(from bundle: Bundle) -> [BuiltInSound] {
        struct Manifest: Decodable { let sounds: [BuiltInSound] }
        guard let url = bundle.url(forResource: "sounds", withExtension: "json"),
              let data = try? Data(contentsOf: url),
              let manifest = try? JSONDecoder().decode(Manifest.self, from: data) else { return [] }
        return manifest.sounds
    }

    /// A first library that works out of the box: a playlist and a cut scene per built-in music bed,
    /// with Battle running when a fight starts.
    static func starterLibrary(builtIn: [BuiltInSound]) -> TableAudioLibrary {
        let playlists = builtIn.filter(\.isMusic).map { Playlist(name: $0.title, trackIDs: [$0.name]) }
        let scenes = TableAudioLibrary.starterCutScenes(for: playlists)
        return TableAudioLibrary(playlists: playlists, cutScenes: scenes, fightSceneID: scenes.first { $0.name == "Battle" }?.id)
    }

    private static func makeBoard(builtIn: [BuiltInSound], library: TableAudioLibrary, rules: RulesCatalog) -> SoundBoard {
        let available = Set(builtIn.filter { !$0.isMusic }.map(\.name)).union(library.clips(.effect).map(\.soundID))
        return SoundBoard.standard(available: available, overrides: library.cueOverrides, rules: rules)
    }

    // MARK: Library

    private static func loadLibrary(in folder: URL) -> TableAudioLibrary? {
        guard let data = try? Data(contentsOf: folder.appendingPathComponent("library.json")) else { return nil }
        return try? JSONDecoder().decode(TableAudioLibrary.self, from: data)
    }

    /// Changes the library, saves it and applies it.
    func update(_ change: (inout TableAudioLibrary) -> Void) {
        change(&library)
        board = Self.makeBoard(builtIn: builtIn, library: library, rules: rules)
        director.fightPlaylistID = library.fightPlaylistID
        director.afterFight = library.afterFight
        sceneDirector.fightSceneID = library.fightSceneID
        sceneDirector.afterFight = library.afterFightScene
        output.setMusicVolume(Float(library.musicVolume))
        do {
            try prepareFolder()
            try JSONEncoder().encode(library).write(to: folder.appendingPathComponent("library.json"), options: .atomic)
        } catch {
            problem = "Couldn't save your sound settings: \(error.localizedDescription)"
        }
    }

    private func prepareFolder() throws {
        var folder = folder
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        // Music is big: keep it out of iCloud backups so it never fills the free iCloud storage.
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? folder.setResourceValues(values)
    }

    /// Copies files the DM picked (Files, AirDrop, downloads) into the app and adds them to the library.
    /// Returns how many were added; unreadable files are skipped and named in `problem`.
    @discardableResult
    func importFiles(_ urls: [URL], as kind: AudioClip.Kind) -> Int {
        var added: [AudioClip] = []
        var failed: [String] = []
        do { try prepareFolder() } catch {
            problem = "Couldn't make the sounds folder: \(error.localizedDescription)"
            return 0
        }
        for url in urls {
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            let id = UUID()
            let ext = url.pathExtension.isEmpty ? "m4a" : url.pathExtension.lowercased()
            let destination = folder.appendingPathComponent("\(id.uuidString).\(ext)")
            do {
                try FileManager.default.copyItem(at: url, to: destination)
                let file = try AVAudioFile(forReading: destination)
                let seconds = Double(file.length) / file.processingFormat.sampleRate
                added.append(AudioClip(id: id, title: AudioClip.title(fromFileName: url.lastPathComponent), kind: kind,
                                       fileName: destination.lastPathComponent, seconds: seconds))
            } catch {
                try? FileManager.default.removeItem(at: destination)
                failed.append(url.lastPathComponent)
            }
        }
        if !added.isEmpty { update { $0.clips += added } }
        problem = failed.isEmpty ? nil
            : "Couldn't read \(failed.joined(separator: ", ")). Try an MP3, M4A, WAV or AIFF file."
        return added.count
    }

    func renameClip(_ id: UUID, to title: String) {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        update { library in
            if let index = library.clips.firstIndex(where: { $0.id == id }) { library.clips[index].title = trimmed }
        }
    }

    /// Deletes an imported sound or song from the phone and from every playlist using it.
    func deleteClip(_ id: UUID) {
        if let clip = library.clip(id) {
            try? FileManager.default.removeItem(at: folder.appendingPathComponent(clip.fileName))
        }
        if nowPlaying?.trackID == AudioClip.soundID(id) { stopMusic() }
        update { $0.removeClip(id) }
    }

    // MARK: Names and files

    func url(of soundID: String) -> URL? {
        if let id = AudioClip.clipID(fromSoundID: soundID) {
            return library.clip(id).map { folder.appendingPathComponent($0.fileName) }
        }
        return bundle.url(forResource: soundID, withExtension: "m4a")
    }

    func title(of soundID: String) -> String {
        if let id = AudioClip.clipID(fromSoundID: soundID) { return library.clip(id)?.title ?? "Deleted sound" }
        return builtIn.first { $0.name == soundID }?.title ?? soundID
    }

    func seconds(of soundID: String) -> Double {
        if let id = AudioClip.clipID(fromSoundID: soundID) { return library.clip(id)?.seconds ?? 1 }
        return builtIn.first { $0.name == soundID }?.seconds ?? 1
    }

    /// Every piece of music a playlist can use: built-in beds, then the DM's own.
    var musicChoices: [(id: String, title: String)] {
        builtIn.filter(\.isMusic).map { ($0.name, "\($0.title) (built in)") }
            + library.clips(.music).map { ($0.soundID, $0.title) }
    }

    /// Every effect a roll can use: the DM's own, then built-in ones.
    var effectChoices: [(id: String, title: String)] {
        library.clips(.effect).map { ($0.soundID, $0.title) }
            + builtIn.filter { !$0.isMusic }.map { ($0.name, $0.title) }
    }

    // MARK: Effects

    /// Plays one effect now: a soundboard button or a preview.
    func playEffect(_ soundID: String) {
        play([soundID])
    }

    /// Plays the sounds for a roll and remembers it in the "Just played" list.
    func play(_ cue: SoundCue) {
        let names = board.sounds(for: cue)
        guard !names.isEmpty else { return }
        play(names)
        recentlyPlayed.insert(Played(cue: cue, sounds: names, at: Date()), at: 0)
        recentlyPlayed = Array(recentlyPlayed.prefix(8))
    }

    /// Uses `soundID` whenever this spell, attack or ability is rolled; nil goes back to the built-in choice.
    func setSound(_ soundID: String?, for cue: SoundCue) {
        update { $0.cueOverrides[SoundBoard.key(for: cue)] = soundID }
    }

    func hasOwnSound(for cue: SoundCue) -> Bool {
        library.cueOverrides[SoundBoard.key(for: cue)] != nil
    }

    private func play(_ names: [String]) {
        output.configure(mixWithOtherApps: mixesWithOtherApps)
        var longest = 0.0
        for (index, name) in names.enumerated() {
            guard let url = url(of: name) else { continue }
            // A stinger sits a little under the main sound so the pair reads as one.
            let volume = Float(effectsVolume) * (index == 0 ? 1 : 0.8)
            do {
                try output.play(url, volume: volume)
                longest = max(longest, seconds(of: name))
                problem = nil
            } catch {
                problem = "Couldn't play \(title(of: name)): \(error.localizedDescription)"
            }
        }
        // Music dips under the effect, then comes back: effects blend in instead of fighting the music.
        if nowPlaying != nil, longest > 0 {
            output.duckMusic(to: Float(library.duckedMusicVolume), for: min(longest, 6))
        }
    }

    // MARK: Music

    func playPlaylist(_ id: UUID) {
        guard let playlist = library.playlist(id) else { return }
        guard !playlist.trackIDs.isEmpty else {
            problem = "\(playlist.name) has no music yet. Add some from its page."
            return
        }
        queue = PlaylistQueue(playlist)
        startCurrentTrack(isPlaylist: true)
    }

    /// Plays one piece of music on its own, looping.
    func playTrack(_ soundID: String) {
        queue = PlaylistQueue(Playlist(name: title(of: soundID), trackIDs: [soundID]))
        startCurrentTrack(isPlaylist: false)
    }

    func skipTrack() {
        guard var queue else { return }
        let isPlaylist = nowPlaying?.playlistID != nil
        if queue.advance() == nil {
            stopMusic()
            return
        }
        self.queue = queue
        startCurrentTrack(isPlaylist: isPlaylist)
    }

    func stopMusic() {
        queue = nil
        nowPlaying = nil
        output.stopMusic(fade: Self.crossfade)
    }

    var playingPlaylistID: UUID? { nowPlaying?.playlistID }

    private func startCurrentTrack(isPlaylist: Bool) {
        guard let queue, let trackID = queue.current, let url = url(of: trackID) else {
            stopMusic()
            return
        }
        output.configure(mixWithOtherApps: mixesWithOtherApps)
        output.setMusicVolume(Float(library.musicVolume))
        do {
            try output.playMusic(url, fade: Self.crossfade) { [weak self] in
                self?.trackFinished()
            }
            nowPlaying = NowPlaying(playlistID: isPlaylist ? queue.playlist.id : nil, title: queue.playlist.name,
                                    trackID: trackID)
            problem = nil
        } catch {
            problem = "Couldn't play \(title(of: trackID)): \(error.localizedDescription)"
        }
    }

    /// A track played to the end: on to the next one.
    func trackFinished() {
        guard var queue else { return }
        let isPlaylist = nowPlaying?.playlistID != nil
        if queue.advance() == nil {
            self.queue = nil
            nowPlaying = nil
            return
        }
        self.queue = queue
        startCurrentTrack(isPlaylist: isPlaylist)
    }

    // MARK: The table hub

    /// Whether this phone was playing the table's sounds for a campaign last time, so it picks up again.
    func wasHub(for code: String) -> Bool {
        defaults.string(forKey: Keys.hubCampaign) == code
    }

    /// Starts playing a sound for every new roll in a campaign's party chat, and fight music when a fight starts.
    /// `check` loads the chat and the campaign. Only rolls made after this starts play.
    func startHub(code: String, check: @escaping @MainActor () async -> TableState) {
        stopHub(remember: false)
        hubCampaignCode = code
        defaults.set(code, forKey: Keys.hubCampaign)
        watcher = TableSoundWatcher()
        director = MusicDirector(fightPlaylistID: library.fightPlaylistID, afterFight: library.afterFight)
        sceneDirector = SceneDirector(fightSceneID: library.fightSceneID, afterFight: library.afterFightScene)
        // Keep the screen on: a locked phone checks the chat less reliably.
        UIApplication.shared.isIdleTimerDisabled = true
        hubTask = Task { [weak self] in
            while !Task.isCancelled {
                let state = await check()
                guard let self, !Task.isCancelled else { return }
                self.hear(state)
                try? await Task.sleep(for: Self.checkInterval)
            }
        }
    }

    /// Plays any new rolls, and starts or ends fight music. Called by the hub after each check.
    func hear(_ state: TableState) {
        for cue in watcher.newCues(in: state.messages) {
            play(cue)
        }
        switch director.update(activeFightID: state.activeFightID, playing: playingPlaylistID) {
        case .play(let id)?: playPlaylist(id)
        case .stop?: stopMusic()
        case nil: break
        }
        if let scene = sceneDirector.update(activeFightID: state.activeFightID, currentScene: currentSceneID) {
            runCutScene(scene)
        }
    }

    // MARK: Cut scenes

    /// Sets the room for a cut scene: the sting, then the music, then the lights (which can take a moment;
    /// the returned task finishes when they have).
    @discardableResult
    func runCutScene(_ id: UUID) -> Task<Void, Never>? {
        guard let scene = library.cutScene(id) else { return nil }
        currentSceneID = id
        if let sting = scene.stingID { playEffect(sting) }
        switch scene.music {
        case .keep: break
        case .stop: stopMusic()
        case .playlist(let playlistID):
            if playingPlaylistID != playlistID { playPlaylist(playlistID) }
        }
        guard scene.changesLights else { return nil }
        let roomLights = library.roomLightIDs
        return Task { [weak self] in
            guard let self else { return }
            do {
                if let homeScene = scene.homeSceneID { try await self.lights.runScene(id: homeScene) }
                if let mood = scene.lightMood, !roomLights.isEmpty { try await self.lights.apply(mood, to: roomLights) }
                self.lightsProblem = nil
            } catch {
                self.lightsProblem = "Lights for \(scene.name): \(error.localizedDescription)"
            }
        }
    }

    /// Adds or replaces a cut scene.
    func saveCutScene(_ scene: CutScene) {
        update { library in
            if let index = library.cutScenes.firstIndex(where: { $0.id == scene.id }) {
                library.cutScenes[index] = scene
            } else {
                library.cutScenes.append(scene)
            }
        }
    }

    func deleteCutScene(_ id: UUID) {
        if currentSceneID == id { currentSceneID = nil }
        update { $0.removeCutScene(id) }
    }

    func stopHub(remember: Bool = true) {
        hubTask?.cancel()
        hubTask = nil
        hubCampaignCode = nil
        if remember { defaults.removeObject(forKey: Keys.hubCampaign) }
        UIApplication.shared.isIdleTimerDisabled = false
    }
}
