import XCTest
import CloudKit
import CrusadersKit
@testable import Crusaders

@MainActor
final class AppModelTests: XCTestCase {
    /// A model whose campaigns live in memory, so tests never touch files saved by earlier runs.
    private func makeModel(directory: CampaignDirectory = InMemoryCampaignDirectory()) -> AppModel {
        AppModel(campaigns: CampaignManager(directory: directory, persistence: InMemoryCampaignPersistence()))
    }

    func testStartsWithNoCharactersOrCampaignsAndPlaceholderLibrary() {
        let model = makeModel()
        XCTAssertTrue(model.roster.characters.isEmpty)
        XCTAssertTrue(model.campaigns.campaigns.isEmpty)
        XCTAssertFalse(model.libraryCategories.isEmpty)
    }

    func testAddAndDeleteCharacter() throws {
        let model = makeModel()
        try model.addCharacter(name: "Aria", race: "Elf", characterClass: "Wizard", level: 2)
        XCTAssertEqual(model.roster.characters.map(\.name), ["Aria"])
        model.deleteCharacters(atOffsets: IndexSet(integer: 0))
        XCTAssertTrue(model.roster.characters.isEmpty)
    }

    func testCreateCampaignMakesYouTheDMWithASixDigitCode() async throws {
        let model = makeModel()
        let campaign = try await model.createCampaign(name: "Night Below", yourName: "Dana")
        XCTAssertEqual(model.campaigns.role(in: campaign), .dungeonMaster)
        XCTAssertEqual(campaign.dungeonMaster.name, "Dana")
        XCTAssertEqual(campaign.joinCode.count, 6)
        XCTAssertTrue(campaign.joinCode.allSatisfy(\.isNumber))
        XCTAssertEqual(model.campaigns.campaigns, [campaign])
    }

    func testFriendJoinsWithTheCodeAsAPlayer() async throws {
        let shared = InMemoryCampaignDirectory()
        let dm = makeModel(directory: shared)
        let friend = makeModel(directory: shared)
        var draft = CharacterDraft.starter(catalog: friend.rules)
        draft.name = "Thalia"
        let hero = try friend.createCharacter(from: draft)
        let campaign = try await dm.createCampaign(name: "Tomb", yourName: "Dana")
        let joined = try await friend.joinCampaign(code: campaign.joinCode, yourName: "Aria", characterID: hero.id)
        XCTAssertEqual(joined.player(id: friend.campaigns.me.id)?.character?.name, "Thalia")
        XCTAssertEqual(joined.name, "Tomb")
        XCTAssertEqual(friend.campaigns.role(in: joined), .player)
        XCTAssertEqual(joined.dungeonMaster.name, "Dana")
        XCTAssertEqual(joined.players.map(\.name), ["Aria"])
    }

    func testJoiningWithAnImportedCharacterPutsItsCoinsInThePurse() async throws {
        let shared = InMemoryCampaignDirectory()
        let dm = makeModel(directory: shared)
        let friend = makeModel(directory: shared)
        var sheet = ImportedSheet()
        sheet.coins = [.init(coin: .gp, count: 44)]
        let hero = try friend.saveImport(SheetImport(sheet: sheet, name: "Omi", issues: []))
        let campaign = try await dm.createCampaign(name: "Tomb", yourName: "Dana")
        let joined = try await friend.joinCampaign(code: campaign.joinCode, yourName: "Ethan", characterID: hero.id)
        let playerID = friend.campaigns.me.id
        XCTAssertEqual(joined.purse(of: playerID), CoinPurse([.gp: 44]))

        await friend.bringImportedCoins(inCampaign: campaign.joinCode)
        await dm.campaigns.refresh()
        XCTAssertEqual(dm.campaigns.campaign(code: campaign.joinCode)?.purse(of: playerID), CoinPurse([.gp: 44]),
                       "brought once, and the DM sees it")
    }

