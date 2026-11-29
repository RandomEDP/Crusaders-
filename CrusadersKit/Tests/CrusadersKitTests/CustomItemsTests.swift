import XCTest
@testable import CrusadersKit

private let library = ItemCatalog(baseItems: (try? SRDItems.load()) ?? [])

private func libraryItem(_ id: String) throws -> EquipmentItem {
    try XCTUnwrap(library.item(id: id), "missing \(id)")
}

/// Runs `body` and checks it throws `expected`.
private func expectError<E: Error & Equatable>(_ expected: E, file: StaticString = #filePath, line: UInt = #line,
                                               _ body: () async throws -> Void) async {
    do {
        try await body()
        XCTFail("Expected \(expected)", file: file, line: line)
    } catch let error as E {
        XCTAssertEqual(error, expected, file: file, line: line)
    } catch {
        XCTFail("Expected \(expected), got \(error)", file: file, line: line)
    }
}

/// A DM and one player sharing a directory.
@MainActor
private struct ItemTable {
    let dm: CampaignManager
    let player: CampaignManager
    let code = "717171"

    init() {
        let directory = InMemoryCampaignDirectory()
        dm = CampaignManager(directory: directory, persistence: InMemoryCampaignPersistence(),
                             makeCode: { "717171" }, newMemberID: { "dm" })
        player = CampaignManager(directory: directory, persistence: InMemoryCampaignPersistence(), newMemberID: { "p1" })
    }

    func setUp() async throws {
        try await dm.create(name: "Sands of Doom", yourName: "Dana")
        try await player.join(code: code, yourName: "Sam",
                              character: PlayerCharacter(name: "Aria", race: "Human", characterClass: "Fighter"))
        await dm.refresh()
    }

    var dmCampaign: Campaign { dm.campaign(code: code)! }
    var playerCampaign: Campaign { player.campaign(code: code)! }

    /// The DM makes `item`, gives one to the player, and the player's phone catches up.
    @discardableResult
    func make(_ item: EquipmentItem, give: Bool = true) async throws -> EquipmentItem {
        let saved = try await dm.saveCustomItem(item, inCampaign: code)
        if give {
            try await dm.addItem(itemID: saved.id, name: saved.name, quantity: 1, to: "p1", inCampaign: code)
        }
        await player.refresh()
        return saved
    }
}

private func hero(_ classID: String, str: Int = 10, dex: Int = 10) -> PlayerCharacter {
    PlayerCharacter(name: "Hero", race: "", characterClass: "", level: 1, raceID: nil, subraceID: nil, classID: classID,
                    baseAbilityScores: AbilityScores(str: str, dex: dex, con: 10, int: 10, wis: 10, cha: 10))
}

// MARK: - Simple items

@MainActor
final class SimpleCustomItemTests: XCTestCase {
    func testDMMakesAScorpionClawWorthThreeSilver() async throws {
        let table = ItemTable()
        try await table.setUp()
        let claw = CustomItems.simple(
            name: "  Scorpion claw ",
            description: "A hard and tough material that a skilled craftsman can use in making armour and weapons.",
            value: Cost(amount: 3, coin: .sp)
        )
        let saved = try await table.make(claw)

        XCTAssertEqual(saved.name, "Scorpion claw")
        XCTAssertTrue(saved.id.hasPrefix(CustomItems.idPrefix))
        XCTAssertEqual(saved.category, .other)
        XCTAssertEqual(saved.group, CustomItems.defaultGroup)
        XCTAssertEqual(saved.cost?.inCopper, 300, "house rule: 1 sp = 100 cp")
        XCTAssertEqual(saved.summary, "3 sp")
        XCTAssertTrue(CustomItems.isSimple(saved))

        XCTAssertEqual(table.dmCampaign.customItems, [saved])
        XCTAssertEqual(table.playerCampaign.customItems, [saved], "the player's phone sees it too")
        XCTAssertEqual(table.playerCampaign.inventory(of: "p1").map(\.name), ["Scorpion claw"])
    }

