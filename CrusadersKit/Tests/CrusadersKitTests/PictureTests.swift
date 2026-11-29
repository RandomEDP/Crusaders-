import XCTest
@testable import CrusadersKit

/// Pictures on Library items, creatures, the DM's campaign items and player characters.
@MainActor
final class PictureTests: XCTestCase {
    private let small = Data(repeating: 0xAB, count: 20_000)
    private let tooBig = Data(repeating: 0xAB, count: PictureLimits.maxBytes + 1)
    private let club = EquipmentItem(id: "club", name: "Club", category: .weapons, group: "Simple Melee",
                                     weapon: WeaponStats(damage: "1d4", damageType: .bludgeoning))

    // MARK: Limits

    func testLimitsAcceptNoPictureOrASmallOne() {
        XCTAssertTrue(PictureLimits.accepts(nil))
        XCTAssertTrue(PictureLimits.accepts(small))
        XCTAssertTrue(PictureLimits.accepts(Data(count: PictureLimits.maxBytes)))
        XCTAssertFalse(PictureLimits.accepts(tooBig))
        XCTAssertFalse(PictureLimits.accepts(Data()))
    }

    func testBase64PictureStillFitsInOneCloudKitRecord() {
        // A CloudKit record holds 1 MB; the picture is base64 in JSON alongside the rest of the item.
        XCTAssertLessThan(Data(count: PictureLimits.maxBytes).base64EncodedString().utf8.count, 300_000)
    }

    func testFittedSizeKeepsTheShapeAndNeverGrows() {
        XCTAssertTrue(PictureLimits.fittedSize(width: 4032, height: 3024) == (512, 384))
        XCTAssertTrue(PictureLimits.fittedSize(width: 1000, height: 2000) == (256, 512))
        XCTAssertTrue(PictureLimits.fittedSize(width: 200, height: 100) == (200, 100))
        XCTAssertTrue(PictureLimits.fittedSize(width: 5000, height: 10) == (512, 1))
        XCTAssertTrue(PictureLimits.fittedSize(width: 0, height: 10) == (0, 0))
    }

    // MARK: Saved with the thing it belongs to

    func testItemPictureRoundTripsAndOldItemsStillLoad() throws {
        var item = club
        item.picture = small
        let decoded = try JSONDecoder().decode(EquipmentItem.self, from: JSONEncoder().encode(item))
        XCTAssertEqual(decoded.picture, small)
        XCTAssertNil(try JSONDecoder().decode(EquipmentItem.self, from: JSONEncoder().encode(club)).picture)
        XCTAssertTrue(try SRDItems.load().allSatisfy { $0.picture == nil }, "SRD items come without pictures")
    }

    func testCreaturePictureRoundTrips() throws {
        var creature = Creature.newCustom()
        creature.name = "Mire Toad"
        creature.picture = small
        let decoded = try JSONDecoder().decode(Creature.self, from: JSONEncoder().encode(creature))
        XCTAssertEqual(decoded.picture, small)
        XCTAssertTrue(try SRDCreatures.load().allSatisfy { $0.picture == nil })
    }

    func testCharacterPictureRoundTripsAndOldCharactersStillLoad() throws {
        var hero = PlayerCharacter(name: "Aria", race: "Elf", characterClass: "Wizard")
        hero.picture = small
        let decoded = try CharacterCoding.decode(try CharacterCoding.encode(hero))
        XCTAssertEqual(decoded.picture, small)

        let old = #"{"id":"00000000-0000-0000-0000-000000000001","name":"Old","race":"Elf","characterClass":"Wizard"}"#
        XCTAssertNil(try JSONDecoder().decode(PlayerCharacter.self, from: Data(old.utf8)).picture)
        let broken = #"{"id":"00000000-0000-0000-0000-000000000001","name":"Old","picture":42}"#
        XCTAssertNil(try JSONDecoder().decode(PlayerCharacter.self, from: Data(broken.utf8)).picture,
                     "a bad picture never stops a character loading")
    }

    func testValidatorsRejectPicturesThatAreTooBig() throws {
        var item = club
        item.picture = small
        XCTAssertEqual(try ItemValidator.validated(item).picture, small)
        item.picture = tooBig
        XCTAssertThrowsError(try ItemValidator.validated(item)) {
            XCTAssertEqual($0 as? ItemValidationError, .pictureTooLarge)
        }

        var creature = Creature.newCustom()
        creature.name = "Mire Toad"
        creature.picture = small
        XCTAssertEqual(try CreatureValidator.validated(creature).picture, small)
        creature.picture = tooBig
        XCTAssertThrowsError(try CreatureValidator.validated(creature)) {
            XCTAssertEqual($0 as? CreatureValidationError, .pictureTooLarge)
        }
    }

    func testCreatorAddsAPictureToALibraryItem() async throws {
        let store = InMemoryItemOverrideStore()
        let library = ItemLibrary(baseItems: [club], store: store, creatorAccess: FixedCreatorAccess(isCreator: true))
        await library.refresh()
        var edited = club
        edited.picture = small
        try await library.save(edited)
        XCTAssertEqual(library.catalog.item(id: "club")?.picture, small)
        XCTAssertTrue(library.catalog.isEdited("club"))
        let saved = try await store.loadOverrides()
        XCTAssertEqual(saved.first?.picture, small, "saved for every player")
    }

