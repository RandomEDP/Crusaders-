import XCTest
@testable import CrusadersKit

private let goblin = Creature(id: "goblin", name: "Goblin", size: .small, type: .humanoid, armorClass: 15,
                              hitPoints: 7, hitDice: "2d6", abilities: AbilityScores(str: 8, dex: 14, con: 10, int: 10, wis: 8, cha: 8),
                              challengeRating: 0.25)

private func npc(_ name: String, id: String? = nil) -> Creature {
    var creature = Creature.newNPC(id: id ?? "custom-" + name.lowercased().replacingOccurrences(of: " ", with: "-"))
    creature.name = name
    creature.challengeRating = 2
    return creature
}

/// NPCs in Library > Custom creatures: their own section, saved as a flag in the creature's payload.
@MainActor
final class NPCCreatureTests: XCTestCase {
    func testANewNPCIsAnArmedHumanoidMarkedAsAnNPC() {
        let bram = npc("Sir Bram")
        XCTAssertTrue(bram.isNPC)
        XCTAssertTrue(bram.isCustom)
        XCTAssertEqual(bram.type, .humanoid)
        XCTAssertEqual(bram.categoryTitle, "NPC")
        XCTAssertFalse(bram.attackOptions.isEmpty, "starts with a weapon to roll")
        XCTAssertFalse(Creature.newCustom().isNPC)
    }

    func testTheNPCFlagRoundTripsAndOlderPayloadsHaveNone() throws {
        let bram = npc("Sir Bram")
        let decoded = try JSONDecoder().decode(Creature.self, from: JSONEncoder().encode(bram))
        XCTAssertTrue(decoded.isNPC)

        var json = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(bram)) as? [String: Any])
        json["npc"] = nil
        let old = try JSONDecoder().decode(Creature.self, from: JSONSerialization.data(withJSONObject: json))
        XCTAssertFalse(old.isNPC)
        // A plain creature doesn't write the flag at all.
        let plain = try XCTUnwrap(String(data: JSONEncoder().encode(Creature.newCustom()), encoding: .utf8))
        XCTAssertFalse(plain.contains("\"npc\""))
    }

    func testAnNPCIsNeverAlsoAMount() {
        var both = npc("Horse Lord")
        both.mount = .default
        XCTAssertFalse(both.isNPC)
        XCTAssertEqual(both.categoryTitle, "Mount")
        both.isNPC = false
        XCTAssertNil(both.npc)
    }

    func testValidationKeepsNPCsOutOfCategoriesAndOffSRDCreatures() throws {
        var bram = npc("Sir Bram")
        bram.category = "NPC ally"
        let valid = try CreatureValidator.validated(bram)
        XCTAssertTrue(valid.isNPC)
        XCTAssertNil(valid.category, "NPCs have their own section")

        var mount = npc("Warhorse")
        mount.mount = .default
        XCTAssertNil(try CreatureValidator.validated(mount).npc)

        var srd = goblin
        srd.npc = true
        XCTAssertNil(try CreatureValidator.validated(srd).npc, "only the creator's own creatures are NPCs")
    }

    func testNPCsHaveTheirOwnSectionAndLeaveTheCategories() {
        var raptor = Creature.newCustom(id: "custom-raptor", category: "Dinosaurs")
        raptor.name = "Raptor"
        let catalog = CreatureCatalog(baseCreatures: [goblin], entries: [npc("Sir Bram"), npc("Mira"), raptor])
        XCTAssertEqual(catalog.customNPCs().map(\.name), ["Mira", "Sir Bram"])
        XCTAssertEqual(catalog.customNPCs(matching: "bram").map(\.name), ["Sir Bram"])
        XCTAssertEqual(catalog.customSections().map(\.title), ["Dinosaurs"])
        XCTAssertEqual(catalog.customCreatures(in: nil), [])
        // Fights and the campaign library still find them.
        XCTAssertTrue(catalog.sections(matching: "mira").flatMap(\.creatures).contains { $0.name == "Mira" })
    }

    func testTheFightPickerListsNPCsFirstAndOnlyOnce() {
        var raptor = Creature.newCustom(id: "custom-raptor", category: "Dinosaurs")
        raptor.name = "Raptor"
        let catalog = CreatureCatalog(baseCreatures: [goblin], entries: [npc("Sir Bram"), npc("Mira"), raptor])
        let all = catalog.fightPicker()
        XCTAssertEqual(all.npcs.map(\.name), ["Mira", "Sir Bram"])
        XCTAssertEqual(all.others.map(\.name), ["Goblin", "Raptor"], "NPCs aren't listed again with the creatures")
        let searched = catalog.fightPicker(matching: "bram")
        XCTAssertEqual(searched.npcs.map(\.name), ["Sir Bram"])
        XCTAssertEqual(searched.others, [])
        XCTAssertEqual(catalog.fightPicker(matching: "gob").npcs, [])
    }
}

