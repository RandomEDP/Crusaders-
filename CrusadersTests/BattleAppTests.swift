import XCTest
import CrusadersKit
@testable import Crusaders

/// The DM's battles from the app's side: players roll initiative (in the app or with real dice typed in),
/// it lands in the DM's list and the party chat, and the DM rolls creature attacks.
@MainActor
final class BattleAppTests: XCTestCase {
    private func makeModel(_ directory: CampaignDirectory, chat: ChatService, roller: DiceRoller = .random) -> AppModel {
        AppModel(campaigns: CampaignManager(directory: directory, persistence: InMemoryCampaignPersistence()),
                 chat: CampaignChat(service: chat), diceRoller: roller)
    }

    private let goblin = Creature(id: "goblin", name: "Goblin", size: .small, type: .humanoid, armorClass: 15,
                                  hitPoints: 7, abilities: AbilityScores(dex: 14),
                                  actions: [CreatureFeature(name: "Scimitar", description: "Melee Weapon Attack: +4 to hit, reach 5 ft., one target. Hit: 5 (1d6 + 2) slashing damage.")])

    /// A DM with a fight going on (one goblin) and a player with a character in it.
    private func table(playerRoller: DiceRoller = .random) async throws -> (dm: AppModel, player: AppModel, code: String, hero: PlayerCharacter) {
        let directory = InMemoryCampaignDirectory()
        let chat = InMemoryChatService()
        let dm = makeModel(directory, chat: chat, roller: .sequence([10]))
        let player = makeModel(directory, chat: chat, roller: playerRoller)
        var draft = CharacterDraft.starter(catalog: player.rules)
        draft.name = "Thalia"
        let hero = try player.createCharacter(from: draft)
        let code = try await dm.createCampaign(name: "Tomb", yourName: "Dana").joinCode
        try await player.joinCampaign(code: code, yourName: "Sam", characterID: hero.id)
        await dm.campaigns.refresh()

        let folder = try await dm.campaigns.createBattleFolder(named: "Session 1", inCampaign: code)
        let encounter = try await dm.campaigns.addEncounter(named: "Ambush", toFolder: folder.id, inCampaign: code)
        try await dm.campaigns.addCreature(goblin, toEncounter: encounter, inFolder: folder.id, inCampaign: code)
        try await dm.campaigns.startFight(encounter, inFolder: folder.id, inCampaign: code, roller: dm.diceRoller)
        await player.campaigns.refresh(code: code)
        return (dm, player, code, hero)
    }

    func testThePlayerIsAskedToRollAndTheirRollJoinsTheListAndTheChat() async throws {
        let t = try await table(playerRoller: .sequence([13]))
        XCTAssertNotNil(t.player.needsInitiative(inCampaign: t.code))
        XCTAssertNil(t.dm.needsInitiative(inCampaign: t.code), "the DM doesn't roll for themselves")

        let bonus = try XCTUnwrap(t.player.initiativeBonus(inCampaign: t.code))
        XCTAssertEqual(bonus, t.player.sheet(for: t.hero.id, campaignCode: t.code)?.initiative)
        XCTAssertEqual(TableRollSession.plannedRequests(for: t.player.initiativeDice(inCampaign: t.code)).map(\.shorthand),
                       [DiceRequest.d20(purpose: "Initiative", bonus: bonus, mode: .normal).shorthand])

        let outcome = try await t.player.rollInitiative(inCampaign: t.code)
        XCTAssertTrue(outcome.text.hasPrefix("🎲 Thalia rolls initiative: \(13 + bonus)"), outcome.text)
        XCTAssertNil(t.player.needsInitiative(inCampaign: t.code))

        await t.dm.campaigns.refresh(code: t.code)
        let fight = try XCTUnwrap(t.dm.campaigns.campaign(code: t.code)?.activeFight)
        XCTAssertEqual(fight.combatant(id: t.player.campaigns.me.id)?.initiative, 13 + bonus)
        XCTAssertEqual(fight.combatant(id: fight.start.creatures[0].id.uuidString)?.initiative, 12, "goblin: 10 + 2")

        let latest = try XCTUnwrap(t.dm.campaigns.campaign(code: t.code))
        await t.dm.chat.load(.party, campaign: latest, viewer: t.dm.campaigns.me)
        XCTAssertEqual(t.dm.chat.messages(in: .party, campaign: latest, viewer: t.dm.campaigns.me).last?.text, outcome.text)
    }

    func testRollingInitiativeWithRealDiceUsesTheTypedNumber() async throws {
        let t = try await table()
        let dice = t.player.initiativeDice(inCampaign: t.code)
        let session = TableRollSession(dice)
        XCTAssertTrue(session.answer([17]))
        XCTAssertTrue(session.isComplete)
        let outcome = try await t.player.rollInitiative(inCampaign: t.code, roller: session.makeRoller())
        let bonus = t.player.initiativeBonus(inCampaign: t.code) ?? 0
        XCTAssertTrue(outcome.text.contains("\(17 + bonus)"), outcome.text)
        XCTAssertTrue(outcome.text.hasSuffix("🎲 Rolled at the table"), outcome.text)
        XCTAssertEqual(t.player.campaigns.campaign(code: t.code)?.activeFight?.combatant(id: t.player.campaigns.me.id)?.initiative,
                       17 + bonus)
    }

    func testTheDMRollsACreatureAttackAndSharesIt() async throws {
        let t = try await table()
        let scimitar = try XCTUnwrap(goblin.attackOptions.first)
        XCTAssertEqual(TableRollSession.plannedRequests(for: t.dm.creatureAttackDice(scimitar, mode: .advantage)).map(\.shorthand),
                       ["2d20 (keep the higher) + 4", "1d6 + 2"])
        let text = t.dm.rollCreatureAttack(scimitar, by: "Goblin", roller: .sequence([12, 4]))
        XCTAssertEqual(text, """
            ⚔️ Goblin attacks with Scimitar
            To hit: 16 (d20: 12 + 4)
            Damage: 6 slashing (1d6: [4] + 2)
            """)
        let outcome = await t.dm.shareInPartyChat(text, inCampaign: t.code)
        XCTAssertEqual(outcome.postedTo, "Tomb")
    }

    func testTheBattleScreenRemembersItsPane() {
        let model = makeModel(InMemoryCampaignDirectory(), chat: InMemoryChatService())
        XCTAssertEqual(model.battlePane(inCampaign: "1"), .battle)
        model.setBattlePane(.chat, inCampaign: "1")
        XCTAssertEqual(model.battlePane(inCampaign: "1"), .chat)
        XCTAssertEqual(model.battlePane(inCampaign: "2"), .battle)
    }

    func testTheCornerListReadsOutWhoseTurnItIs() throws {
        let start = FightStart(folderID: UUID(), encounterID: UUID(), name: "Ambush", creatures: [],
                               creatureInitiatives: [], playerIDs: [])
        let fight = Fight(start: start, combatants: [
            Combatant(id: "a", name: "Goblin", initiative: 15),
            Combatant(id: "b", name: "Thalia", player: CampaignMember(id: "b", name: "Sam"), initiative: 12),
            Combatant(id: "c", name: "Bram", player: CampaignMember(id: "c", name: "Lee"), initiative: nil)
        ])
        XCTAssertEqual(InitiativeCorner.spokenSummary(fight, rows: fight.cornerList()),
                       "Initiative, round 1: Goblin (now), Thalia. Waiting for Bram.")
    }
}
