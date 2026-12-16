import Foundation

/// Battle folders and running fights. Everything is saved as combat events, so iCloud needs no new record type.
extension CampaignManager {
    // MARK: Folders

    /// Makes a new, empty battle folder, e.g. "Session 3".
    @discardableResult
    public func createBattleFolder(named rawName: String, inCampaign code: String) async throws -> BattleFolder {
        let name = try Self.cleanBattleName(rawName)
        let folder = BattleFolder(name: name)
        try await saveBattleFolder(folder, inCampaign: code)
        return folder
    }

    /// Saves a new version of a folder: renamed, or with fights and creatures added or removed.
    @discardableResult
    public func saveBattleFolder(_ folder: BattleFolder, inCampaign code: String) async throws -> Campaign {
        let campaign = try requireDungeonMaster(code)
        var cleaned = folder
        cleaned.name = try Self.cleanBattleName(folder.name)
        for index in cleaned.encounters.indices {
            cleaned.encounters[index].name = try Self.cleanBattleName(cleaned.encounters[index].name)
        }
        return try await record([CombatEvent(playerID: "", kind: .battleFolderSaved(cleaned), authorID: me.id,
                                             date: nextDate(campaign))], code: code)
    }

    @discardableResult
    public func deleteBattleFolder(_ folderID: UUID, inCampaign code: String) async throws -> Campaign {
        let campaign = try requireDungeonMaster(code)
        guard campaign.battleFolder(id: folderID) != nil else { throw BattleError.folderNotFound }
        return try await record([CombatEvent(playerID: "", kind: .battleFolderDeleted(folderID: folderID),
                                             authorID: me.id, date: nextDate(campaign))], code: code)
    }

    /// Changes one folder in place and saves it.
    @discardableResult
    public func updateBattleFolder(_ folderID: UUID, inCampaign code: String,
                                   _ change: (inout BattleFolder) throws -> Void) async throws -> BattleFolder {
        let campaign = try requireDungeonMaster(code)
        guard var folder = campaign.battleFolder(id: folderID) else { throw BattleError.folderNotFound }
        try change(&folder)
        try await saveBattleFolder(folder, inCampaign: code)
        return folder
    }

    /// Adds a new fight to a folder, e.g. "Goblin ambush". Returns its id.
    @discardableResult
    public func addEncounter(named rawName: String, toFolder folderID: UUID, inCampaign code: String) async throws -> UUID {
        let name = try Self.cleanBattleName(rawName)
        let encounter = Encounter(name: name)
        try await updateBattleFolder(folderID, inCampaign: code) { $0.encounters.append(encounter) }
        return encounter.id
    }

    /// Adds `count` of a Library creature to a fight in a folder.
    @discardableResult
    public func addCreature(_ creature: Creature, count: Int = 1, asAlly: Bool = false, toEncounter encounterID: UUID,
                            inFolder folderID: UUID, inCampaign code: String) async throws -> BattleFolder {
        guard count > 0 else { throw BattleError.invalidAmount }
        return try await updateBattleFolder(folderID, inCampaign: code) { folder in
            guard let index = folder.encounters.firstIndex(where: { $0.id == encounterID }) else {
                throw BattleError.encounterNotFound
            }
            folder.encounters[index].add(creature, count: count, asAlly: asAlly)
        }
    }

    // MARK: Fights

    /// Starts a fight: every creature rolls initiative (a d20 plus its initiative modifier, taken from `library`
    /// when given) and each player is asked to roll theirs. A fight that was still going ends first.
    @discardableResult
    public func startFight(_ encounterID: UUID, inFolder folderID: UUID, inCampaign code: String,
                           library: CreatureCatalog? = nil, roller: DiceRoller = .random) async throws -> Campaign {
        let campaign = try requireDungeonMaster(code)
        guard let folder = campaign.battleFolder(id: folderID) else { throw BattleError.folderNotFound }
        guard let encounter = folder.encounter(id: encounterID) else { throw BattleError.encounterNotFound }
        guard !encounter.enemies.isEmpty else { throw BattleError.noCreatures }
        let start = FightStart.rolling(encounter, folderID: folderID, playerIDs: campaign.players.map(\.id),
                                       library: library, roller: roller)
        let date = nextDate(campaign)
        var events: [CombatEvent] = []
        if let old = campaign.activeFight {
            events.append(CombatEvent(playerID: "", kind: .fightEnded(fightID: old.id), authorID: me.id, date: date,
                                      note: "\(old.name) ended"))
        }
        events.append(CombatEvent(playerID: "", kind: .fightStarted(start), authorID: me.id,
                                  date: date.addingTimeInterval(0.001), note: "\(encounter.name) started"))
        // The group's mounts roll with the creatures.
        events += mountInitiativeEvents(for: start.fightID, in: campaign, roller: roller, date: date)
        return try await record(events, code: code)
    }

