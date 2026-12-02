import Foundation

/// Mounts: the DM gives them out and keeps track of their hit points; players get on and off and use the
/// saddlebags. Everything is saved as combat events (and inventory changes for items moving between a character
/// and the saddlebags), so iCloud needs no new record type.
extension CampaignManager {
    // MARK: The DM's mounts

    /// Gives the group a mount made from a Library creature. The DM controls it until handing it to a player.
    @discardableResult
    public func giveMount(_ creature: Creature, named name: String, controlledBy controllerID: String? = nil,
                          inCampaign code: String) async throws -> Mount {
        let mount = Mount(creature, name: name, controllerID: controllerID)
        try await saveMount(mount, inCampaign: code)
        return mount
    }

    /// Saves a new version of a mount: renamed, handed to another player, or with new notes or levels.
    @discardableResult
    public func saveMount(_ mount: Mount, inCampaign code: String) async throws -> Campaign {
        let campaign = try requireMountDungeonMaster(code)
        var cleaned = mount
        cleaned.name = mount.name.trimmingCharacters(in: .whitespacesAndNewlines)
        cleaned.notes = mount.notes.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.name.isEmpty else { throw MountError.emptyName }
        if let controller = cleaned.controllerID, campaign.player(id: controller) == nil { throw CampaignError.playerNotFound }
        guard cleaned.progression.isValid else { throw MountError.invalidProgression }
        let isNew = campaign.mount(id: mount.id) == nil
        return try await record([CombatEvent(playerID: "", kind: .mountSaved(cleaned), authorID: me.id,
                                             date: nextDate(campaign),
                                             note: isNew ? "\(cleaned.name) the \(cleaned.creatureName) joined the party"
                                                         : controlNote(cleaned, was: campaign.mount(id: mount.id)?.mount, in: campaign))],
                                code: code)
    }

    /// Hands control of a mount to a player (they ride it and roll its attacks), or takes it back (`playerID` nil).
    @discardableResult
    public func giveControl(of mountID: UUID, to playerID: String?, inCampaign code: String) async throws -> Campaign {
        let campaign = try requireMountDungeonMaster(code)
        guard var mount = campaign.mount(id: mountID)?.mount else { throw MountError.mountNotFound }
        mount.controllerID = playerID
        return try await saveMount(mount, inCampaign: code)
    }

    /// Gives a mount experience (negative takes it away). Its gauge fills toward the next level, up to its max level.
    @discardableResult
    public func awardMountExperience(_ amount: Int, to mountID: UUID, inCampaign code: String) async throws -> Campaign {
        let campaign = try requireMountDungeonMaster(code)
        guard amount != 0 else { throw MountError.invalidAmount }
        guard let state = campaign.mount(id: mountID) else { throw MountError.mountNotFound }
        let before = state.level
        let after = state.mount.progression.level(forExperience: max(0, state.experience + amount))
        var note = amount > 0 ? "\(state.mount.name) gained \(amount) XP" : "\(state.mount.name) lost \(-amount) XP"
        if after > before { note += " and reached level \(after)" }
        return try await record([CombatEvent(playerID: "", kind: .mountExperience(mountID: mountID, amount: amount),
                                             authorID: me.id, date: nextDate(campaign), note: note)], code: code)
    }

    private func controlNote(_ mount: Mount, was old: Mount?, in campaign: Campaign) -> String? {
        guard let old, old.controllerID != mount.controllerID else { return nil }
        guard let controller = mount.controllerID else { return "The Dungeon Master took back control of \(mount.name)" }
        let name = campaign.player(id: controller).map { $0.character?.name ?? $0.name } ?? "A player"
        return "\(name) now controls \(mount.name)"
    }

