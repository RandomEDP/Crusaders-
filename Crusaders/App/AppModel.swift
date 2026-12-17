import Foundation
import Observation
import CrusadersKit

/// App-wide state shared by every screen.
/// Characters are saved through `characterStore` (SwiftData, synced with iCloud when it's on; see `CharacterPersistence`).
/// Campaigns are saved on the phone and shared through CloudKit once iCloud is on (see `CampaignManager.makeDefault`).
/// Library item edits and the creator's creatures sync through CloudKit (see `ItemLibrary.makeDefault`, `CreatureLibrary.makeDefault`).
@MainActor
@Observable
final class AppModel {
    private(set) var roster: CharacterRoster
    /// Set when saving or loading characters failed, for the Characters screen to show.
    private(set) var characterStorageProblem: String?
    let characterStorageMode: CharacterPersistence.Mode
    private let characterStore: CharacterStore?
    /// Where the DM's campaign libraries are saved (beside the characters, in the private iCloud).
    let dungeonMasterLibraryStore: DungeonMasterLibraryStore?
    /// The DM's private library in each campaign they run, by join code (see `AppModel+DungeonMasterLibrary`).
    var dungeonMasterLibraries: [String: DungeonMasterLibrary] = [:]
    /// Set when the DM library couldn't be loaded or saved.
    var dungeonMasterLibraryProblem: String?
    /// The DM's imported map assets, shared by all their maps (see `AppModel+WorldMapBuilder`).
    var mapAssetShelf = MapAssetShelf()
    let campaigns: CampaignManager
    /// Party and private chats in campaigns. Shared through CloudKit when campaigns are (see `CloudKitChatService`).
    let chat: CampaignChat
    let libraryCategories: [LibraryCategory]
    let itemLibrary: ItemLibrary
    /// Library > Creatures: SRD monsters plus the creator's own.
    let creatureLibrary: CreatureLibrary
    let rules: RulesCatalog
    /// Rolls hit dice on level-up for characters that roll hit points.
    let diceRoller: DiceRoller
    /// Sound effects for rolls, played by the DM's phone for the whole table (see `AppModel+TableSounds`).
    let tableAudio: TableAudio
    /// The section open in the main navigation (the sidebar on a big display). Kept here so folding or
    /// unfolding iPhone Duo, which switches between sidebar and stack, never loses it.
    var selectedDestination: HomeDestination?
    /// The tab open on each campaign's screen, by join code.
    var campaignTabs: [String: String] = [:]
    /// Battle or chat, on each campaign's battle screen, by join code.
    var battlePanes: [String: BattlePane] = [:]
    /// The combatant whose drop-down is open on each campaign's battle screen. Nil follows whose turn it is;
    /// `AppModel.noBattleFocus` (empty) closes them all.
    var battleFocus: [String: String] = [:]
    /// The chat shown on each campaign's battle screen (a `ChatChannel` id).
    var battleChatChannels: [String: String] = [:]
    /// The last creature roll on each campaign's battle screen, until the DM shares or clears it.
    var battleRolls: [String: String] = [:]
    /// What the last creature roll on each campaign's battle screen did to its target, for the Deal damage button.
    var battleRollTargets: [String: TargetedRollDamage] = [:]
    /// Campaigns whose last creature roll was already described in the party chat (words only), so it isn't shared again.
    var battleRollsPosted: Set<String> = []
    /// Normal, advantage or disadvantage for each combatant's rolls (by combatant id), once the DM picks one. Until then
    /// its rolls follow what its status effects suggest.
    var battleRollModes: [String: RollMode] = [:]
    /// Who each combatant last attacked (by combatant id), offered first next time.
    var lastAttackTargets: [String: String] = [:]
    /// Fights the user has already been asked to roll initiative for, so the prompt shows once.
    var initiativePrompted: Set<UUID> = []
    /// A D&D Beyond sheet that was read and is waiting on the review screen.
    var pendingImport: PendingSheetImport?
    /// Set when a picked or shared PDF couldn't be read.
    var importProblem: String?
    /// Set when a roll or attack posted in the background couldn't reach the party chat. Cleared once shown.
    var chatProblem: String?
    /// A saved map file opened from Files, waiting for the user to pick which library it goes in (AppModel+MapFiles).
    var pendingMapFile: PendingMapFile?