/// NPCs as enemies: against the party, run by the DM, counted toward winning and XP like any creature.
@MainActor
final class NPCEnemyTests: XCTestCase {
    func testAnNPCCanBeAddedAgainstTheParty() {
        var encounter = Encounter(name: "Betrayal")
        encounter.add(npc("Sir Bram"))
        encounter.add(npc("Mira"), count: 2)
        XCTAssertEqual(encounter.enemies.map(\.name), ["Sir Bram", "Mira 1", "Mira 2"])
        XCTAssertEqual(encounter.allies, [])
        XCTAssertFalse(encounter.enemies.contains(where: \.isAlly))
    }

    func testAnEnemyNPCCountsTowardWinningAndExperience() {
        var encounter = Encounter(name: "Betrayal")
        encounter.add(npc("Sir Bram"))
        let start = FightStart.rolling(encounter, folderID: UUID(), playerIDs: [], roller: .sequence([10]))
        let standing = Combatant(id: "b", name: "Sir Bram", creature: start.creatures[0], initiative: 12, hitPoints: 5)
        XCTAssertFalse(Fight(start: start, combatants: [standing]).allCreaturesDefeated, "Sir Bram is still up")
        let down = Combatant(id: "b", name: "Sir Bram", creature: start.creatures[0], initiative: 12, hitPoints: 0)
        let fight = Fight(start: start, combatants: [down])
        XCTAssertTrue(fight.allCreaturesDefeated)
        let catalog = CreatureCatalog(baseCreatures: [goblin], entries: [npc("Sir Bram")])
        XCTAssertEqual(fight.experience(catalog: catalog), 450, "a CR 2 NPC's XP")
    }

    func testAFightWithOnlyAnEnemyNPCStartsAndOnlyTheDMRunsThem() async throws {
        let table = AllyTable()
        try await table.setUp()
        let folder = try await table.dm.createBattleFolder(named: "Session 1", inCampaign: table.code)
        let encounter = try await table.dm.addEncounter(named: "Betrayal", toFolder: folder.id, inCampaign: table.code)
        try await table.dm.addCreature(npc("Sir Bram"), toEncounter: encounter, inFolder: folder.id, inCampaign: table.code)
        try await table.dm.startFight(encounter, inFolder: folder.id, inCampaign: table.code, roller: .sequence([10]))
        let fight = try XCTUnwrap(table.dmCampaign.activeFight)
        let bram = try XCTUnwrap(fight.combatants.first { $0.name == "Sir Bram" })
        XCTAssertFalse(bram.isAlly)
        XCTAssertEqual(fight.allies, [])
        let bramID = try XCTUnwrap(bram.creature?.id)

        await table.player1.refresh()
        await assertThrows(BattleError.onlyDungeonMaster) {
            try await table.player1.changeCreatureHitPoints(bramID, by: -3, inCampaign: table.code)
        }
        await assertThrows(BattleError.notInFight) {
            try await table.dm.giveAllyControl(bramID, to: "p1", inCampaign: table.code)
        }
    }

    private func assertThrows<E: Error & Equatable>(
        _ expected: E,
        file: StaticString = #filePath,
        line: UInt = #line,
        _ body: () async throws -> Any
    ) async {
        do {
            _ = try await body()
            XCTFail("expected \(expected)", file: file, line: line)
        } catch {
            XCTAssertEqual(error as? E, expected, file: file, line: line)
        }
    }
}

/// NPC allies in battle folders: on the players' side, not counted as enemies.
final class NPCAllyEncounterTests: XCTestCase {
    func testAlliesAreAddedOnThePlayersSide() {
        var encounter = Encounter(name: "Ambush")
        encounter.add(goblin, count: 2)
        encounter.add(npc("Sir Bram"), asAlly: true)
        XCTAssertEqual(encounter.enemies.map(\.name), ["Goblin 1", "Goblin 2"])
        XCTAssertEqual(encounter.allies.map(\.name), ["Sir Bram"])
        XCTAssertTrue(encounter.allies.allSatisfy(\.isAlly))
        XCTAssertEqual(encounter.summary, "2 × Goblin · Allies: Sir Bram")

        var friendly = Encounter(name: "Escort")
        friendly.add(npc("Mira"), count: 2, asAlly: true)
        XCTAssertEqual(friendly.allies.map(\.name), ["Mira 1", "Mira 2"])
        XCTAssertEqual(friendly.summary, "No enemies yet · Allies: 2 × Mira")
    }

