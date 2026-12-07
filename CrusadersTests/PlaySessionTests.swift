import XCTest
import CrusadersKit
@testable import Crusaders

/// A whole evening at the table, played through the app's model on three "phones" that share one campaign
/// directory and one chat service (the way iCloud joins real phones): a DM and two players.
///
/// Every step is something a person does in the app, in the order they'd do it, so a change that breaks one
/// feature for another (equipment for combat, custom items for potions, battles for rounds) shows up here even
/// when each feature's own tests still pass.
@MainActor
final class PlaySessionTests: XCTestCase {
    private var directory: InMemoryCampaignDirectory!
    private var chatService: InMemoryChatService!

    override func setUp() async throws {
        directory = InMemoryCampaignDirectory()
        chatService = InMemoryChatService()
    }

    private func phone(roller: DiceRoller = .random, persistence: CampaignPersistence = InMemoryCampaignPersistence()) -> AppModel {
        AppModel(campaigns: CampaignManager(directory: directory, persistence: persistence),
                 chat: CampaignChat(service: chatService), diceRoller: roller)
    }

    /// Types these numbers into the real-dice prompt for `dice`, one throw at a time, like a player would.
    private func typed(_ throwsTyped: [[Int]], for dice: @escaping (DiceRoller) -> Void,
                       file: StaticString = #filePath, line: UInt = #line) -> DiceRoller {
        let session = TableRollSession(dice)
        for numbers in throwsTyped {
            XCTAssertTrue(session.answer(numbers), "\(numbers) for \(String(describing: session.next))", file: file, line: line)
        }
        XCTAssertTrue(session.isComplete, "more dice asked for: \(String(describing: session.next))", file: file, line: line)
        return session.makeRoller()
    }

    private func partyChat(on phone: AppModel, code: String) async throws -> [ChatMessage] {
        let campaign = try XCTUnwrap(phone.campaigns.campaign(code: code))
        await phone.chat.load(.party, campaign: campaign, viewer: phone.campaigns.me)
        return phone.chat.messages(in: .party, campaign: campaign, viewer: phone.campaigns.me)
    }

    // MARK: - The session

