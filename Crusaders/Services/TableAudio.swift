import AVFoundation
import Foundation
import Observation
import UIKit
import CrusadersKit

/// One of the app's built-in sound effects (Crusaders/Resources/Sounds, made by scripts/sounds/generate.py).
struct BuiltInSound: Decodable, Identifiable, Hashable {
    let name: String
    let title: String
    let group: String
    /// The table character the sound was made for, if any.
    let character: String?
    let seconds: Double
    var id: String { name }
}

/// Where sounds actually come out. The app uses `EngineSoundOutput`; tests record what would have played.
@MainActor
protocol SoundOutput: AnyObject {
    func play(_ url: URL, volume: Float) throws
    /// Applies the audio session choice (mix with other apps or not). Called before the first sound.
    func configure(mixWithOtherApps: Bool)
}

/// The table's sound: the DM's phone (the one connected to the room's AirPlay speaker) plays a sound for every
/// spell, attack and ability anyone rolls, by watching the party chat. Settings live on this phone only.
@MainActor
@Observable
final class TableAudio {
    /// A sound that played, for the "Just played" list.
    struct Played: Identifiable, Hashable {
        let id = UUID()
        let cue: SoundCue
        let sounds: [String]
        let at: Date
    }

    /// How often the hub checks the party chat for new rolls while it's on.
    static let checkInterval: Duration = .seconds(2)

    let builtIn: [BuiltInSound]
    /// How loud effects are, 0...1. Kept moderate by default so they sit with the music rather than over it.
    var effectsVolume: Double {
        didSet { defaults.set(effectsVolume, forKey: Keys.effectsVolume) }
    }
    /// Lets music from other apps (Spotify, Apple Music) keep playing under the effects.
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
    private(set) var problem: String?

    private let output: SoundOutput
    private let defaults: UserDefaults
    private let bundle: Bundle
    private var hubTask: Task<Void, Never>?
    private var watcher = TableSoundWatcher()
    /// Picks sounds for cues: the most specific built-in sound for each spell, attack or ability.
    let board: SoundBoard

    private enum Keys {
        static let effectsVolume = "tableAudio.effectsVolume"
        static let mixesWithOtherApps = "tableAudio.mixesWithOtherApps"
        static let hubCampaign = "tableAudio.hubCampaign"
    }

    init(output: SoundOutput? = nil, defaults: UserDefaults = .standard, bundle: Bundle = .main, rules: RulesCatalog = .srd) {
        self.output = output ?? EngineSoundOutput()
        self.defaults = defaults
        self.bundle = bundle
        let builtIn = Self.loadManifest(from: bundle)
        self.builtIn = builtIn
        self.board = SoundBoard.standard(available: Set(builtIn.map(\.name)), rules: rules)
        self.effectsVolume = defaults.object(forKey: Keys.effectsVolume) as? Double ?? 0.7
        self.mixesWithOtherApps = defaults.object(forKey: Keys.mixesWithOtherApps) as? Bool ?? true
    }

    static func loadManifest(from bundle: Bundle) -> [BuiltInSound] {
        struct Manifest: Decodable { let sounds: [BuiltInSound] }
        guard let url = bundle.url(forResource: "sounds", withExtension: "json"),
              let data = try? Data(contentsOf: url),
              let manifest = try? JSONDecoder().decode(Manifest.self, from: data) else { return [] }
        return manifest.sounds
    }


    func url(of name: String) -> URL? {
        bundle.url(forResource: name, withExtension: "m4a")
    }

    func title(of name: String) -> String {
        builtIn.first { $0.name == name }?.title ?? name
    }

    // MARK: Playing

    /// Plays one sound now, e.g. a preview in the sound list.
    func preview(_ name: String) {
        play([name])
    }

    /// Plays the sounds for a roll and remembers it in the "Just played" list.
    func play(_ cue: SoundCue) {
        let names = board.sounds(for: cue)
        guard !names.isEmpty else { return }
        play(names)
        recentlyPlayed.insert(Played(cue: cue, sounds: names, at: Date()), at: 0)
        recentlyPlayed = Array(recentlyPlayed.prefix(8))
    }

    private func play(_ names: [String]) {
        output.configure(mixWithOtherApps: mixesWithOtherApps)
        for (index, name) in names.enumerated() {
            guard let url = url(of: name) else { continue }
            // A stinger sits a little under the main sound so the pair reads as one.
            let volume = Float(effectsVolume) * (index == 0 ? 1 : 0.8)
            do {
                try output.play(url, volume: volume)
                problem = nil
            } catch {
                problem = "Couldn't play \(title(of: name)): \(error.localizedDescription)"
            }
        }
    }

    // MARK: The table hub

    /// Whether this phone was playing the table's sounds for a campaign last time, so it picks up again.
    func wasHub(for code: String) -> Bool {
        defaults.string(forKey: Keys.hubCampaign) == code
    }

