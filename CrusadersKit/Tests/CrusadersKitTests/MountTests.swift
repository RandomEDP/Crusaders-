import XCTest
@testable import CrusadersKit

private let horse = Creature(id: "riding-horse", name: "Riding Horse", size: .large, type: .beast, armorClass: 10,
                             hitPoints: 13, hitDice: "2d10 + 2", speed: "60 ft.",
                             abilities: AbilityScores(str: 16, dex: 10, con: 12, int: 2, wis: 11, cha: 7),
                             challengeRating: 0.25)
private let mule = Creature(id: "mule", name: "Mule", size: .medium, type: .beast, armorClass: 10, hitPoints: 11,
                            speed: "40 ft.", abilities: AbilityScores(str: 14, dex: 10, con: 13, int: 2, wis: 10, cha: 5),
                            traits: [CreatureFeature(name: "Beast of Burden", description: "The mule is considered to be a Large animal for the purpose of determining its carrying capacity.")])
private let goblin = Creature(id: "goblin", name: "Goblin", size: .small, type: .humanoid, armorClass: 15,
                              hitPoints: 7, abilities: AbilityScores(str: 8, dex: 14, con: 10, int: 10, wis: 8, cha: 8),
                              challengeRating: 0.25)

final class MountRulesTests: XCTestCase {
    func testAMountKeepsWhatPlayNeeds() {
        let mount = Mount(horse, name: "  Bramble ")
        XCTAssertEqual(mount.name, "Bramble")
        XCTAssertEqual(mount.creatureName, "Riding Horse")
        XCTAssertEqual(mount.armorClass, 10)
        XCTAssertEqual(mount.maxHitPoints, 13)
        XCTAssertEqual(mount.speed, "60 ft.")
        XCTAssertEqual(mount.walkingSpeed, 60)
        XCTAssertEqual(mount.strength, 16)
        XCTAssertNil(mount.ownerID)
        XCTAssertEqual(Mount(horse, name: " ").name, "Riding Horse")
        XCTAssertEqual(mount.battleCreature.id, mount.id)
        XCTAssertEqual(mount.battleCreature.maxHitPoints, 13)
    }

    func testCarryingCapacityFollowsStrengthAndSize() {
        let mount = Mount(horse)
        XCTAssertEqual(mount.carryingCapacity, 480) // 16 × 15 × 2 (Large)
        XCTAssertEqual(mount.pushDragLift, 960)
        XCTAssertEqual(mount.pullingCapacity, 2400)
        // A mule is Medium but a beast of burden, so it carries like a Large animal.
        XCTAssertTrue(Mount(mule).isBeastOfBurden)
        XCTAssertEqual(Mount(mule).carryingCapacity, 420)
        var huge = mount
        huge.size = .huge
        XCTAssertEqual(huge.carryingCapacity, 960)
        huge.size = .tiny
        XCTAssertEqual(huge.carryingCapacity, 120)
    }

    func testTheMountMustBeBiggerThanItsRider() {
        XCTAssertNil(Mount(horse).sizeWarning)
        XCTAssertNotNil(Mount(mule).sizeWarning)
        XCTAssertNotNil(Mount(goblin).sizeWarning)
        var noSpeed = Mount(goblin)
        noSpeed.speed = "—"
        XCTAssertNil(noSpeed.walkingSpeed)
    }

    func testOwnersAndPartyMounts() {
        XCTAssertTrue(Mount(horse).isUsable(by: "p1"))
        XCTAssertTrue(Mount(horse, ownerID: "p1").isUsable(by: "p1"))
        XCTAssertFalse(Mount(horse, ownerID: "p1").isUsable(by: "p2"))
    }

    func testControlRules() {
        XCTAssertEqual(MountControl.controlledActions, ["Dash", "Disengage", "Dodge"])
        XCTAssertFalse(MountControl.controlled.rule.isEmpty)
        XCTAssertFalse(MountControl.independent.rule.isEmpty)
        XCTAssertTrue(Mount.suggestedCreatureIDs.contains("riding-horse"))
    }

    func testEveryErrorHasAMessage() {
        let errors: [MountError] = [.onlyDungeonMaster, .mountNotFound, .notYourMount, .alreadyRidden, .notRiding,
                                    .mountIsDown, .emptyName, .invalidAmount, .itemNotInSaddlebags, .itemNotInInventory]
        for error in errors {
            XCTAssertFalse((error.errorDescription ?? "").isEmpty, "\(error)")
        }
    }