    /// A player's initiative total (the d20 plus their bonus). Players set their own; the DM can type in anyone's.
    @discardableResult
    public func setInitiative(_ total: Int, natural: Int? = nil, for playerID: String,
                              inCampaign code: String) async throws -> Campaign {
        let campaign = try requireCampaign(code)
        guard let fight = campaign.activeFight else { throw BattleError.noFight }
        if let mountID = UUID(uuidString: playerID), fight.combatant(id: playerID)?.isMount == true {
            return try await setMountInitiative(mountID, total: total, natural: natural, inCampaign: code)
        }
        guard campaign.player(id: playerID) != nil else { throw BattleError.notInFight }
        guard campaign.role(of: me.id) == .dungeonMaster || me.id == playerID else { throw CombatError.notYourCharacter }
        guard Self.initiativeRange.contains(total) else { throw BattleError.invalidInitiative }
        return try await record([CombatEvent(playerID: playerID,
                                             kind: .initiativeRolled(fightID: fight.id, total: total, natural: natural),
                                             authorID: me.id, date: nextDate(campaign),
                                             note: "Initiative \(total)")], code: code)
    }

    /// Moves the fight on to the next turn. When the order goes back to the top, a new round starts and the
    /// campaign's round goes up too, so potion effects count down. Whoever's turn starts takes their ongoing
    /// damage (bleeding), rolled with `roller`.
    @discardableResult
    public func nextTurn(inCampaign code: String, roller: DiceRoller = .random) async throws -> Campaign {
        let campaign = try requireDungeonMaster(code)
        guard let fight = campaign.activeFight else { throw BattleError.noFight }
        guard let next = fight.nextTurn else { throw BattleError.notInFight }
        let date = nextDate(campaign)
        var events = [CombatEvent(playerID: "", kind: .turnPassed(fightID: fight.id, combatantID: next.combatant.id,
                                                                    round: next.round),
                                  authorID: me.id, date: date)]
        if next.round > fight.round {
            events.append(CombatEvent(playerID: "", kind: .roundsAdvanced(count: next.round - fight.round),
                                      authorID: me.id, date: date.addingTimeInterval(0.001)))
        }
        events += ongoingDamageEvents(for: next.combatant, in: fight, roller: roller, date: date.addingTimeInterval(0.002))
        return try await record(events, code: code)
    }

    /// Goes back one turn, for when Next turn was pressed by mistake. Rounds already counted down stay counted.
    @discardableResult
    public func previousTurn(inCampaign code: String) async throws -> Campaign {
        let campaign = try requireDungeonMaster(code)
        guard let fight = campaign.activeFight else { throw BattleError.noFight }
        guard let previous = fight.previousTurn else { return campaign }
        return try await record([CombatEvent(playerID: "", kind: .turnPassed(fightID: fight.id,
                                                                             combatantID: previous.combatant.id,
                                                                             round: previous.round),
                                             authorID: me.id, date: nextDate(campaign))], code: code)
    }