    func testCreatorAddsAPictureToACreature() async throws {
        let store = InMemoryCreatureStore()
        let library = CreatureLibrary(baseCreatures: try SRDCreatures.load(), store: store,
                                      creatorAccess: FixedCreatorAccess(isCreator: true))
        await library.refresh()
        var goblin = try XCTUnwrap(library.catalog.creature(id: "goblin"))
        goblin.picture = small
        try await library.save(goblin)
        XCTAssertEqual(library.catalog.creature(id: "goblin")?.picture, small)
        let saved = try await store.loadCreatures()
        XCTAssertEqual(saved.first?.picture, small)
    }

    func testCampaignItemsKeepTheirPictureAndCopiesTakeIt() throws {
        var claw = CustomItems.simple(name: "Scorpion claw")
        claw.picture = small
        XCTAssertEqual(try CustomItems.validated(claw).picture, small)
        XCTAssertEqual(CustomItems.copy(of: claw).picture, small)
        claw.picture = tooBig
        XCTAssertThrowsError(try CustomItems.validated(claw))
    }

    // MARK: Character pictures in campaigns

    private let hero = PlayerCharacter(name: "Aria", race: "Elf", characterClass: "Wizard")

    private func campaignWithPlayer() async throws -> (dm: CampaignManager, player: CampaignManager, code: String) {
        let shared = InMemoryCampaignDirectory()
        let dm = CampaignManager(directory: shared, persistence: InMemoryCampaignPersistence(),
                                 makeCode: { "042917" }, newMemberID: { "dm" })
        let player = CampaignManager(directory: shared, persistence: InMemoryCampaignPersistence(), newMemberID: { "p1" })
        try await dm.create(name: "Night Below", yourName: "Dana")
        try await player.join(code: "042917", yourName: "Aria", character: hero)
        return (dm, player, "042917")
    }

    func testPlayerSharesTheirCharacterPictureWithTheDM() async throws {
        let (dm, player, code) = try await campaignWithPlayer()
        XCTAssertNil(player.campaign(code: code)?.picture(of: "p1"))

        let updated = try await player.sharePicture(small, characterID: hero.id, inCampaign: code)
        XCTAssertEqual(updated?.picture(of: "p1"), small)
        await dm.refresh()
        XCTAssertEqual(dm.campaign(code: code)?.picture(of: "p1"), small)

        // The same picture again saves nothing; removing it does.
        let again = try await player.sharePicture(small, characterID: hero.id, inCampaign: code)
        XCTAssertNil(again)
        try await player.sharePicture(nil, characterID: hero.id, inCampaign: code)
        await dm.refresh()
        XCTAssertNil(dm.campaign(code: code)?.picture(of: "p1"))
        XCTAssertEqual(dm.campaign(code: code)?.portraitChanges.count, 2)
    }

    func testOnlyThePlayerCanSetTheirPictureAndOnlyForTheirCharacter() async throws {
        let (dm, player, code) = try await campaignWithPlayer()
        let byDM = try await dm.sharePicture(small, characterID: hero.id, inCampaign: code)
        XCTAssertNil(byDM, "the DM has no character here")
        let otherCharacter = try await player.sharePicture(small, characterID: UUID(), inCampaign: code)
        XCTAssertNil(otherCharacter)

        do {
            try await player.sharePicture(tooBig, characterID: hero.id, inCampaign: code)
            XCTFail("too big")
        } catch {
            XCTAssertEqual(error as? PictureError, .tooLarge)
        }

        // A change written by someone else (e.g. a tampered record) is ignored.
        var campaign = try XCTUnwrap(dm.campaign(code: code))
        campaign.apply(PortraitChange(playerID: "p1", characterID: hero.id, picture: small, authorID: "dm"))
        XCTAssertNil(campaign.picture(of: "p1"))
    }

    func testLatestPictureWinsAndCampaignsSavedBeforePicturesStillLoad() throws {
        var campaign = Campaign(name: "Tomb", joinCode: "111111", dungeonMaster: CampaignMember(id: "dm", name: "Dana"),
                                players: [CampaignMember(id: "p1", name: "Aria", character: CampaignCharacter(hero))])
        let other = Data(repeating: 1, count: 10)
        campaign.apply(PortraitChange(playerID: "p1", characterID: hero.id, picture: other, authorID: "p1",
                                      date: Date(timeIntervalSince1970: 2)))
        let first = PortraitChange(playerID: "p1", characterID: hero.id, picture: small, authorID: "p1",
                                   date: Date(timeIntervalSince1970: 1))
        campaign.apply(first)
        campaign.apply(first)
        XCTAssertEqual(campaign.portraitChanges.count, 2)
        XCTAssertEqual(campaign.picture(of: "p1"), other)

        let decoded = try JSONDecoder().decode(Campaign.self, from: JSONEncoder().encode(campaign))
        XCTAssertEqual(decoded.picture(of: "p1"), other)

        let old = #"{"name":"Tomb","joinCode":"111111","dungeonMaster":{"id":"dm","name":"Dana"}}"#
        XCTAssertEqual(try JSONDecoder().decode(Campaign.self, from: Data(old.utf8)).portraitChanges, [])
    }
}