    func testDefaultCampaignsWithoutICloudOfferTheSampleAndArentShared() async throws {
        let manager = CampaignManager.makeDefault(arguments: ["-inMemoryCampaigns"], cloudKitEnabled: false)
        XCTAssertFalse(manager.isShared)
        let joined = try await manager.join(code: InMemoryCampaignDirectory.sampleCode, yourName: "Aria",
                                            character: PlayerCharacter(name: "Thalia", race: "Human", characterClass: "Fighter"))
        XCTAssertEqual(joined.name, "The Sunken Citadel")
        XCTAssertEqual(manager.role(in: joined), .player)
    }

    func testDMGivesAnItemAndThePlayerUsesIt() async throws {
        let shared = InMemoryCampaignDirectory()
        let dm = makeModel(directory: shared)
        let friend = makeModel(directory: shared)
        var draft = CharacterDraft.starter(catalog: friend.rules)
        draft.name = "Thalia"
        let hero = try friend.createCharacter(from: draft)
        let campaign = try await dm.createCampaign(name: "Tomb", yourName: "Dana")
        try await friend.joinCampaign(code: campaign.joinCode, yourName: "Aria", characterID: hero.id)
        await dm.campaigns.refresh()

        let potion = try XCTUnwrap(dm.itemLibrary.catalog.item(id: "potion-of-healing"))
        let playerID = friend.campaigns.me.id
        try await dm.addItem(potion, quantity: 2, to: playerID, inCampaign: campaign.joinCode)
        await friend.campaigns.refresh()
        try await friend.removeItem("potion-of-healing", from: playerID, inCampaign: campaign.joinCode)
        XCTAssertEqual(friend.campaigns.campaign(code: campaign.joinCode)?.inventory(of: playerID).first?.quantity, 1)
        do {
            try await friend.addItem(potion, quantity: 1, to: playerID, inCampaign: campaign.joinCode)
            XCTFail("players can't add")
        } catch {
            XCTAssertEqual(error as? CampaignError, .onlyDungeonMasterCanAdd)
        }
    }

    func testDMTestCampaignLaunchArgument() {
        let manager = CampaignManager.makeDefault(arguments: ["-dmTestCampaign"], cloudKitEnabled: false)
        let campaign = manager.campaigns.first
        XCTAssertEqual(campaign?.name, "Test Table")
        XCTAssertEqual(campaign.flatMap { manager.role(in: $0) }, .dungeonMaster)
        XCTAssertEqual(campaign?.players.first?.character?.name, "Thorin")
    }

    func testCloudKitInventoryAndCharacterRecordsRoundTrip() {
        let change = InventoryChange(playerID: "p1", itemID: "rope", itemName: "Rope", delta: -1, authorID: "p1",
                                     date: Date(timeIntervalSince1970: 1_000))
        let record = CloudKitCampaignDirectory.inventoryRecord(change, code: "042917")
        XCTAssertEqual(record.recordType, "InventoryChange")
        XCTAssertEqual(record["joinCode"] as? String, "042917")
        XCTAssertEqual(CloudKitCampaignDirectory.inventoryChange(from: record), change)

        let player = CampaignMember(id: "p1", name: "Aria",
                                    character: CampaignCharacter(id: UUID(), name: "Thalia", summary: "Level 1 Human Fighter"))
        XCTAssertEqual(CloudKitCampaignDirectory.player(from: CloudKitCampaignDirectory.playerRecord(player, code: "042917")), player)
    }

    func testAppModelChatStaysOnThePhoneWhileICloudIsOff() async throws {
        let model = makeModel()
        let campaign = try await model.createCampaign(name: "Night Below", yourName: "Dana")
        try await model.chat.send("Welcome!", in: .party, campaign: campaign, as: model.campaigns.me)
        await model.chat.load(.party, campaign: campaign, viewer: model.campaigns.me)
        XCTAssertEqual(model.chat.messages(in: .party, campaign: campaign, viewer: model.campaigns.me).map(\.text), ["Welcome!"])
    }