    func testMountEventsSurviveSavingAndLoading() throws {
        let mount = Mount(horse, name: "Bramble", ownerID: "p1")
        let events = [
            CombatEvent(playerID: "", kind: .mountSaved(mount), authorID: "dm"),
            CombatEvent(playerID: "p1", kind: .mounted(mountID: mount.id, control: .independent), authorID: "p1"),
            CombatEvent(playerID: "", kind: .mountHitPoints(mountID: mount.id, change: -4), authorID: "dm"),
            CombatEvent(playerID: "p1", kind: .saddlebagChanged(SaddlebagChange(mountID: mount.id, itemID: "rope", itemName: "Rope",
                                                                                delta: 2, playerID: "p1")), authorID: "p1"),
            CombatEvent(playerID: "", kind: .mountInitiativeRolled(fightID: UUID(), mountID: mount.id, total: 12, natural: 12),
                        authorID: "dm"),
            CombatEvent(playerID: "p1", kind: .dismounted(mountID: mount.id), authorID: "p1"),
            CombatEvent(playerID: "", kind: .mountReleased(mountID: mount.id), authorID: "dm")
        ]
        let data = try JSONEncoder().encode(events)
        XCTAssertEqual(try JSONDecoder().decode([CombatEvent].self, from: data), events)
    }

    func testAPlayersForgedMountEventsAreIgnored() {
        var campaign = Campaign(name: "T", joinCode: "111111", dungeonMaster: CampaignMember(id: "dm", name: "D"),
                                players: [CampaignMember(id: "p1", name: "S")])
        let mount = Mount(horse)
        campaign.apply(CombatEvent(playerID: "p1", kind: .mountSaved(mount), authorID: "p1"))
        XCTAssertEqual(campaign.mounts, [])
        campaign.apply(CombatEvent(playerID: "", kind: .mountSaved(mount), authorID: "dm"))
        campaign.apply(CombatEvent(playerID: "p1", kind: .mountHitPoints(mountID: mount.id, change: -5), authorID: "p1"))
        XCTAssertEqual(campaign.mounts.first?.hitPoints, 13)
        // A player can't put someone else in the saddle.
        campaign.apply(CombatEvent(playerID: "p2", kind: .mounted(mountID: mount.id, control: .controlled), authorID: "p1"))
        XCTAssertNil(campaign.mounts.first?.riderID)
        // Nor give themselves items out of thin air.
        campaign.apply(InventoryChange(playerID: "p1", itemID: "rope", itemName: "Rope", delta: 1, authorID: "p1"))
        XCTAssertEqual(campaign.inventory(of: "p1"), [])
        // Mount events don't clutter the character's combat log.
        campaign.apply(CombatEvent(playerID: "p1", kind: .mounted(mountID: mount.id, control: .controlled), authorID: "p1"))
        XCTAssertEqual(campaign.mounts.first?.riderID, "p1")
        XCTAssertEqual(campaign.combatState(of: "p1").events, [])
    }
}

/// A DM and two players sharing one directory.
@MainActor
private struct MountTable {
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
        try await dm.create(name: "Road", yourName: "Dana")
        try await player1.join(code: code, yourName: "Sam", character: PlayerCharacter(name: "Aria", race: "", characterClass: ""))
        try await player2.join(code: code, yourName: "Lee", character: PlayerCharacter(name: "Bram", race: "", characterClass: ""))
        await dm.refresh()
    }

    func refreshAll() async {
        await dm.refresh()
        await player1.refresh()
        await player2.refresh()
    }

    var dmCampaign: Campaign { dm.campaign(code: code)! }
}