    func testItIsNeverAddedToTheLibrary() async throws {
        let table = ItemTable()
        try await table.setUp()
        let saved = try await table.make(CustomItems.simple(name: "Scorpion claw"))
        XCTAssertNil(library.item(id: saved.id))
        XCTAssertNotNil(table.dmCampaign.itemCatalog(base: library).item(id: saved.id))
    }

    func testOnlyTheDMCanMakeItems() async throws {
        let table = ItemTable()
        try await table.setUp()
        await expectError(CustomItemError.onlyDungeonMaster) {
            try await table.player.saveCustomItem(CustomItems.simple(name: "Free gold"), inCampaign: table.code)
        }
        // A change written by anyone but the DM is ignored when the log is read.
        var campaign = table.dmCampaign
        campaign.apply(CustomItemChange(item: CustomItems.simple(name: "Sneaky"), authorID: "p1"))
        XCTAssertTrue(campaign.customItems.isEmpty)
    }

    func testEditingKeepsTheItemInPlaceAndDeletingRemovesIt() async throws {
        let table = ItemTable()
        try await table.setUp()
        var claw = try await table.make(CustomItems.simple(name: "Scorpion claw"), give: false)
        let fang = try await table.make(CustomItems.simple(name: "Wyvern fang"), give: false)
        try await table.dm.addItem(itemID: claw.id, name: claw.name, quantity: 2, to: "p1", inCampaign: table.code)

        claw.description = "Still twitching."
        claw.cost = Cost(amount: 5, coin: .sp)
        try await table.dm.saveCustomItem(claw, inCampaign: table.code)
        XCTAssertEqual(table.dmCampaign.customItems.map(\.name), ["Scorpion claw", "Wyvern fang"], "first-made order")
        XCTAssertEqual(table.dmCampaign.customItem(id: claw.id)?.cost, Cost(amount: 5, coin: .sp))

        try await table.dm.deleteCustomItem(id: fang.id, inCampaign: table.code)
        try await table.dm.deleteCustomItem(id: claw.id, inCampaign: table.code)
        XCTAssertTrue(table.dmCampaign.customItems.isEmpty)
        XCTAssertEqual(table.dmCampaign.inventory(of: "p1").first?.quantity, 2, "characters keep it by name")
        await expectError(CustomItemError.itemNotFound) {
            try await table.dm.deleteCustomItem(id: claw.id, inCampaign: table.code)
        }
    }

    func testValidation() throws {
        XCTAssertThrowsError(try CustomItems.validated(CustomItems.simple(name: "  "))) {
            XCTAssertEqual($0 as? ItemValidationError, .emptyName)
        }
        XCTAssertThrowsError(try CustomItems.validated(CustomItems.simple(name: "Debt", value: Cost(amount: -1, coin: .gp)))) {
            XCTAssertEqual($0 as? CustomItemError, .negativeValue)
        }
        // Library items can't be saved as campaign items.
        XCTAssertThrowsError(try CustomItems.validated(try libraryItem("longsword"))) {
            XCTAssertEqual($0 as? CustomItemError, .itemNotFound)
        }
        var sword = CustomItems.blankWeapon()
        sword.name = "Too shiny"
        sword.magicBonus = 4
        XCTAssertThrowsError(try CustomItems.validated(sword)) {
            XCTAssertEqual($0 as? CustomItemError, .magicBonusOutOfRange)
        }
        sword.magicBonus = 0
        sword.group = " "
        sword.weapon?.damage = "lots"
        XCTAssertThrowsError(try CustomItems.validated(sword)) {
            XCTAssertEqual($0 as? ItemValidationError, .invalidDamage("lots"))
        }
        sword.weapon?.damage = "1d10"
        let checked = try CustomItems.validated(sword)
        XCTAssertNil(checked.magicBonus, "a +0 bonus is no bonus")
        XCTAssertEqual(checked.group, CustomItems.defaultGroup)

        let free = try CustomItems.validated(CustomItems.simple(name: "Pebble", value: Cost(amount: 0, coin: .cp)))
        XCTAssertNil(free.cost, "a value of 0 is no value")
    }
}

