import CloudKit
import CrusadersKit

/// The shared campaign list in the CloudKit public database, so players on other phones can join by code.
///
/// Record type `Campaign`, one per campaign, named `campaign-<code>`:
/// - `name` (String), `joinCode` (String), `dmID` (String), `dmName` (String)
///
/// Record type `CampaignPlayer`, one per player per campaign, named `player-<code>-<memberID>`.
/// Each player creates their own record, so nobody needs write access to anyone else's:
/// - `joinCode` (String, queryable), `memberID` (String), `name` (String),
///   `characterID`, `characterName`, `characterSummary` (String): the character they joined with
///
/// Record type `InventoryChange`, one per item added or removed, named `inventory-<uuid>`, written by whoever made it:
/// - `joinCode` (String, queryable), `playerID`, `itemID`, `itemName`, `authorID` (String), `delta` (Int64),
///   `changedAt` (Date). The app ignores changes the rules don't allow (see `Campaign.allows`).
///
/// Record type `LoadoutChange`, one per change to what a character wears and holds, named `loadout-<uuid>`,
/// written by the player or the DM:
/// - `joinCode` (String, queryable), `playerID`, `authorID` (String), `changedAt` (Date),
///   `loadout` (String: the `Loadout` as JSON). The latest allowed change per player counts.
///
/// Items the DM makes for one campaign reuse the `LoadoutChange` record type (so no new schema is needed),
/// one record per saved version, named `campaignitem-<uuid>`, written by the DM:
/// - `joinCode` (String, queryable), `playerID` (empty), `authorID` (String), `changedAt` (Date),
///   `loadout` (String: the `CustomItemChange` as JSON). The latest version from the DM counts.
///   Older app versions skip these records, because they only read records named `loadout-…`.
///
/// Character pictures players share also reuse `LoadoutChange`, one record per change, named `portrait-<uuid>`,
/// written by the player: `joinCode`, `playerID`, `authorID`, `changedAt` as above, and
/// `loadout` (String: the `PortraitChange` as JSON, with the small JPEG in base64). The latest one counts.
///
/// Record type `CombatEvent`, one per damage, healing, potion effect or round change, named `combat-<uuid>`:
/// - `joinCode` (String, queryable), `playerID`, `authorID` (String), `changedAt` (Date),
///   `event` (String: the `CombatEvent` as JSON). The app ignores events the rules don't allow.
///
/// Record type `CoinChange`, one per coins given, spent or exchanged, named `coins-<uuid>`:
/// - `joinCode` (String, queryable), `playerID`, `authorID` (String), `changedAt` (Date),
///   `deltas` (String: JSON, e.g. {"gp":-1,"sp":95}), `note` (String).
///
/// CloudKit Dashboard setup is described in README.md (Campaigns).
struct CloudKitCampaignDirectory: CampaignDirectory {
    static let campaignType = "Campaign"
    static let playerType = "CampaignPlayer"
    static let inventoryType = "InventoryChange"
    static let loadoutType = "LoadoutChange"
    static let combatType = "CombatEvent"
    static let coinType = "CoinChange"

    private var database: CKDatabase { CloudConfig.container.publicCloudDatabase }

    func publish(_ campaign: Campaign) async throws {
        let record = Self.record(for: campaign)
        // `.ifServerRecordUnchanged` refuses to overwrite a record that already exists,
        // which is how we find out the code is taken.
        do {
            let result = try await database.modifyRecords(saving: [record], deleting: [], savePolicy: .ifServerRecordUnchanged)
            if let saveResult = result.saveResults[record.recordID] {
                _ = try saveResult.get()
            }
        } catch let error as CKError where Self.isAlreadyExists(error) {
            throw CampaignError.codeTaken
        }
    }