    func testAWholeSessionFromCharacterCreationToALongRest() async throws {
        let dm = phone(roller: .sequence([10]))
        let sam = phone(roller: .sequence([4]))
        let ava = phone(roller: .sequence([3]))

        // Before the session: each player makes a character on their own phone.
        var fighter = CharacterDraft.starter(catalog: sam.rules)
        fighter.name = "Thalia"
        let thalia = try sam.createCharacter(from: fighter)

        var wizard = CharacterDraft(name: "Aria")
        wizard.selectRace("elf")
        wizard.selectClass("wizard")
        wizard.useStandardArray()
        let aria = try ava.createCharacter(from: wizard)
        ava.toggleSpell("magic-missile", for: aria.id)

        // The DM makes the campaign and reads out the code; both players join with their characters.
        let code = try await dm.createCampaign(name: "Night Below", yourName: "Dana").joinCode
        try await sam.joinCampaign(code: code, yourName: "Sam", characterID: thalia.id)
        try await ava.joinCampaign(code: code, yourName: "Ava", characterID: aria.id)
        await dm.campaigns.refresh()
        let samID = sam.campaigns.me.id
        let avaID = ava.campaigns.me.id
        let party = try XCTUnwrap(dm.campaigns.campaign(code: code))
        XCTAssertEqual(party.players.map { $0.character?.name }, ["Thalia", "Aria"])
        XCTAssertEqual(dm.campaigns.role(in: party), .dungeonMaster)
        XCTAssertEqual(sam.campaigns.role(in: party), .player)

        // The DM hands out gear, a homebrew potion copied from a Library one, and some gold.
        let library = dm.itemLibrary.catalog
        for (id, count) in [("chain-mail", 1), ("longsword", 1), ("shield", 1), ("potion-of-healing", 1), ("potion-of-speed", 1)] {
            try await dm.addItem(try XCTUnwrap(library.item(id: id), id), quantity: count, to: samID, inCampaign: code)
        }
        try await dm.addItem(try XCTUnwrap(library.item(id: "dagger")), quantity: 2, to: avaID, inCampaign: code)
        var trollBlood = CustomItems.copy(of: try XCTUnwrap(library.item(id: "potion-of-healing")))
        trollBlood.name = "Troll blood"
        trollBlood = try await dm.saveCustomItem(trollBlood, inCampaign: code)
        try await dm.addItem(trollBlood, quantity: 1, to: samID, inCampaign: code)
        try await dm.campaigns.giveCoins(5, of: .gp, to: samID, inCampaign: code)

        // Sam sees it all, and nobody else's.
        await sam.campaigns.refresh()
        let samsCampaign = try XCTUnwrap(sam.campaigns.campaign(code: code))
        XCTAssertEqual(Set(samsCampaign.inventory(of: samID).map(\.itemID)),
                       ["chain-mail", "longsword", "shield", "potion-of-healing", "potion-of-speed", trollBlood.id])
        XCTAssertEqual(samsCampaign.purse(of: samID), CoinPurse([.gp: 5]))
        XCTAssertNil(sam.itemLibrary.catalog.item(id: trollBlood.id), "the homebrew potion never goes in the Library")

        // Sam suits up. The sheet's AC follows the armour and shield, and the DM's screen gets the new AC.
        let unarmoured = try XCTUnwrap(sam.sheet(for: thalia.id, campaignCode: code)).armorClass
        try await sam.equip("chain-mail", in: .armour, for: samID, inCampaign: code)
        try await sam.equip("longsword", in: .mainHand, for: samID, inCampaign: code)
        try await sam.equip("shield", in: .shield, for: samID, inCampaign: code)
        var sheet = try XCTUnwrap(sam.sheet(for: thalia.id, campaignCode: code))
        XCTAssertEqual(sheet.armorClass, 18, "chain mail 16 + shield 2 (was \(unarmoured))")
        await sam.reportStatus(inCampaign: code)
        await dm.campaigns.refresh()
        let report = try XCTUnwrap(dm.campaigns.campaign(code: code)?.combatState(of: samID).lastReport)
        XCTAssertEqual(report.armorClass, 18)
        XCTAssertEqual(report.maxHitPoints, sheet.maxHitPoints)

        // Sam swings the longsword with real dice: a 15 to hit and a 6 on the d8.
        let longsword = try XCTUnwrap(sheet.attackOptions.first { $0.name == "Longsword" })
        let swing = sam.attackDice(longsword, characterID: thalia.id, campaignCode: code)
        XCTAssertEqual(TableRollSession.plannedRequests(for: swing).map(\.diceText), ["1d20", "1d8"])
        let attack = try await sam.rollAttack(longsword, characterID: thalia.id, campaignCode: code,
                                              roller: typed([[15], [6]], for: swing))
        XCTAssertEqual(attack.postedTo, "Night Below")
        XCTAssertTrue(attack.text.contains("(d20: 15"), attack.text)
        XCTAssertTrue(attack.text.hasSuffix("🎲 Rolled at the table"), attack.text)

        // Ava casts Magic Missile in the app, spending a level 1 slot.
        let missile = try XCTUnwrap(ava.rules.spells(ids: ["magic-missile"]).first)
        let slotsBefore = try XCTUnwrap(ava.sheet(for: aria.id, campaignCode: code)).spellSlotsLeft(atLevel: 1)
        let cast = try await ava.castSpell(missile, slotLevel: 1, characterID: aria.id, campaignCode: code)
        XCTAssertEqual(cast.postedTo, "Night Below")
        XCTAssertEqual(ava.sheet(for: aria.id, campaignCode: code)?.spellSlotsLeft(atLevel: 1), slotsBefore - 1)

        // Everyone at the table sees both rolls in the party chat, in order.
        for phone in [dm, sam, ava] {
            let texts = try await partyChat(on: phone, code: code).map(\.text)
            XCTAssertEqual(Array(texts.suffix(2)), [attack.text, cast.text])
        }

        // The DM whispers to Sam. Ava can't open Sam's private chat or see it in her list.
        let latest = try XCTUnwrap(dm.campaigns.campaign(code: code))
        try await dm.chat.send("You hear a voice in your head.", narration: true, in: .whisper(playerID: samID),
                               campaign: latest, as: dm.campaigns.me)
        let samView = try XCTUnwrap(sam.campaigns.campaign(code: code))
        await sam.chat.load(.whisper(playerID: samID), campaign: samView, viewer: sam.campaigns.me)
        XCTAssertEqual(sam.chat.messages(in: .whisper(playerID: samID), campaign: samView, viewer: sam.campaigns.me).map(\.text),
                       ["You hear a voice in your head."])
        let avaView = try XCTUnwrap(ava.campaigns.campaign(code: code))
        XCTAssertFalse(avaView.chatChannels(for: avaID).contains(.whisper(playerID: samID)))
        await ava.chat.load(.whisper(playerID: samID), campaign: avaView, viewer: ava.campaigns.me)
        XCTAssertTrue(ava.chat.messages(in: .whisper(playerID: samID), campaign: avaView, viewer: ava.campaigns.me).isEmpty)
        do {
            try await ava.chat.send("Let me in", in: .whisper(playerID: samID), campaign: avaView, as: ava.campaigns.me)
            XCTFail("a player can't write in someone else's private chat")
        } catch {
            XCTAssertEqual(error as? ChatError, .notAllowed)
        }

        // Ambush! The DM plans a fight with two goblins and starts it. The goblins roll 10 + 2.
        let goblin = try XCTUnwrap(dm.creatureLibrary.catalog.creature(id: "goblin"))
        let folder = try await dm.campaigns.createBattleFolder(named: "Session 1", inCampaign: code)
        let ambush = try await dm.campaigns.addEncounter(named: "Ambush", toFolder: folder.id, inCampaign: code)
        try await dm.campaigns.addCreature(goblin, count: 2, toEncounter: ambush, inFolder: folder.id, inCampaign: code)
        try await dm.campaigns.startFight(ambush, inFolder: folder.id, inCampaign: code, roller: dm.diceRoller)
        XCTAssertEqual(dm.campaigns.campaign(code: code)?.activeFight?.waiting.count, 2, "both players still to roll")

        // Each player's phone asks for initiative once. Sam rolls a real 18; Ava lets the app roll.
        await sam.campaigns.refresh(code: code)
        await ava.campaigns.refresh(code: code)
        XCTAssertNotNil(sam.needsInitiative(inCampaign: code))
        XCTAssertNil(dm.needsInitiative(inCampaign: code))
        let samBonus = try XCTUnwrap(sam.initiativeBonus(inCampaign: code))
        try await sam.rollInitiative(inCampaign: code, roller: typed([[18]], for: sam.initiativeDice(inCampaign: code)))
        try await ava.rollInitiative(inCampaign: code)
        XCTAssertNil(sam.needsInitiative(inCampaign: code))
        XCTAssertNil(ava.needsInitiative(inCampaign: code))

        await dm.campaigns.refresh(code: code)
        var fight = try XCTUnwrap(dm.campaigns.campaign(code: code)?.activeFight)
        XCTAssertTrue(fight.waiting.isEmpty)
        XCTAssertEqual(fight.combatant(id: samID)?.initiative, 18 + samBonus)
        XCTAssertEqual(fight.current?.name, "Thalia", "the highest roll goes first")
        XCTAssertEqual(fight.ranked.count, 4)

        // The DM runs a full round of turns; wrapping to the top starts round 2 and moves the campaign on a round.
        let roundBefore = try XCTUnwrap(dm.campaigns.campaign(code: code)).round
        for _ in 0..<4 { try await dm.campaigns.nextTurn(inCampaign: code) }
        fight = try XCTUnwrap(dm.campaigns.campaign(code: code)?.activeFight)
        XCTAssertEqual(fight.round, 2)
        XCTAssertEqual(fight.current?.name, "Thalia")
        XCTAssertEqual(dm.campaigns.campaign(code: code)?.round, roundBefore + 1)

        // A goblin hits Thalia for 9 (the DM deals it), and Sam's sheet shows it.
        try await dm.campaigns.dealDamage(9, type: .slashing, to: samID, inCampaign: code)
        await sam.campaigns.refresh(code: code)
        sheet = try XCTUnwrap(sam.sheet(for: thalia.id, campaignCode: code))
        XCTAssertEqual(sheet.health.current, sheet.maxHitPoints - 9)

        // The party cuts both goblins down; the fight is won and worth their XP.
        for creature in fight.start.creatures {
            try await dm.campaigns.changeCreatureHitPoints(creature.id, by: -creature.maxHitPoints, inCampaign: code)
        }
        fight = try XCTUnwrap(dm.campaigns.campaign(code: code)?.activeFight)
        XCTAssertTrue(fight.allCreaturesDefeated)
        XCTAssertEqual(fight.experience(catalog: dm.creatureLibrary.catalog), 2 * goblin.experience)
        XCTAssertEqual(fight.turnOrder.map(\.name).sorted(), ["Aria", "Thalia"], "defeated goblins lose their turns")
        try await dm.campaigns.endFight(inCampaign: code)
        XCTAssertNil(dm.campaigns.campaign(code: code)?.activeFight)

        // After the fight Sam drinks the DM's Troll blood. It heals like the potion it was copied from,
        // and the real-dice prompt asks for its 2d4 just like for a Library potion.
        await sam.campaigns.refresh(code: code)
        let trollDice = sam.potionDice(trollBlood.id, named: "Troll blood", inCampaign: code)
        XCTAssertEqual(TableRollSession.plannedRequests(for: trollDice).map(\.shorthand), ["2d4 + 2"])
        try await sam.usePotion(trollBlood.id, for: samID, inCampaign: code, roller: typed([[5]], for: trollDice))
        sheet = try XCTUnwrap(sam.sheet(for: thalia.id, campaignCode: code))
        XCTAssertEqual(sheet.health.current, min(sheet.maxHitPoints, sheet.maxHitPoints - 9 + 7), "5 + 2 healed")
        XCTAssertFalse(sam.campaigns.campaign(code: code)!.inventory(of: samID).contains { $0.itemID == trollBlood.id },
                       "drunk")

        // Then a potion of speed: +2 AC and double speed for 10 rounds.
        let speedBefore = sheet.speed
        try await sam.usePotion("potion-of-speed", for: samID, inCampaign: code)
        sheet = try XCTUnwrap(sam.sheet(for: thalia.id, campaignCode: code))
        XCTAssertEqual(sheet.armorClass, 20)
        XCTAssertEqual(sheet.speed, speedBefore * 2)
        XCTAssertEqual(sheet.activeEffects.count, 1)
        XCTAssertTrue(sheet.activeEffects.first?.name.localizedCaseInsensitiveContains("speed") == true)

        // A minute passes (the DM moves 10 rounds on) and the potion wears off on Sam's phone.
        await dm.campaigns.refresh(code: code)
        try await dm.campaigns.advanceRounds(PotionEffect.minute, inCampaign: code)
        await sam.campaigns.refresh(code: code)
        sheet = try XCTUnwrap(sam.sheet(for: thalia.id, campaignCode: code))
        XCTAssertTrue(sheet.activeEffects.isEmpty)
        XCTAssertEqual(sheet.armorClass, 18)
        XCTAssertEqual(sheet.speed, speedBefore)

        // Sam pays the innkeeper 2 sp from the 5 gp, and gets change.
        try await sam.campaigns.spend(Cost(amount: 2, coin: .sp), for: samID, inCampaign: code)
        await dm.campaigns.refresh(code: code)
        XCTAssertEqual(dm.campaigns.campaign(code: code)?.purse(of: samID), CoinPurse([.gp: 4, .sp: 98]))
        do {
            try await ava.campaigns.spend(Cost(amount: 1, coin: .cp), for: samID, inCampaign: code)
            XCTFail("Ava can't spend Sam's coins")
        } catch {
            XCTAssertEqual(error as? CoinError, .notYourPurse)
        }

        // The night ends with a long rest: the DM's restores Thalia's hit points; Ava's sheet rest brings her slot back.
        try await dm.campaigns.dealDamage(3, to: samID, inCampaign: code)
        try await dm.campaigns.longRest(samID, inCampaign: code)
        await sam.campaigns.refresh(code: code)
        sheet = try XCTUnwrap(sam.sheet(for: thalia.id, campaignCode: code))
        XCTAssertEqual(sheet.health.current, sheet.maxHitPoints)
        ava.updateCharacter(aria.id) { $0.rest(long: true) }
        XCTAssertEqual(ava.sheet(for: aria.id, campaignCode: code)?.spellSlotsLeft(atLevel: 1), slotsBefore)
    }