    init(
        roster: CharacterRoster = CharacterRoster(),
        campaigns: CampaignManager? = nil,
        chat: CampaignChat? = nil,
        library: LibraryCatalog = PlaceholderLibraryCatalog(),
        rules: RulesCatalog = .srd,
        itemLibrary: ItemLibrary? = nil,
        creatureLibrary: CreatureLibrary? = nil,
        characterStore: CharacterStore? = nil,
        characterStorageMode: CharacterPersistence.Mode = .memory(reason: nil),
        dungeonMasterLibraryStore: DungeonMasterLibraryStore? = nil,
        diceRoller: DiceRoller = .random,
        tableAudio: TableAudio? = nil
    ) {
        self.roster = roster
        self.diceRoller = diceRoller
        self.tableAudio = tableAudio ?? TableAudio(rules: rules)
        let campaigns = campaigns ?? CampaignManager.makeDefault()
        self.campaigns = campaigns
        self.chat = chat ?? CampaignChat.makeDefault(sharedThroughCloudKit: campaigns.isShared)
        self.characterStore = characterStore
        self.characterStorageMode = characterStorageMode
        self.dungeonMasterLibraryStore = dungeonMasterLibraryStore
        self.libraryCategories = library.categories()
        self.itemLibrary = itemLibrary ?? ItemLibrary.makeDefault()
        self.creatureLibrary = creatureLibrary ?? CreatureLibrary.makeDefault()
        self.rules = rules
        if characterStore != nil || dungeonMasterLibraryStore != nil {
            reloadCharacters()
        }
    }

    /// The app's model with characters saved where `CharacterPersistence` picks.
    static func live() -> AppModel {
        let setup = CharacterPersistence.makeDefault()
        return AppModel(characterStore: setup.store, characterStorageMode: setup.mode,
                        dungeonMasterLibraryStore: setup.dungeonMasterLibraryStore)
    }

    /// Reads characters from the store again, for example after iCloud brings in changes.
    func reloadCharacters() {
        // The DM's libraries sync through the same iCloud records, so they come back in at the same time.
        reloadDungeonMasterLibraries()
        guard let characterStore else { return }
        do {
            roster = CharacterRoster(characters: try characterStore.loadCharacters())
            characterStorageProblem = nil
        } catch {
            characterStorageProblem = "Couldn't load your characters: \(error.localizedDescription)"
        }
    }

    private func persist(_ id: PlayerCharacter.ID) {
        // The party list on other phones shows the character's name and level, so send changes there too.
        if !campaigns(playing: id).isEmpty {
            Task { await syncCharacterToCampaigns(id) }
        }
        guard let characterStore else { return }
        do {
            if let character = roster.character(id: id) {
                try characterStore.save(character)
            } else {
                try characterStore.delete(id: id)
            }
            characterStorageProblem = nil
        } catch {
            characterStorageProblem = "Couldn't save your changes: \(error.localizedDescription)"
        }
    }

    @discardableResult
    func addCharacter(name: String, race: String, characterClass: String, level: Int) throws -> PlayerCharacter {
        let character = try roster.add(name: name, race: race, characterClass: characterClass, level: level)
        persist(character.id)
        return character
    }

    /// Creates a character from the creation form.
    @discardableResult
    func createCharacter(from draft: CharacterDraft) throws -> PlayerCharacter {
        let character = try roster.add(draft, catalog: rules)
        persist(character.id)
        return character
    }

    func character(id: PlayerCharacter.ID) -> PlayerCharacter? {
        roster.character(id: id)
    }

    /// Changes a character (details, lore, limited uses) and saves it.
    func updateCharacter(_ id: PlayerCharacter.ID, _ change: (inout PlayerCharacter) -> Void) {
        guard (try? roster.update(id: id, { change(&$0) })) != nil else { return }
        persist(id)
    }