    func campaign(forJoinCode code: String) async throws -> Campaign? {
        // Every part is asked for at the same time: one after another took several seconds on a long campaign.
        async let campaignRecord = optionalRecord(Self.campaignID(code: code))
        async let playerList = players(code: code)
        async let inventoryRecords = records(type: Self.inventoryType, code: code)
        // Equipment, combat and coins are optional: if a record type isn't set up yet, campaigns still load.
        async let loadoutRecords = optionalRecords(type: Self.loadoutType, code: code)
        async let combatRecords = optionalRecords(type: Self.combatType, code: code)
        async let coinRecords = optionalRecords(type: Self.coinType, code: code)

        guard let record = try await campaignRecord, var campaign = Self.campaign(from: record) else { return nil }
        for player in try await playerList {
            campaign.addPlayer(player)
        }
        let inventory = try await inventoryRecords.compactMap(Self.inventoryChange(from:))
        let loadouts = await loadoutRecords
        let combat = await combatRecords.compactMap(Self.combatEvent(from:))
        let coins = await coinRecords.compactMap(Self.coinChange(from:))
        // All the records go in at once and each log is sorted once, so a long campaign still loads quickly.
        let logs = Campaign(name: campaign.name, joinCode: code, dungeonMaster: campaign.dungeonMaster,
                            inventoryChanges: inventory,
                            loadoutChanges: loadouts.compactMap(Self.loadoutChange(from:)),
                            combatEvents: combat,
                            coinChanges: coins,
                            customItemChanges: loadouts.compactMap(Self.customItemChange(from:)),
                            portraitChanges: loadouts.compactMap(Self.portraitChange(from:)))
        campaign.mergeLogs(from: logs)
        return campaign
    }

    /// The record, or nil if there isn't one.
    private func optionalRecord(_ id: CKRecord.ID) async throws -> CKRecord? {
        do {
            return try await database.record(for: id)
        } catch let error as CKError where error.code == .unknownItem {
            return nil
        }
    }

    /// All records of a type for the campaign, or none if that type can't be read.
    private func optionalRecords(type: String, code: String) async -> [CKRecord] {
        (try? await records(type: type, code: code)) ?? []
    }

    // MARK: Saving log entries
    //
    // `save` sends one record (one trip to iCloud). `record` also fetches the campaign back with the change
    // applied; the app only uses that path when it isn't saving in the background.

    private func saveRecords(_ records: [CKRecord]) async throws {
        let result = try await database.modifyRecords(saving: records, deleting: [], savePolicy: .allKeys)
        for record in records {
            if let saveResult = result.saveResults[record.recordID] {
                _ = try saveResult.get()
            }
        }
    }

    /// The campaign fetched straight after a save. A query can lag just behind a save, so `apply` makes sure
    /// our own change is in.
    private func fetched(_ code: String, apply: (inout Campaign) -> Void) async throws -> Campaign {
        guard var updated = try await campaign(forJoinCode: code) else { throw CampaignError.campaignNotFound }
        apply(&updated)
        return updated
    }

    func save(_ change: CustomItemChange, inCampaignWithCode code: String) async throws {
        try await saveRecords([Self.customItemRecord(change, code: code)])
    }

    func record(_ change: CustomItemChange, inCampaignWithCode code: String) async throws -> Campaign {
        try await save(change, inCampaignWithCode: code)
        return try await fetched(code) { $0.apply(change) }
    }

    func save(_ change: PortraitChange, inCampaignWithCode code: String) async throws {
        try await saveRecords([Self.portraitRecord(change, code: code)])
    }

    func record(_ change: PortraitChange, inCampaignWithCode code: String) async throws -> Campaign {
        try await save(change, inCampaignWithCode: code)
        return try await fetched(code) { $0.apply(change) }
    }

    func save(_ change: CoinChange, inCampaignWithCode code: String) async throws {
        try await saveRecords([Self.coinRecord(change, code: code)])
    }

    func record(_ change: CoinChange, inCampaignWithCode code: String) async throws -> Campaign {
        try await save(change, inCampaignWithCode: code)
        return try await fetched(code) { $0.apply(change) }
    }

    func save(_ events: [CombatEvent], inCampaignWithCode code: String) async throws {
        try await saveRecords(events.map { Self.combatRecord($0, code: code) })
    }

    func record(_ events: [CombatEvent], inCampaignWithCode code: String) async throws -> Campaign {
        try await save(events, inCampaignWithCode: code)
        return try await fetched(code) { campaign in
            for event in events { campaign.apply(event) }
        }
    }