    // MARK: - Smaller journeys across features

    /// Closing the app and opening it again keeps who you are and every campaign, so the DM is still the DM.
    func testRelaunchingKeepsYourCampaignsAndYourRole() async throws {
        let saved = InMemoryCampaignPersistence()
        let dm = phone(persistence: saved)
        let code = try await dm.createCampaign(name: "Night Below", yourName: "Dana").joinCode
        let dmID = dm.campaigns.me.id

        let relaunched = phone(persistence: saved)
        XCTAssertEqual(relaunched.campaigns.me.id, dmID)
        XCTAssertEqual(relaunched.campaigns.me.name, "Dana")
        let campaign = try XCTUnwrap(relaunched.campaigns.campaign(code: code))
        XCTAssertEqual(relaunched.campaigns.role(in: campaign), .dungeonMaster)
        try await relaunched.campaigns.advanceRounds(1, inCampaign: code)
    }

    /// A player who joins while a fight is already going can still roll initiative and get a turn.
    func testAPlayerWhoJoinsMidFightIsAskedForInitiative() async throws {
        let dm = phone(roller: .sequence([10]))
        let early = phone()
        let late = phone()
        for (model, name) in [(early, "Thalia"), (late, "Bram")] {
            var draft = CharacterDraft.starter(catalog: model.rules)
            draft.name = name
            _ = try model.createCharacter(from: draft)
        }
        let code = try await dm.createCampaign(name: "Night Below", yourName: "Dana").joinCode
        try await early.joinCampaign(code: code, yourName: "Sam", characterID: early.roster.characters[0].id)
        await dm.campaigns.refresh()
        let folder = try await dm.campaigns.createBattleFolder(named: "Session 1", inCampaign: code)
        let ambush = try await dm.campaigns.addEncounter(named: "Ambush", toFolder: folder.id, inCampaign: code)
        try await dm.campaigns.addCreature(try XCTUnwrap(dm.creatureLibrary.catalog.creature(id: "goblin")),
                                           toEncounter: ambush, inFolder: folder.id, inCampaign: code)
        try await dm.campaigns.startFight(ambush, inFolder: folder.id, inCampaign: code, roller: dm.diceRoller)

        try await late.joinCampaign(code: code, yourName: "Bo", characterID: late.roster.characters[0].id)
        XCTAssertNotNil(late.needsInitiative(inCampaign: code), "the latecomer should be asked to roll")
        try await late.rollInitiative(inCampaign: code)
        await dm.campaigns.refresh(code: code)
        XCTAssertNotNil(dm.campaigns.campaign(code: code)?.activeFight?.combatant(id: late.campaigns.me.id)?.initiative)
    }