    func testOldFoldersWithoutTheAllyFlagReadAsEnemies() throws {
        let enemy = BattleCreature(goblin)
        XCTAssertNil(enemy.ally)
        let json = try XCTUnwrap(String(data: JSONEncoder().encode(enemy), encoding: .utf8))
        XCTAssertFalse(json.contains("ally"))
        let ally = BattleCreature(npc("Sir Bram"), isAlly: true)
        XCTAssertTrue(try JSONDecoder().decode(BattleCreature.self, from: JSONEncoder().encode(ally)).isAlly)
    }

    func testAlliesDontCountTowardWinningOrExperience() {
        var encounter = Encounter(name: "Ambush")
        encounter.add(goblin)
        encounter.add(npc("Sir Bram"), asAlly: true)
        let start = FightStart.rolling(encounter, folderID: UUID(), playerIDs: [], roller: .sequence([10, 12]))
        let goblinCombatant = Combatant(id: "g", name: "Goblin", creature: start.creatures[0], initiative: 12, hitPoints: 0)
        let bram = Combatant(id: "b", name: "Sir Bram", creature: start.creatures[1], initiative: 13, hitPoints: 11)
        let fight = Fight(start: start, combatants: [goblinCombatant, bram])
        XCTAssertTrue(bram.isAlly)
        XCTAssertFalse(goblinCombatant.isAlly)
        XCTAssertTrue(fight.allCreaturesDefeated, "the goblin is down; the ally standing doesn't matter")
        XCTAssertEqual(fight.allies.map(\.name), ["Sir Bram"])
        let catalog = CreatureCatalog(baseCreatures: [goblin], entries: [npc("Sir Bram")])
        XCTAssertEqual(fight.experience(catalog: catalog), 50, "only the goblin's XP")
    }
}

/// A DM and two players sharing one directory.
@MainActor
private struct AllyTable {
    let dm: CampaignManager
    let player1: CampaignManager
    let player2: CampaignManager
    let code = "727272"

    init() {
        let directory = InMemoryCampaignDirectory()
        dm = CampaignManager(directory: directory, persistence: InMemoryCampaignPersistence(),
                             makeCode: { "727272" }, newMemberID: { "dm" })
        player1 = CampaignManager(directory: directory, persistence: InMemoryCampaignPersistence(), newMemberID: { "p1" })
        player2 = CampaignManager(directory: directory, persistence: InMemoryCampaignPersistence(), newMemberID: { "p2" })
    }

    func setUp() async throws {
        try await dm.create(name: "Tomb", yourName: "Dana")
        try await player1.join(code: code, yourName: "Sam", character: PlayerCharacter(name: "Aria", race: "", characterClass: ""))
        try await player2.join(code: code, yourName: "Lee", character: PlayerCharacter(name: "Bram", race: "", characterClass: ""))
        await dm.refresh()
    }

    var dmCampaign: Campaign { dm.campaign(code: code)! }

    /// "Ambush": a goblin against the party, with Sir Bram on the players' side. Started, goblin rolls 10, Bram 15.
    func startAmbush() async throws -> UUID {
        let folder = try await dm.createBattleFolder(named: "Session 1", inCampaign: code)
        let encounter = try await dm.addEncounter(named: "Ambush", toFolder: folder.id, inCampaign: code)
        try await dm.addCreature(goblin, toEncounter: encounter, inFolder: folder.id, inCampaign: code)
        try await dm.addCreature(npc("Sir Bram"), asAlly: true, toEncounter: encounter, inFolder: folder.id, inCampaign: code)
        try await dm.startFight(encounter, inFolder: folder.id, inCampaign: code, roller: .sequence([10, 15]))
        return try XCTUnwrap(dmCampaign.activeFight?.allies.first?.creature?.id)
    }
}