    /// Changes a character and saves it, or changes nothing and rethrows if `change` throws.
    func updateCharacterThrowing(_ id: PlayerCharacter.ID, _ change: (inout PlayerCharacter) throws -> Void) throws {
        try roster.update(id: id) { try change(&$0) }
        persist(id)
    }

    // MARK: Import from D&D Beyond

    /// Reads a character sheet PDF (picked in Files, or shared to the app) and opens the review screen.
    /// Everything is read on the phone; nothing is uploaded.
    func openSheetPDF(at url: URL) {
        let scoped = url.startAccessingSecurityScopedResource()
        defer {
            if scoped { url.stopAccessingSecurityScopedResource() }
            // Files shared with "Open in" are copied to Documents/Inbox; the copy isn't needed once read.
            if url.pathComponents.contains("Inbox") { try? FileManager.default.removeItem(at: url) }
        }
        do {
            let data = try Data(contentsOf: url)
            let result = try DDBSheetParser.parse(pdf: data, catalog: rules)
            importProblem = nil
            pendingImport = PendingSheetImport(result: result)
        } catch {
            importProblem = error.localizedDescription
        }
    }

    /// Saves a reviewed import as a new character, through the normal save path (so it syncs like any other).
    @discardableResult
    func saveImport(_ result: SheetImport) throws -> PlayerCharacter {
        let character = try roster.add(imported: result, catalog: rules)
        persist(character.id)
        pendingImport = nil
        return character
    }

    /// The character sheet with equipped items applied: from the campaign given, or else the first campaign
    /// this user plays the character in.
    func sheet(for id: PlayerCharacter.ID, campaignCode: String? = nil) -> CharacterSheet? {
        guard let character = character(id: id) else { return nil }
        let campaign = playedCampaign(for: id, code: campaignCode)
        return CharacterSheet(
            character: character, catalog: rules,
            gear: campaign?.equippedGear(of: campaigns.me.id, catalog: itemLibrary.catalog) ?? .none,
            combat: campaign?.combatState(of: campaigns.me.id) ?? .none
        )
    }

    /// The campaign given (if this user plays the character there), or the first one they play it in.
    func playedCampaign(for characterID: PlayerCharacter.ID, code: String?) -> Campaign? {
        let playing = campaigns(playing: characterID)
        return code.flatMap { code in playing.first { $0.joinCode == code } } ?? playing.first
    }

    /// Campaigns where this user plays the character, in the order they were joined.
    func campaigns(playing characterID: PlayerCharacter.ID) -> [Campaign] {
        let me = campaigns.me.id
        return campaigns.campaigns.filter { $0.player(id: me)?.character?.id == characterID }
    }

    /// What the character wears and holds in a campaign (or the first campaign they're in).
    func gear(for characterID: PlayerCharacter.ID, campaignCode: String? = nil) -> EquippedGear {
        guard let campaign = playedCampaign(for: characterID, code: campaignCode) else { return .none }
        return campaign.equippedGear(of: campaigns.me.id, catalog: itemLibrary.catalog)
    }

    /// The hit dice adding this XP would roll (characters that roll hit points), for the dice prompt.
    func experienceDice(_ amount: Int, to id: PlayerCharacter.ID) -> (DiceRoller) -> Void {
        let hitDie = rules.characterClass(id: roster.character(id: id)?.classID)?.hitDie ?? 8
        let start = roster.character(id: id)
        return { roller in
            guard var character = start, (try? character.addExperience(amount)) != nil else { return }
            character.rollMissingHitPoints(hitDie: hitDie, roller: roller)
        }
    }