    func testCloudKitChatRecordsRoundTrip() {
        let party = ChatMessage(channel: .party, senderID: "p1", senderName: "Sam", text: "Hello",
                                sentAt: Date(timeIntervalSince1970: 1_000))
        let partyRecord = CloudKitChatService.record(for: party, code: "042917", zoneID: nil)
        XCTAssertEqual(partyRecord.recordType, "ChatMessage")
        XCTAssertEqual(partyRecord.recordID.recordName, "chat-\(party.id.uuidString)")
        XCTAssertEqual(partyRecord.recordID.zoneID, CKRecordZone.default().zoneID)
        XCTAssertEqual(partyRecord["joinCode"] as? String, "042917")
        XCTAssertEqual(CloudKitChatService.message(from: partyRecord), party)

        // Private chats never go to the public database's default zone: they live in the DM's shared zone.
        let zoneID = CKRecordZone.ID(zoneName: CloudKitChatService.zoneName(code: "042917", playerID: "p1"),
                                     ownerName: CKCurrentUserDefaultName)
        XCTAssertEqual(zoneID.zoneName, "whisper-042917-p1")
        let whisper = ChatMessage(channel: .whisper(playerID: "p1"), senderID: "dm", senderName: "Dana",
                                  text: "You hear a voice in your head", isNarration: true,
                                  sentAt: Date(timeIntervalSince1970: 2_000))
        let whisperRecord = CloudKitChatService.record(for: whisper, code: "042917", zoneID: zoneID)
        XCTAssertEqual(whisperRecord.recordType, "WhisperMessage")
        XCTAssertEqual(whisperRecord.recordID.zoneID, zoneID)
        XCTAssertEqual(CloudKitChatService.message(from: whisperRecord), whisper)

        let url = URL(string: "https://www.icloud.com/share/abc")!
        let invite = CloudKitChatService.inviteRecord(code: "042917", playerID: "p1", shareURL: url)
        XCTAssertEqual(invite.recordType, "WhisperInvite")
        XCTAssertEqual(invite.recordID.recordName, "whisper-invite-042917-p1")
        XCTAssertEqual(CloudKitChatService.shareURL(from: invite), url)
        XCTAssertNil(CloudKitChatService.message(from: CKRecord(recordType: "ChatMessage")))
    }

    func testCloudKitChatRecordsCarryASentMap() {
        let map = SharedMap(sourceMapID: UUID(), title: "The Reach", picture: Data([1, 2, 3]), scaleMiles: 300,
                            terrain: nil, version: Date(timeIntervalSince1970: 3_000))
        let message = ChatMessage(channel: .whisper(playerID: "p1"), senderID: "dm", senderName: "Dana",
                                  text: map.chatText, sentAt: Date(timeIntervalSince1970: 3_000), sharedMap: map)
        let zoneID = CKRecordZone.ID(zoneName: "whisper-042917-p1", ownerName: CKCurrentUserDefaultName)
        let record = CloudKitChatService.record(for: message, code: "042917", zoneID: zoneID)
        XCTAssertNotNil(record["map"] as? Data)
        XCTAssertEqual(CloudKitChatService.message(from: record), message)

        // A plain message has no map field, so nothing changes for it, and a map this version can't read is dropped.
        let plain = ChatMessage(channel: .party, senderID: "p1", senderName: "Sam", text: "Hi")
        let plainRecord = CloudKitChatService.record(for: plain, code: "042917", zoneID: nil)
        XCTAssertNil(plainRecord["map"])
        plainRecord["map"] = Data("not a map".utf8) as CKRecordValue
        XCTAssertNil(CloudKitChatService.message(from: plainRecord)?.sharedMap)
        XCTAssertEqual(CloudKitChatService.message(from: plainRecord)?.text, "Hi")
    }