@MainActor
final class CampaignMountTests: XCTestCase {
    func testTheDMGivesRenamesAndTakesAwayMounts() async throws {
        let table = MountTable()
        try await table.setUp()
        let bramble = try await table.dm.giveMount(horse, named: "Bramble", to: nil, inCampaign: table.code)
        let pip = try await table.dm.giveMount(mule, named: "Pip", to: "p2", inCampaign: table.code)
        XCTAssertEqual(table.dmCampaign.mounts.map(\.mount.name), ["Bramble", "Pip"])
        XCTAssertEqual(table.dmCampaign.mounts(usableBy: "p1").map(\.mount.name), ["Bramble"])
        XCTAssertEqual(table.dmCampaign.mounts(usableBy: "p2").map(\.mount.name), ["Bramble", "Pip"])

        var renamed = bramble
        renamed.name = "Bramble the Bold"
        renamed.ownerID = "p1"
        try await table.dm.saveMount(renamed, inCampaign: table.code)
        XCTAssertEqual(table.dmCampaign.mount(id: bramble.id)?.mount.name, "Bramble the Bold")
        XCTAssertEqual(table.dmCampaign.mounts(usableBy: "p2").map(\.mount.name), ["Pip"])

        var blank = bramble
        blank.name = "   "
        await assertThrows(MountError.emptyName) {
            try await table.dm.saveMount(blank, inCampaign: table.code)
        }
        await assertThrows(CampaignError.playerNotFound) {
            try await table.dm.giveMount(horse, named: "Ghost", to: "nobody", inCampaign: table.code)
        }

        try await table.dm.releaseMount(pip.id, inCampaign: table.code)
        XCTAssertNil(table.dmCampaign.mount(id: pip.id))
        await assertThrows(MountError.mountNotFound) {
            try await table.dm.releaseMount(pip.id, inCampaign: table.code)
        }
    }

    func testOnlyTheDMGivesMountsAndChangesTheirHitPoints() async throws {
        let table = MountTable()
        try await table.setUp()
        let bramble = try await table.dm.giveMount(horse, named: "Bramble", to: nil, inCampaign: table.code)
        await table.player1.refresh()
        await assertThrows(MountError.onlyDungeonMaster) {
            try await table.player1.giveMount(horse, named: "Mine", to: "p1", inCampaign: table.code)
        }
        await assertThrows(MountError.onlyDungeonMaster) {
            try await table.player1.changeMountHitPoints(bramble.id, by: 5, inCampaign: table.code)
        }
        await assertThrows(MountError.onlyDungeonMaster) {
            try await table.player1.releaseMount(bramble.id, inCampaign: table.code)
        }
    }

    func testRidingFollowsWhoTheMountBelongsTo() async throws {
        let table = MountTable()
        try await table.setUp()
        let bramble = try await table.dm.giveMount(horse, named: "Bramble", to: nil, inCampaign: table.code)
        let pip = try await table.dm.giveMount(mule, named: "Pip", to: "p2", inCampaign: table.code)
        await table.refreshAll()

        await assertThrows(MountError.notYourMount) {
            try await table.player1.ride(pip.id, control: .controlled, inCampaign: table.code)
        }
        await assertThrows(CampaignError.notYourCharacter) {
            try await table.player1.ride(bramble.id, control: .controlled, rider: "p2", inCampaign: table.code)
        }
        try await table.player1.ride(bramble.id, control: .controlled, inCampaign: table.code)
        await table.refreshAll()
        XCTAssertEqual(table.dmCampaign.mount(riddenBy: "p1")?.mount.name, "Bramble")
        XCTAssertEqual(table.dmCampaign.mount(id: bramble.id)?.control, .controlled)

        // Someone else is in the saddle.
        await assertThrows(MountError.alreadyRidden) {
            try await table.player2.ride(bramble.id, control: .controlled, inCampaign: table.code)
        }
        // Riding again only changes how it's controlled.
        try await table.player1.ride(bramble.id, control: .independent, inCampaign: table.code)
        XCTAssertEqual(table.player1.campaign(code: table.code)?.mount(id: bramble.id)?.control, .independent)

        // The rider gets off; nobody else can make them.
        await table.player2.refresh()
        await assertThrows(CampaignError.notYourCharacter) {
            try await table.player2.dismount(bramble.id, inCampaign: table.code)
        }
        try await table.player1.dismount(bramble.id, inCampaign: table.code)
        await assertThrows(MountError.notRiding) {
            try await table.player1.dismount(bramble.id, inCampaign: table.code)
        }

        // Getting on one mount gets you off the other (the DM can seat anyone).
        await table.dm.refresh()
        try await table.dm.ride(bramble.id, control: .controlled, rider: "p2", inCampaign: table.code)
        try await table.dm.ride(pip.id, control: .controlled, rider: "p2", inCampaign: table.code)
        XCTAssertNil(table.dmCampaign.mount(id: bramble.id)?.riderID)
        XCTAssertEqual(table.dmCampaign.mount(id: pip.id)?.riderID, "p2")
    }