    /// Adds XP. Returns what the new levels unlock, or nil if the character didn't level up.
    /// `roller` is for dice thrown at the table; nil rolls in the app.
    @discardableResult
    func addExperience(_ amount: Int, to id: PlayerCharacter.ID, roller: DiceRoller? = nil) throws -> LevelUpSummary? {
        let hitDie = rules.characterClass(id: roster.character(id: id)?.classID)?.hitDie ?? 8
        let roller = roller ?? diceRoller
        let gained = try roster.update(id: id) { character -> ClosedRange<Int>? in
            let gained = try character.addExperience(amount)
            character.rollMissingHitPoints(hitDie: hitDie, roller: roller)
            return gained
        }
        persist(id)
        guard let gained, let hero = roster.character(id: id) else { return nil }
        return LevelUpSummary(character: hero, fromLevel: gained.lowerBound - 1, catalog: rules)
    }

    func toggleSpell(_ spellID: String, for id: PlayerCharacter.ID) {
        guard (try? roster.update(id: id) { $0.toggleSpell(spellID) }) != nil else { return }
        persist(id)
    }

    func spendImprovementPoint(on ability: Ability, for id: PlayerCharacter.ID) throws {
        let catalog = self.rules
        try roster.update(id: id) { try $0.spendImprovementPoint(on: ability, catalog: catalog) }
        persist(id)
    }

    func deleteCharacters(atOffsets offsets: IndexSet) {
        let ids = offsets.compactMap { roster.characters.indices.contains($0) ? roster.characters[$0].id : nil }
        roster.remove(atOffsets: offsets)
        for id in ids {
            persist(id)
        }
    }

    /// Sends a character's current name and level to every campaign it plays in (nothing if unchanged).
    /// Problems are ignored: the next change or opening the campaign tries again.
    func syncCharacterToCampaigns(_ id: PlayerCharacter.ID) async {
        guard let character = character(id: id) else { return }
        for campaign in campaigns(playing: id) {
            _ = try? await campaigns.updateCharacter(character, inCampaign: campaign.joinCode)
        }
    }

    /// Creates a campaign with a new 6-digit join code. The user is its Dungeon Master.
    @discardableResult
    func createCampaign(name: String, yourName: String) async throws -> Campaign {
        try await campaigns.create(name: name, yourName: yourName)
    }

    /// Joins a campaign by its 6-digit code with one of the user's saved characters. The user is listed as a player.
    @discardableResult
    func joinCampaign(code: String, yourName: String, characterID: PlayerCharacter.ID?) async throws -> Campaign {
        let joined = try await campaigns.join(code: code, yourName: yourName, character: characterID.flatMap(character(id:)))
        await bringImportedCoins(inCampaign: joined.joinCode)
        await sharePicture(inCampaign: joined.joinCode)
        return campaigns.campaign(code: joined.joinCode) ?? joined
    }

    // MARK: Pictures

    /// Sets or removes a character's picture (an already shrunk JPEG, see `PictureProcessing`), saves it,
    /// and shares it with every campaign the character plays in.
    func setPicture(_ picture: Data?, for characterID: PlayerCharacter.ID) async throws {
        guard PictureLimits.accepts(picture) else { throw PictureError.tooLarge }
        updateCharacter(characterID) { $0.picture = picture }
        for campaign in campaigns(playing: characterID) {
            await sharePicture(inCampaign: campaign.joinCode)
        }
    }

    /// On a player's phone: makes sure the campaign shows their character's current picture.
    func sharePicture(inCampaign code: String) async {
        guard let campaign = campaigns.campaign(code: code),
              let characterID = campaign.player(id: campaigns.me.id)?.character?.id,
              let character = character(id: characterID) else { return }
        _ = try? await campaigns.sharePicture(character.picture, characterID: characterID, inCampaign: code)
    }

    /// On a player's phone: an imported character's coins (e.g. the 44 gp on a D&D Beyond sheet) go into their
    /// purse in this campaign, once, if nobody has given or spent coins for them there yet.
    func bringImportedCoins(inCampaign code: String) async {
        guard let campaign = campaigns.campaign(code: code),
              let characterID = campaign.player(id: campaigns.me.id)?.character?.id,
              let coins = character(id: characterID)?.importedSheet?.coinPurse, !coins.isEmpty else { return }
        _ = try? await campaigns.bringImportedCoins(coins, characterID: characterID, inCampaign: code)
    }