    /// Levelling up between fights raises max HP; the campaign screen reports it again so the DM's numbers
    /// stay right (it used to report only after inventory or equipment changes).
    func testALevelUpIsReportedToTheDM() async throws {
        let dm = phone()
        let sam = phone(roller: .sequence([6]))
        var draft = CharacterDraft.starter(catalog: sam.rules)
        draft.name = "Thalia"
        let thalia = try sam.createCharacter(from: draft)
        let code = try await dm.createCampaign(name: "Night Below", yourName: "Dana").joinCode
        try await sam.joinCampaign(code: code, yourName: "Sam", characterID: thalia.id)
        XCTAssertNil(dm.statusToReport(inCampaign: code), "the DM has no character to report")
        let before = try XCTUnwrap(sam.statusToReport(inCampaign: code))
        await sam.reportStatus(inCampaign: code)

        try sam.addExperience(300, to: thalia.id)
        let after = try XCTUnwrap(sam.statusToReport(inCampaign: code))
        XCTAssertGreaterThan(after[0], before[0], "level 2 has more hit points")
        await sam.reportStatus(inCampaign: code)
        await dm.campaigns.refresh()
        XCTAssertEqual(dm.campaigns.campaign(code: code)?.combatState(of: sam.campaigns.me.id).lastReport?.maxHitPoints, after[0])
    }