    /// Damages (negative `change`) or heals (positive) one of the fight's creatures. Hit points stay between 0 and max.
    /// The DM can change any creature's; a player only an ally the DM handed to them.
    @discardableResult
    public func changeCreatureHitPoints(_ creatureID: UUID, by change: Int, inCampaign code: String) async throws -> Campaign {
        let campaign = try requireCampaign(code)
        guard change != 0 else { throw BattleError.invalidAmount }
        guard let fight = campaign.activeFight else { throw BattleError.noFight }
        guard let creature = fight.combatant(id: creatureID.uuidString), creature.isCreature else { throw BattleError.notInFight }
        guard campaign.role(of: me.id) == .dungeonMaster || creature.isControlled(by: me.id) else {
            throw BattleError.onlyDungeonMaster
        }
        // A mount's hit points last beyond the fight.
        if creature.isMount { return try await changeMountHitPoints(creatureID, by: change, inCampaign: code) }
        let note = change < 0 ? "\(creature.name) took \(-change) damage" : "\(creature.name) regained \(change) HP"
        return try await record([CombatEvent(playerID: "", kind: .creatureHitPoints(fightID: fight.id, creatureID: creatureID,
                                                                                    change: change),
                                             authorID: me.id, date: nextDate(campaign), note: note)], code: code)
    }

    /// Hands an ally in the fight to a player to run (its actions and hit points), or back to the DM (`playerID` nil),
    /// for when the DM has a lot going on.
    @discardableResult
    public func giveAllyControl(_ creatureID: UUID, to playerID: String?, inCampaign code: String) async throws -> Campaign {
        let campaign = try requireDungeonMaster(code)
        guard let fight = campaign.activeFight else { throw BattleError.noFight }
        guard let ally = fight.combatant(id: creatureID.uuidString), ally.isAlly else { throw BattleError.notInFight }
        var note = "The DM took back control of \(ally.name)"
        if let playerID {
            guard let player = campaign.player(id: playerID) else { throw CampaignError.playerNotFound }
            note = "\(player.character?.name ?? player.name) now controls \(ally.name)"
        }
        guard ally.controllerID != playerID else { return campaign }
        return try await record([CombatEvent(playerID: playerID ?? "", kind: .allyControlGiven(fightID: fight.id, creatureID: creatureID),
                                             authorID: me.id, date: nextDate(campaign), note: note)], code: code)
    }

    /// Changes a creature in a planned fight (its name, AC, hit points, to-hit and damage), e.g. tougher bandits
    /// for a stronger party. It lasts for that fight each time it's run; the Library creature is never touched.
    @discardableResult
    public func modifyCreature(_ creature: BattleCreature, inEncounter encounterID: UUID, inFolder folderID: UUID,
                               inCampaign code: String) async throws -> BattleFolder {
        let checked = try creature.modified(name: creature.name, armorClass: creature.armorClass,
                                            maxHitPoints: creature.maxHitPoints,
                                            attackBonusChange: creature.attackBonusChange ?? 0,
                                            damageBonusChange: creature.damageBonusChange ?? 0)
        return try await updateBattleFolder(folderID, inCampaign: code) { folder in
            guard let index = folder.encounters.firstIndex(where: { $0.id == encounterID }) else {
                throw BattleError.encounterNotFound
            }
            try folder.encounters[index].replace(checked)
        }
    }

    /// Changes a creature in the fight going on, from now until the fight ends. Extra max hit points are added to its
    /// hit points too. The battle folder and the Library keep theirs.
    @discardableResult
    public func modifyFightCreature(_ creature: BattleCreature, inCampaign code: String) async throws -> Campaign {
        let campaign = try requireDungeonMaster(code)
        guard let fight = campaign.activeFight else { throw BattleError.noFight }
        guard fight.start.creatures.contains(where: { $0.id == creature.id }) else { throw BattleError.notInFight }
        let checked = try creature.modified(name: creature.name, armorClass: creature.armorClass,
                                            maxHitPoints: creature.maxHitPoints,
                                            attackBonusChange: creature.attackBonusChange ?? 0,
                                            damageBonusChange: creature.damageBonusChange ?? 0)
        return try await record([CombatEvent(playerID: "", kind: .creatureModified(fightID: fight.id, creature: checked),
                                             authorID: me.id, date: nextDate(campaign),
                                             note: "\(checked.name) was changed for this fight")], code: code)
    }

    @discardableResult
    public func endFight(inCampaign code: String) async throws -> Campaign {
        let campaign = try requireDungeonMaster(code)
        guard let fight = campaign.activeFight else { throw BattleError.noFight }
        return try await record([CombatEvent(playerID: "", kind: .fightEnded(fightID: fight.id), authorID: me.id,
                                             date: nextDate(campaign), note: "\(fight.name) ended")], code: code)
    }

    // MARK: Conditions

