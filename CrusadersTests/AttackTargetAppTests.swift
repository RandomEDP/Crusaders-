import XCTest
import CrusadersKit
@testable import Crusaders

/// Spino's playtest list: "Always roll in the app", one-tap creature rolls, attacks at a target described in the
/// party chat with no numbers, and creatures changed for one fight.
@MainActor
final class AttackTargetAppTests: XCTestCase {
    private func makeModel(_ directory: CampaignDirectory, chat: ChatService, roller: DiceRoller = .random) -> AppModel {
        AppModel(campaigns: CampaignManager(directory: directory, persistence: InMemoryCampaignPersistence()),
                 chat: CampaignChat(service: chat), diceRoller: roller)
    }

    private let goblin = Creature(id: "goblin", name: "Goblin", size: .small, type: .humanoid, armorClass: 15,
                                  hitPoints: 7, abilities: AbilityScores(dex: 14),
                                  actions: [CreatureFeature(name: "Scimitar", description: "Melee Weapon Attack: +4 to hit, reach 5 ft., one target. Hit: 5 (1d6 + 2) slashing damage.")])

    /// A DM with a fight going on (one goblin) and a player, Thalia, in it.
    private func table() async throws -> (dm: AppModel, player: AppModel, code: String, chat: InMemoryChatService) {
        let directory = InMemoryCampaignDirectory()
        let chat = InMemoryChatService()
        let dm = makeModel(directory, chat: chat, roller: .sequence([10]))
        let player = makeModel(directory, chat: chat)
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
        return (dm, player, code, chat)
    }

    private func goblinCombatant(_ model: AppModel, code: String) throws -> Combatant {
        let fight = try XCTUnwrap(model.campaigns.campaign(code: code)?.activeFight)
        return try XCTUnwrap(fight.combatants.first { $0.name == "Goblin" })
    }

    // MARK: Always roll in the app

    func testAlwaysRollInAppSkipsThePromptAndIsRemembered() async throws {
        let name = "AttackTargetAppTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        let settings = RollSettings(defaults: defaults)
        XCTAssertFalse(settings.alwaysRollInApp)
        let presenter = DialogPresenter(settings: settings)
        let club = AttackOption(id: "club", name: "Club", attackBonus: 3, damage: DamageDice(count: 1, sides: 4), damageType: "bludgeoning")

        // Ticking "Always roll in the app" on the prompt turns it on.
        let pending = Task { await presenter.rollDice("Club") { _ = club.roll(using: $0) } }
        var flow: DiceRollFlow?
        for _ in 0..<100 {
            if case .dice(let showing) = presenter.current { flow = showing; break }
            await Task.yield()
        }
        let prompt = try XCTUnwrap(flow)
        prompt.remembersInApp = true
        prompt.rollInApp()
        let first = await pending.value
        guard case .inApp? = first else { return XCTFail("Expected an in-app roll") }
        XCTAssertTrue(settings.alwaysRollInApp)
        XCTAssertTrue(RollSettings(defaults: defaults).alwaysRollInApp, "kept on the phone")

        // From then on there's no prompt at all.
        let next = await presenter.rollDice("Club") { _ = club.roll(using: $0) }
        guard case .inApp? = next else { return XCTFail("Expected an in-app roll") }
        XCTAssertNil(presenter.current)

        // Turned off again (Settings on the home screen), the prompt is back.
        settings.alwaysRollInApp = false
        let again = Task { await presenter.rollDice("Club") { _ = club.roll(using: $0) } }
        for _ in 0..<100 {
            if presenter.current != nil { break }
            await Task.yield()
        }
        XCTAssertNotNil(presenter.current)
        presenter.dismissCurrent()
        let cancelled = await again.value
        XCTAssertNil(cancelled)
    }

    // MARK: One-tap rolls

