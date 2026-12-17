import Foundation
import Observation

/// What's saved on this phone: who the user is and which campaigns they're in.
public struct SavedCampaigns: Codable, Equatable, Sendable {
    public var me: CampaignMember
    public var book: CampaignBook

    public init(me: CampaignMember, book: CampaignBook) {
        self.me = me
        self.book = book
    }
}

/// Saves the user's campaign list on this phone.
public protocol CampaignPersistence: Sendable {
    func load() -> SavedCampaigns?
    func save(_ saved: SavedCampaigns) throws
}

/// Saves the campaign list as a JSON file.
public struct FileCampaignPersistence: CampaignPersistence {
    public let url: URL

    public init(url: URL) {
        self.url = url
    }

    /// `campaigns.json` in Application Support.
    public static func applicationSupport() -> FileCampaignPersistence {
        let folder = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        return FileCampaignPersistence(url: folder.appendingPathComponent("campaigns.json"))
    }

    public func load() -> SavedCampaigns? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(SavedCampaigns.self, from: data)
    }

    public func save(_ saved: SavedCampaigns) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        try encoder.encode(saved).write(to: url, options: .atomic)
    }
}

/// Keeps the campaign list in memory. Used by tests, previews and UI tests.
public final class InMemoryCampaignPersistence: CampaignPersistence, @unchecked Sendable {
    private let lock = NSLock()
    private var stored: SavedCampaigns?

    public init(_ saved: SavedCampaigns? = nil) {
        stored = saved
    }

    public func load() -> SavedCampaigns? {
        lock.lock(); defer { lock.unlock() }
        return stored
    }

    public func save(_ saved: SavedCampaigns) throws {
        lock.lock(); defer { lock.unlock() }
        stored = saved
    }
}

/// Creating, joining and refreshing campaigns.
/// Whoever creates a campaign is its Dungeon Master; everyone who joins with the code is a player.
@MainActor
@Observable
public final class CampaignManager {
    /// How many fresh codes to try before giving up when codes clash.
    public static let maxCodeAttempts = 20

    public private(set) var book: CampaignBook
    /// The user on this phone. Their name is remembered from the last create or join.
    public private(set) var me: CampaignMember
    /// The last refresh problem, shown as a banner. Saved campaigns still show when this is set.
    public private(set) var refreshError: String?

    /// Whether other phones can see campaigns made here (true once iCloud is on).
    public let isShared: Bool

    /// When true (the app with iCloud on), a change shows on this phone the moment it's made and is saved to iCloud
    /// in the background, so buttons answer at once instead of waiting for iCloud. Saves go one at a time, in the
    /// order they were made. A save that fails is taken back off this phone and `saveProblem` says so.
    /// When false (tests, previews, iCloud off), every change waits for its save, as before.
    public let savesInBackground: Bool
    /// Set when a background save failed and its change was undone, for a notice. Cleared once shown.
    public var saveProblem: String?
    /// How many background saves haven't finished yet.
    public private(set) var pendingSaveCount = 0
    @ObservationIgnored private var lastSave: Task<Void, Never>?

    private let directory: CampaignDirectory
    private let persistence: CampaignPersistence
    private let makeCode: () -> String

    public init(
        directory: CampaignDirectory,
        persistence: CampaignPersistence,
        isShared: Bool = false,
        savesInBackground: Bool = false,
        makeCode: @escaping () -> String = { JoinCode.generate() },
        newMemberID: () -> String = { UUID().uuidString }
    ) {
        let saved = persistence.load()
        self.me = saved?.me ?? CampaignMember(id: newMemberID(), name: "")
        self.book = saved?.book ?? CampaignBook()
        self.directory = directory
        self.persistence = persistence
        self.isShared = isShared
        self.savesInBackground = savesInBackground
        self.makeCode = makeCode
        if saved == nil { persist() }
    }

    public var campaigns: [Campaign] { book.campaigns }

    public func campaign(code: String) -> Campaign? {
        book.campaign(code: code)
    }

