import AVFoundation
import XCTest
import CrusadersKit
@testable import Crusaders

/// Remembers what would have played instead of making noise.
@MainActor
final class RecordingSoundOutput: SoundOutput {
    private(set) var played: [(name: String, volume: Float)] = []
    private(set) var mixesWithOtherApps: Bool?
    /// File names of the music started, in order.
    private(set) var music: [String] = []
    private(set) var musicStopped = 0
    private(set) var musicVolume: Float?
    private(set) var ducks: [(volume: Float, seconds: Double)] = []
    /// Ends the track playing now, as if it reached its end.
    private(set) var finishTrack: (@MainActor () -> Void)?

    func play(_ url: URL, volume: Float) throws {
        played.append((url.deletingPathExtension().lastPathComponent, volume))
    }

    func configure(mixWithOtherApps: Bool) {
        mixesWithOtherApps = mixWithOtherApps
    }

    func playMusic(_ url: URL, fade: Double, finished: @escaping @MainActor () -> Void) throws {
        music.append(url.deletingPathExtension().lastPathComponent)
        finishTrack = finished
    }

    func stopMusic(fade: Double) {
        musicStopped += 1
        finishTrack = nil
    }

    func setMusicVolume(_ volume: Float) {
        musicVolume = volume
    }

    func duckMusic(to volume: Float, for seconds: Double) {
        ducks.append((volume, seconds))
    }
}

/// The table's sound effects: the DM's phone hears every roll in the party chat and plays its sound.
@MainActor
final class TableAudioAppTests: XCTestCase {
    private var defaults: UserDefaults!
    private var folder: URL!