    /// The DM adds a Library item to a player's character inventory.
    @discardableResult
    func addItem(_ item: EquipmentItem, quantity: Int, to playerID: String, inCampaign code: String) async throws -> Campaign {
        // Ammunition bundles go in as single pieces ("Arrows (20)" × 1 is 20 arrows), so each shot can use one.
        try await campaigns.addItem(itemID: item.id, name: item.inventoryName, quantity: item.inventoryQuantity(for: quantity),
                                    to: playerID, inCampaign: code)
    }

    // MARK: The campaign's own items (made by the DM, never added to the Library)

    /// Library items plus the campaign's own, for looking up what's in its inventories.
    func itemCatalog(inCampaign code: String) -> ItemCatalog {
        campaigns.campaign(code: code)?.itemCatalog(base: itemLibrary.catalog) ?? itemLibrary.catalog
    }

    /// The DM makes a new item for the campaign, or saves changes to one. Returns it as saved.
    @discardableResult
    func saveCustomItem(_ item: EquipmentItem, inCampaign code: String) async throws -> EquipmentItem {
        try await campaigns.saveCustomItem(item, inCampaign: code)
    }

    /// The DM deletes one of the campaign's own items.
    func deleteCustomItem(_ itemID: String, inCampaign code: String) async throws {
        try await campaigns.deleteCustomItem(id: itemID, inCampaign: code)
    }

    // MARK: Equipment (the player who owns the character, or the DM)

    @discardableResult
    func equip(_ itemID: String, in slot: EquipSlot, base: String? = nil, for playerID: String,
               inCampaign code: String) async throws -> Campaign {
        try await campaigns.equip(itemID: itemID, in: slot, base: base, for: playerID, inCampaign: code,
                                  catalog: itemLibrary.catalog)
    }

    @discardableResult
    func unequip(_ itemID: String, for playerID: String, inCampaign code: String) async throws -> Campaign {
        try await campaigns.unequip(itemID: itemID, for: playerID, inCampaign: code, catalog: itemLibrary.catalog)
    }

    @discardableResult
    func setUsesBothHands(_ both: Bool, for playerID: String, inCampaign code: String) async throws -> Campaign {
        try await campaigns.setUsesBothHands(both, for: playerID, inCampaign: code, catalog: itemLibrary.catalog)
    }

    @discardableResult
    func attune(_ itemID: String, for playerID: String, inCampaign code: String) async throws -> Campaign {
        try await campaigns.attune(itemID: itemID, for: playerID, inCampaign: code, catalog: itemLibrary.catalog)
    }

    @discardableResult
    func endAttunement(_ itemID: String, for playerID: String, inCampaign code: String) async throws -> Campaign {
        try await campaigns.endAttunement(itemID: itemID, for: playerID, inCampaign: code, catalog: itemLibrary.catalog)
    }

    // MARK: Combat

    /// The dice drinking this potion rolls, for the dice prompt. A campaign's own potion rolls like the
    /// Library potion it was copied from (the same lookup `CampaignManager.usePotion` makes).
    func potionDice(_ itemID: String, named name: String, inCampaign code: String? = nil) -> (DiceRoller) -> Void {
        let traitsID = code.flatMap { campaigns.campaign(code: $0)?.customItem(id: itemID)?.traitsID } ?? itemID
        let effect = PotionEffect.srd(traitsID)
        return { roller in
            _ = effect?.events(itemName: name, playerID: "", authorID: "", round: 0, roller: roller)
        }
    }

    /// Drinks a potion from a character's inventory and applies its effects.
    /// `roller` is for dice thrown at the table; nil rolls in the app.
    @discardableResult
    func usePotion(_ itemID: String, for playerID: String, inCampaign code: String,
                   roller: DiceRoller? = nil) async throws -> Campaign {
        try await campaigns.usePotion(itemID: itemID, for: playerID, inCampaign: code, roller: roller ?? diceRoller)
    }