    func testAMountAtZeroHitPointsThrowsItsRiderAndRestsWithThem() async throws {
        let table = MountTable()
        try await table.setUp()
        let bramble = try await table.dm.giveMount(horse, named: "Bramble", to: "p1", inCampaign: table.code)
        await table.player1.refresh()
        try await table.player1.ride(bramble.id, control: .controlled, inCampaign: table.code)
        await table.dm.refresh()

        try await table.dm.changeMountHitPoints(bramble.id, by: -5, inCampaign: table.code)
        XCTAssertEqual(table.dmCampaign.mount(id: bramble.id)?.hitPointsText, "8 / 13 HP")
        try await table.dm.changeMountHitPoints(bramble.id, by: -20, inCampaign: table.code)
        var state = try XCTUnwrap(table.dmCampaign.mount(id: bramble.id))
        XCTAssertEqual(state.hitPoints, 0)
        XCTAssertTrue(state.isDown)
        XCTAssertNil(state.riderID)
        XCTAssertEqual(state.thrownRiderID, "p1")
        XCTAssertEqual(table.dmCampaign.combatEvents.last?.note, "Bramble took 20 damage. Aria fell off and landed prone")

        await table.player1.refresh()
        await assertThrows(MountError.mountIsDown) {
            try await table.player1.ride(bramble.id, control: .controlled, inCampaign: table.code)
        }
        await assertThrows(MountError.invalidAmount) {
            try await table.dm.changeMountHitPoints(bramble.id, by: 0, inCampaign: table.code)
        }

        // The owner's long rest heals it fully.
        try await table.player1.restOwnCharacter(inCampaign: table.code)
        await table.dm.refresh()
        state = try XCTUnwrap(table.dmCampaign.mount(id: bramble.id))
        XCTAssertEqual(state.hitPoints, 13)

        // So does the DM's Rest button, and healing never goes over the maximum.
        try await table.dm.changeMountHitPoints(bramble.id, by: -3, inCampaign: table.code)
        try await table.dm.restMount(bramble.id, inCampaign: table.code)
        XCTAssertEqual(table.dmCampaign.mount(id: bramble.id)?.hitPoints, 13)
        try await table.dm.changeMountHitPoints(bramble.id, by: 50, inCampaign: table.code)
        XCTAssertEqual(table.dmCampaign.mount(id: bramble.id)?.hitPoints, 13)
    }

    func testItemsMoveBetweenCharactersAndSaddlebags() async throws {
        let table = MountTable()
        try await table.setUp()
        let bramble = try await table.dm.giveMount(horse, named: "Bramble", to: nil, inCampaign: table.code)
        let pip = try await table.dm.giveMount(mule, named: "Pip", to: "p2", inCampaign: table.code)
        try await table.dm.addItem(itemID: "rope-hempen", name: "Rope", quantity: 3, to: "p1", inCampaign: table.code)
        try await table.dm.addToSaddlebags(itemID: "rations", name: "Rations", quantity: 5, mount: bramble.id, inCampaign: table.code)
        await table.refreshAll()

        try await table.player1.putInSaddlebags(itemID: "rope-hempen", quantity: 2, from: "p1", mount: bramble.id,
                                                inCampaign: table.code)
        var campaign = try XCTUnwrap(table.player1.campaign(code: table.code))
        XCTAssertEqual(campaign.inventory(of: "p1").map(\.quantity), [1])
        XCTAssertEqual(campaign.mount(id: bramble.id)?.saddlebags.map(\.name), ["Rations", "Rope"])
        XCTAssertEqual(campaign.mount(id: bramble.id)?.saddlebags.map(\.quantity), [5, 2])

        try await table.player1.takeFromSaddlebags(itemID: "rations", quantity: 2, to: "p1", mount: bramble.id,
                                                   inCampaign: table.code)
        campaign = try XCTUnwrap(table.player1.campaign(code: table.code))
        XCTAssertEqual(campaign.inventory(of: "p1").map(\.name), ["Rope", "Rations"])
        XCTAssertEqual(campaign.inventory(of: "p1").map(\.quantity), [1, 2])
        XCTAssertEqual(campaign.mount(id: bramble.id)?.saddlebags.map(\.quantity), [3, 2])

        // Taking more than there is takes what's left.
        try await table.player1.takeFromSaddlebags(itemID: "rope-hempen", quantity: 9, to: "p1", mount: bramble.id,
                                                   inCampaign: table.code)
        campaign = try XCTUnwrap(table.player1.campaign(code: table.code))
        XCTAssertEqual(campaign.inventory(of: "p1").first { $0.itemID == "rope-hempen" }?.quantity, 3)
        XCTAssertEqual(campaign.mount(id: bramble.id)?.saddlebags.map(\.name), ["Rations"])

        // The DM sees the same, and someone else's mule is off limits.
        await table.dm.refresh()
        XCTAssertEqual(table.dmCampaign.inventory(of: "p1").map(\.quantity), [3, 2])
        await assertThrows(MountError.notYourMount) {
            try await table.player1.putInSaddlebags(itemID: "rope-hempen", from: "p1", mount: pip.id, inCampaign: table.code)
        }
        await assertThrows(CampaignError.notYourInventory) {
            try await table.player1.takeFromSaddlebags(itemID: "rations", to: "p2", mount: bramble.id, inCampaign: table.code)
        }
        await assertThrows(MountError.itemNotInSaddlebags) {
            try await table.player1.takeFromSaddlebags(itemID: "rope-hempen", to: "p1", mount: bramble.id, inCampaign: table.code)
        }
        await assertThrows(MountError.itemNotInInventory) {
            try await table.player1.putInSaddlebags(itemID: "torch", from: "p1", mount: bramble.id, inCampaign: table.code)
        }

        // Used up on the road.
        try await table.player1.removeFromSaddlebags(itemID: "rations", quantity: 1, mount: bramble.id, inCampaign: table.code)
        XCTAssertEqual(table.player1.campaign(code: table.code)?.mount(id: bramble.id)?.saddlebags.map(\.quantity), [2])
    }