    func testRollsFollowTheSuggestedModeUntilTheDMPicksOne() async throws {
        let t = try await table()
        let code = t.code
        var goblin = try goblinCombatant(t.dm, code: code)
        XCTAssertEqual(t.dm.rollMode(for: goblin), .normal)
        XCTAssertEqual(t.dm.saveMode(for: goblin, ability: .dex), .normal)

        // Blinded suggests disadvantage on its attacks, and the one-tap roll uses it.
        let blinded = try XCTUnwrap(BattleCondition.standard.first { $0.name == "Blinded" })
        try await t.dm.campaigns.addCondition(blinded, rounds: nil, to: try XCTUnwrap(goblin.creature?.id), inCampaign: code)
        goblin = try goblinCombatant(t.dm, code: code)
        XCTAssertEqual(t.dm.rollMode(for: goblin), .disadvantage)

        // The DM's pick sticks (attacks and saves) until they go back to the suggestion.
        t.dm.battleRollModes[goblin.id] = .advantage
        XCTAssertEqual(t.dm.rollMode(for: goblin), .advantage)
        XCTAssertEqual(t.dm.saveMode(for: goblin, ability: .str), .advantage)
        t.dm.battleRollModes[goblin.id] = nil
        XCTAssertEqual(t.dm.rollMode(for: goblin), .disadvantage)
    }

    // MARK: Attack targets

    func testTheGoblinsTargetsAreThePartyFirst() async throws {
        let t = try await table()
        let goblin = try goblinCombatant(t.dm, code: t.code)
        var targets = t.dm.attackTargets(for: goblin, inCampaign: t.code)
        XCTAssertEqual(targets.map(\.name), ["Thalia"])
        XCTAssertTrue(targets[0].kind.isPlayer)

        // Once the player's phone reports their AC and hit points, the app knows whether it hits.
        _ = try await t.player.campaigns.reportStatus(maxHitPoints: 24, armorClass: 16, inCampaign: t.code)
        await t.dm.campaigns.refresh(code: t.code)
        targets = t.dm.attackTargets(for: goblin, inCampaign: t.code)
        XCTAssertEqual(targets.first?.armorClass, 16)
        XCTAssertEqual(targets.first?.hitPoints, 24)
    }

    func testAnAttackAtATargetIsDescribedWithoutNumbersAndTheDMCanDealTheDamage() async throws {
        let t = try await table()
        _ = try await t.player.campaigns.reportStatus(maxHitPoints: 24, armorClass: 16, inCampaign: t.code)
        await t.dm.campaigns.refresh(code: t.code)
        let goblin = try goblinCombatant(t.dm, code: t.code)
        let target = try XCTUnwrap(t.dm.attackTargets(for: goblin, inCampaign: t.code).first)
        let scimitar = try XCTUnwrap(self.goblin.attackOptions.first)

        // 14 + 4 = 18 hits AC 16 for 4 + 2 = 6 slashing.
        let results = t.dm.rollAttacks([scimitar], modes: [.normal], roller: .sequence([14, 4]))
        let report = t.dm.describeAttacks(results, by: "Goblin", multiattack: nil, at: target, pick: { _ in 0 })
        XCTAssertEqual(report.chatText, "⚔️ Goblin's scimitar bites deep into Thalia.", "a quarter of her hit points")
        XCTAssertTrue(report.text.contains("To hit: 18"), report.text)
        XCTAssertTrue(report.text.contains("→ Hit Thalia (AC 16): 6 slashing"), report.text)
        XCTAssertEqual(report.damage?.amount, 6)

        // Posting it shows the words in the party chat, and the box says so instead of offering to share the numbers.
        let words = try XCTUnwrap(report.chatText)
        let outcome = await t.dm.shareInPartyChat(words, inCampaign: t.code)
        XCTAssertNil(outcome.problem)
        t.dm.showBattleRoll(report.text, inCampaign: t.code, posted: true, damage: report.damage)
        XCTAssertTrue(t.dm.battleRollsPosted.contains(t.code))
        let campaign = try XCTUnwrap(t.dm.campaigns.campaign(code: t.code))
        await t.dm.chat.load(.party, campaign: campaign, viewer: t.dm.campaigns.me)
        let last = try XCTUnwrap(t.dm.chat.messages(in: .party, campaign: campaign, viewer: t.dm.campaigns.me).last?.text)
        XCTAssertEqual(last, words)
        XCTAssertNil(last.rangeOfCharacter(from: .decimalDigits))

        // One tap deals it to Thalia.
        try await t.dm.dealDamage(try XCTUnwrap(report.damage), inCampaign: t.code)
        XCTAssertNil(t.dm.battleRollTargets[t.code])
        let state = try XCTUnwrap(t.dm.campaigns.campaign(code: t.code)).combatState(of: t.player.campaigns.me.id)
        XCTAssertEqual(state.health(maxHitPoints: 24).current, 18)

        // A miss by a long way is described as one, and leaves nothing to deal.
        let wild = t.dm.describeAttacks(t.dm.rollAttacks([scimitar], modes: [.normal], roller: .sequence([2, 1])),
                                        by: "Goblin", multiattack: nil, at: target, pick: { _ in 0 })
        XCTAssertEqual(wild.chatText, "⚔️ Goblin swings wildly at Thalia and hits nothing but air.")
        XCTAssertNil(wild.damage)
        t.dm.clearBattleRoll(inCampaign: t.code)
        XCTAssertNil(t.dm.battleRolls[t.code])
        XCTAssertFalse(t.dm.battleRollsPosted.contains(t.code))
    }

