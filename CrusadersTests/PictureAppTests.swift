import XCTest
import UIKit
import CloudKit
import CrusadersKit
@testable import Crusaders

/// Photos are shrunk before saving, character pictures reach the DM, and they're stored in iCloud
/// inside the existing `LoadoutChange` record type, so no new schema is needed.
@MainActor
final class PictureAppTests: XCTestCase {
    private func makeModel(_ directory: CampaignDirectory) -> AppModel {
        AppModel(campaigns: CampaignManager(directory: directory, persistence: InMemoryCampaignPersistence()))
    }

    /// A busy photo-sized picture that doesn't compress well, like a real camera photo.
    private func noisyPhoto(width: CGFloat = 4032, height: CGFloat = 3024) -> UIImage {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        var generator = SystemRandomNumberGenerator()
        return UIGraphicsImageRenderer(size: CGSize(width: width, height: height), format: format).image { context in
            for _ in 0..<4000 {
                UIColor(red: .random(in: 0...1, using: &generator), green: .random(in: 0...1, using: &generator),
                        blue: .random(in: 0...1, using: &generator), alpha: 1).setFill()
                context.fill(CGRect(x: .random(in: 0...width, using: &generator), y: .random(in: 0...height, using: &generator),
                                    width: .random(in: 4...200, using: &generator), height: .random(in: 4...200, using: &generator)))
            }
        }
    }

    func testPhotosAreShrunkToASmallJPEG() throws {
        let data = try XCTUnwrap(PictureProcessing.prepare(noisyPhoto()))
        XCTAssertLessThanOrEqual(data.count, PictureLimits.maxBytes)
        XCTAssertTrue(PictureLimits.accepts(data))
        let image = try XCTUnwrap(UIImage(data: data))
        let longest = max(image.size.width * image.scale, image.size.height * image.scale)
        XCTAssertLessThanOrEqual(longest, CGFloat(PictureLimits.maxPixelSize))
        XCTAssertEqual(image.size.width / image.size.height, 4032.0 / 3024.0, accuracy: 0.01, "keeps its shape")
    }

    func testATinyLimitShrinksFurtherOrGivesUp() throws {
        let data = try XCTUnwrap(PictureProcessing.prepare(noisyPhoto(), maxBytes: 20_000))
        XCTAssertLessThanOrEqual(data.count, 20_000)
        XCTAssertNil(PictureProcessing.prepare(noisyPhoto(), maxBytes: 10))
        XCTAssertNil(PictureProcessing.prepare(data: Data("not a picture".utf8)))
    }

    func testSmallPicturesAreNotMadeBigger() throws {
        let data = try XCTUnwrap(PictureProcessing.prepare(noisyPhoto(width: 120, height: 80)))
        let image = try XCTUnwrap(UIImage(data: data))
        XCTAssertEqual(image.size.width * image.scale, 120)
    }

    func testPlayersCharacterPictureIsSavedAndReachesTheDM() async throws {
        let directory = InMemoryCampaignDirectory()
        let dm = makeModel(directory)
        let player = makeModel(directory)
        var draft = CharacterDraft.starter(catalog: player.rules)
        draft.name = "Thalia"
        let hero = try player.createCharacter(from: draft)
        let campaign = try await dm.createCampaign(name: "Tomb", yourName: "Dana")
        try await player.joinCampaign(code: campaign.joinCode, yourName: "Aria", characterID: hero.id)
        let playerID = player.campaigns.me.id

        let picture = try XCTUnwrap(PictureProcessing.prepare(noisyPhoto(width: 600, height: 600)))
        try await player.setPicture(picture, for: hero.id)
        XCTAssertEqual(player.character(id: hero.id)?.picture, picture)
        await dm.campaigns.refresh()
        XCTAssertEqual(dm.campaigns.campaign(code: campaign.joinCode)?.picture(of: playerID), picture)

        try await player.setPicture(nil, for: hero.id)
        XCTAssertNil(player.character(id: hero.id)?.picture)
        await dm.campaigns.refresh()
        XCTAssertNil(dm.campaigns.campaign(code: campaign.joinCode)?.picture(of: playerID))
    }