    func save(_ change: LoadoutChange, inCampaignWithCode code: String) async throws {
        try await saveRecords([Self.loadoutRecord(change, code: code)])
    }

    func record(_ change: LoadoutChange, inCampaignWithCode code: String) async throws -> Campaign {
        try await save(change, inCampaignWithCode: code)
        return try await fetched(code) { $0.apply(change) }
    }

    func save(_ change: InventoryChange, inCampaignWithCode code: String) async throws {
        try await saveRecords([Self.inventoryRecord(change, code: code)])
    }

    func record(_ change: InventoryChange, inCampaignWithCode code: String) async throws -> Campaign {
        try await save(change, inCampaignWithCode: code)
        return try await fetched(code) { $0.apply(change) }
    }

    private func records(type: String, code: String) async throws -> [CKRecord] {
        let query = CKQuery(recordType: type, predicate: NSPredicate(format: "joinCode == %@", code))
        var records: [CKRecord] = []
        var page = try await database.records(matching: query)
        while true {
            records += page.matchResults.compactMap { try? $0.1.get() }
            guard let cursor = page.queryCursor else { break }
            page = try await database.records(continuingMatchFrom: cursor)
        }
        return records
    }

    func addPlayer(_ player: CampaignMember, toCampaignWithCode code: String) async throws -> Campaign {
        guard try await campaign(forJoinCode: code) != nil else { throw CampaignError.campaignNotFound }
        let record = Self.playerRecord(player, code: code)
        let result = try await database.modifyRecords(saving: [record], deleting: [], savePolicy: .allKeys)
        if let saveResult = result.saveResults[record.recordID] {
            _ = try saveResult.get()
        }
        guard let updated = try await campaign(forJoinCode: code) else { throw CampaignError.campaignNotFound }
        return updated
    }

    /// Deletes the player's own `CampaignPlayer` record (each player created theirs, so they may delete it).
    func removePlayer(_ memberID: String, fromCampaignWithCode code: String) async throws {
        do {
            _ = try await database.deleteRecord(withID: Self.playerRecordID(code: code, memberID: memberID))
        } catch let error as CKError where error.code == .unknownItem {
            // Already gone.
        }
    }

    /// Deletes the DM's `Campaign` record, so the code no longer finds it. The logs stay but nothing loads them.
    func deleteCampaign(code: String) async throws {
        do {
            _ = try await database.deleteRecord(withID: Self.campaignID(code: code))
        } catch let error as CKError where error.code == .unknownItem {
            // Already gone.
        }
    }

    private func players(code: String) async throws -> [CampaignMember] {
        // Sorted here rather than in the query, so no extra index is needed.
        try await records(type: Self.playerType, code: code)
            .sorted { ($0.creationDate ?? .distantFuture) < ($1.creationDate ?? .distantFuture) }
            .compactMap(Self.player(from:))
    }

    private static func isAlreadyExists(_ error: CKError) -> Bool {
        if error.code == .serverRecordChanged { return true }
        if error.code == .partialFailure, let partial = error.partialErrorsByItemID?.values {
            return partial.contains { ($0 as? CKError)?.code == .serverRecordChanged }
        }
        return false
    }

    // MARK: - Record mapping (tested in AppModelTests)

    static func campaignID(code: String) -> CKRecord.ID {
        CKRecord.ID(recordName: "campaign-\(code)")
    }

    static func record(for campaign: Campaign) -> CKRecord {
        let record = CKRecord(recordType: campaignType, recordID: campaignID(code: campaign.joinCode))
        record["name"] = campaign.name as CKRecordValue
        record["joinCode"] = campaign.joinCode as CKRecordValue
        record["dmID"] = campaign.dungeonMaster.id as CKRecordValue
        record["dmName"] = campaign.dungeonMaster.name as CKRecordValue
        return record
    }

    static func campaign(from record: CKRecord) -> Campaign? {
        guard let name = record["name"] as? String,
              let code = record["joinCode"] as? String,
              let dmID = record["dmID"] as? String,
              let dmName = record["dmName"] as? String else { return nil }
        return Campaign(name: name, joinCode: code, dungeonMaster: CampaignMember(id: dmID, name: dmName))
    }