    override func setUp() async throws {
        defaults = UserDefaults(suiteName: "TableAudioAppTests")
        defaults.removePersistentDomain(forName: "TableAudioAppTests")
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("TableAudioAppTests-\(UUID().uuidString)")
    }

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: folder)
    }

    private func makeAudio(_ output: RecordingSoundOutput? = nil, lights: PreviewHomeLights? = nil) -> TableAudio {
        TableAudio(output: output ?? RecordingSoundOutput(), lights: lights ?? PreviewHomeLights(), defaults: defaults, folder: folder)
    }

    private let club = AttackOption(id: "club", name: "Club", attackBonus: 3,
                                    damage: DamageDice(count: 1, sides: 4, bonus: 1), damageType: "bludgeoning")

    /// A DM whose phone is the table speaker, and a player with a wizard in the campaign.
    private func table() async throws -> (dm: AppModel, player: AppModel, output: RecordingSoundOutput,
                                          code: String, hero: PlayerCharacter) {
        let directory = InMemoryCampaignDirectory()
        let chat = InMemoryChatService()
        let output = RecordingSoundOutput()
        let dm = AppModel(campaigns: CampaignManager(directory: directory, persistence: InMemoryCampaignPersistence()),
                          chat: CampaignChat(service: chat), tableAudio: makeAudio(output))
        let player = AppModel(campaigns: CampaignManager(directory: directory, persistence: InMemoryCampaignPersistence()),
                              chat: CampaignChat(service: chat), diceRoller: .sequence([15, 3, 15, 3, 15, 3]))
        var draft = CharacterDraft.starter(catalog: player.rules)
        draft.name = "Aria"
        draft.selectClass("wizard", catalog: player.rules)
        let hero = try player.createCharacter(from: draft)
        let code = try await dm.createCampaign(name: "Tomb", yourName: "Dana").joinCode
        try await player.joinCampaign(code: code, yourName: "Sam", characterID: hero.id)
        await dm.campaigns.refresh()
        return (dm, player, output, code, hero)
    }

    func testEveryBuiltInSoundIsInTheAppAndOpens() throws {
        let audio = makeAudio()
        XCTAssertGreaterThanOrEqual(audio.builtIn.count, 54)
        XCTAssertEqual(audio.builtIn.filter(\.isMusic).map(\.name), ["music-tavern", "music-dungeon", "music-forest", "music-battle"])
        for sound in audio.builtIn {
            let url = try XCTUnwrap(audio.url(of: sound.name), sound.name)
            let file = try AVAudioFile(forReading: url)
            XCTAssertGreaterThan(file.length, 0, sound.name)
        }
    }

    func testOminaknasSoundsAreGroupedUnderHerName() {
        let audio = makeAudio()
        let hers = audio.builtIn.filter { $0.character == "Ominakna Thirke" }.map(\.name)
        XCTAssertTrue(hers.contains("spell-dragons-breath"))
        XCTAssertTrue(hers.contains("ability-breath-weapon-acid"))
        XCTAssertTrue(hers.contains("attack-whip"))
    }

    func testTheDMsPhonePlaysEachNewRollOnce() async throws {
        let t = try await table()
        // Something said before the hub started never plays.
        _ = await t.player.post("⚔️ Aria attacks with Dagger", campaign: t.player.campaigns.campaign(code: t.code))
        t.dm.tableAudio.hear(await t.dm.tableState(inCampaign: t.code))
        XCTAssertTrue(t.output.played.isEmpty)

        _ = try await t.player.rollAttack(club, characterID: t.hero.id, campaignCode: t.code)
        let rayOfFrost = try XCTUnwrap(t.player.rules.spell(id: "ray-of-frost"))
        _ = try await t.player.castSpell(rayOfFrost, slotLevel: nil, characterID: t.hero.id, campaignCode: t.code)
        t.dm.tableAudio.hear(await t.dm.tableState(inCampaign: t.code))
        XCTAssertEqual(t.output.played.map(\.name), ["damage-bludgeoning", "spell-ray-of-frost"])
        XCTAssertEqual(t.dm.tableAudio.recentlyPlayed.map(\.cue.name), ["Ray of Frost", "Club"])

        t.dm.tableAudio.hear(await t.dm.tableState(inCampaign: t.code))
        XCTAssertEqual(t.output.played.count, 2, "Each roll plays once")
    }

    func testVolumeAndMixSettingsAreKeptOnThisPhone() {
        let output = RecordingSoundOutput()
        let audio = makeAudio(output)
        XCTAssertEqual(audio.effectsVolume, 0.7)
        XCTAssertFalse(audio.mixesWithOtherApps, "The table's own music owns the speaker by default")
        audio.mixesWithOtherApps = true
        audio.effectsVolume = 0.5
        audio.mixesWithOtherApps = false
        audio.play(SoundCue(action: .attack, name: "Dagger", actor: "Omi", outcome: .critical))
        XCTAssertEqual(output.played.map(\.name), ["attack-dagger", "stinger-critical"])
        XCTAssertEqual(output.played.first?.volume, 0.5)
        XCTAssertEqual(output.played.last?.volume ?? 0, 0.4, accuracy: 0.001, "The stinger sits under the main sound")
        XCTAssertEqual(output.mixesWithOtherApps, false)

        let reopened = makeAudio()
        XCTAssertEqual(reopened.effectsVolume, 0.5)
        XCTAssertFalse(reopened.mixesWithOtherApps)
    }

    func testTheHubPicksUpAgainOnlyForTheDMsCampaign() async throws {
        let t = try await table()
        t.dm.startTableSounds(inCampaign: t.code)
        XCTAssertEqual(t.dm.tableAudio.hubCampaignCode, t.code)
        t.dm.tableAudio.stopHub(remember: false)
        XCTAssertNil(t.dm.tableAudio.hubCampaignCode)

        t.dm.resumeTableSoundsIfNeeded(inCampaign: t.code)
        XCTAssertEqual(t.dm.tableAudio.hubCampaignCode, t.code, "It was on last time")
        t.dm.stopTableSounds()
        t.dm.resumeTableSoundsIfNeeded(inCampaign: t.code)
        XCTAssertNil(t.dm.tableAudio.hubCampaignCode, "Turned off by the DM stays off")
        XCTAssertFalse(UIApplication.shared.isIdleTimerDisabled)
    }

    // MARK: Music

    func testStarterPlaylistsAndCutScenesWorkOutOfTheBox() throws {
        let audio = makeAudio()
        XCTAssertEqual(audio.library.playlists.map(\.name), ["Tavern", "Dungeon", "Forest", "Battle"])
        XCTAssertEqual(audio.library.cutScenes.map(\.name), ["Tavern", "Dungeon", "Forest", "Battle"])
        XCTAssertEqual(audio.library.cutScene(audio.library.fightSceneID)?.name, "Battle")
    }

    func testPlaylistsPlayInOrderAndEffectsDipTheMusic() throws {
        let output = RecordingSoundOutput()
        let audio = makeAudio(output)
        let playlist = Playlist(name: "Road", trackIDs: ["music-forest", "music-tavern"], loops: false)
        audio.update { $0.playlists.append(playlist); $0.musicVolume = 0.5; $0.duckDepth = 0.4 }
        audio.playPlaylist(playlist.id)
        XCTAssertEqual(output.music, ["music-forest"])
        XCTAssertEqual(audio.nowPlaying, .init(playlistID: playlist.id, title: "Road", trackID: "music-forest"))
        XCTAssertEqual(output.musicVolume, 0.5)

        audio.playEffect("attack-whip")
        XCTAssertEqual(output.ducks.count, 1)
        XCTAssertEqual(output.ducks[0].volume, 0.3, accuracy: 0.001, "0.5 music dipped by 40%")

        output.finishTrack?()
        XCTAssertEqual(output.music, ["music-forest", "music-tavern"])
        output.finishTrack?()
        XCTAssertNil(audio.nowPlaying, "A playlist that doesn't loop ends")
    }

    func testNoDipWithoutMusic() {
        let output = RecordingSoundOutput()
        let audio = makeAudio(output)
        audio.playEffect("attack-whip")
        XCTAssertTrue(output.ducks.isEmpty)
    }

    func testFightMusicStartsWithTheFightAndTheTavernComesBack() async throws {
        let t = try await table()
        let audio = t.dm.tableAudio
        let tavern = try XCTUnwrap(audio.library.cutScenes.first { $0.name == "Tavern" })
        audio.hear(await t.dm.tableState(inCampaign: t.code))
        audio.runCutScene(tavern.id)

        let folder = try await t.dm.campaigns.createBattleFolder(named: "Session 1", inCampaign: t.code)
        let encounter = try await t.dm.campaigns.addEncounter(named: "Ambush", toFolder: folder.id, inCampaign: t.code)
        let goblin = Creature(id: "goblin", name: "Goblin", size: .small, type: .humanoid, armorClass: 15,
                              hitPoints: 7, abilities: AbilityScores(dex: 14))
        try await t.dm.campaigns.addCreature(goblin, toEncounter: encounter, inFolder: folder.id, inCampaign: t.code)
        try await t.dm.campaigns.startFight(encounter, inFolder: folder.id, inCampaign: t.code, roller: .sequence([10]))
        audio.hear(await t.dm.tableState(inCampaign: t.code))
        XCTAssertEqual(audio.nowPlaying?.title, "Battle")
        XCTAssertEqual(t.output.music.last, "music-battle")
        XCTAssertEqual(audio.library.cutScene(audio.currentSceneID)?.name, "Battle", "The fight cut scene ran")

        _ = try await t.dm.campaigns.endFight(inCampaign: t.code)
        audio.hear(await t.dm.tableState(inCampaign: t.code))
        XCTAssertEqual(t.output.music.last, "music-tavern", "Back to the tavern music")
    }

    func testImportedSoundsStayOnThePhoneAndCanReplaceASpellsSound() throws {
        let output = RecordingSoundOutput()
        let audio = makeAudio(output)
        // Any readable audio file will do: copy a built-in one as if it came from Files.
        let source = FileManager.default.temporaryDirectory.appendingPathComponent("dragon_roar.m4a")
        try? FileManager.default.removeItem(at: source)
        try FileManager.default.copyItem(at: try XCTUnwrap(audio.url(of: "spell-dragons-breath")), to: source)
        let notAudio = FileManager.default.temporaryDirectory.appendingPathComponent("notes.mp3")
        try Data("not audio".utf8).write(to: notAudio)

        XCTAssertEqual(audio.importFiles([source, notAudio], as: .effect), 1)
        XCTAssertEqual(audio.problem?.contains("notes.mp3"), true)
        let clip = try XCTUnwrap(audio.library.clips.first)
        XCTAssertEqual(clip.title, "Dragon roar")
        XCTAssertEqual(clip.kind, .effect)
        XCTAssertGreaterThan(clip.seconds, 1)
        let stored = try XCTUnwrap(audio.url(of: clip.soundID))
        XCTAssertTrue(stored.path.hasPrefix(folder.path))
        XCTAssertEqual(try folder.resourceValues(forKeys: [.isExcludedFromBackupKey]).isExcludedFromBackup, true,
                       "Kept out of iCloud backups")

        let sleep = SoundCue(action: .spell, name: "Sleep", actor: "Omi")
        audio.setSound(clip.soundID, for: sleep)
        audio.play(sleep)
        XCTAssertEqual(output.played.last?.name, clip.fileName.replacingOccurrences(of: ".m4a", with: ""))

        let reopened = makeAudio()
        XCTAssertEqual(reopened.library.clips, [clip], "The library is saved on the phone")
        XCTAssertEqual(reopened.board.mainSound(for: sleep), clip.soundID)

        audio.deleteClip(clip.id)
        XCTAssertFalse(FileManager.default.fileExists(atPath: stored.path))
        XCTAssertEqual(audio.board.mainSound(for: sleep), "spell-sleep")
    }

    // MARK: Cut scenes and lights

    func testACutSceneSetsMusicLightsAndASting() async throws {
        let output = RecordingSoundOutput()
        let lights = PreviewHomeLights()
        let audio = makeAudio(output, lights: lights)
        audio.update { $0.roomLightIDs = ["lamp", "strip"] }
        let battle = try XCTUnwrap(audio.library.playlists.first { $0.name == "Battle" })
        let scene = CutScene(name: "Ambush", symbol: "bolt", music: .playlist(battle.id), stingID: "damage-thunder",
                             homeSceneID: "movie", homeSceneName: "Movie night", lightMood: .bloodRed)
        audio.saveCutScene(scene)

        await audio.runCutScene(scene.id)?.value
        XCTAssertEqual(output.played.map(\.name), ["damage-thunder"])
        XCTAssertEqual(output.music, ["music-battle"])
        XCTAssertEqual(lights.ranScenes, ["movie"])
        XCTAssertEqual(lights.applied.map(\.0), [.bloodRed])
        XCTAssertEqual(lights.applied.first?.1, ["lamp", "strip"])
        XCTAssertEqual(audio.currentSceneID, scene.id)
        XCTAssertNil(audio.lightsProblem)

        // Running it again doesn't restart the music already playing.
        await audio.runCutScene(scene.id)?.value
        XCTAssertEqual(output.music, ["music-battle"])
    }

    func testAMissingHomeSceneIsReported() async throws {
        let audio = makeAudio()
        let scene = CutScene(name: "Old", homeSceneID: "gone", homeSceneName: "Gone")
        audio.saveCutScene(scene)
        await audio.runCutScene(scene.id)?.value
        XCTAssertEqual(audio.lightsProblem?.contains("Old"), true)
    }

    func testAQuietSceneLeavesTheLightsAlone() async throws {
        let lights = PreviewHomeLights()
        let audio = makeAudio(lights: lights)
        let scene = CutScene(name: "Hush", music: .stop)
        audio.saveCutScene(scene)
        XCTAssertNil(audio.runCutScene(scene.id))
        XCTAssertTrue(lights.ranScenes.isEmpty && lights.applied.isEmpty)
    }

    func testCutScenesAreSavedAndDeleted() {
        let audio = makeAudio()
        let scene = CutScene(name: "Crypt", symbol: "skull", lightMood: .torchlitDark)
        audio.saveCutScene(scene)
        audio.update { $0.fightSceneID = scene.id }
        XCTAssertEqual(makeAudio().library.cutScene(scene.id), scene)
        audio.deleteCutScene(scene.id)
        XCTAssertNil(audio.library.fightSceneID)
        XCTAssertNil(makeAudio().library.cutScene(scene.id))
    }

    func testTestsNeverTouchHomeKit() {
        XCTAssertTrue(HomeLightsFactory.makeDefault() is PreviewHomeLights, "Tests never touch HomeKit")
        XCTAssertNotNil(UnavailableHomeLights().problem)
    }

    func testTheAppShipsWithHomeKitLightsOn() throws {
        // The App ID has the HomeKit capability, so the build turns the lights on and says why it asks for the Home.
        XCTAssertEqual(Bundle.main.object(forInfoDictionaryKey: "CrusadersHomeKitEnabled") as? String, "YES")
        let reason = try XCTUnwrap(Bundle.main.object(forInfoDictionaryKey: "NSHomeKitUsageDescription") as? String)
        XCTAssertFalse(reason.isEmpty)
    }

    func testOnlyTheDMCanTurnOnTheTableSound() async throws {
        let t = try await table()
        XCTAssertTrue(t.dm.isDungeonMaster(inCampaign: t.code))
        XCTAssertFalse(t.player.isDungeonMaster(inCampaign: t.code))
        t.player.startTableSounds(inCampaign: t.code)
        XCTAssertNil(t.player.tableAudio.hubCampaignCode, "A player's phone never becomes the table speaker")
        t.dm.startTableSounds(inCampaign: t.code)
        XCTAssertEqual(t.dm.tableAudio.hubCampaignCode, t.code)
        t.dm.stopTableSounds()
    }
}