    func testSaddlebagLoadUsesItemWeights() {
        let catalog = ItemCatalog(baseItems: [
            EquipmentItem(id: "rope-hempen", name: "Rope", category: .gear, group: "Gear", weight: 10),
            EquipmentItem(id: "rations", name: "Rations", category: .gear, group: "Gear", weight: 2)
        ])
        let state = MountState(mount: Mount(horse), saddlebags: [
            InventoryEntry(itemID: "rope-hempen", name: "Rope", quantity: 2),
            InventoryEntry(itemID: "rations", name: "Rations", quantity: 5),
            InventoryEntry(itemID: "mystery", name: "Mystery", quantity: 1)
        ])
        XCTAssertEqual(state.load(catalog: catalog), 30)
    }

    // MARK: Fights

    private func startAmbush(_ table: MountTable, roller: DiceRoller) async throws {
        let folder = try await table.dm.createBattleFolder(named: "Session 1", inCampaign: table.code)
        let encounter = try await table.dm.addEncounter(named: "Ambush", toFolder: folder.id, inCampaign: table.code)
        try await table.dm.addCreature(goblin, toEncounter: encounter, inFolder: folder.id, inCampaign: table.code)
        try await table.dm.startFight(encounter, inFolder: folder.id, inCampaign: table.code, roller: roller)
    }

    func testAControlledMountActsOnItsRidersTurn() async throws {
        let table = MountTable()
        try await table.setUp()
        let bramble = try await table.dm.giveMount(horse, named: "Bramble", to: nil, inCampaign: table.code)
        await table.player1.refresh()
        try await table.player1.ride(bramble.id, control: .controlled, inCampaign: table.code)
        await table.dm.refresh()
        try await startAmbush(table, roller: .sequence([10])) // Goblin 12
        try await table.dm.setInitiative(15, for: "p1", inCampaign: table.code)
        try await table.dm.setInitiative(5, for: "p2", inCampaign: table.code)

        let fight = try XCTUnwrap(table.dmCampaign.activeFight)
        XCTAssertEqual(fight.ranked.map(\.name), ["Aria", "Bramble", "Goblin", "Bram"])
        XCTAssertEqual(fight.turnOrder.map(\.name), ["Aria", "Goblin", "Bram"])
        XCTAssertEqual(fight.waiting, [])
        let mount = try XCTUnwrap(fight.combatant(id: bramble.id.uuidString))
        XCTAssertTrue(mount.isMount)
        XCTAssertTrue(mount.followsRider)
        XCTAssertEqual(mount.riderID, "p1")
        XCTAssertEqual(mount.initiative, 15)
        XCTAssertEqual(fight.combatant(id: "p1")?.mountName, "Bramble")
        XCTAssertEqual(fight.nextTurn?.combatant.name, "Goblin")
    }