    /// The user's role in a campaign.
    public func role(in campaign: Campaign) -> Campaign.Role? {
        campaign.role(of: me.id)
    }

    /// Creates a campaign with a new 6-digit code and makes the user its Dungeon Master.
    @discardableResult
    public func create(name: String, yourName: String) async throws -> Campaign {
        let campaignName = try CampaignBook.cleanName(name, error: .emptyName)
        let dmName = try CampaignBook.cleanName(yourName, error: .emptyPlayerName)
        let dungeonMaster = CampaignMember(id: me.id, name: dmName)

        for _ in 0..<Self.maxCodeAttempts {
            let code = makeCode()
            guard !book.contains(code: code) else { continue }
            let campaign = Campaign(name: campaignName, joinCode: code, dungeonMaster: dungeonMaster)
            do {
                try await directory.publish(campaign)
            } catch CampaignError.codeTaken {
                continue
            } catch let error as CampaignError {
                throw error
            } catch {
                throw CampaignError.directoryUnavailable
            }
            me.name = dmName
            book.upsert(campaign)
            persist()
            return campaign
        }
        throw CampaignError.codeTaken
    }

    /// Joins someone else's campaign by its 6-digit code with one of the user's characters.
    /// The user is listed as a player.
    @discardableResult
    public func join(code rawCode: String, yourName: String, character: PlayerCharacter?) async throws -> Campaign {
        guard let code = JoinCode.normalize(rawCode) else { throw CampaignError.invalidJoinCode }
        let playerName = try CampaignBook.cleanName(yourName, error: .emptyPlayerName)
        guard let character else { throw CampaignError.noCharacterSelected }
        guard !book.contains(code: code) else { throw CampaignError.alreadyJoined }
        let player = CampaignMember(id: me.id, name: playerName, character: CampaignCharacter(character))

        let joined: Campaign
        do {
            guard let found = try await directory.campaign(forJoinCode: code) else {
                throw CampaignError.campaignNotFound
            }
            guard found.role(of: me.id) != .dungeonMaster else { throw CampaignError.alreadyJoined }
            var added = try await directory.addPlayer(player, toCampaignWithCode: code)
            // iCloud's search can lag behind the save that just listed the user, so make sure they're in.
            added.addPlayer(player)
            joined = added
        } catch let error as CampaignError {
            throw error
        } catch {
            throw CampaignError.directoryUnavailable
        }
        me.name = playerName
        book.upsert(joined)
        persist()
        return joined
    }

    /// The DM adds items to a player's character inventory.
    @discardableResult
    public func addItem(itemID: String, name: String, quantity: Int, to playerID: String, inCampaign code: String) async throws -> Campaign {
        guard quantity > 0 else { throw CampaignError.invalidQuantity }
        let campaign = try requireCampaign(code)
        guard campaign.role(of: me.id) == .dungeonMaster else { throw CampaignError.onlyDungeonMasterCanAdd }
        guard campaign.player(id: playerID) != nil else { throw CampaignError.playerNotFound }
        let change = InventoryChange(playerID: playerID, itemID: itemID, itemName: name, delta: quantity, authorID: me.id)
        return try await send(change, code: code)
    }

    /// The DM, or the player who owns the character, removes items. Removing more than there are removes them all.
    @discardableResult
    public func removeItem(itemID: String, quantity: Int = 1, from playerID: String, inCampaign code: String) async throws -> Campaign {
        guard quantity > 0 else { throw CampaignError.invalidQuantity }
        let campaign = try requireCampaign(code)
        guard campaign.role(of: me.id) == .dungeonMaster || me.id == playerID else { throw CampaignError.notYourInventory }
        guard let entry = campaign.inventory(of: playerID).first(where: { $0.itemID == itemID }) else {
            throw CampaignError.itemNotInInventory
        }
        let change = InventoryChange(playerID: playerID, itemID: itemID, itemName: entry.name,
                                     delta: -min(quantity, entry.quantity), authorID: me.id)
        return try await send(change, code: code)
    }