    func testCloudKitChatErrorsSayWhichStepFailedAndWhy() {
        func text(_ error: Error, _ step: String = "set up Lucy's private chat (saving the share)") -> String {
            CloudKitChatService.chatError(error, step: step).localizedDescription
        }
        let offline = text(CKError(.networkUnavailable), "load the party chat")
        XCTAssertTrue(offline.hasPrefix("Couldn't load the party chat. This phone couldn't reach iCloud."), offline)
        XCTAssertTrue(offline.contains("CloudKit error \(CKError.Code.networkUnavailable.rawValue)"), offline)
        XCTAssertTrue(text(CKError(.notAuthenticated)).contains("isn't signed in to iCloud"))
        XCTAssertTrue(text(CKError(.serverRejectedRequest)).contains("iCloud rejected the request"))

        // A failed batch reports the real error of the item inside it.
        let partial = CKError(.partialFailure, userInfo: [
            CKPartialErrorsByItemIDKey: [CKRecord.ID(recordName: "cloudkit.zoneshare"): CKError(.permissionFailure)]
        ])
        XCTAssertTrue(text(partial).contains("CloudKit error \(CKError.Code.permissionFailure.rawValue)"), text(partial))

        // Errors the app already explains pass through unchanged.
        XCTAssertEqual(CloudKitChatService.chatError(ChatError.privateChatNotReady, step: "x"), .privateChatNotReady)
    }

    func testPrivateChatNeedsTwoDifferentICloudAccounts() throws {
        let lucy = CKRecord.ID(recordName: "_abc123")
        XCTAssertEqual(try CloudKitChatService.shareableUserID(lucy, playerName: "Lucy"), lucy)
        XCTAssertThrowsError(try CloudKitChatService.shareableUserID(CKRecord.ID(recordName: CKCurrentUserDefaultName),
                                                                     playerName: "Lucy")) { error in
            XCTAssertTrue(error.localizedDescription.contains("same iCloud account"), error.localizedDescription)
        }
        XCTAssertThrowsError(try CloudKitChatService.shareableUserID(nil, playerName: "Lucy"))
    }

    func testCloudKitCampaignRecordsRoundTrip() {
        let campaign = Campaign(name: "Night Below", joinCode: "042917",
                                dungeonMaster: CampaignMember(id: "dm", name: "Dana"))
        let record = CloudKitCampaignDirectory.record(for: campaign)
        XCTAssertEqual(record.recordType, "Campaign")
        XCTAssertEqual(record.recordID.recordName, "campaign-042917")
        XCTAssertEqual(CloudKitCampaignDirectory.campaign(from: record), campaign)

        let aria = CampaignMember(id: "p1", name: "Aria")
        let playerRecord = CloudKitCampaignDirectory.playerRecord(aria, code: "042917")
        XCTAssertEqual(playerRecord.recordType, "CampaignPlayer")
        XCTAssertEqual(playerRecord.recordID.recordName, "player-042917-p1")
        XCTAssertEqual(playerRecord["joinCode"] as? String, "042917")
        XCTAssertEqual(CloudKitCampaignDirectory.player(from: playerRecord), aria)

        XCTAssertNil(CloudKitCampaignDirectory.campaign(from: CKRecord(recordType: "Campaign")))
    }

    func testItemLibraryShipsWithSRDItemsAndIsViewOnlyByDefault() async {
        let model = makeModel()
        XCTAssertGreaterThan(model.itemLibrary.catalog.baseItems.count, 250)
        await model.itemLibrary.refresh()
        XCTAssertFalse(model.itemLibrary.isCreator)
    }

    func testCreatorModeLaunchArgumentUnlocksEditingInDebug() async throws {
        let library = ItemLibrary.makeDefault(arguments: ["-creatorMode"])
        await library.refresh()
        XCTAssertTrue(library.isCreator)
        var club = try XCTUnwrap(library.catalog.item(id: "club"))
        club.name = "Big Club"
        try await library.save(club)
        XCTAssertEqual(library.catalog.item(id: "club")?.name, "Big Club")
    }