    static func playerRecordID(code: String, memberID: String) -> CKRecord.ID {
        CKRecord.ID(recordName: "player-\(code)-\(memberID)")
    }

    static func playerRecord(_ player: CampaignMember, code: String) -> CKRecord {
        let id = playerRecordID(code: code, memberID: player.id)
        let record = CKRecord(recordType: playerType, recordID: id)
        record["joinCode"] = code as CKRecordValue
        record["memberID"] = player.id as CKRecordValue
        record["name"] = player.name as CKRecordValue
        if let character = player.character {
            record["characterID"] = character.id.uuidString as CKRecordValue
            record["characterName"] = character.name as CKRecordValue
            record["characterSummary"] = character.summary as CKRecordValue
        }
        return record
    }

    static func player(from record: CKRecord) -> CampaignMember? {
        guard let id = record["memberID"] as? String, let name = record["name"] as? String else { return nil }
        var character: CampaignCharacter?
        if let characterID = (record["characterID"] as? String).flatMap(UUID.init(uuidString:)),
           let characterName = record["characterName"] as? String {
            character = CampaignCharacter(id: characterID, name: characterName,
                                          summary: record["characterSummary"] as? String ?? "")
        }
        return CampaignMember(id: id, name: name, character: character)
    }

    static func inventoryRecord(_ change: InventoryChange, code: String) -> CKRecord {
        let record = CKRecord(recordType: inventoryType, recordID: CKRecord.ID(recordName: "inventory-\(change.id.uuidString)"))
        record["joinCode"] = code as CKRecordValue
        record["playerID"] = change.playerID as CKRecordValue
        record["itemID"] = change.itemID as CKRecordValue
        record["itemName"] = change.itemName as CKRecordValue
        record["delta"] = change.delta as CKRecordValue
        record["authorID"] = change.authorID as CKRecordValue
        record["changedAt"] = change.date as CKRecordValue
        return record
    }

    static func inventoryChange(from record: CKRecord) -> InventoryChange? {
        let prefix = "inventory-"
        let name = record.recordID.recordName
        guard name.hasPrefix(prefix),
              let id = UUID(uuidString: String(name.dropFirst(prefix.count))),
              let playerID = record["playerID"] as? String,
              let itemID = record["itemID"] as? String,
              let itemName = record["itemName"] as? String,
              let delta = record["delta"] as? Int,
              let authorID = record["authorID"] as? String,
              let date = record["changedAt"] as? Date else { return nil }
        return InventoryChange(id: id, playerID: playerID, itemID: itemID, itemName: itemName,
                               delta: delta, authorID: authorID, date: date)
    }
}

extension CloudKitCampaignDirectory {
    static func loadoutRecord(_ change: LoadoutChange, code: String) -> CKRecord {
        let record = CKRecord(recordType: loadoutType, recordID: CKRecord.ID(recordName: "loadout-\(change.id.uuidString)"))
        record["joinCode"] = code as CKRecordValue
        record["playerID"] = change.playerID as CKRecordValue
        record["authorID"] = change.authorID as CKRecordValue
        record["changedAt"] = change.date as CKRecordValue
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let json = (try? encoder.encode(change.loadout)).flatMap { String(data: $0, encoding: .utf8) } ?? "{}"
        record["loadout"] = json as CKRecordValue
        return record
    }

    static func loadoutChange(from record: CKRecord) -> LoadoutChange? {
        let prefix = "loadout-"
        let name = record.recordID.recordName
        guard name.hasPrefix(prefix),
              let id = UUID(uuidString: String(name.dropFirst(prefix.count))),
              let playerID = record["playerID"] as? String,
              let authorID = record["authorID"] as? String,
              let date = record["changedAt"] as? Date,
              let json = record["loadout"] as? String,
              let loadout = try? JSONDecoder().decode(Loadout.self, from: Data(json.utf8)) else { return nil }
        return LoadoutChange(id: id, playerID: playerID, loadout: loadout, authorID: authorID, date: date)
    }
}

extension CloudKitCampaignDirectory {
    static let customItemPrefix = "campaignitem-"