    func testAnIndependentMountRollsItsOwnInitiative() async throws {
        let table = MountTable()
        try await table.setUp()
        let bramble = try await table.dm.giveMount(horse, named: "Bramble", to: nil, inCampaign: table.code)
        await table.player1.refresh()
        try await table.player1.ride(bramble.id, control: .independent, inCampaign: table.code)
        await table.dm.refresh()
        // The goblin rolls 10 (+2), then Bramble 17 (+0).
        try await startAmbush(table, roller: .sequence([10, 17]))
        var fight = try XCTUnwrap(table.dmCampaign.activeFight)
        XCTAssertEqual(fight.ranked.map(\.name), ["Bramble", "Goblin"])
        XCTAssertEqual(fight.combatant(id: bramble.id.uuidString)?.initiativeText, "17 (d20 17 + 0)")
        XCTAssertEqual(fight.current?.name, "Bramble")

        // Switching to controlled mid-fight puts it on the rider's turn; back to independent uses its roll again.
        try await table.dm.ride(bramble.id, control: .controlled, rider: "p1", inCampaign: table.code)
        try await table.dm.setInitiative(4, for: "p1", inCampaign: table.code)
        fight = try XCTUnwrap(table.dmCampaign.activeFight)
        XCTAssertEqual(fight.ranked.map(\.name), ["Goblin", "Aria", "Bramble"])
        try await table.dm.setInitiative(9, for: bramble.id.uuidString, inCampaign: table.code)
        try await table.dm.ride(bramble.id, control: .independent, rider: "p1", inCampaign: table.code)
        fight = try XCTUnwrap(table.dmCampaign.activeFight)
        XCTAssertEqual(fight.ranked.map(\.name), ["Goblin", "Bramble", "Aria"])
        try await table.dm.rollMountInitiative(bramble.id, inCampaign: table.code, roller: .sequence([20]))
        XCTAssertEqual(table.dmCampaign.activeFight?.ranked.first?.name, "Bramble")
        await assertThrows(BattleError.invalidInitiative) {
            try await table.dm.setMountInitiative(bramble.id, total: 99, inCampaign: table.code)
        }
    }

    func testAMountsWoundsAndConditionsInAFight() async throws {
        let table = MountTable()
        try await table.setUp()
        let bramble = try await table.dm.giveMount(horse, named: "Bramble", to: nil, inCampaign: table.code)
        await table.player1.refresh()
        try await table.player1.ride(bramble.id, control: .controlled, inCampaign: table.code)
        await table.dm.refresh()
        try await startAmbush(table, roller: .sequence([10]))
        try await table.dm.setInitiative(15, for: "p1", inCampaign: table.code)

        // The battle page's drop-down damages it like any creature, but the wound lasts after the fight.
        try await table.dm.changeCreatureHitPoints(bramble.id, by: -6, inCampaign: table.code)
        try await table.dm.addCondition(BattleCondition.standard[0], rounds: 2, to: bramble.id, inCampaign: table.code)
        var fight = try XCTUnwrap(table.dmCampaign.activeFight)
        XCTAssertEqual(fight.combatant(id: bramble.id.uuidString)?.hitPointsText, "7 / 13 HP")
        XCTAssertEqual(fight.combatant(id: bramble.id.uuidString)?.conditions.count, 1)

        // Killing the goblin wins the fight, whatever state the mount is in.
        let goblinID = try XCTUnwrap(fight.combatants.first { $0.name == "Goblin" }?.creature?.id)
        try await table.dm.changeCreatureHitPoints(goblinID, by: -7, inCampaign: table.code)
        fight = try XCTUnwrap(table.dmCampaign.activeFight)
        XCTAssertTrue(fight.allCreaturesDefeated)

        try await table.dm.endFight(inCampaign: table.code)
        XCTAssertEqual(table.dmCampaign.mount(id: bramble.id)?.hitPoints, 7)

        // A mount at 0 HP throws its rider and is skipped in the next fight.
        try await table.dm.changeMountHitPoints(bramble.id, by: -7, inCampaign: table.code)
        try await startAmbush(table, roller: .sequence([10]))
        XCTAssertNil(table.dmCampaign.activeFight?.combatant(id: bramble.id.uuidString))
        XCTAssertNil(table.dmCampaign.activeFight?.combatant(id: "p1")?.mountName)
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