    func testWithoutICloudEditingIsOffAndExplained() async {
        let library = ItemLibrary.makeDefault(arguments: [], cloudKitEnabled: false)
        await library.refresh()
        XCTAssertFalse(library.isCreator)
        XCTAssertNotNil(library.creatorStatus.problem)
        XCTAssertGreaterThan(library.catalog.items.count, 250)
    }

    func testThisBuildHasICloudSwitchedOn() {
        // The container exists, so builds are signed for iCloud. Debug builds still only use it with -useCloudKit.
        XCTAssertTrue(ItemLibrary.cloudKitEnabledInBuild)
    }

    func testCloudKitRecordEncodingRoundTrips() throws {
        let item = try XCTUnwrap(ItemLibrary.makeDefault(arguments: []).catalog.item(id: "longsword"))
        let record = CKRecord(recordType: CloudKitItemOverrideStore.recordType,
                              recordID: CloudKitItemOverrideStore.recordID(for: item.id))
        record["payload"] = try CloudKitItemOverrideStore.encode(item) as CKRecordValue
        XCTAssertEqual(record.recordID.recordName, "item-longsword")
        XCTAssertEqual(CloudKitItemOverrideStore.decode(record), item)
    }

    func testCreateCharacterFromDraftUsesSRDRules() throws {
        let model = makeModel()
        var draft = CharacterDraft.starter(catalog: model.rules)
        draft.name = "Bram"
        let hero = try model.createCharacter(from: draft)
        XCTAssertEqual(hero.summary, "Level 1 Human Fighter")
        XCTAssertEqual(model.sheet(for: hero.id)?.maxHitPoints, 12)
        XCTAssertNil(model.sheet(for: UUID()))
    }

    func testCreateCharacterRejectsBlankName() {
        let model = makeModel()
        XCTAssertThrowsError(try model.createCharacter(from: CharacterDraft.starter())) {
            XCTAssertEqual($0 as? CharacterError, .emptyName)
        }
        XCTAssertTrue(model.roster.characters.isEmpty)
    }

    func testAddExperienceReturnsLevelUpSummaryOnlyWhenLevelling() throws {
        let model = makeModel()
        var draft = CharacterDraft.starter()
        draft.name = "Bram"
        let hero = try model.createCharacter(from: draft)
        XCTAssertNil(try model.addExperience(100, to: hero.id))
        let summary = try XCTUnwrap(try model.addExperience(800, to: hero.id))
        XCTAssertEqual(summary.fromLevel, 1)
        XCTAssertEqual(summary.toLevel, 3)
        XCTAssertEqual(summary.levels.map(\.level), [2, 3])
        XCTAssertEqual(model.character(id: hero.id)?.experiencePoints, 900)
        XCTAssertThrowsError(try model.addExperience(0, to: hero.id))
    }

    func testToggleSpellAndSpendImprovementPoint() throws {
        let model = makeModel()
        var draft = CharacterDraft.starter()
        draft.name = "Bram"
        draft.level = 4
        let hero = try model.createCharacter(from: draft)
        model.toggleSpell("fire-bolt", for: hero.id)
        XCTAssertEqual(model.character(id: hero.id)?.spellIDs, ["fire-bolt"])
        model.toggleSpell("fire-bolt", for: hero.id)
        XCTAssertEqual(model.character(id: hero.id)?.spellIDs, [])

        try model.spendImprovementPoint(on: .con, for: hero.id)
        XCTAssertEqual(model.sheet(for: hero.id)?.unspentImprovementPoints, 1)
    }