    /// A campaign item version, stored in a `LoadoutChange` record (see the type's notes).
    static func customItemRecord(_ change: CustomItemChange, code: String) -> CKRecord {
        let record = CKRecord(recordType: loadoutType,
                              recordID: CKRecord.ID(recordName: "\(customItemPrefix)\(change.id.uuidString)"))
        record["joinCode"] = code as CKRecordValue
        record["playerID"] = "" as CKRecordValue
        record["authorID"] = change.authorID as CKRecordValue
        record["changedAt"] = change.date as CKRecordValue
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let json = (try? encoder.encode(change)).flatMap { String(data: $0, encoding: .utf8) } ?? "{}"
        record["loadout"] = json as CKRecordValue
        return record
    }

    /// Author and date come from the record's own fields.
    static func customItemChange(from record: CKRecord) -> CustomItemChange? {
        let name = record.recordID.recordName
        guard name.hasPrefix(customItemPrefix),
              let id = UUID(uuidString: String(name.dropFirst(customItemPrefix.count))),
              let json = record["loadout"] as? String,
              var change = try? JSONDecoder().decode(CustomItemChange.self, from: Data(json.utf8)),
              let authorID = record["authorID"] as? String,
              let date = record["changedAt"] as? Date else { return nil }
        change = CustomItemChange(id: id, item: change.item, isDeleted: change.isDeleted, authorID: authorID, date: date)
        return change
    }
}

extension CloudKitCampaignDirectory {
    static let portraitPrefix = "portrait-"

    /// A character picture, stored in a `LoadoutChange` record (see the type's notes).
    static func portraitRecord(_ change: PortraitChange, code: String) -> CKRecord {
        let record = CKRecord(recordType: loadoutType,
                              recordID: CKRecord.ID(recordName: "\(portraitPrefix)\(change.id.uuidString)"))
        record["joinCode"] = code as CKRecordValue
        record["playerID"] = change.playerID as CKRecordValue
        record["authorID"] = change.authorID as CKRecordValue
        record["changedAt"] = change.date as CKRecordValue
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let json = (try? encoder.encode(change)).flatMap { String(data: $0, encoding: .utf8) } ?? "{}"
        record["loadout"] = json as CKRecordValue
        return record
    }

    /// Player, author and date come from the record's own fields.
    static func portraitChange(from record: CKRecord) -> PortraitChange? {
        let name = record.recordID.recordName
        guard name.hasPrefix(portraitPrefix),
              let id = UUID(uuidString: String(name.dropFirst(portraitPrefix.count))),
              let json = record["loadout"] as? String,
              let change = try? JSONDecoder().decode(PortraitChange.self, from: Data(json.utf8)),
              let playerID = record["playerID"] as? String,
              let authorID = record["authorID"] as? String,
              let date = record["changedAt"] as? Date else { return nil }
        return PortraitChange(id: id, playerID: playerID, characterID: change.characterID, picture: change.picture,
                              authorID: authorID, date: date)
    }
}

extension CloudKitCampaignDirectory {
    static func combatRecord(_ event: CombatEvent, code: String) -> CKRecord {
        let record = CKRecord(recordType: combatType, recordID: CKRecord.ID(recordName: "combat-\(event.id.uuidString)"))
        record["joinCode"] = code as CKRecordValue
        record["playerID"] = event.playerID as CKRecordValue
        record["authorID"] = event.authorID as CKRecordValue
        record["changedAt"] = event.date as CKRecordValue
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let json = (try? encoder.encode(event)).flatMap { String(data: $0, encoding: .utf8) } ?? "{}"
        record["event"] = json as CKRecordValue
        return record
    }

    /// Player, author and date come from the record's own (queryable) fields.
    static func combatEvent(from record: CKRecord) -> CombatEvent? {
        guard record.recordID.recordName.hasPrefix("combat-"),
              let json = record["event"] as? String,
              var event = try? JSONDecoder().decode(CombatEvent.self, from: Data(json.utf8)),
              let playerID = record["playerID"] as? String,
              let authorID = record["authorID"] as? String,
              let date = record["changedAt"] as? Date else { return nil }
        event.playerID = playerID
        event.authorID = authorID
        event.date = date
        return event
    }
}