    // MARK: - Fixes from the QA pass

    func testDMRestsAndFightXPReachThePlayersSheetOnce() async throws {
        let dm = phone()
        let sam = phone()
        var draft = CharacterDraft.starter(catalog: sam.rules)
        draft.name = "Thalia"
        let thalia = try sam.createCharacter(from: draft)
        let code = try await dm.createCampaign(name: "Night Below", yourName: "Dana").joinCode
        try await sam.joinCampaign(code: code, yourName: "Sam", characterID: thalia.id)
        await dm.campaigns.refresh()

        // Sam has used up a spell slot and a hit die.
        sam.updateCharacter(thalia.id) { hero in
            hero.spellSlotsUsed[0] = 1
            try? hero.spendHitDice(1)
        }
        try await dm.campaigns.awardExperience(600, inCampaign: code)
        try await dm.campaigns.longRest(sam.campaigns.me.id, inCampaign: code)

        await sam.campaigns.refresh()
        let notes = sam.applyCampaignEvents(inCampaign: code)
        XCTAssertEqual(notes.count, 2)
        XCTAssertTrue(notes[0].contains("600 XP"), notes[0])
        XCTAssertTrue(notes[1].contains("long rest"), notes[1])
        let rested = try XCTUnwrap(sam.character(id: thalia.id))
        XCTAssertEqual(rested.experiencePoints, 600)
        XCTAssertEqual(rested.level, 2)
        XCTAssertEqual(rested.spellSlotsUsed[0], 0)
        XCTAssertEqual(rested.hitDiceUsed, 0)
        XCTAssertTrue(sam.applyCampaignEvents(inCampaign: code).isEmpty, "each award and rest counts once")

        // The level-up reaches the DM's party list too.
        _ = try await sam.campaigns.updateCharacter(rested, inCampaign: code)
        await dm.campaigns.refresh()
        XCTAssertEqual(dm.campaigns.campaign(code: code)?.player(id: sam.campaigns.me.id)?.character?.summary, rested.summary)
    }

