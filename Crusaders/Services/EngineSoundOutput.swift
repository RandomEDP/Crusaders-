import AVFoundation
import Foundation

/// Where sounds actually come out. The app uses `EngineSoundOutput`; tests record what would have played.
@MainActor
protocol SoundOutput: AnyObject {
    /// Plays a short effect over everything.
    func play(_ url: URL, volume: Float) throws
    /// Applies the audio session choice (mix with other apps or not). Called before the first sound.
    func configure(mixWithOtherApps: Bool)
    /// Starts a music track, fading over from the one playing. `finished` runs when it plays to the end
    /// (not when it's replaced or stopped).
    func playMusic(_ url: URL, fade: Double, finished: @escaping @MainActor () -> Void) throws
    func stopMusic(fade: Double)
    /// The music's loudness, 0...1.
    func setMusicVolume(_ volume: Float)
    /// Lowers the music to `volume` for `seconds`, then brings it back, so an effect sits inside the music.
    func duckMusic(to volume: Float, for seconds: Double)
}

/// Plays effects and music through one AVAudioEngine: six effect voices through an effects mixer, and two
/// music decks (for crossfades) through a music mixer that dips under effects.
@MainActor
final class EngineSoundOutput: SoundOutput {
    private let engine = AVAudioEngine()
    private let effects = AVAudioMixerNode()
    private let music = AVAudioMixerNode()
    private var voices: [AVAudioPlayerNode] = []
    private var decks: [AVAudioPlayerNode] = []
    private var activeDeck = 0
    private var nextVoice = 0
    private var buffers: [URL: AVAudioPCMBuffer] = [:]
    private var isBuilt = false
    private var mixesWithOtherApps: Bool?
    private var musicVolume: Float = 0.6
    /// Bumped whenever music changes, so a finished callback from an old track is ignored.
    private var musicGeneration = 0
    private var duckGeneration = 0
    private var fadeTasks: [Int: Task<Void, Never>] = [:]
    /// Effects are mono; the mixer places them in the middle of a stereo speaker.
    private let effectFormat = AVAudioFormat(standardFormatWithSampleRate: 44_100, channels: 1)!
    private static let voiceCount = 6

    func configure(mixWithOtherApps: Bool) {
        guard mixesWithOtherApps != mixWithOtherApps else { return }
        mixesWithOtherApps = mixWithOtherApps
        let session = AVAudioSession.sharedInstance()
        // Playback keeps sounding with the silent switch on, carries on when the screen locks (background audio),
        // and lets the DM send everything to an AirPlay speaker.
        try? session.setCategory(.playback, mode: .default, options: mixWithOtherApps ? [.mixWithOthers] : [])
        try? session.setActive(true)
    }

    // MARK: Effects

    func play(_ url: URL, volume: Float) throws {
        try startIfNeeded()
        let buffer = try effectBuffer(for: url)
        let voice = voices[nextVoice]
        nextVoice = (nextVoice + 1) % voices.count
        voice.stop()
        voice.volume = volume
        voice.scheduleBuffer(buffer, at: nil, options: [])
        voice.play()
    }

    // MARK: Music

    func playMusic(_ url: URL, fade: Double, finished: @escaping @MainActor () -> Void) throws {
        try startIfNeeded()
        let file = try AVAudioFile(forReading: url)
        musicGeneration += 1
        let generation = musicGeneration
        let old = decks[activeDeck]
        activeDeck = (activeDeck + 1) % decks.count
        let deck = decks[activeDeck]
        deck.stop()
        // Each deck is connected in the file's own format, so any sample rate or channel count plays.
        engine.disconnectNodeOutput(deck)
        engine.connect(deck, to: music, format: file.processingFormat)
        deck.volume = 0
        deck.scheduleFile(file, at: nil, completionCallbackType: .dataPlayedBack) { _ in
            Task { @MainActor [weak self] in
                guard let self, self.musicGeneration == generation else { return }
                finished()
            }
        }
        deck.play()
        ramp(deck, to: 1, over: fade)
        if old.isPlaying { ramp(old, to: 0, over: fade, thenStop: true) }
    }