    /// Takes a mount away (sold, ran off, died). Whatever was in its saddlebags goes with it.
    @discardableResult
    public func releaseMount(_ mountID: UUID, inCampaign code: String) async throws -> Campaign {
        let campaign = try requireMountDungeonMaster(code)
        guard let state = campaign.mount(id: mountID) else { throw MountError.mountNotFound }
        return try await record([CombatEvent(playerID: "", kind: .mountReleased(mountID: mountID), authorID: me.id,
                                             date: nextDate(campaign), note: "\(state.mount.name) left the party")],
                                code: code)
    }

    /// Damages (negative `change`) or heals (positive) a mount. Hit points stay between 0 and its maximum;
    /// at 0 its rider falls off.
    @discardableResult
    public func changeMountHitPoints(_ mountID: UUID, by change: Int, inCampaign code: String) async throws -> Campaign {
        let campaign = try requireMountDungeonMaster(code)
        guard change != 0 else { throw MountError.invalidAmount }
        guard let state = campaign.mount(id: mountID) else { throw MountError.mountNotFound }
        var note = change < 0 ? "\(state.mount.name) took \(-change) damage" : "\(state.mount.name) regained \(change) HP"
        if change < 0, state.hitPoints + change <= 0, let rider = state.riderID {
            let name = campaign.player(id: rider).map { $0.character?.name ?? $0.name } ?? "Its rider"
            note += ". \(name) fell off and landed prone"
        }
        return try await record([CombatEvent(playerID: "", kind: .mountHitPoints(mountID: mountID, change: change),
                                             authorID: me.id, date: nextDate(campaign), note: note)], code: code)
    }

    /// Restores all of a mount's hit points (it rested).
    @discardableResult
    public func restMount(_ mountID: UUID, inCampaign code: String) async throws -> Campaign {
        let campaign = try requireMountDungeonMaster(code)
        guard let state = campaign.mount(id: mountID) else { throw MountError.mountNotFound }
        let missing = state.mount.maxHitPoints - state.hitPoints
        guard missing > 0 else { return campaign }
        return try await changeMountHitPoints(mountID, by: missing, inCampaign: code)
    }

    // MARK: Riding

    /// Gets a character into the saddle (the user's own, or anyone's for the DM). Getting on one mount gets them
    /// off any other. Riding the same mount again just changes how it's controlled.
    @discardableResult
    public func ride(_ mountID: UUID, control: MountControl, rider riderID: String? = nil,
                     inCampaign code: String) async throws -> Campaign {
        let campaign = try requireCampaign(code)
        let rider = riderID ?? me.id
        let isDM = campaign.role(of: me.id) == .dungeonMaster
        guard isDM || rider == me.id else { throw CampaignError.notYourCharacter }
        guard let member = campaign.player(id: rider) else { throw CampaignError.playerNotFound }
        guard let state = campaign.mount(id: mountID) else { throw MountError.mountNotFound }
        guard isDM || state.mount.isUsable(by: rider) else { throw MountError.notYourMount }
        guard !state.isDown else { throw MountError.mountIsDown }
        guard isDM || state.riderID == nil || state.riderID == rider else { throw MountError.alreadyRidden }
        let name = member.character?.name ?? member.name
        let note = state.riderID == rider
            ? "\(name) now lets \(state.mount.name) act \(control == .controlled ? "as directed" : "on its own")"
            : "\(name) mounted \(state.mount.name) (\(control.title.lowercased()))"
        return try await record([CombatEvent(playerID: rider, kind: .mounted(mountID: mountID, control: control),
                                             authorID: me.id, date: nextDate(campaign), note: note)], code: code)
    }

    /// Gets the rider off a mount: the user themselves, or anyone for the DM.
    @discardableResult
    public func dismount(_ mountID: UUID, inCampaign code: String) async throws -> Campaign {
        let campaign = try requireCampaign(code)
        guard let state = campaign.mount(id: mountID) else { throw MountError.mountNotFound }
        guard let rider = state.riderID else { throw MountError.notRiding }
        guard campaign.role(of: me.id) == .dungeonMaster || rider == me.id else { throw CampaignError.notYourCharacter }
        let name = campaign.player(id: rider).map { $0.character?.name ?? $0.name } ?? "The rider"
        return try await record([CombatEvent(playerID: rider, kind: .dismounted(mountID: mountID), authorID: me.id,
                                             date: nextDate(campaign), note: "\(name) dismounted \(state.mount.name)")],
                                code: code)
    }