    /// The max HP and AC the player's phone would report in a campaign (nil for the DM). The campaign screen
    /// reports again whenever this changes: new gear, a level-up, an effect starting or ending.
    func statusToReport(inCampaign code: String) -> [Int]? {
        guard let campaign = campaigns.campaign(code: code),
              let characterID = campaign.player(id: campaigns.me.id)?.character?.id,
              let sheet = sheet(for: characterID, campaignCode: code) else { return nil }
        return [sheet.maxHitPoints, sheet.armorClass]
    }

    /// On a player's phone: tells the DM this character's max HP and AC in the campaign, if they changed.
    func reportStatus(inCampaign code: String) async {
        guard let campaign = campaigns.campaign(code: code),
              let characterID = campaign.player(id: campaigns.me.id)?.character?.id,
              let sheet = sheet(for: characterID, campaignCode: code) else { return }
        _ = try? await campaigns.reportStatus(maxHitPoints: sheet.maxHitPoints, armorClass: sheet.armorClass, inCampaign: code)
    }

    /// On a player's phone: what the character has left of its abilities and spell slots, for the DM to give back.
    func usesToReport(inCampaign code: String) -> PlayerUsesReport? {
        guard let campaign = campaigns.campaign(code: code),
              let characterID = campaign.player(id: campaigns.me.id)?.character?.id,
              let character = character(id: characterID),
              let sheet = sheet(for: characterID, campaignCode: code) else { return nil }
        return PlayerUsesReport(character: character, spellSlotMaximums: sheet.spellSlotMaximums)
    }

    /// On a player's phone: tells the DM what the character has left, if it changed.
    func reportUses(inCampaign code: String) async {
        guard let report = usesToReport(inCampaign: code) else { return }
        _ = try? await campaigns.reportUses(report, inCampaign: code)
    }

    /// The DM, or the player who owns the character, removes one of an item.
    @discardableResult
    func removeItem(_ itemID: String, from playerID: String, inCampaign code: String) async throws -> Campaign {
        try await campaigns.removeItem(itemID: itemID, from: playerID, inCampaign: code)
    }
}

// MARK: - Rolling attacks, casting spells and using abilities

/// What tapping an attack, spell or ability did, for the sheet to show.
struct ActionOutcome: Identifiable, Equatable {
    let id = UUID()
    /// The roll, as posted in the party chat.
    let text: String
    /// The campaign whose party chat got the roll. Nil when the character isn't in a campaign.
    let postedTo: String?
    /// Set when the roll couldn't be posted (iCloud down); the slot, use or ammunition is still spent.
    let problem: String?
}

extension AppModel {
    /// Ammunition in the character's campaign inventory that a weapon can fire, ordinary ammunition first.
    func ammunition(_ kind: AmmoKind, for characterID: PlayerCharacter.ID, campaignCode: String? = nil) -> [AmmoStack] {
        guard let campaign = playedCampaign(for: characterID, code: campaignCode) else { return [] }
        return AmmoStack.stacks(for: kind, in: campaign.inventory(of: campaigns.me.id),
                                catalog: campaign.itemCatalog(base: itemLibrary.catalog))
    }

    /// The ammunition an attack would use: the stack picked, or the first that fits. Nil for weapons without ammunition.
    private func ammoStack(for attack: AttackOption, characterID: PlayerCharacter.ID, campaign: Campaign?,
                           ammoItemID: String?) throws -> AmmoStack? {
        guard let kind = attack.ammunition else { return nil }
        guard let campaign else { throw ActionError.ammunitionNeedsCampaign }
        let stacks = ammunition(kind, for: characterID, campaignCode: campaign.joinCode)
        guard let stack = stacks.first(where: { $0.itemID == ammoItemID }) ?? stacks.first else {
            throw ActionError.noAmmunition(kind)
        }
        return stack
    }

    /// The dice an attack rolls, for the dice prompt. Changes nothing.
    func attackDice(_ attack: AttackOption, characterID: PlayerCharacter.ID, campaignCode: String? = nil,
                    mode: RollMode = .normal, ammoItemID: String? = nil) -> (DiceRoller) -> Void {
        let campaign = playedCampaign(for: characterID, code: campaignCode)
        let bonus = (try? ammoStack(for: attack, characterID: characterID, campaign: campaign, ammoItemID: ammoItemID))?.bonus ?? 0
        return { roller in _ = attack.roll(mode: mode, extraBonus: bonus, using: roller) }
    }