    // MARK: Equipment

    /// Wears or wields an item from a character's inventory (5e rules: one body armour, one shield, two hands,
    /// two-handed weapons use both). `base` picks what a magic item like "Armor, +1" is made from.
    @discardableResult
    public func equip(itemID: String, in slot: EquipSlot, base: String? = nil, for playerID: String,
                      inCampaign code: String, catalog: ItemCatalog) async throws -> Campaign {
        try await changeLoadout(of: playerID, inCampaign: code, catalog: catalog) { loadout, inventory, catalog in
            try loadout.equip(itemID, in: slot, base: base, inventory: inventory, catalog: catalog)
        }
    }

    @discardableResult
    public func unequip(itemID: String, for playerID: String, inCampaign code: String,
                        catalog: ItemCatalog) async throws -> Campaign {
        try await changeLoadout(of: playerID, inCampaign: code, catalog: catalog) { loadout, _, _ in
            loadout.unequip(itemID)
        }
    }

    /// Switches a versatile main-hand weapon between one and two hands.
    @discardableResult
    public func setUsesBothHands(_ both: Bool, for playerID: String, inCampaign code: String,
                                 catalog: ItemCatalog) async throws -> Campaign {
        try await changeLoadout(of: playerID, inCampaign: code, catalog: catalog) { loadout, _, catalog in
            try loadout.setUsesBothHands(both, catalog: catalog)
        }
    }

    /// Attunes the character to a magic item (at most 3).
    @discardableResult
    public func attune(itemID: String, for playerID: String, inCampaign code: String,
                       catalog: ItemCatalog) async throws -> Campaign {
        try await changeLoadout(of: playerID, inCampaign: code, catalog: catalog) { loadout, inventory, catalog in
            try loadout.attune(itemID, inventory: inventory, catalog: catalog)
        }
    }

    @discardableResult
    public func endAttunement(itemID: String, for playerID: String, inCampaign code: String,
                              catalog: ItemCatalog) async throws -> Campaign {
        try await changeLoadout(of: playerID, inCampaign: code, catalog: catalog) { loadout, _, _ in
            loadout.endAttunement(itemID)
        }
    }

    /// Only the DM or the player who owns the character may change its loadout.
    private func changeLoadout(
        of playerID: String,
        inCampaign code: String,
        catalog: ItemCatalog,
        _ change: (inout Loadout, [InventoryEntry], ItemCatalog) throws -> Void
    ) async throws -> Campaign {
        let campaign = try requireCampaign(code)
        guard campaign.player(id: playerID) != nil else { throw CampaignError.playerNotFound }
        guard campaign.role(of: me.id) == .dungeonMaster || me.id == playerID else { throw CampaignError.notYourCharacter }
        let inventory = campaign.inventory(of: playerID)
        let catalog = campaign.itemCatalog(base: catalog)
        var loadout = campaign.loadout(of: playerID).sanitized(inventory: inventory, catalog: catalog)
        // The change gets the Library plus this campaign's own items.
        try change(&loadout, inventory, catalog)
        let record = LoadoutChange(playerID: playerID, loadout: loadout, authorID: me.id,
                                   date: max(Date(), (campaign.loadoutChanges.last?.date ?? .distantPast).addingTimeInterval(0.001)))
        return try await commit(.loadout(record), code: code)
    }

    // MARK: The campaign's own items

    /// The DM makes a new item for this campaign, or saves changes to one. It's checked and tidied first
    /// (see `CustomItems.validated`), and only this campaign has it. Returns the item as saved.
    @discardableResult
    public func saveCustomItem(_ item: EquipmentItem, inCampaign code: String) async throws -> EquipmentItem {
        let campaign = try requireCampaign(code)
        guard campaign.role(of: me.id) == .dungeonMaster else { throw CustomItemError.onlyDungeonMaster }
        let checked = try CustomItems.validated(item)
        try await record(CustomItemChange(item: checked, authorID: me.id, date: nextItemDate(campaign)), code: code)
        return checked
    }