    // MARK: Saddlebags

    /// Moves items from a character's inventory into a mount's saddlebags (they're the whole group's).
    /// Players move their own items; the DM can move anyone's.
    @discardableResult
    public func putInSaddlebags(itemID: String, quantity: Int = 1, from playerID: String, mount mountID: UUID,
                                inCampaign code: String) async throws -> Campaign {
        guard quantity > 0 else { throw MountError.invalidAmount }
        let campaign = try requireCampaign(code)
        let isDM = campaign.role(of: me.id) == .dungeonMaster
        guard isDM || playerID == me.id else { throw CampaignError.notYourInventory }
        guard campaign.mount(id: mountID) != nil else { throw MountError.mountNotFound }
        guard let entry = campaign.inventory(of: playerID).first(where: { $0.itemID == itemID }) else {
            throw MountError.itemNotInInventory
        }
        let moved = min(quantity, entry.quantity)
        _ = try await send(InventoryChange(playerID: playerID, itemID: itemID, itemName: entry.name, delta: -moved,
                                           authorID: me.id), code: code)
        let change = SaddlebagChange(mountID: mountID, itemID: itemID, itemName: entry.name, delta: moved, playerID: playerID)
        return try await record([CombatEvent(playerID: isDM ? "" : me.id, kind: .saddlebagChanged(change), authorID: me.id,
                                             date: nextDate(try requireCampaign(code)))], code: code)
    }

    /// Moves items out of a mount's saddlebags into a character's inventory.
    @discardableResult
    public func takeFromSaddlebags(itemID: String, quantity: Int = 1, to playerID: String, mount mountID: UUID,
                                   inCampaign code: String) async throws -> Campaign {
        guard quantity > 0 else { throw MountError.invalidAmount }
        let campaign = try requireCampaign(code)
        let isDM = campaign.role(of: me.id) == .dungeonMaster
        guard isDM || playerID == me.id else { throw CampaignError.notYourInventory }
        guard campaign.player(id: playerID) != nil else { throw CampaignError.playerNotFound }
        guard let state = campaign.mount(id: mountID) else { throw MountError.mountNotFound }
        guard let entry = state.saddlebags.first(where: { $0.itemID == itemID }) else { throw MountError.itemNotInSaddlebags }
        let moved = min(quantity, entry.quantity)
        let inventoryChange = InventoryChange(playerID: playerID, itemID: itemID, itemName: entry.name, delta: moved,
                                              authorID: me.id)
        // The saddlebags first: the inventory change is only allowed once they show the items came out.
        let change = SaddlebagChange(mountID: mountID, itemID: itemID, itemName: entry.name, delta: -moved,
                                     playerID: playerID, inventoryChangeID: inventoryChange.id)
        _ = try await record([CombatEvent(playerID: isDM ? "" : me.id, kind: .saddlebagChanged(change), authorID: me.id,
                                          date: nextDate(campaign))], code: code)
        return try await send(inventoryChange, code: code)
    }

    /// The DM puts items straight into a mount's saddlebags, e.g. supplies that came with it.
    @discardableResult
    public func addToSaddlebags(itemID: String, name: String, quantity: Int, mount mountID: UUID,
                                inCampaign code: String) async throws -> Campaign {
        guard quantity > 0 else { throw MountError.invalidAmount }
        let campaign = try requireMountDungeonMaster(code)
        guard campaign.mount(id: mountID) != nil else { throw MountError.mountNotFound }
        let change = SaddlebagChange(mountID: mountID, itemID: itemID, itemName: name, delta: quantity)
        return try await record([CombatEvent(playerID: "", kind: .saddlebagChanged(change), authorID: me.id,
                                             date: nextDate(campaign))], code: code)
    }