    func testPictureChosenBeforeJoiningIsSharedOnJoin() async throws {
        let directory = InMemoryCampaignDirectory()
        let dm = makeModel(directory)
        let player = makeModel(directory)
        var draft = CharacterDraft.starter(catalog: player.rules)
        draft.name = "Thalia"
        let hero = try player.createCharacter(from: draft)
        let picture = Data(repeating: 7, count: 1_000)
        try await player.setPicture(picture, for: hero.id)

        let campaign = try await dm.createCampaign(name: "Tomb", yourName: "Dana")
        try await player.joinCampaign(code: campaign.joinCode, yourName: "Aria", characterID: hero.id)
        await dm.campaigns.refresh()
        XCTAssertEqual(dm.campaigns.campaign(code: campaign.joinCode)?.picture(of: player.campaigns.me.id), picture)
    }

    func testTooBigPicturesAreRefused() async throws {
        let model = makeModel(InMemoryCampaignDirectory())
        var draft = CharacterDraft.starter(catalog: model.rules)
        draft.name = "Thalia"
        let hero = try model.createCharacter(from: draft)
        do {
            try await model.setPicture(Data(count: PictureLimits.maxBytes + 1), for: hero.id)
            XCTFail("too big")
        } catch {
            XCTAssertEqual(error as? PictureError, .tooLarge)
        }
        XCTAssertNil(model.character(id: hero.id)?.picture)
    }

    func testCloudKitPictureRecordsRoundTripInsideLoadoutChange() throws {
        let change = PortraitChange(playerID: "p1", characterID: UUID(), picture: Data(repeating: 9, count: 2_000),
                                    authorID: "p1", date: Date(timeIntervalSince1970: 3_000))
        let record = CloudKitCampaignDirectory.portraitRecord(change, code: "042917")
        XCTAssertEqual(record.recordType, "LoadoutChange", "no new record type for Ethan to add")
        XCTAssertEqual(record.recordID.recordName, "portrait-\(change.id.uuidString)")
        XCTAssertEqual(record["joinCode"] as? String, "042917")
        XCTAssertEqual(record["playerID"] as? String, "p1")
        XCTAssertEqual(CloudKitCampaignDirectory.portraitChange(from: record), change)

        // Never mixed up with loadouts or campaign items, so older app versions skip picture records.
        XCTAssertNil(CloudKitCampaignDirectory.loadoutChange(from: record))
        XCTAssertNil(CloudKitCampaignDirectory.customItemChange(from: record))
        let loadout = LoadoutChange(playerID: "p1", loadout: Loadout(mainHandID: "longsword"), authorID: "p1",
                                    date: Date(timeIntervalSince1970: 3_000))
        XCTAssertNil(CloudKitCampaignDirectory.portraitChange(from: CloudKitCampaignDirectory.loadoutRecord(loadout, code: "042917")))

        record["loadout"] = "not json" as CKRecordValue
        XCTAssertNil(CloudKitCampaignDirectory.portraitChange(from: record))
    }

    func testLibraryItemAndCreaturePicturesTravelInTheExistingPayload() throws {
        var item = EquipmentItem(id: "club", name: "Club", category: .weapons, group: "Simple Melee")
        item.picture = Data(repeating: 3, count: 500)
        let itemJSON = try CloudKitItemOverrideStore.encode(item)
        XCTAssertTrue(itemJSON.contains("\"picture\""))
        let itemRecord = CKRecord(recordType: "ItemOverride")
        itemRecord["payload"] = itemJSON as CKRecordValue
        XCTAssertEqual(CloudKitItemOverrideStore.decode(itemRecord)?.picture, item.picture)

        var creature = Creature.newCustom()
        creature.name = "Mire Toad"
        creature.picture = Data(repeating: 4, count: 500)
        let creatureRecord = CKRecord(recordType: "CreatureEntry")
        creatureRecord["payload"] = try CloudKitCreatureStore.encode(creature) as CKRecordValue
        XCTAssertEqual(CloudKitCreatureStore.decode(creatureRecord)?.picture, creature.picture)
    }
}