    func testLevelUpRollsHitDiceForCharactersThatRoll() throws {
        let model = AppModel(diceRoller: .sequence([7]))
        var draft = CharacterDraft.starter()
        draft.name = "Roller"
        draft.selectHitPointMethod(.rolled)
        let hero = try model.createCharacter(from: draft)
        let summary = try XCTUnwrap(try model.addExperience(300, to: hero.id))
        XCTAssertEqual(model.character(id: hero.id)?.hitPointRolls, [7])
        XCTAssertEqual(summary.levels.first?.hitPointRoll, 7)
        XCTAssertEqual(summary.levels.first?.hitPointIncrease, 9)
    }

    // MARK: Equipment

    func testEquippedItemsApplyToTheCharacterSheet() async throws {
        let shared = InMemoryCampaignDirectory()
        let dm = makeModel(directory: shared)
        let friend = makeModel(directory: shared)
        var draft = CharacterDraft.starter(catalog: friend.rules)
        draft.name = "Thalia"
        let hero = try friend.createCharacter(from: draft)
        let campaign = try await dm.createCampaign(name: "Tomb", yourName: "Dana")
        try await friend.joinCampaign(code: campaign.joinCode, yourName: "Aria", characterID: hero.id)
        await dm.campaigns.refresh()

        let before = try XCTUnwrap(friend.sheet(for: hero.id))
        XCTAssertEqual(before.armorClass, 10 + before.modifier(.dex))
        XCTAssertEqual(friend.campaigns(playing: hero.id).map(\.joinCode), [campaign.joinCode])

        let playerID = friend.campaigns.me.id
        for id in ["chain-mail", "shield", "longsword"] {
            let item = try XCTUnwrap(dm.itemLibrary.catalog.item(id: id))
            try await dm.addItem(item, quantity: 1, to: playerID, inCampaign: campaign.joinCode)
        }
        await friend.campaigns.refresh()
        try await friend.equip("chain-mail", in: .armour, for: playerID, inCampaign: campaign.joinCode)
        try await friend.equip("shield", in: .shield, for: playerID, inCampaign: campaign.joinCode)
        try await friend.equip("longsword", in: .mainHand, for: playerID, inCampaign: campaign.joinCode)

        let after = try XCTUnwrap(friend.sheet(for: hero.id, campaignCode: campaign.joinCode))
        XCTAssertEqual(after.armorClass, 18, "chain mail 16 + shield 2")
        XCTAssertTrue(after.hasStealthDisadvantage)
        XCTAssertEqual(after.attacks.map(\.name), ["Longsword"])
        XCTAssertEqual(after.attacks.first?.attackBonus, after.modifier(.str) + after.proficiencyBonus)
        // With no campaign given, the sheet uses the first campaign the character plays in.
        XCTAssertEqual(friend.sheet(for: hero.id)?.armorClass, 18)

        try await friend.unequip("shield", for: playerID, inCampaign: campaign.joinCode)
        XCTAssertEqual(friend.sheet(for: hero.id)?.armorClass, 16)
    }

    func testCharactersOutsideCampaignsHaveNoGear() throws {
        let model = makeModel()
        var draft = CharacterDraft.starter(catalog: model.rules)
        draft.name = "Loner"
        let hero = try model.createCharacter(from: draft)
        XCTAssertEqual(model.gear(for: hero.id), .none)
        XCTAssertTrue(model.campaigns(playing: hero.id).isEmpty)
    }

    func testCloudKitLoadoutRecordsRoundTrip() {
        let loadout = Loadout(armourID: "armor-plus-1", shieldID: "shield", mainHandID: "longsword",
                              attunedIDs: ["holy-avenger"], baseItemIDs: ["armor-plus-1": "chain-mail"])
        let change = LoadoutChange(playerID: "p1", loadout: loadout, authorID: "dm", date: Date(timeIntervalSince1970: 2_000))
        let record = CloudKitCampaignDirectory.loadoutRecord(change, code: "042917")
        XCTAssertEqual(record.recordType, "LoadoutChange")
        XCTAssertEqual(record.recordID.recordName, "loadout-\(change.id.uuidString)")
        XCTAssertEqual(record["joinCode"] as? String, "042917")
        XCTAssertEqual(CloudKitCampaignDirectory.loadoutChange(from: record), change)

        record["loadout"] = "not json" as CKRecordValue
        XCTAssertNil(CloudKitCampaignDirectory.loadoutChange(from: record))
    }