    /// The DM deletes one of the campaign's own items. Characters who have it keep it by name, without stats.
    @discardableResult
    public func deleteCustomItem(id: String, inCampaign code: String) async throws -> Campaign {
        let campaign = try requireCampaign(code)
        guard campaign.role(of: me.id) == .dungeonMaster else { throw CustomItemError.onlyDungeonMaster }
        guard let item = campaign.customItem(id: id) else { throw CustomItemError.itemNotFound }
        return try await record(CustomItemChange(item: item, isDeleted: true, authorID: me.id,
                                                 date: nextItemDate(campaign)), code: code)
    }

    // MARK: Character pictures

    /// On a player's phone: shares their character's picture with this campaign, so the DM and the party see it.
    /// Does nothing if the campaign already shows that picture, or if the user doesn't play that character here.
    /// Returns the updated campaign, or nil when nothing needed saving.
    @discardableResult
    public func sharePicture(_ picture: Data?, characterID: UUID, inCampaign code: String) async throws -> Campaign? {
        let campaign = try requireCampaign(code)
        guard campaign.role(of: me.id) == .player,
              campaign.player(id: me.id)?.character?.id == characterID,
              campaign.picture(of: me.id) != picture else { return nil }
        guard PictureLimits.accepts(picture) else { throw PictureError.tooLarge }
        let date = max(Date(), (campaign.portraitChanges.last?.date ?? .distantPast).addingTimeInterval(0.001))
        let change = PortraitChange(playerID: me.id, characterID: characterID, picture: picture, authorID: me.id, date: date)
        return try await commit(.portrait(change), code: code)
    }

    /// Now, but always after the campaign's last item version, so the newest save wins.
    private func nextItemDate(_ campaign: Campaign) -> Date {
        max(Date(), (campaign.customItemChanges.last?.date ?? .distantPast).addingTimeInterval(0.001))
    }

    @discardableResult
    private func record(_ change: CustomItemChange, code: String) async throws -> Campaign {
        try await commit(.customItem(change), code: code)
    }

    // MARK: Coins

    /// The DM gives a character coins.
    @discardableResult
    public func giveCoins(_ amount: Int, of coin: Coin, to playerID: String, inCampaign code: String) async throws -> Campaign {
        guard amount > 0 else { throw CoinError.invalidAmount }
        let campaign = try requireCampaign(code)
        guard campaign.role(of: me.id) == .dungeonMaster else { throw CoinError.onlyDungeonMasterCanGive }
        guard campaign.player(id: playerID) != nil else { throw CampaignError.playerNotFound }
        return try await record(CoinChange(playerID: playerID, deltas: [coin: amount], authorID: me.id,
                                           note: "Received \(amount) \(coin.rawValue)"), code: code)
    }

    /// Pays an amount from a character's purse (the DM or that player), breaking bigger coins for change if needed.
    @discardableResult
    public func spend(_ cost: Cost, for playerID: String, inCampaign code: String) async throws -> Campaign {
        guard cost.amount > 0 else { throw CoinError.invalidAmount }
        let campaign = try requireCampaign(code)
        guard campaign.player(id: playerID) != nil else { throw CampaignError.playerNotFound }
        guard campaign.role(of: me.id) == .dungeonMaster || me.id == playerID else { throw CoinError.notYourPurse }
        guard let deltas = campaign.purse(of: playerID).payment(for: cost) else { throw CoinError.notEnoughMoney }
        return try await record(CoinChange(playerID: playerID, deltas: deltas, authorID: me.id,
                                           note: "Paid \(cost.text)"), code: code)
    }