    /// Starts playing a sound for every new roll in a campaign's party chat. `latestMessages` loads the chat
    /// and returns its messages. Only rolls made after this starts play.
    func startHub(code: String, latestMessages: @escaping @MainActor () async -> [ChatMessage]) {
        stopHub(remember: false)
        hubCampaignCode = code
        defaults.set(code, forKey: Keys.hubCampaign)
        watcher = TableSoundWatcher()
        // Keep the screen on: a locked phone stops checking the chat.
        UIApplication.shared.isIdleTimerDisabled = true
        hubTask = Task { [weak self] in
            while !Task.isCancelled {
                let messages = await latestMessages()
                guard let self, !Task.isCancelled else { return }
                self.hear(messages)
                try? await Task.sleep(for: Self.checkInterval)
            }
        }
    }

    /// Plays any new rolls in `messages`. Called by the hub after each check.
    func hear(_ messages: [ChatMessage]) {
        for cue in watcher.newCues(in: messages) {
            play(cue)
        }
    }

    func stopHub(remember: Bool = true) {
        hubTask?.cancel()
        hubTask = nil
        hubCampaignCode = nil
        if remember { defaults.removeObject(forKey: Keys.hubCampaign) }
        UIApplication.shared.isIdleTimerDisabled = false
    }
}

/// Plays effects through AVAudioEngine: several voices so rolls can overlap, all through one effects mixer.
/// Music (Phase 2) joins the same engine so it can dip under effects.
@MainActor
final class EngineSoundOutput: SoundOutput {
    private let engine = AVAudioEngine()
    private let effects = AVAudioMixerNode()
    private var voices: [AVAudioPlayerNode] = []
    private var nextVoice = 0
    private var buffers: [URL: AVAudioPCMBuffer] = [:]
    private var isBuilt = false
    private var mixesWithOtherApps: Bool?
    /// Effects are mono; the mixer places them in the middle of a stereo speaker.
    private let format = AVAudioFormat(standardFormatWithSampleRate: 44_100, channels: 1)!
    private static let voiceCount = 6

    func configure(mixWithOtherApps: Bool) {
        guard mixesWithOtherApps != mixWithOtherApps else { return }
        mixesWithOtherApps = mixWithOtherApps
        let session = AVAudioSession.sharedInstance()
        // Playback keeps sounding with the silent switch on and lets the DM pick an AirPlay speaker.
        try? session.setCategory(.playback, mode: .default, options: mixWithOtherApps ? [.mixWithOthers] : [])
        try? session.setActive(true)
    }

    func play(_ url: URL, volume: Float) throws {
        try startIfNeeded()
        let buffer = try buffer(for: url)
        let voice = voices[nextVoice]
        nextVoice = (nextVoice + 1) % voices.count
        voice.stop()
        voice.volume = volume
        voice.scheduleBuffer(buffer, at: nil, options: [])
        voice.play()
    }

    private func startIfNeeded() throws {
        if !isBuilt {
            engine.attach(effects)
            engine.connect(effects, to: engine.mainMixerNode, format: nil)
            for _ in 0..<Self.voiceCount {
                let voice = AVAudioPlayerNode()
                engine.attach(voice)
                engine.connect(voice, to: effects, format: format)
                voices.append(voice)
            }
            isBuilt = true
        }
        // Switching speaker (e.g. to AirPlay) stops the engine; start it again on the next sound.
        if !engine.isRunning {
            engine.prepare()
            try engine.start()
        }
    }

    /// Reads a file once and keeps it, in the voices' format (stereo files are mixed down to mono).
    private func buffer(for url: URL) throws -> AVAudioPCMBuffer {
        if let cached = buffers[url] { return cached }
        let file = try AVAudioFile(forReading: url)
        guard let source = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(file.length)) else {
            throw CocoaError(.fileReadCorruptFile)
        }
        try file.read(into: source)
        let converted = try convert(source)
        buffers[url] = converted
        return converted
    }

    private func convert(_ source: AVAudioPCMBuffer) throws -> AVAudioPCMBuffer {
        if source.format == format { return source }
        guard let converter = AVAudioConverter(from: source.format, to: format) else { throw CocoaError(.fileReadCorruptFile) }
        converter.downmix = true
        let ratio = format.sampleRate / source.format.sampleRate
        let capacity = AVAudioFrameCount(Double(source.frameLength) * ratio) + 1024
        guard let output = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: capacity) else { throw CocoaError(.fileReadCorruptFile) }
        var fed = false
        var error: NSError?
        converter.convert(to: output, error: &error) { _, status in
            if fed {
                status.pointee = .endOfStream
                return nil
            }
            fed = true
            status.pointee = .haveData
            return source
        }
        if let error { throw error }
        return output
    }
}