    func testAShortRestSpendsHitDiceAndHealsInTheCampaign() async throws {
        let dm = phone()
        let sam = phone()
        var draft = CharacterDraft.starter(catalog: sam.rules)
        draft.name = "Thalia"
        let thalia = try sam.createCharacter(from: draft)
        let code = try await dm.createCampaign(name: "Night Below", yourName: "Dana").joinCode
        try await sam.joinCampaign(code: code, yourName: "Sam", characterID: thalia.id)
        await dm.campaigns.refresh()
        let samID = sam.campaigns.me.id
        try await dm.campaigns.dealDamage(8, to: samID, inCampaign: code)
        await sam.campaigns.refresh()

        let con = try XCTUnwrap(sam.sheet(for: thalia.id)).modifier(.con)
        let outcome = try await sam.spendHitDice(1, characterID: thalia.id, campaignCode: code, roller: .sequence([5]))
        XCTAssertTrue(outcome.text.contains("regains \(5 + con) HP"), outcome.text)
        XCTAssertEqual(sam.character(id: thalia.id)?.hitDiceRemaining, 0)
        let health = sam.campaigns.campaign(code: code)?.combatState(of: samID).health(maxHitPoints: 100)
        XCTAssertEqual(health?.current, 100 - 8 + 5 + con)
        do {
            _ = try await sam.spendHitDice(1, characterID: thalia.id, campaignCode: code, roller: .sequence([5]))
            XCTFail("no hit dice left")
        } catch {
            XCTAssertEqual(error as? CharacterError, .noHitDiceLeft)
        }

        // A long rest on the sheet heals in the campaign too, and isn't applied a second time.
        await sam.rest(long: true, characterID: thalia.id)
        XCTAssertEqual(sam.campaigns.campaign(code: code)?.combatState(of: samID).health(maxHitPoints: 100).current, 100)
        XCTAssertEqual(sam.character(id: thalia.id)?.hitDiceRemaining, 1)
        XCTAssertTrue(sam.applyCampaignEvents(inCampaign: code).isEmpty)
    }