    /// On a player's phone: puts the coins from their imported character sheet into their purse in this campaign,
    /// once. Nothing happens if the purse already has coins given or spent (so the DM's hand-given coins aren't doubled),
    /// if `characterID` isn't the character they play here, or if the sheet has no coins.
    @discardableResult
    public func bringImportedCoins(_ coins: CoinPurse, characterID: UUID, inCampaign code: String) async throws -> Campaign? {
        let campaign = try requireCampaign(code)
        guard campaign.role(of: me.id) == .player, !coins.isEmpty, coins.counts.values.allSatisfy({ $0 > 0 }),
              campaign.player(id: me.id)?.character?.id == characterID,
              !campaign.hasCoinHistory(me.id) else { return nil }
        let change = CoinChange.importedCoins(coins, playerID: me.id, characterID: characterID, joinCode: code)
        guard !campaign.coinChanges.contains(where: { $0.id == change.id }) else { return nil }
        return try await record(change, code: code)
    }

    private func record(_ change: CoinChange, code: String) async throws -> Campaign {
        try await commit(.coins(change), code: code)
    }

    // MARK: Combat

    /// The DM deals damage to a player's character. Temporary hit points go first.
    @discardableResult
    public func dealDamage(_ amount: Int, type: DamageType = .none, to playerID: String,
                           inCampaign code: String) async throws -> Campaign {
        guard amount > 0 else { throw CombatError.invalidAmount }
        let note = type == .none ? "Took \(amount) damage" : "Took \(amount) \(type.rawValue) damage"
        return try await dmEvent(.damage(amount: amount, type: type), for: playerID, note: note, code: code)
    }

    /// The DM heals a player's character (never above their max).
    @discardableResult
    public func heal(_ amount: Int, for playerID: String, inCampaign code: String) async throws -> Campaign {
        guard amount > 0 else { throw CombatError.invalidAmount }
        return try await dmEvent(.healing(amount: amount), for: playerID, note: "Regained \(amount) HP", code: code)
    }

    /// The DM gives temporary hit points (they don't stack; the higher amount stays).
    @discardableResult
    public func giveTemporaryHitPoints(_ amount: Int, to playerID: String, inCampaign code: String) async throws -> Campaign {
        guard amount > 0 else { throw CombatError.invalidAmount }
        return try await dmEvent(.temporaryHitPoints(amount: amount), for: playerID,
                                 note: "\(amount) temporary HP", code: code)
    }

    /// The DM restores a character to full hit points and ends their effects.
    @discardableResult
    public func longRest(_ playerID: String, inCampaign code: String) async throws -> Campaign {
        try await dmEvent(.longRest, for: playerID, note: "Long rest", code: code)
    }

    /// A player takes a long rest from their own sheet: full hit points and no effects in this campaign.
    /// `eventID` lets the phone mark the rest as already applied to the character.
    @discardableResult
    public func restOwnCharacter(inCampaign code: String, eventID: UUID = UUID()) async throws -> Campaign {
        let campaign = try requireCampaign(code)
        try checkCanAct(on: me.id, in: campaign)
        return try await record([CombatEvent(id: eventID, playerID: me.id, kind: .longRest, authorID: me.id,
                                             date: nextDate(campaign), note: "Long rest")], code: code)
    }

    /// A player heals their own character by spending hit dice on a short rest.
    @discardableResult
    public func healWithHitDice(_ amount: Int, dice: String, inCampaign code: String) async throws -> Campaign {
        guard amount > 0 else { throw CombatError.invalidAmount }
        let campaign = try requireCampaign(code)
        try checkCanAct(on: me.id, in: campaign)
        return try await record([CombatEvent(playerID: me.id, kind: .healing(amount: amount), authorID: me.id,
                                             date: nextDate(campaign),
                                             note: "Short rest: regained \(amount) HP (\(dice))")], code: code)
    }

    /// The DM shares out experience (e.g. a fight's XP) evenly between the players, rounding down.
    /// Each player's phone adds their share to their character.
    @discardableResult
    public func awardExperience(_ total: Int, forFight fightID: UUID? = nil, inCampaign code: String) async throws -> Campaign {
        let campaign = try requireCampaign(code)
        guard campaign.role(of: me.id) == .dungeonMaster else { throw CombatError.onlyDungeonMaster }
        guard !campaign.players.isEmpty else { throw CampaignError.playerNotFound }
        let share = total / campaign.players.count
        guard share > 0 else { throw CombatError.invalidAmount }
        let date = nextDate(campaign)
        let events = campaign.players.enumerated().map { index, player in
            CombatEvent(playerID: player.id, kind: .experienceAwarded(amount: share, fightID: fightID), authorID: me.id,
                        date: date.addingTimeInterval(Double(index) * 0.001), note: "Gained \(share) XP")
        }
        return try await record(events, code: code)
    }