    func stopMusic(fade: Double) {
        musicGeneration += 1
        for deck in decks where deck.isPlaying {
            ramp(deck, to: 0, over: fade, thenStop: true)
        }
    }

    func setMusicVolume(_ volume: Float) {
        musicVolume = volume
        music.outputVolume = volume
    }

    func duckMusic(to volume: Float, for seconds: Double) {
        duckGeneration += 1
        let generation = duckGeneration
        let from = music.outputVolume
        Task { @MainActor [weak self] in
            await self?.rampMixer(from: from, to: volume, over: 0.15)
            try? await Task.sleep(for: .seconds(seconds))
            guard let self, self.duckGeneration == generation else { return }
            await self.rampMixer(from: volume, to: self.musicVolume, over: 0.8)
        }
    }

    // MARK: Engine

    private func startIfNeeded() throws {
        if !isBuilt {
            engine.attach(effects)
            engine.attach(music)
            engine.connect(effects, to: engine.mainMixerNode, format: nil)
            engine.connect(music, to: engine.mainMixerNode, format: nil)
            music.outputVolume = musicVolume
            for _ in 0..<Self.voiceCount {
                let voice = AVAudioPlayerNode()
                engine.attach(voice)
                engine.connect(voice, to: effects, format: effectFormat)
                voices.append(voice)
            }
            for _ in 0..<2 {
                let deck = AVAudioPlayerNode()
                engine.attach(deck)
                engine.connect(deck, to: music, format: nil)
                decks.append(deck)
            }
            isBuilt = true
        }
        // Switching speaker (e.g. to AirPlay) stops the engine; start it again on the next sound.
        if !engine.isRunning {
            engine.prepare()
            try engine.start()
        }
    }

    private func ramp(_ node: AVAudioPlayerNode, to target: Float, over seconds: Double, thenStop: Bool = false) {
        let key = ObjectIdentifier(node).hashValue
        fadeTasks[key]?.cancel()
        let start = node.volume
        fadeTasks[key] = Task { @MainActor in
            let steps = max(1, Int(seconds * 30))
            for step in 1...steps {
                if Task.isCancelled { return }
                node.volume = start + (target - start) * Float(step) / Float(steps)
                try? await Task.sleep(for: .seconds(seconds / Double(steps)))
            }
            if thenStop, !Task.isCancelled { node.stop() }
        }
    }

    private func rampMixer(from: Float, to: Float, over seconds: Double) async {
        let steps = max(1, Int(seconds * 30))
        for step in 1...steps {
            music.outputVolume = from + (to - from) * Float(step) / Float(steps)
            try? await Task.sleep(for: .seconds(seconds / Double(steps)))
        }
    }

    /// Reads an effect once and keeps it, in the voices' format (stereo files are mixed down to mono).
    private func effectBuffer(for url: URL) throws -> AVAudioPCMBuffer {
        if let cached = buffers[url] { return cached }
        let file = try AVAudioFile(forReading: url)
        guard let source = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(file.length)) else {
            throw CocoaError(.fileReadCorruptFile)
        }
        try file.read(into: source)
        let converted = try convert(source)
        // Imported effects can be long; keep at most 40 in memory.
        if buffers.count > 40 { buffers.removeAll() }
        buffers[url] = converted
        return converted
    }

    private func convert(_ source: AVAudioPCMBuffer) throws -> AVAudioPCMBuffer {
        if source.format == effectFormat { return source }
        guard let converter = AVAudioConverter(from: source.format, to: effectFormat) else { throw CocoaError(.fileReadCorruptFile) }
        converter.downmix = true
        let ratio = effectFormat.sampleRate / source.format.sampleRate
        let capacity = AVAudioFrameCount(Double(source.frameLength) * ratio) + 1024
        guard let output = AVAudioPCMBuffer(pcmFormat: effectFormat, frameCapacity: capacity) else {
            throw CocoaError(.fileReadCorruptFile)
        }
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