    func testAnAllyAttackingTheGoblinDealsDamageToIt() async throws {
        let t = try await table()
        let fight = try XCTUnwrap(t.dm.campaigns.campaign(code: t.code)?.activeFight)
        let thalia = try XCTUnwrap(fight.combatants.first { $0.player != nil })
        let targets = t.dm.attackTargets(for: thalia, inCampaign: t.code)
        let goblin = try XCTUnwrap(targets.first)
        XCTAssertEqual(goblin.name, "Goblin")
        XCTAssertEqual(goblin.armorClass, 15)
        XCTAssertEqual(goblin.hitPoints, 7)
        XCTAssertTrue(goblin.isEnemy)

        let spear = AttackOption(id: "s", name: "Spear", attackBonus: 5, damage: DamageDice(count: 1, sides: 6, bonus: 3), damageType: "piercing")
        // 12 + 5 = 17 hits for 4 + 3 = 7: all the goblin has.
        let report = t.dm.describeAttacks(t.dm.rollAttacks([spear], modes: [.normal], roller: .sequence([12, 4])),
                                          by: "Sir Bram", multiattack: nil, at: goblin, pick: { _ in 0 })
        XCTAssertEqual(report.chatText, "⚔️ Sir Bram's spear runs Goblin through, and Goblin falls.")
        try await t.dm.dealDamage(try XCTUnwrap(report.damage), inCampaign: t.code)
        XCTAssertEqual(try goblinCombatant(t.dm, code: t.code).isDefeated, true)

        // Nobody left standing on the goblins' side: only Thalia's own side to pick from.
        XCTAssertFalse(t.dm.attackTargets(for: thalia, inCampaign: t.code).contains { $0.name == "Goblin" })
    }

    func testWithoutATargetTheRollIsTheSameAsBefore() async throws {
        let t = try await table()
        let scimitar = try XCTUnwrap(goblin.attackOptions.first)
        let results = t.dm.rollAttacks([scimitar], modes: [.normal], roller: .sequence([12, 4]))
        XCTAssertEqual(t.dm.untargetedText(results, by: "Goblin", multiattack: nil, atTable: false),
                       t.dm.rollCreatureAttack(scimitar, by: "Goblin", roller: .sequence([12, 4])))
        XCTAssertEqual(TableRollSession.plannedRequests(for: t.dm.attacksDice([scimitar, scimitar], modes: [.advantage, .normal]))
                        .map(\.shorthand),
                       ["2d20 (keep the higher) + 4", "1d6 + 2", "1d20 + 4", "1d6 + 2"])
    }

    func testAPlayerRunningAnAllyDoesntSeeTheEnemysAC() async throws {
        let t = try await table()
        let goblin = try goblinCombatant(t.dm, code: t.code)
        let target = AttackTarget(id: goblin.id, name: "Goblin", kind: .creature(try XCTUnwrap(goblin.creature?.id)),
                                  armorClass: 15, hitPoints: 7, isEnemy: true)
        let spear = AttackOption(id: "s", name: "Spear", attackBonus: 5, damage: DamageDice(count: 1, sides: 6), damageType: "piercing")
        let report = t.player.describeAttacks(t.player.rollAttacks([spear], modes: [.normal], roller: .sequence([3, 2])),
                                              by: "Sir Bram", multiattack: nil, at: target, showsArmorClass: false,
                                              pick: { _ in 0 })
        XCTAssertTrue(report.text.contains("→ Missed Goblin"), report.text)
        XCTAssertFalse(report.text.contains("AC 15"), report.text)
    }
}