    func testLeavingAndDeletingCampaigns() async throws {
        let dm = phone()
        let sam = phone()
        let thalia = try sam.createCharacter(from: { var d = CharacterDraft.starter(catalog: sam.rules); d.name = "Thalia"; return d }())
        let code = try await dm.createCampaign(name: "Night Below", yourName: "Dana").joinCode
        try await sam.joinCampaign(code: code, yourName: "Sam", characterID: thalia.id)
        try await sam.campaigns.leaveCampaign(code: code)
        XCTAssertTrue(sam.campaigns.campaigns.isEmpty)
        await dm.campaigns.refresh()
        XCTAssertEqual(dm.campaigns.campaign(code: code)?.players.count, 0)

        try await sam.joinCampaign(code: code, yourName: "Sam", characterID: thalia.id)
        try await dm.campaigns.deleteCampaign(code: code)
        await sam.campaigns.refresh()
        XCTAssertTrue(sam.campaigns.campaigns.isEmpty)
        XCTAssertEqual(sam.campaigns.endedCampaigns, ["Night Below"])
    }

    /// Spino (2026-12-07): every rest a player takes shows in the party chat, and rests the mount the DM handed them.
    /// Only the DM gives a player's uses back, and the player's phone applies it once.
    func testRestsArePostedInThePartyChatAndRestControlledMounts() async throws {
        let dm = phone()
        let sam = phone()
        var draft = CharacterDraft.starter(catalog: sam.rules)
        draft.name = "Thalia"
        let thalia = try sam.createCharacter(from: draft)
        let code = try await dm.createCampaign(name: "Night Below", yourName: "Dana").joinCode
        try await sam.joinCampaign(code: code, yourName: "Sam", characterID: thalia.id)
        await dm.campaigns.refresh()
        let samID = sam.campaigns.me.id
        let gallop = CreatureFeature(name: "Gallop", description: "", usesPerRest: 2, shortRestRegain: 1)
        let horse = Creature(id: "custom-horse", name: "Horse", size: .large, type: .beast, hitPoints: 13, bonusActions: [gallop])
        let mount = try await dm.campaigns.giveMount(horse, named: "Thunder", controlledBy: samID, inCampaign: code)
        await sam.campaigns.refresh()
        try await sam.campaigns.useMountFeature(gallop, of: mount.id, inCampaign: code)
        try await sam.campaigns.useMountFeature(gallop, of: mount.id, inCampaign: code)

        await sam.rest(long: false, characterID: thalia.id)
        await dm.campaigns.refresh()
        XCTAssertEqual(dm.campaigns.campaign(code: code)?.mount(id: mount.id)?.usesLeft(of: gallop), 1)
        var texts = try await partyChat(on: dm, code: code).map(\.text)
        XCTAssertTrue(texts.contains("🏕️ Thalia took a short rest with Thunder."), "\(texts)")

        await sam.rest(long: true, characterID: thalia.id)
        await dm.campaigns.refresh()
        XCTAssertEqual(dm.campaigns.campaign(code: code)?.mount(id: mount.id)?.usesLeft(of: gallop), 2)
        texts = try await partyChat(on: dm, code: code).map(\.text)
        XCTAssertTrue(texts.contains("🏕️ Thalia took a long rest with Thunder."), "\(texts)")

        // Resting just the mount from its page is posted too.
        try await sam.restCreatures(.shortRest, holderID: mount.id.uuidString, name: "Thunder", inCampaign: code)
        texts = try await partyChat(on: dm, code: code).map(\.text)
        XCTAssertTrue(texts.contains("🏕️ Thalia gave Thunder a short rest."), "\(texts)")

        // The DM gives back a use of an ability the player's phone reported, and the phone applies it once.
        sam.updateCharacter(thalia.id) { hero in
            hero.resources = [CharacterResource(name: "Second Wind", uses: 1, used: 1)]
        }
        await sam.reportUses(inCampaign: code)
        await dm.campaigns.refresh()
        let report = try XCTUnwrap(dm.campaigns.campaign(code: code)?.usesReport(of: samID))
        let secondWind = try XCTUnwrap(report.resources.first)
        XCTAssertEqual(secondWind.left, 0)
        try await dm.campaigns.giveBackUse(.resource(secondWind), to: samID, inCampaign: code)
        await sam.campaigns.refresh()
        XCTAssertEqual(sam.applyCampaignEvents(inCampaign: code), ["You got back one Second Wind."])
        XCTAssertEqual(sam.character(id: thalia.id)?.resources.first?.remaining, 1)
        XCTAssertTrue(sam.applyCampaignEvents(inCampaign: code).isEmpty)
    }
}