    /// The DM moves the campaign on, e.g. 1 round, or 10 rounds for a minute. Effects count down.
    @discardableResult
    public func advanceRounds(_ count: Int = 1, inCampaign code: String) async throws -> Campaign {
        guard count > 0 else { throw CombatError.invalidAmount }
        let campaign = try requireCampaign(code)
        guard campaign.role(of: me.id) == .dungeonMaster else { throw CombatError.onlyDungeonMaster }
        return try await record([CombatEvent(playerID: "", kind: .roundsAdvanced(count: count), authorID: me.id,
                                             date: nextDate(campaign))], code: code)
    }

    /// Ends an effect early (the DM, or the player whose character has it).
    @discardableResult
    public func endEffect(_ effectID: UUID, for playerID: String, inCampaign code: String) async throws -> Campaign {
        let campaign = try requireCampaign(code)
        try checkCanAct(on: playerID, in: campaign)
        let name = campaign.combatState(of: playerID).activeEffects.first { $0.id == effectID }?.name ?? "Effect"
        return try await record([CombatEvent(playerID: playerID, kind: .effectEnded(effectID: effectID), authorID: me.id,
                                             date: nextDate(campaign), note: "\(name) ended")], code: code)
    }

    /// Drinks a potion: takes one out of the inventory, rolls its dice and applies its effects
    /// (healing, temporary HP, damage, or a boost for some rounds). The DM or the owning player can do it.
    @discardableResult
    public func usePotion(itemID: String, for playerID: String, inCampaign code: String,
                          roller: DiceRoller = .random) async throws -> Campaign {
        let campaign = try requireCampaign(code)
        try checkCanAct(on: playerID, in: campaign)
        // A campaign's own potion works like the Library potion it was copied from.
        guard let effect = PotionEffect.srd(campaign.customItem(id: itemID)?.traitsID ?? itemID) else {
            throw CombatError.cantUseItem
        }
        guard let entry = campaign.inventory(of: playerID).first(where: { $0.itemID == itemID }) else {
            throw CampaignError.itemNotInInventory
        }
        let events = effect.events(itemName: entry.name, playerID: playerID, authorID: me.id, round: campaign.round,
                                   roller: roller, date: nextDate(campaign))
        try await removeItem(itemID: itemID, from: playerID, inCampaign: code)
        return try await record(events, code: code)
    }

    /// The player's phone reports their character's max HP and AC so the DM can see them.
    /// Nothing is sent if the last report already says the same.
    @discardableResult
    public func reportStatus(maxHitPoints: Int, armorClass: Int, inCampaign code: String) async throws -> Campaign? {
        let campaign = try requireCampaign(code)
        guard campaign.role(of: me.id) == .player else { return nil }
        if let last = campaign.combatState(of: me.id).lastReport,
           last.maxHitPoints == maxHitPoints, last.armorClass == armorClass { return nil }
        return try await record([CombatEvent(playerID: me.id,
                                             kind: .statusReport(maxHitPoints: maxHitPoints, armorClass: armorClass),
                                             authorID: me.id, date: nextDate(campaign))], code: code)
    }

    private func dmEvent(_ kind: CombatEvent.Kind, for playerID: String, note: String, code: String) async throws -> Campaign {
        let campaign = try requireCampaign(code)
        guard campaign.role(of: me.id) == .dungeonMaster else { throw CombatError.onlyDungeonMaster }
        guard campaign.player(id: playerID) != nil else { throw CampaignError.playerNotFound }
        return try await record([CombatEvent(playerID: playerID, kind: kind, authorID: me.id,
                                             date: nextDate(campaign), note: note)], code: code)
    }