// MARK: - Items with stats

@MainActor
final class FullCustomItemTests: XCTestCase {
    func testCopyingALibraryItemMakesANewItemThatRemembersIt() throws {
        let longsword = try libraryItem("longsword")
        let copy = CustomItems.copy(of: longsword)
        XCTAssertNotEqual(copy.id, longsword.id)
        XCTAssertTrue(CustomItems.isCustom(copy.id))
        XCTAssertEqual(copy.name, "Longsword (copy)")
        XCTAssertEqual(copy.weapon, longsword.weapon)
        XCTAssertEqual(copy.group, "Martial Melee")
        XCTAssertEqual(copy.basedOn, "longsword")
        XCTAssertFalse(CustomItems.isSimple(copy))

        // A copy of a copy still points at the Library item.
        var custom = copy
        custom.name = "Dragonbone Blade"
        XCTAssertEqual(CustomItems.copy(of: custom).basedOn, "longsword")
        // A copy of a scratch-built item points at nothing.
        XCTAssertNil(CustomItems.copy(of: CustomItems.blankWeapon()).basedOn)
    }

    func testCopyingAPlusTwoWeaponBringsItsBonus() throws {
        let copy = CustomItems.copy(of: try libraryItem("weapon-plus-2"))
        XCTAssertEqual(copy.magicBonus, 2)
        XCTAssertEqual(copy.basedOn, "weapon-plus-2")
        XCTAssertEqual(CustomItems.copy(of: try libraryItem("shield-plus-1")).magicBonus, 1)
        XCTAssertNil(CustomItems.copy(of: try libraryItem("longsword")).magicBonus)
    }

    func testACustomSwordCanBeEquippedAndAttacksWithItsBonus() async throws {
        let table = ItemTable()
        try await table.setUp()
        var blade = CustomItems.copy(of: try libraryItem("longsword"))
        blade.name = "Dragonbone Blade"
        blade.weapon?.damage = "1d10"
        blade.weapon?.damageType = .fire
        blade.magicBonus = 1
        blade = try await table.make(blade)

        // Equipping is given the Library catalog only; the campaign adds its own items.
        try await table.player.equip(itemID: blade.id, in: .mainHand, for: "p1", inCampaign: table.code, catalog: library)
        let gear = table.playerCampaign.equippedGear(of: "p1", catalog: library)
        XCTAssertEqual(gear.mainHand?.id, blade.id)

        let sheet = CharacterSheet(character: hero("fighter", str: 16), gear: gear)
        let attack = try XCTUnwrap(sheet.attacks.first)
        XCTAssertEqual(attack.name, "Dragonbone Blade")
        XCTAssertEqual(attack.attackBonus, 3 + 2 + 1, "Str + proficiency + magic")
        XCTAssertEqual(attack.damage, "1d10 + 4 fire")
        XCTAssertNotNil(attack.damageDice, "tap-to-roll has dice to roll")
    }

    func testACopiedWeaponKeepsProficiencyByName() async throws {
        let table = ItemTable()
        try await table.setUp()
        // Rogues are proficient with rapiers by name, not with all martial weapons.
        var moonfang = CustomItems.copy(of: try libraryItem("rapier"))
        moonfang.name = "Moonfang"
        moonfang = try await table.make(moonfang)
        try await table.player.equip(itemID: moonfang.id, in: .mainHand, for: "p1", inCampaign: table.code, catalog: library)

        let sheet = CharacterSheet(character: hero("rogue", dex: 16),
                                   gear: table.playerCampaign.equippedGear(of: "p1", catalog: library))
        XCTAssertEqual(sheet.attacks.first?.attackBonus, 3 + 2, "Dex (finesse) + proficiency")
    }