    /// Throws items out of the saddlebags (used up, sold, lost): the DM or any player.
    @discardableResult
    public func removeFromSaddlebags(itemID: String, quantity: Int = 1, mount mountID: UUID,
                                     inCampaign code: String) async throws -> Campaign {
        guard quantity > 0 else { throw MountError.invalidAmount }
        let campaign = try requireCampaign(code)
        let isDM = campaign.role(of: me.id) == .dungeonMaster
        guard let state = campaign.mount(id: mountID) else { throw MountError.mountNotFound }
        guard isDM || campaign.player(id: me.id) != nil else { throw CampaignError.notAPlayer }
        guard let entry = state.saddlebags.first(where: { $0.itemID == itemID }) else { throw MountError.itemNotInSaddlebags }
        let change = SaddlebagChange(mountID: mountID, itemID: itemID, itemName: entry.name,
                                     delta: -min(quantity, entry.quantity))
        return try await record([CombatEvent(playerID: isDM ? "" : me.id, kind: .saddlebagChanged(change), authorID: me.id,
                                             date: nextDate(campaign))], code: code)
    }

    // MARK: Fights

    /// Rolls an independent mount's initiative (a d20 plus its initiative modifier) for the fight going on.
    @discardableResult
    public func rollMountInitiative(_ mountID: UUID, inCampaign code: String,
                                    roller: DiceRoller = .random) async throws -> Campaign {
        let campaign = try requireMountDungeonMaster(code)
        guard let state = campaign.mount(id: mountID) else { throw MountError.mountNotFound }
        let natural = roller.roll(20, purpose: "\(state.mount.name) initiative")
        return try await setMountInitiative(mountID, total: natural + state.mount.initiativeBonus, natural: natural,
                                            inCampaign: code)
    }

    /// A mount's initiative total in the fight going on, rolled or typed in by the DM.
    @discardableResult
    public func setMountInitiative(_ mountID: UUID, total: Int, natural: Int? = nil,
                                   inCampaign code: String) async throws -> Campaign {
        let campaign = try requireMountDungeonMaster(code)
        guard let fight = campaign.activeFight else { throw BattleError.noFight }
        guard let state = campaign.mount(id: mountID) else { throw MountError.mountNotFound }
        guard Self.initiativeRange.contains(total) else { throw BattleError.invalidInitiative }
        return try await record([CombatEvent(playerID: "", kind: .mountInitiativeRolled(fightID: fight.id, mountID: mountID,
                                                                                        total: total, natural: natural),
                                             authorID: me.id, date: nextDate(campaign),
                                             note: "\(state.mount.name): initiative \(total)")], code: code)
    }

    /// The initiative rolls for the group's mounts when a fight starts: every one still standing joins in.
    /// (One ridden as a controlled mount acts on its rider's turn instead, but keeps its roll for if that changes.)
    func mountInitiativeEvents(for fightID: UUID, in campaign: Campaign, roller: DiceRoller, date: Date) -> [CombatEvent] {
        campaign.mounts.enumerated().compactMap { index, state in
            guard !state.isDown else { return nil }
            let natural = roller.roll(20, purpose: "\(state.mount.name) initiative")
            let total = natural + state.mount.initiativeBonus
            return CombatEvent(playerID: "", kind: .mountInitiativeRolled(fightID: fightID, mountID: state.id,
                                                                          total: total, natural: natural),
                               authorID: me.id, date: date.addingTimeInterval(0.002 + Double(index) * 0.0001),
                               note: "\(state.mount.name): initiative \(total)")
        }
    }

    private func requireMountDungeonMaster(_ code: String) throws -> Campaign {
        let campaign = try requireCampaign(code)
        guard campaign.role(of: me.id) == .dungeonMaster else { throw MountError.onlyDungeonMaster }
        return campaign
    }
}