extension CloudKitCampaignDirectory {
    static func coinRecord(_ change: CoinChange, code: String) -> CKRecord {
        let record = CKRecord(recordType: coinType, recordID: CKRecord.ID(recordName: "coins-\(change.id.uuidString)"))
        record["joinCode"] = code as CKRecordValue
        record["playerID"] = change.playerID as CKRecordValue
        record["authorID"] = change.authorID as CKRecordValue
        record["changedAt"] = change.date as CKRecordValue
        let byName = Dictionary(uniqueKeysWithValues: change.deltas.map { ($0.key.rawValue, $0.value) })
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let json = (try? encoder.encode(byName)).flatMap { String(data: $0, encoding: .utf8) } ?? "{}"
        record["deltas"] = json as CKRecordValue
        if let note = change.note { record["note"] = note as CKRecordValue }
        return record
    }

    static func coinChange(from record: CKRecord) -> CoinChange? {
        let prefix = "coins-"
        let name = record.recordID.recordName
        guard name.hasPrefix(prefix),
              let id = UUID(uuidString: String(name.dropFirst(prefix.count))),
              let playerID = record["playerID"] as? String,
              let authorID = record["authorID"] as? String,
              let date = record["changedAt"] as? Date,
              let json = record["deltas"] as? String,
              let byName = try? JSONDecoder().decode([String: Int].self, from: Data(json.utf8)) else { return nil }
        var deltas: [Coin: Int] = [:]
        for (key, value) in byName {
            guard let coin = Coin(rawValue: key) else { return nil }
            deltas[coin] = value
        }
        return CoinChange(id: id, playerID: playerID, deltas: deltas, authorID: authorID, date: date,
                          note: record["note"] as? String)
    }
}

extension CampaignManager {
    /// The campaign manager the app runs with.
    ///
    /// Builds with iCloud turned on share campaigns through CloudKit (always in Release; in Debug only with
    /// `-useCloudKit`). Otherwise campaigns live on this phone only, plus a sample campaign (code 123456)
    /// to try joining. `-inMemoryCampaigns` (used by UI tests) skips saving to disk.
    static func makeDefault(
        arguments: [String] = ProcessInfo.processInfo.arguments,
        cloudKitEnabled: Bool = ItemLibrary.cloudKitEnabledInBuild
    ) -> CampaignManager {
        #if DEBUG
        let isDebug = true
        #else
        let isDebug = false
        #endif
        let persistence: CampaignPersistence
        if isDebug && arguments.contains("-dmTestCampaign") {
            // UI tests: start as the DM of a campaign that already has a player, so the DM's tools can be tried on one phone.
            persistence = InMemoryCampaignPersistence(dmTestSetup)
        } else if arguments.contains("-inMemoryCampaigns") {
            persistence = InMemoryCampaignPersistence()
        } else {
            persistence = FileCampaignPersistence.applicationSupport()
        }
        if cloudKitEnabled && (!isDebug || arguments.contains("-useCloudKit")) {
            return CampaignManager(directory: CloudKitCampaignDirectory(), persistence: persistence, isShared: true,
                                   savesInBackground: true)
        }
        // Re-list campaigns saved on this phone so joining them on this phone still works after a relaunch.
        let saved = persistence.load()?.book.campaigns ?? []
        let directory = InMemoryCampaignDirectory(campaigns: InMemoryCampaignDirectory.sampleCampaigns + saved)
        return CampaignManager(directory: directory, persistence: persistence)
    }

    /// Used by `-dmTestCampaign` (Debug only): you are "Dana", DM of "Test Table" (code 654321) with one player.
    static let dmTestSetup: SavedCampaigns = {
        let me = CampaignMember(id: "ui-test-dm", name: "Dana")
        let player = CampaignMember(
            id: "ui-test-player",
            name: "Sam",
            character: CampaignCharacter(id: UUID(uuidString: "00000000-0000-0000-0000-0000000000AA")!,
                                         name: "Thorin", summary: "Level 1 Hill Dwarf Fighter")
        )
        let campaign = Campaign(name: "Test Table", joinCode: "654321", dungeonMaster: me, players: [player])
        return SavedCampaigns(me: me, book: CampaignBook(campaigns: [campaign]))
    }()
}