    /// Rolls an attack and posts it in the campaign's party chat. Bows, crossbows, slings and blowguns use one
    /// piece of ammunition from the inventory (`ammoItemID`, or the first that fits), and can't fire without it.
    /// `roller` is for dice thrown at the table; nil rolls in the app.
    func rollAttack(_ attack: AttackOption, characterID: PlayerCharacter.ID, campaignCode: String? = nil,
                    mode: RollMode = .normal, ammoItemID: String? = nil, roller: DiceRoller? = nil) async throws -> ActionOutcome {
        guard let character = character(id: characterID) else { throw CharacterError.characterNotFound }
        let campaign = playedCampaign(for: characterID, code: campaignCode)
        let stack = try ammoStack(for: attack, characterID: characterID, campaign: campaign, ammoItemID: ammoItemID)
        if let stack, let campaign {
            try await campaigns.removeItem(itemID: stack.itemID, quantity: 1, from: campaigns.me.id, inCampaign: campaign.joinCode)
        }
        let roller = roller ?? diceRoller
        let result = attack.roll(mode: mode, extraBonus: stack?.bonus ?? 0, using: roller)
        let text = result.chatText(characterName: character.name, ammoName: stack?.name,
                                   ammoLeft: stack.map { $0.quantity - 1 })
        return await post(text, campaign: campaign, atTable: roller.isAtTable)
    }

    /// How an SRD spell would be cast with a slot of `slotLevel`, or nil when the character isn't found.
    func spellCast(_ spell: Spell, slotLevel: Int?, characterID: PlayerCharacter.ID, campaignCode: String? = nil) -> SpellCast? {
        guard let sheet = sheet(for: characterID, campaignCode: campaignCode) else { return nil }
        return sheet.cast(spell, slotLevel: spell.isCantrip ? nil : (slotLevel ?? spell.level))
    }

    /// How a spell printed on an imported sheet would be cast (its SRD version when there is one).
    func spellCast(imported spell: ImportedSheet.SpellEntry, slotLevel: Int?, characterID: PlayerCharacter.ID,
                   campaignCode: String? = nil) -> SpellCast? {
        if let id = spell.srdID, let srd = rules.spells(ids: [id]).first {
            return spellCast(srd, slotLevel: slotLevel, characterID: characterID, campaignCode: campaignCode)
        }
        return sheet(for: characterID, campaignCode: campaignCode)?.cast(imported: spell, slotLevel: slotLevel)
    }

    /// Casts a spell: spends a slot of `slotLevel` (cantrips are free), rolls its attack, damage or healing,
    /// and posts it in the party chat. Throws, spending nothing, when no slot of that level is left.
    func castSpell(_ spell: Spell, slotLevel: Int?, characterID: PlayerCharacter.ID, campaignCode: String? = nil,
                   mode: RollMode = .normal, roller: DiceRoller? = nil) async throws -> ActionOutcome {
        guard let sheet = sheet(for: characterID, campaignCode: campaignCode),
              let cast = spellCast(spell, slotLevel: slotLevel, characterID: characterID, campaignCode: campaignCode)
        else { throw CharacterError.characterNotFound }
        return try await self.cast(cast, sheet: sheet, characterID: characterID, campaignCode: campaignCode,
                                   mode: mode, roller: roller)
    }

    /// Casts a spell printed on an imported sheet that has no SRD match.
    func castSpell(imported spell: ImportedSheet.SpellEntry, slotLevel: Int?, characterID: PlayerCharacter.ID,
                   campaignCode: String? = nil, mode: RollMode = .normal, roller: DiceRoller? = nil) async throws -> ActionOutcome {
        guard let sheet = sheet(for: characterID, campaignCode: campaignCode),
              let cast = spellCast(imported: spell, slotLevel: slotLevel, characterID: characterID, campaignCode: campaignCode)
        else { throw CharacterError.characterNotFound }
        return try await self.cast(cast, sheet: sheet, characterID: characterID, campaignCode: campaignCode,
                                   mode: mode, roller: roller)
    }