    /// Gives one of the fight's creatures a condition for `rounds` rounds (nil: until removed). Giving one it
    /// already has starts it over.
    @discardableResult
    public func addCondition(_ condition: BattleCondition, rounds: Int?, to creatureID: UUID,
                             inCampaign code: String) async throws -> Campaign {
        let campaign = try requireDungeonMaster(code)
        guard let fight = campaign.activeFight else { throw BattleError.noFight }
        guard let creature = fight.combatant(id: creatureID.uuidString), creature.isCreature else { throw BattleError.notInFight }
        if let rounds, !BattleCondition.roundsRange.contains(rounds) { throw BattleError.invalidRounds }
        let applied = AppliedCondition(condition: condition, startRound: fight.round, rounds: rounds)
        return try await record([CombatEvent(playerID: "", kind: .creatureConditionAdded(fightID: fight.id, creatureID: creatureID,
                                                                                         condition: applied),
                                             authorID: me.id, date: nextDate(campaign),
                                             note: "\(creature.name) is \(condition.name.lowercased())")], code: code)
    }

    /// Takes a condition off a creature before it runs out.
    @discardableResult
    public func removeCondition(_ appliedID: UUID, from creatureID: UUID, inCampaign code: String) async throws -> Campaign {
        let campaign = try requireDungeonMaster(code)
        guard let fight = campaign.activeFight else { throw BattleError.noFight }
        guard let creature = fight.combatant(id: creatureID.uuidString),
              let applied = creature.conditions.first(where: { $0.id == appliedID }) else { throw BattleError.conditionNotFound }
        return try await record([CombatEvent(playerID: "", kind: .creatureConditionRemoved(fightID: fight.id, creatureID: creatureID,
                                                                                           appliedID: appliedID),
                                             authorID: me.id, date: nextDate(campaign),
                                             note: "\(creature.name) is no longer \(applied.condition.name.lowercased())")], code: code)
    }

    /// Saves a condition the DM made (new or changed) to the campaign, so it can be given to creatures.
    @discardableResult
    public func saveCustomCondition(_ condition: BattleCondition, inCampaign code: String) async throws -> BattleCondition {
        let campaign = try requireDungeonMaster(code)
        var cleaned = condition
        cleaned.name = try Self.cleanBattleName(condition.name)
        cleaned.details = condition.details.trimmingCharacters(in: .whitespacesAndNewlines)
        guard cleaned.isCustom else { throw BattleError.conditionNameTaken }
        let taken = campaign.conditionChoices.contains {
            $0.id != cleaned.id && $0.name.caseInsensitiveCompare(cleaned.name) == .orderedSame
        }
        guard !taken else { throw BattleError.conditionNameTaken }
        if let rounds = cleaned.defaultRounds, !BattleCondition.roundsRange.contains(rounds) { throw BattleError.invalidRounds }
        guard BattleCondition.armorClassRange.contains(cleaned.effects.armorClassChange) else {
            throw BattleError.invalidArmorClassChange
        }
        _ = try await record([CombatEvent(playerID: "", kind: .customConditionSaved(cleaned), authorID: me.id,
                                          date: nextDate(campaign))], code: code)
        return cleaned
    }

    /// Deletes a condition the DM made. Creatures that already have it keep it until it runs out or is removed.
    @discardableResult
    public func deleteCustomCondition(_ conditionID: String, inCampaign code: String) async throws -> Campaign {
        let campaign = try requireDungeonMaster(code)
        guard campaign.customConditions.contains(where: { $0.id == conditionID }) else { throw BattleError.conditionNotFound }
        return try await record([CombatEvent(playerID: "", kind: .customConditionDeleted(conditionID: conditionID),
                                             authorID: me.id, date: nextDate(campaign))], code: code)
    }

    // MARK: Helpers

    /// Initiative totals the app accepts.
    public static let initiativeRange = -10...50

    func requireDungeonMaster(_ code: String) throws -> Campaign {
        let campaign = try requireCampaign(code)
        guard campaign.role(of: me.id) == .dungeonMaster else { throw BattleError.onlyDungeonMaster }
        return campaign
    }

    static func cleanBattleName(_ raw: String) throws -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw BattleError.emptyName }
        return trimmed
    }
}