    // MARK: Combat

    func testDamageAndPotionsShowOnTheCharacterSheet() async throws {
        let shared = InMemoryCampaignDirectory()
        let dm = makeModel(directory: shared)
        let friend = AppModel(campaigns: CampaignManager(directory: shared, persistence: InMemoryCampaignPersistence()),
                              diceRoller: .sequence([1]))
        var draft = CharacterDraft.starter(catalog: friend.rules)
        draft.name = "Thalia"
        let hero = try friend.createCharacter(from: draft)
        let campaign = try await dm.createCampaign(name: "Tomb", yourName: "Dana")
        try await friend.joinCampaign(code: campaign.joinCode, yourName: "Aria", characterID: hero.id)
        await dm.campaigns.refresh()
        let playerID = friend.campaigns.me.id

        let maxHP = try XCTUnwrap(friend.sheet(for: hero.id)).maxHitPoints
        try await dm.campaigns.dealDamage(5, type: .slashing, to: playerID, inCampaign: campaign.joinCode)
        let potion = try XCTUnwrap(dm.itemLibrary.catalog.item(id: "potion-of-healing"))
        try await dm.addItem(potion, quantity: 1, to: playerID, inCampaign: campaign.joinCode)
        await friend.campaigns.refresh()
        XCTAssertEqual(friend.sheet(for: hero.id)?.health.current, maxHP - 5)

        try await friend.usePotion("potion-of-healing", for: playerID, inCampaign: campaign.joinCode)
        XCTAssertEqual(friend.sheet(for: hero.id)?.health.current, maxHP - 5 + 4, "1 + 1 + 2 with the fixed dice")

        // The player's phone tells the DM the max HP and AC.
        await friend.reportStatus(inCampaign: campaign.joinCode)
        await dm.campaigns.refresh()
        let report = dm.campaigns.campaign(code: campaign.joinCode)?.combatState(of: playerID).lastReport
        XCTAssertEqual(report?.maxHitPoints, maxHP)
    }

    func testCloudKitCombatRecordsRoundTrip() {
        let effect = ActiveEffect(name: "Potion of Speed", startRound: 3, durationRounds: 10,
                                  modifiers: EffectModifiers(armorClassBonus: 2, speedMultiplier: 2))
        let event = CombatEvent(playerID: "p1", kind: .effectStarted(effect), authorID: "p1",
                                date: Date(timeIntervalSince1970: 3_000), note: "Potion of Speed: 10 rounds")
        let record = CloudKitCampaignDirectory.combatRecord(event, code: "042917")
        XCTAssertEqual(record.recordType, "CombatEvent")
        XCTAssertEqual(record["joinCode"] as? String, "042917")
        XCTAssertEqual(CloudKitCampaignDirectory.combatEvent(from: record), event)

        record["event"] = "nope" as CKRecordValue
        XCTAssertNil(CloudKitCampaignDirectory.combatEvent(from: record))
    }

    func testCloudKitCoinRecordsRoundTrip() {
        let change = CoinChange(playerID: "p1", deltas: [.gp: -1, .sp: 95], authorID: "p1",
                                date: Date(timeIntervalSince1970: 4_000), note: "Paid 5 sp")
        let record = CloudKitCampaignDirectory.coinRecord(change, code: "042917")
        XCTAssertEqual(record.recordType, "CoinChange")
        XCTAssertEqual(record["deltas"] as? String, #"{"gp":-1,"sp":95}"#)
        XCTAssertEqual(CloudKitCampaignDirectory.coinChange(from: record), change)
    }
}