    func testCustomArmourSetsArmorClass() async throws {
        let table = ItemTable()
        try await table.setUp()
        var scale = CustomItems.blankArmour()
        scale.name = "Scorpion-shell armour"
        scale.armour = ArmourStats(kind: .medium, baseArmorClass: 15, addsDexterity: true, maxDexterityBonus: 2)
        scale.magicBonus = 1
        scale = try await table.make(scale)
        try await table.player.equip(itemID: scale.id, in: .armour, for: "p1", inCampaign: table.code, catalog: library)

        let sheet = CharacterSheet(character: hero("fighter", dex: 16),
                                   gear: table.playerCampaign.equippedGear(of: "p1", catalog: library))
        XCTAssertEqual(sheet.armorClass, 15 + 2 + 1, "base + capped Dex + magic")
    }

    func testAStatlessCopyOfAMagicWeaponStillAsksForItsBaseWeapon() throws {
        let copy = CustomItems.copy(of: try libraryItem("weapon-plus-1"))
        let catalog = library.adding([copy])
        XCTAssertFalse(GearItem.baseOptions(for: copy, in: catalog).isEmpty)
        let gear = GearItem(item: copy, base: try libraryItem("longsword"))
        XCTAssertEqual(gear.attackBonus, 1)
        XCTAssertEqual(gear.allowedSlots, [.mainHand, .offHand])
    }

    func testACopiedPotionStillWorks() async throws {
        let table = ItemTable()
        try await table.setUp()
        var tonic = CustomItems.copy(of: try libraryItem("potion-of-healing"))
        tonic.name = "Desert Tonic"
        tonic = try await table.make(tonic)
        try await table.player.usePotion(itemID: tonic.id, for: "p1", inCampaign: table.code, roller: .sequence([1, 1]))
        XCTAssertTrue(table.playerCampaign.inventory(of: "p1").isEmpty, "drunk")
        XCTAssertFalse(table.playerCampaign.combatState(of: "p1").events.isEmpty)
    }
}

// MARK: - Storage

final class CustomItemStorageTests: XCTestCase {
    func testCampaignsSaveCustomItemsAndOldSavesStillLoad() throws {
        var campaign = Campaign(name: "Sands", joinCode: "717171", dungeonMaster: CampaignMember(id: "dm", name: "Dana"))
        campaign.apply(CustomItemChange(item: CustomItems.simple(name: "Scorpion claw", value: Cost(amount: 3, coin: .sp)),
                                        authorID: "dm", date: Date(timeIntervalSince1970: 1_000)))
        let data = try JSONEncoder().encode(campaign)
        XCTAssertEqual(try JSONDecoder().decode(Campaign.self, from: data), campaign)

        let old = #"{"name":"Old","joinCode":"111111","dungeonMaster":{"id":"dm","name":"Dana"}}"#
        XCTAssertEqual(try JSONDecoder().decode(Campaign.self, from: Data(old.utf8)).customItemChanges, [])
    }

    func testLibraryItemsSavedBeforeTheNewFieldsStillLoad() throws {
        let json = #"{"id":"club","name":"Club","category":"weapons","group":"Simple Melee","requiresAttunement":false,"description":""}"#
        let item = try JSONDecoder().decode(EquipmentItem.self, from: Data(json.utf8))
        XCTAssertNil(item.basedOn)
        XCTAssertNil(item.magicBonus)
        XCTAssertEqual(item.traitsID, "club")
    }

    func testAddingToACatalogReplacesOlderVersions() throws {
        var item = CustomItems.simple(name: "Claw")
        let once = library.adding([item])
        item.name = "Big claw"
        let twice = once.adding([item])
        XCTAssertEqual(twice.item(id: item.id)?.name, "Big claw")
        XCTAssertEqual(twice.baseItems.count, library.baseItems.count + 1)
        XCTAssertEqual(library.adding([]), library)
    }
}