@MainActor
final class NPCAllyControlTests: XCTestCase {
    func testAlliesRollInitiativeAndTheDMRunsThemByDefault() async throws {
        let table = AllyTable()
        try await table.setUp()
        let bramID = try await table.startAmbush()
        let fight = try XCTUnwrap(table.dmCampaign.activeFight)
        XCTAssertEqual(fight.ranked.map(\.name), ["Sir Bram", "Goblin"])
        let bram = try XCTUnwrap(fight.combatant(id: bramID.uuidString))
        XCTAssertTrue(bram.isAlly)
        XCTAssertNil(bram.controllerID)
        XCTAssertEqual(fight.allies(controlledBy: "p1"), [])

        // Players can't touch an ally the DM runs.
        await table.player1.refresh()
        await assertThrows(BattleError.onlyDungeonMaster) {
            try await table.player1.changeCreatureHitPoints(bramID, by: -3, inCampaign: table.code)
        }
        try await table.dm.changeCreatureHitPoints(bramID, by: -3, inCampaign: table.code)
        XCTAssertEqual(table.dmCampaign.activeFight?.combatant(id: bramID.uuidString)?.hitPoints, 8)
    }

    func testTheDMCanHandAnAllyToAPlayerAndTakeItBack() async throws {
        let table = AllyTable()
        try await table.setUp()
        let bramID = try await table.startAmbush()
        try await table.dm.giveAllyControl(bramID, to: "p1", inCampaign: table.code)
        var fight = try XCTUnwrap(table.dmCampaign.activeFight)
        XCTAssertEqual(fight.combatant(id: bramID.uuidString)?.controllerID, "p1")
        XCTAssertEqual(fight.allies(controlledBy: "p1").map(\.name), ["Sir Bram"])
        XCTAssertEqual(table.dmCampaign.characterName(of: "p1"), "Aria")

        // The player runs it: damage and healing.
        await table.player1.refresh()
        try await table.player1.changeCreatureHitPoints(bramID, by: -5, inCampaign: table.code)
        try await table.player1.changeCreatureHitPoints(bramID, by: 2, inCampaign: table.code)
        await table.dm.refresh()
        XCTAssertEqual(table.dmCampaign.activeFight?.combatant(id: bramID.uuidString)?.hitPoints, 8)

        // Another player still can't, and nobody but the DM hands allies out.
        await table.player2.refresh()
        await assertThrows(BattleError.onlyDungeonMaster) {
            try await table.player2.changeCreatureHitPoints(bramID, by: -1, inCampaign: table.code)
        }
        await assertThrows(BattleError.onlyDungeonMaster) {
            try await table.player1.giveAllyControl(bramID, to: "p2", inCampaign: table.code)
        }

        // The DM takes it back; the player's later changes are refused.
        try await table.dm.giveAllyControl(bramID, to: nil, inCampaign: table.code)
        fight = try XCTUnwrap(table.dmCampaign.activeFight)
        XCTAssertNil(fight.combatant(id: bramID.uuidString)?.controllerID)
        await table.player1.refresh()
        await assertThrows(BattleError.onlyDungeonMaster) {
            try await table.player1.changeCreatureHitPoints(bramID, by: -1, inCampaign: table.code)
        }
    }

    func testOnlyAlliesCanBeHandedOver() async throws {
        let table = AllyTable()
        try await table.setUp()
        _ = try await table.startAmbush()
        let fight = try XCTUnwrap(table.dmCampaign.activeFight)
        let goblinID = try XCTUnwrap(fight.combatants.first { $0.name == "Goblin" }?.creature?.id)
        await assertThrows(BattleError.notInFight) {
            try await table.dm.giveAllyControl(goblinID, to: "p1", inCampaign: table.code)
        }
        let bramID = try XCTUnwrap(fight.allies.first?.creature?.id)
        await assertThrows(CampaignError.playerNotFound) {
            try await table.dm.giveAllyControl(bramID, to: "nobody", inCampaign: table.code)
        }
    }

    func testForgedEventsFromPlayersAreIgnored() async throws {
        let table = AllyTable()
        try await table.setUp()
        let bramID = try await table.startAmbush()
        var campaign = table.dmCampaign
        let fightID = try XCTUnwrap(campaign.activeFight?.id)
        // A player handing the ally to themselves doesn't count...
        campaign.apply(CombatEvent(playerID: "p1", kind: .allyControlGiven(fightID: fightID, creatureID: bramID), authorID: "p1"))
        XCTAssertNil(campaign.activeFight?.combatant(id: bramID.uuidString)?.controllerID)
        // ...so their damage to it doesn't either, nor to the goblin.
        campaign.apply(CombatEvent(playerID: "", kind: .creatureHitPoints(fightID: fightID, creatureID: bramID, change: -4),
                                   authorID: "p1"))
        XCTAssertEqual(campaign.activeFight?.combatant(id: bramID.uuidString)?.hitPoints, 11)
    }