    private func cast(_ cast: SpellCast, sheet: CharacterSheet, characterID: PlayerCharacter.ID,
                      campaignCode: String?, mode: RollMode, roller: DiceRoller?) async throws -> ActionOutcome {
        var slotsLeft: Int?
        if let slot = cast.slotLevel {
            let maximum = sheet.spellSlotMaximums[slot - 1]
            try roster.update(id: characterID) { try $0.spendSpellSlot(level: slot, maximum: maximum) }
            persist(characterID)
            slotsLeft = self.sheet(for: characterID, campaignCode: campaignCode)?.spellSlotsLeft(atLevel: slot)
        }
        let roller = roller ?? diceRoller
        let text = cast.roll(mode: mode, using: roller).chatText(characterName: sheet.character.name, slotsLeft: slotsLeft)
        return await post(text, campaign: playedCampaign(for: characterID, code: campaignCode), atTable: roller.isAtTable)
    }

    /// Gives back a spell slot (for a mis-tap).
    func restoreSpellSlot(level: Int, for characterID: PlayerCharacter.ID) {
        updateCharacter(characterID) { $0.restoreSpellSlot(level: level) }
    }

    /// The dice using an ability rolls (any written in its detail), for the dice prompt.
    func abilityDice(_ resourceID: CharacterResource.ID, characterID: PlayerCharacter.ID) -> (DiceRoller) -> Void {
        let resource = character(id: characterID)?.resources.first { $0.id == resourceID }
        return { roller in _ = resource?.useText(characterName: "", remaining: 0, roller: roller) }
    }

    /// Uses an ability with limited uses (Breath Weapon, Sorcery Points), rolls any dice in its detail,
    /// and posts it in the party chat. Throws, spending nothing, when no uses are left.
    func useAbility(_ resourceID: CharacterResource.ID, characterID: PlayerCharacter.ID,
                    campaignCode: String? = nil, roller: DiceRoller? = nil) async throws -> ActionOutcome {
        guard let character = character(id: characterID) else { throw CharacterError.characterNotFound }
        let used = try roster.update(id: characterID) { try $0.spendResource(resourceID) }
        persist(characterID)
        let roller = roller ?? diceRoller
        let text = used.useText(characterName: character.name, remaining: used.remaining, roller: roller)
        return await post(text, campaign: playedCampaign(for: characterID, code: campaignCode), atTable: roller.isAtTable)
    }

    /// Posts a roll in the party chat, when the character is in a campaign.
    func post(_ text: String, campaign: Campaign?, atTable: Bool = false) async -> ActionOutcome {
        let text = atTable ? text + "\n🎲 Rolled at the table" : text
        guard let code = campaign?.joinCode, let latest = campaigns.campaign(code: code) else {
            return ActionOutcome(text: text, postedTo: nil, problem: nil)
        }
        if campaigns.savesInBackground {
            // The roll shows straight away; the chat message goes to iCloud in the background.
            let me = campaigns.me
            Task { [weak self] in
                guard let self else { return }
                do {
                    try await self.chat.send(text, in: .party, campaign: latest, as: me)
                } catch {
                    self.chatProblem = "Couldn't post this in the party chat: \(error.localizedDescription)\n\n\(text)"
                }
            }
            return ActionOutcome(text: text, postedTo: latest.name, problem: nil)
        }
        do {
            try await chat.send(text, in: .party, campaign: latest, as: campaigns.me)
            return ActionOutcome(text: text, postedTo: latest.name, problem: nil)
        } catch {
            return ActionOutcome(text: text, postedTo: nil,
                                 problem: "Couldn't post this in the party chat: \(error.localizedDescription)")
        }
    }
}

/// A sheet read from a PDF, waiting to be reviewed.
struct PendingSheetImport: Identifiable {
    let id = UUID()
    var result: SheetImport
}
