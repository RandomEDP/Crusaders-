import AVFoundation
import XCTest
import CrusadersKit
@testable import Crusaders

/// Remembers what would have played instead of making noise.
@MainActor
final class RecordingSoundOutput: SoundOutput {
    private(set) var played: [(name: String, volume: Float)] = []
    private(set) var mixesWithOtherApps: Bool?

    func play(_ url: URL, volume: Float) throws {
        played.append((url.deletingPathExtension().lastPathComponent, volume))
    }

    func configure(mixWithOtherApps: Bool) {
        mixesWithOtherApps = mixWithOtherApps
    }
}

/// The table's sound effects: the DM's phone hears every roll in the party chat and plays its sound.
@MainActor
final class TableAudioAppTests: XCTestCase {
    private var defaults: UserDefaults!

    override func setUp() async throws {
        defaults = UserDefaults(suiteName: "TableAudioAppTests")
        defaults.removePersistentDomain(forName: "TableAudioAppTests")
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
                          chat: CampaignChat(service: chat), tableAudio: TableAudio(output: output, defaults: defaults))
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
        let audio = TableAudio(output: RecordingSoundOutput(), defaults: defaults)
        XCTAssertGreaterThanOrEqual(audio.builtIn.count, 50)
        for sound in audio.builtIn {
            let url = try XCTUnwrap(audio.url(of: sound.name), sound.name)
            let file = try AVAudioFile(forReading: url)
            XCTAssertGreaterThan(file.length, 0, sound.name)
        }
    }

    func testOminaknasSoundsAreGroupedUnderHerName() {
        let audio = TableAudio(output: RecordingSoundOutput(), defaults: defaults)
        let hers = audio.builtIn.filter { $0.character == "Ominakna Thirke" }.map(\.name)
        XCTAssertTrue(hers.contains("spell-dragons-breath"))
        XCTAssertTrue(hers.contains("ability-breath-weapon-acid"))
        XCTAssertTrue(hers.contains("attack-whip"))
    }

    func testTheDMsPhonePlaysEachNewRollOnce() async throws {
        let t = try await table()
        // Something said before the hub started never plays.
        _ = await t.player.post("⚔️ Aria attacks with Dagger", campaign: t.player.campaigns.campaign(code: t.code))
        t.dm.tableAudio.hear(await t.dm.latestPartyMessages(inCampaign: t.code))
        XCTAssertTrue(t.output.played.isEmpty)

        _ = try await t.player.rollAttack(club, characterID: t.hero.id, campaignCode: t.code)
        let rayOfFrost = try XCTUnwrap(t.player.rules.spell(id: "ray-of-frost"))
        _ = try await t.player.castSpell(rayOfFrost, slotLevel: nil, characterID: t.hero.id, campaignCode: t.code)
        t.dm.tableAudio.hear(await t.dm.latestPartyMessages(inCampaign: t.code))
        XCTAssertEqual(t.output.played.map(\.name), ["damage-bludgeoning", "spell-ray-of-frost"])
        XCTAssertEqual(t.dm.tableAudio.recentlyPlayed.map(\.cue.name), ["Ray of Frost", "Club"])

        t.dm.tableAudio.hear(await t.dm.latestPartyMessages(inCampaign: t.code))
        XCTAssertEqual(t.output.played.count, 2, "Each roll plays once")
    }

    func testVolumeAndMixSettingsAreKeptOnThisPhone() {
        let output = RecordingSoundOutput()
        let audio = TableAudio(output: output, defaults: defaults)
        XCTAssertEqual(audio.effectsVolume, 0.7)
        audio.effectsVolume = 0.5
        audio.mixesWithOtherApps = false
        audio.play(SoundCue(action: .attack, name: "Dagger", actor: "Omi", outcome: .critical))
        XCTAssertEqual(output.played.map(\.name), ["attack-dagger", "stinger-critical"])
        XCTAssertEqual(output.played.first?.volume, 0.5)
        XCTAssertEqual(output.played.last?.volume ?? 0, 0.4, accuracy: 0.001, "The stinger sits under the main sound")
        XCTAssertEqual(output.mixesWithOtherApps, false)

        let reopened = TableAudio(output: RecordingSoundOutput(), defaults: defaults)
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
}