    func testAFightNeedsAnEnemyToStart() async throws {
        let table = AllyTable()
        try await table.setUp()
        let folder = try await table.dm.createBattleFolder(named: "Session 1", inCampaign: table.code)
        let encounter = try await table.dm.addEncounter(named: "Escort", toFolder: folder.id, inCampaign: table.code)
        try await table.dm.addCreature(npc("Mira"), asAlly: true, toEncounter: encounter, inFolder: folder.id, inCampaign: table.code)
        await assertThrows(BattleError.noCreatures) {
            try await table.dm.startFight(encounter, inFolder: folder.id, inCampaign: table.code)
        }
    }

    func testTheHandoverSurvivesSavingAndLoading() throws {
        let event = CombatEvent(playerID: "p1", kind: .allyControlGiven(fightID: UUID(), creatureID: UUID()), authorID: "dm")
        let data = try JSONEncoder().encode([event])
        XCTAssertEqual(try JSONDecoder().decode([CombatEvent].self, from: data), [event])
    }

    private func assertThrows<E: Error & Equatable>(
        _ expected: E,
        file: StaticString = #filePath,
        line: UInt = #line,
        _ body: () async throws -> Any
    ) async {
        do {
            _ = try await body()
            XCTFail("expected \(expected)", file: file, line: line)
        } catch {
            XCTAssertEqual(error as? E, expected, file: file, line: line)
        }
    }
}

/// NPCs on the Narrative page of the DM library.
final class NarrativeNPCTests: XCTestCase {
    func testNPCsNeedANameAndCanBeChangedAndDeleted() throws {
        var library = DungeonMasterLibrary()
        XCTAssertThrowsError(try library.saveNPC(NarrativeNPC(name: "  "))) { error in
            XCTAssertEqual(error as? DungeonMasterLibraryError, .emptyTitle)
        }
        var mira = NarrativeNPC(name: " Mira ", role: " Innkeeper ", notes: "Knows the duke's secret ", attitude: .friendly, session: 2)
        try library.saveNPC(mira)
        XCTAssertEqual(library.narrative.npcs.map(\.name), ["Mira"])
        XCTAssertEqual(library.narrative.npcs.first?.role, "Innkeeper")
        XCTAssertEqual(library.narrative.npcs(meetingIn: 2).map(\.name), ["Mira"])
        XCTAssertFalse(library.isEmpty)

        mira.attitude = .hostile
        try library.saveNPC(mira)
        XCTAssertEqual(library.narrative.npcs.count, 1)
        XCTAssertEqual(library.narrative.npcs.first?.attitude, .hostile)

        try library.saveNPC(NarrativeNPC(name: "Abbot Ryn"))
        XCTAssertEqual(library.narrative.sortedNPCs.map(\.name), ["Abbot Ryn", "Mira"])
        library.deleteNPC(mira.id)
        XCTAssertEqual(library.narrative.npcs.map(\.name), ["Abbot Ryn"])
    }

    func testALibraryNPCComesInLinkedToItsStatBlock() throws {
        var library = DungeonMasterLibrary()
        try library.saveNPC(NarrativeNPC(npc("Sir Bram")))
        let saved = try XCTUnwrap(library.narrative.npcs.first)
        XCTAssertEqual(saved.name, "Sir Bram")
        XCTAssertEqual(saved.creatureID, "custom-sir-bram")
        XCTAssertEqual(saved.attitude, .friendly)
        var unlinked = saved
        unlinked.creatureID = ""
        try library.saveNPC(unlinked)
        XCTAssertNil(library.narrative.npcs.first?.creatureID)
    }

    func testNPCsSurviveSavingAndOlderLibrariesHaveNone() throws {
        var library = DungeonMasterLibrary()
        try library.saveNPC(NarrativeNPC(name: "Mira", session: 3))
        let record = DungeonMasterLibraryRecord(campaignCode: "123456", content: .writing(library))
        let decoded = try XCTUnwrap(DungeonMasterLibraryRecord.decode(record.encoded()))
        guard case .writing(let loaded) = decoded.content else { return XCTFail("expected writing") }
        XCTAssertEqual(loaded.narrative.npcs.map(\.name), ["Mira"])

        let old = Data(#"{"outline":"A dark tale","threads":[]}"#.utf8)
        let narrative = try JSONDecoder().decode(CampaignNarrative.self, from: old)
        XCTAssertEqual(narrative.outline, "A dark tale")
        XCTAssertEqual(narrative.npcs, [])
    }
}