    private func checkCanAct(on playerID: String, in campaign: Campaign) throws {
        guard campaign.player(id: playerID) != nil else { throw CampaignError.playerNotFound }
        guard campaign.role(of: me.id) == .dungeonMaster || me.id == playerID else { throw CombatError.notYourCharacter }
    }

    /// Now, but always after the campaign's last combat event, so events never tie.
    func nextDate(_ campaign: Campaign) -> Date {
        max(Date(), (campaign.combatEvents.last?.date ?? .distantPast).addingTimeInterval(0.01))
    }

    func record(_ events: [CombatEvent], code: String) async throws -> Campaign {
        try await commit(.combat(events), code: code)
    }

    func requireCampaign(_ code: String) throws -> Campaign {
        guard let campaign = book.campaign(code: code) else { throw CampaignError.campaignNotFound }
        return campaign
    }

    func send(_ change: InventoryChange, code: String) async throws -> Campaign {
        try await commit(.inventory(change), code: code)
    }

    /// Fetches the latest player list for every campaign. A campaign its DM deleted leaves this phone too,
    /// and is named in `endedCampaigns` so the list can say why it's gone.
    public func refresh() async {
        var failed = false
        for code in book.campaigns.map(\.joinCode) {
            do {
                if let latest = try await directory.campaign(forJoinCode: code) {
                    // A fetch that started before one of our own saves can land after it: `keep` never goes backwards.
                    keep(latest)
                } else if let gone = book.campaign(code: code), role(in: gone) == .player {
                    book.leave(code: code)
                    endedCampaigns.append(gone.name)
                }
            } catch {
                failed = true
            }
        }
        refreshError = failed ? "Couldn't load the latest players. Showing what's saved on this phone." : nil
        persist()
    }

    /// Names of campaigns that disappeared because their DM deleted them, for a notice. Cleared once shown.
    public var endedCampaigns: [String] = []

    /// A player leaves a campaign: they come off its party list on every phone, and it leaves this one.
    /// Their items and history stay in the campaign's logs, so rejoining with the same character picks them up.
    public func leaveCampaign(code: String) async throws {
        let campaign = try requireCampaign(code)
        guard campaign.role(of: me.id) == .player else { throw CampaignError.notAPlayer }
        do {
            try await directory.removePlayer(me.id, fromCampaignWithCode: code)
        } catch CampaignError.campaignNotFound {
            // Already deleted by the DM: just tidy up here.
        } catch let error as CampaignError {
            throw error
        } catch {
            throw CampaignError.directoryUnavailable
        }
        leave(code: code)
    }

    /// The DM deletes a campaign: nobody can join or open it any more, and players' phones drop it on their next refresh.
    public func deleteCampaign(code: String) async throws {
        let campaign = try requireCampaign(code)
        guard campaign.role(of: me.id) == .dungeonMaster else { throw CampaignError.onlyDungeonMasterCanDelete }
        do {
            try await directory.deleteCampaign(code: code)
        } catch let error as CampaignError {
            throw error
        } catch {
            throw CampaignError.directoryUnavailable
        }
        leave(code: code)
    }

    /// On a player's phone: sends the character's current name and level (e.g. after a level-up) so the party list,
    /// initiative and chat titles on every phone show it. Nothing is sent when it hasn't changed.
    @discardableResult
    public func updateCharacter(_ character: PlayerCharacter, inCampaign code: String) async throws -> Campaign? {
        let campaign = try requireCampaign(code)
        guard var member = campaign.player(id: me.id), member.character?.id == character.id else { return nil }
        let snapshot = CampaignCharacter(character)
        guard member.character != snapshot else { return nil }
        member.character = snapshot
        var updated: Campaign
        do {
            updated = try await directory.addPlayer(member, toCampaignWithCode: code)
        } catch let error as CampaignError {
            throw error
        } catch {
            throw CampaignError.directoryUnavailable
        }
        // The search may still show the old name and level for a few seconds.
        updated.addPlayer(member)
        keep(updated)
        persist()
        return updated
    }

    /// Fetches the latest of one campaign, e.g. every few seconds while a fight is on. Problems are ignored:
    /// the saved copy stays and the next try may work.
    public func refresh(code: String) async {
        guard book.contains(code: code) else { return }
        let fetched: Campaign?
        do {
            fetched = try await directory.campaign(forJoinCode: code)
        } catch {
            return
        }
        guard let saved = book.campaign(code: code) else { return }
        guard let latest = fetched else {
            // Its DM deleted it while a player had it open: it leaves this phone, as on the campaign list.
            if role(in: saved) == .player {
                book.leave(code: code)
                endedCampaigns.append(saved.name)
                persist()
            }
            return
        }
        // A fetch that started before one of our own saves can land after it: keep what this phone already has,
        // and still take everything new from the other phones.
        let merged = merging(latest, into: saved)
        guard merged != saved else { return }
        book.upsert(merged)
        persist()
    }

    /// Saves the latest copy of a campaign on this phone without losing any change the phone already had.
    /// iCloud's search can lag a few seconds behind a save, so a copy fetched straight after one may be missing
    /// changes made a moment before (e.g. the first half of moving items out of the saddlebags). The logs only
    /// grow, so both copies' changes are kept; the name and party list come from the latest copy.
    private func keep(_ latest: Campaign) {
        guard let saved = book.campaign(code: latest.joinCode) else { return book.upsert(latest) }
        book.upsert(merging(latest, into: saved))
    }

    /// The latest copy of a campaign with every log entry the saved copy has. The user stays on its party list
    /// too: iCloud's search for players can lag a few seconds behind the save that listed them (straight after
    /// joining, or after a level-up), and only the user can take themselves off it (leaving drops the campaign
    /// from this phone anyway).
    private func merging(_ latest: Campaign, into saved: Campaign) -> Campaign {
        var merged = latest
        merged.mergeLogs(from: saved)
        if let mine = saved.player(id: me.id), merged.player(id: me.id) == nil { merged.addPlayer(mine) }
        return merged
    }

    /// Removes a campaign from this phone.
    public func leave(code: String) {
        book.leave(code: code)
        persist()
    }

    // MARK: Saving

    /// Saves a change to the campaign's logs. See `savesInBackground`.
    private func commit(_ change: CampaignLogChange, code: String) async throws -> Campaign {
        guard savesInBackground else {
            let updated: Campaign
            do {
                updated = try await change.record(in: directory, code: code)
            } catch let error as CampaignError {
                throw error
            } catch {
                throw CampaignError.directoryUnavailable
            }
            keep(updated)
            persist()
            return updated
        }
        guard var campaign = book.campaign(code: code) else { throw CampaignError.campaignNotFound }
        change.apply(to: &campaign)
        book.upsert(campaign)
        persist()
        let directory = self.directory
        let previous = lastSave
        pendingSaveCount += 1
        lastSave = Task { [weak self] in
            await previous?.value
            do {
                try await change.save(in: directory, code: code)
            } catch {
                self?.undo(change, code: code, because: error)
            }
            self?.pendingSaveCount -= 1
        }
        return campaign
    }

    /// A background save failed: its change comes back off this phone, so it doesn't look saved when it isn't.
    private func undo(_ change: CampaignLogChange, code: String, because error: Error) {
        if var campaign = book.campaign(code: code) {
            campaign.removeLogEntries(change.ids)
            book.upsert(campaign)
            persist()
        }
        let reason = (error as? CampaignError)?.localizedDescription ?? "iCloud couldn't be reached."
        saveProblem = "A change couldn't be saved to iCloud, so it was undone on this phone. \(reason) "
            + "Check the internet connection and try it again."
    }

    /// Waits until every background save so far has finished (or failed and been undone).
    public func waitForSaves() async {
        await lastSave?.value
    }

    private func persist() {
        try? persistence.save(SavedCampaigns(me: me, book: book))
    }
}
