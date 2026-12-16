import Foundation

/// A creature's initiative, rolled when the fight starts.
public struct CreatureInitiative: Codable, Hashable, Sendable {
    public var creatureID: UUID
    /// What the d20 showed.
    public var natural: Int
    /// The d20 plus the creature's initiative modifier (its Dexterity modifier unless the creature form sets one).
    public var total: Int

    public init(creatureID: UUID, natural: Int, total: Int) {
        self.creatureID = creatureID
        self.natural = natural
        self.total = total
    }
}

/// The DM pressed Start fight: which encounter, the creatures in it, and their initiative rolls.
public struct FightStart: Codable, Hashable, Sendable {
    public let fightID: UUID
    public var folderID: UUID
    public var encounterID: UUID
    /// The encounter's name, e.g. "Goblin ambush".
    public var name: String
    public var creatures: [BattleCreature]
    public var creatureInitiatives: [CreatureInitiative]
    /// The party when the fight started. Each of them is asked to roll initiative.
    public var playerIDs: [String]

    public init(fightID: UUID = UUID(), folderID: UUID, encounterID: UUID, name: String, creatures: [BattleCreature],
                creatureInitiatives: [CreatureInitiative], playerIDs: [String]) {
        self.fightID = fightID
        self.folderID = folderID
        self.encounterID = encounterID
        self.name = name
        self.creatures = creatures
        self.creatureInitiatives = creatureInitiatives
        self.playerIDs = playerIDs
    }

    /// Starts `encounter`, rolling a d20 plus the initiative modifier for every creature. With `library`, each
    /// creature's modifier comes from its Library stat block as it is now (it may have changed since the creature
    /// was added to the fight); otherwise from the copy kept in the encounter.
    public static func rolling(_ encounter: Encounter, folderID: UUID, playerIDs: [String],
                               fightID: UUID = UUID(), library: CreatureCatalog? = nil, roller: DiceRoller) -> FightStart {
        let creatures = encounter.creatures.map { creature -> BattleCreature in
            var updated = creature
            if let current = library?.creature(id: creature.creatureID) { updated.initiativeBonus = current.initiativeBonus }
            return updated
        }
        let rolls = creatures.map { creature -> CreatureInitiative in
            let natural = roller.roll(20, purpose: "\(creature.name) initiative")
            return CreatureInitiative(creatureID: creature.id, natural: natural, total: natural + creature.initiativeBonus)
        }
        return FightStart(fightID: fightID, folderID: folderID, encounterID: encounter.id, name: encounter.name,
                          creatures: creatures, creatureInitiatives: rolls, playerIDs: playerIDs)
    }
}

/// Someone in a fight: one of the encounter's creatures, or a player's character.
public struct Combatant: Identifiable, Hashable, Sendable {
    /// The creature's id as text, or the player's id.
    public let id: String
    /// "Goblin 2", or the character's name.
    public var name: String
    /// Set for creatures.
    public var creature: BattleCreature?
    /// Set for players.
    public var player: CampaignMember?
    /// Nil until the player has rolled.
    public var initiative: Int?
    /// Breaks ties: the higher initiative modifier goes first.
    public var initiativeBonus: Int
    /// What the d20 showed, when known.
    public var initiativeNatural: Int?
    /// A creature's hit points now. Nil for players (their hit points are on the Combat tab).
    public var hitPoints: Int?
    /// A creature's conditions that haven't run out.
    public var conditions: [AppliedCondition]
    /// Damage it takes at the start of each of its turns, e.g. bleeding (players, creatures and mounts).
    public var ongoingDamage: [OngoingDamage]
    /// Set for a party mount in the fight. Its `creature` is set too (see `Mount.battleCreature`), so the DM
    /// gets the same drop-down as for the encounter's creatures.
    public var mount: Mount?
    /// For a mount: the player riding it. For a player: the mount they're riding.
    public var riderID: String?
    public var mountName: String?
    /// A controlled mount acts on its rider's turn instead of taking its own.
    public var followsRider: Bool
    /// For an ally: the player the DM handed it to. Nil while the DM runs it.
    public var controllerID: String?

    public init(id: String, name: String, creature: BattleCreature? = nil, player: CampaignMember? = nil,
                initiative: Int?, initiativeBonus: Int = 0, initiativeNatural: Int? = nil, hitPoints: Int? = nil,
                conditions: [AppliedCondition] = [], mount: Mount? = nil, riderID: String? = nil,
                mountName: String? = nil, followsRider: Bool = false, ongoingDamage: [OngoingDamage] = [],
                controllerID: String? = nil) {
        self.id = id
        self.name = name
        self.creature = creature
        self.player = player
        self.initiative = initiative
        self.initiativeBonus = initiativeBonus
        self.initiativeNatural = initiativeNatural
        self.hitPoints = hitPoints
        self.conditions = conditions
        self.ongoingDamage = ongoingDamage
        self.mount = mount
        self.riderID = riderID
        self.mountName = mountName
        self.followsRider = followsRider
        self.controllerID = controllerID
    }

    /// "17 (d20 14 + 3)", or just "17" when the d20 isn't known.
    public var initiativeText: String? {
        guard let initiative else { return nil }
        guard let natural = initiativeNatural else { return "\(initiative)" }
        let bonus = initiative - natural
        let sign = bonus < 0 ? "−" : "+"
        return "\(initiative) (d20 \(natural) \(sign) \(abs(bonus)))"
    }

    public var isCreature: Bool { creature != nil }

    public var isMount: Bool { mount != nil }

    /// An NPC (or other creature) fighting on the players' side.
    public var isAlly: Bool { creature?.isAlly == true }

    /// Whether `memberID` runs this ally: the player it was handed to. The DM always can.
    public func isControlled(by memberID: String) -> Bool {
        isAlly && controllerID == memberID
    }

    /// Gets turns of its own: everyone with initiative who isn't defeated and isn't a controlled mount.
    public var takesTurns: Bool { initiative != nil && !isDefeated && !followsRider }

    /// A creature at 0 hit points is out of the fight and loses its turns.
    public var isDefeated: Bool { (hitPoints ?? 1) <= 0 }

    /// e.g. "7 / 7 HP"
    public var hitPointsText: String? {
        guard let hitPoints, let creature else { return nil }
        return "\(hitPoints) / \(creature.maxHitPoints) HP"
    }
}

/// The fight going on now, worked out from the campaign's combat log.
public struct Fight: Identifiable, Hashable, Sendable {
    public let start: FightStart
    /// Everyone in it: those with initiative from highest to lowest (ties: higher Dexterity modifier, then
    /// players before creatures, then name), then the players who haven't rolled yet.
    public let combatants: [Combatant]
    /// Starts at 1.
    public let round: Int
    /// Whose turn the DM last moved it to. Nil until the first Next turn.
    let pointer: String?

    public var id: UUID { start.fightID }
    public var name: String { start.name }

    public init(start: FightStart, combatants: [Combatant], round: Int = 1, pointer: String? = nil) {
        self.start = start
        self.combatants = Self.placingMountsWithRiders(Self.sorted(combatants))
        self.round = max(1, round)
        self.pointer = pointer
    }

    static func sorted(_ combatants: [Combatant]) -> [Combatant] {
        combatants.sorted { a, b in
            switch (a.initiative, b.initiative) {
            case let (x?, y?) where x != y: return x > y
            case (nil, _?): return false
            case (_?, nil): return true
            default:
                if a.initiativeBonus != b.initiativeBonus { return a.initiativeBonus > b.initiativeBonus }
                if a.isCreature != b.isCreature { return !a.isCreature }
                return a.name.localizedStandardCompare(b.name) == .orderedAscending
            }
        }
    }

    /// Controlled mounts go straight after their riders, since they act on the riders' turns.
    static func placingMountsWithRiders(_ sorted: [Combatant]) -> [Combatant] {
        let following = sorted.filter { $0.followsRider }
        guard !following.isEmpty else { return sorted }
        var result: [Combatant] = []
        for combatant in sorted where !combatant.followsRider {
            result.append(combatant)
            result += following.filter { $0.riderID == combatant.id }
        }
        // A controlled mount whose rider isn't listed still shows up.
        result += following.filter { mount in !result.contains { $0.id == mount.id } }
        return result
    }

    public func combatant(id: String) -> Combatant? {
        combatants.first { $0.id == id }
    }

    /// Everyone with initiative, in order, including defeated creatures.
    public var ranked: [Combatant] { combatants.filter { $0.initiative != nil } }

    /// Players (and independent mounts) who haven't rolled initiative yet.
    public var waiting: [Combatant] { combatants.filter { $0.initiative == nil && !$0.followsRider } }

    /// Who takes turns: everyone with initiative who isn't defeated. Controlled mounts go on their riders' turns.
    public var turnOrder: [Combatant] { ranked.filter(\.takesTurns) }

    /// Whose turn it is. If that creature was just defeated, the turn is the next one still standing.
    public var current: Combatant? {
        let ranked = ranked
        guard let pointer, let index = ranked.firstIndex(where: { $0.id == pointer }) else { return turnOrder.first }
        for step in 0..<ranked.count {
            let candidate = ranked[(index + step) % ranked.count]
            if candidate.takesTurns { return candidate }
        }
        return nil
    }

    /// The current turn and the ones after it, wrapping round to the top, never listing anyone twice.
    public func upcoming(_ count: Int) -> [Combatant] {
        let order = turnOrder
        guard let current, let index = order.firstIndex(where: { $0.id == current.id }) else { return [] }
        return (0..<min(max(0, count), order.count)).map { order[(index + $0) % order.count] }
    }

    /// The little list in the corner: everyone in initiative order when it's short; when it's longer than
    /// `rows`, the current turn followed by the next `rows - 1`.
    public func cornerList(rows: Int = 5) -> [Combatant] {
        let order = turnOrder
        return order.count <= rows ? order : upcoming(rows)
    }

    /// Who goes after the current turn, and in which round (it goes up when the order wraps to the top).
    public var nextTurn: (combatant: Combatant, round: Int)? {
        let order = turnOrder
        guard let current, let index = order.firstIndex(where: { $0.id == current.id }) else { return nil }
        if index + 1 < order.count { return (order[index + 1], round) }
        return (order[0], round + 1)
    }

    /// Who went before the current turn, to undo a Next turn. Nil on the very first turn.
    public var previousTurn: (combatant: Combatant, round: Int)? {
        let order = turnOrder
        guard let current, let index = order.firstIndex(where: { $0.id == current.id }) else { return nil }
        if index > 0 { return (order[index - 1], round) }
        guard round > 1, let last = order.last else { return nil }
        return (last, round - 1)
    }

    /// The fight is won when every enemy creature is down (the party's mounts and allies don't count).
    public var allCreaturesDefeated: Bool {
        let creatures = combatants.filter { $0.isCreature && !$0.isMount && !$0.isAlly }
        return !creatures.isEmpty && creatures.allSatisfy(\.isDefeated)
    }

    /// The allies fighting on the players' side.
    public var allies: [Combatant] { combatants.filter(\.isAlly) }

    /// The allies `memberID` was handed to run.
    public func allies(controlledBy memberID: String) -> [Combatant] {
        allies.filter { $0.isControlled(by: memberID) }
    }

    /// Experience for the enemy creatures in this fight, from the Library's challenge ratings. Allies give none.
    public func experience(catalog: CreatureCatalog) -> Int {
        start.creatures.filter { !$0.isAlly }.reduce(0) { $0 + (catalog.creature(id: $1.creatureID)?.experience ?? 0) }
    }
}

// MARK: - Working battles out from the combat log

extension Campaign {
    /// Whether an event belongs to battles (folders and fights) rather than a character's hit points.
    static func isBattle(_ kind: CombatEvent.Kind) -> Bool {
        switch kind {
        case .battleFolderSaved, .battleFolderDeleted, .fightStarted, .initiativeRolled,
             .turnPassed, .creatureHitPoints, .fightEnded,
             .creatureConditionAdded, .creatureConditionRemoved, .customConditionSaved, .customConditionDeleted,
             .mountInitiativeRolled, .ongoingDamageSaved, .ongoingDamageEnded, .allyControlGiven,
             .creatureFeatureUsed, .creaturesRested, .creatureModified:
            return true
        default:
            return false
        }
    }

    /// The DM's battle folders, oldest first. Each save is a new version; the latest one counts.
    public var battleFolders: [BattleFolder] {
        var folders: [UUID: BattleFolder] = [:]
        for event in combatEvents where event.authorID == dungeonMaster.id {
            switch event.kind {
            case .battleFolderSaved(let folder): folders[folder.id] = folder
            case .battleFolderDeleted(let id): folders[id] = nil
            default: break
            }
        }
        return folders.values.sorted { ($0.createdAt, $0.id.uuidString) < ($1.createdAt, $1.id.uuidString) }
    }

    public func battleFolder(id: UUID) -> BattleFolder? {
        battleFolders.first { $0.id == id }
    }

    /// The fight going on now, if any: the latest one started and not ended.
    public var activeFight: Fight? {
        var start: FightStart?
        var playerRolls: [String: Int] = [:]
        var playerNaturals: [String: Int] = [:]
        var hitPoints: [UUID: Int] = [:]
        var conditions: [UUID: [AppliedCondition]] = [:]
        var pointer: String?
        var round = 1
        var mountRolls: [UUID: (total: Int, natural: Int?)] = [:]
        var controllers: [UUID: String] = [:]
        var ongoing: [String: [OngoingDamage]] = [:]
        /// Healing stops bleeding that ends on healing.
        func healed(_ id: String) { ongoing[id]?.removeAll(where: \.endsOnHealing) }
        let mountStates = mounts
        for event in combatEvents {
            guard allows(event) || allowsAllyController(event, controllers: controllers) else { continue }
            switch event.kind {
            case .fightStarted(let started):
                start = started
                playerRolls = [:]
                playerNaturals = [:]
                conditions = [:]
                mountRolls = [:]
                controllers = [:]
                ongoing = [:]
                pointer = nil
                round = 1
                hitPoints = Dictionary(started.creatures.map { ($0.id, $0.maxHitPoints) }, uniquingKeysWith: { a, _ in a })
            case .fightEnded(let id) where id == start?.fightID:
                start = nil
            case .initiativeRolled(let id, let total, let natural) where id == start?.fightID:
                playerRolls[event.playerID] = total
                playerNaturals[event.playerID] = natural
            case .turnPassed(let id, let combatantID, let newRound) where id == start?.fightID:
                pointer = combatantID
                round = newRound
            case .creatureHitPoints(let id, let creatureID, let change) where id == start?.fightID:
                guard let max = start?.creatures.first(where: { $0.id == creatureID })?.maxHitPoints,
                      let now = hitPoints[creatureID] else { break }
                hitPoints[creatureID] = Swift.min(max, Swift.max(0, now + change))
                if change > 0 { healed(creatureID.uuidString) }
            case .mountHitPoints(let mountID, let change) where change > 0 && start != nil:
                healed(mountID.uuidString)
            case .healing(let amount) where amount > 0 && start != nil:
                healed(event.playerID)
            case .longRest where start != nil:
                ongoing[event.playerID] = nil
            case .ongoingDamageSaved(let id, let targetID, let damage) where id == start?.fightID:
                // A new version replaces the old one; bleeding again from the same attack starts it over.
                ongoing[targetID, default: []].removeAll { $0.id == damage.id || $0.name == damage.name }
                ongoing[targetID, default: []].append(damage)
            case .ongoingDamageEnded(let id, let targetID, let damageID) where id == start?.fightID:
                ongoing[targetID]?.removeAll { $0.id == damageID }
            case .mountInitiativeRolled(let id, let mountID, let total, let natural) where id == start?.fightID:
                mountRolls[mountID] = (total, natural)
            case .allyControlGiven(let id, let creatureID) where id == start?.fightID:
                guard start?.creatures.contains(where: { $0.id == creatureID && $0.isAlly }) == true else { break }
                controllers[creatureID] = event.playerID.isEmpty ? nil : event.playerID
            case .creatureConditionAdded(let id, let creatureID, let applied) where id == start?.fightID:
                guard start?.creatures.contains(where: { $0.id == creatureID }) == true
                        || mountStates.contains(where: { $0.id == creatureID }) else { break }
                // Giving the same condition again starts it over.
                conditions[creatureID, default: []].removeAll { $0.condition.id == applied.condition.id }
                conditions[creatureID, default: []].append(applied)
            case .creatureConditionRemoved(let id, let creatureID, let appliedID) where id == start?.fightID:
                conditions[creatureID]?.removeAll { $0.id == appliedID }
            case .creatureModified(let id, let changed) where id == start?.fightID:
                guard var started = start, let index = started.creatures.firstIndex(where: { $0.id == changed.id }) else { break }
                let old = started.creatures[index]
                var updated = changed
                updated.creatureID = old.creatureID
                updated.creatureName = old.creatureName
                updated.ally = old.ally
                updated.maxHitPoints = Swift.max(1, changed.maxHitPoints)
                started.creatures[index] = updated
                start = started
                // Extra max hit points are extra hit points now; fewer only bring it down to the new max.
                // A defeated creature stays down.
                if let now = hitPoints[changed.id], now > 0 {
                    let extra = updated.maxHitPoints - old.maxHitPoints
                    hitPoints[changed.id] = Swift.min(updated.maxHitPoints, extra > 0 ? now + extra : now)
                }
            default:
                break
            }
        }
        guard let start else { return nil }

        var combatants: [Combatant] = start.creatures.map { creature in
            let roll = start.creatureInitiatives.first { $0.creatureID == creature.id }
            return Combatant(id: creature.id.uuidString, name: creature.name, creature: creature,
                             initiative: roll?.total, initiativeBonus: creature.initiativeBonus,
                             initiativeNatural: roll?.natural,
                             hitPoints: hitPoints[creature.id] ?? creature.maxHitPoints,
                             conditions: (conditions[creature.id] ?? []).filter { $0.isActive(atRound: round) },
                             ongoingDamage: ongoing[creature.id.uuidString] ?? [],
                             // A player who left the campaign hands the ally back to the DM.
                             controllerID: controllers[creature.id].flatMap { player(id: $0) == nil ? nil : $0 })
        }
        // Everyone in the party when it started, then anyone who joined since (so they're asked to roll too).
        var playerIDs = start.playerIDs
        for id in players.map(\.id) + playerRolls.keys.sorted() where !playerIDs.contains(id) { playerIDs.append(id) }
        for id in playerIDs {
            guard let member = player(id: id) else { continue }
            // Ties go to the higher initiative modifier: for a player, the total less what the d20 showed.
            var bonus = 0
            if let total = playerRolls[id], let natural = playerNaturals[id] { bonus = total - natural }
            combatants.append(Combatant(id: id, name: member.character?.name ?? member.name, player: member,
                                        initiative: playerRolls[id], initiativeBonus: bonus,
                                        initiativeNatural: playerNaturals[id],
                                        riderID: nil, mountName: mountStates.first { $0.riderID == id }?.mount.name,
                                        ongoingDamage: ongoing[id] ?? []))
        }
        // The party's mounts: any ridden by someone in the fight, and any that rolled initiative in it.
        for state in mountStates {
            let rider = state.riderID.flatMap { id in playerIDs.contains(id) ? id : nil }
            let roll = mountRolls[state.id]
            guard rider != nil || roll != nil else { continue }
            // Spino's house rule: a mount always takes its own turn on its own initiative, ridden or not.
            let follows = false
            let riderInitiative = rider.flatMap { playerRolls[$0] }
            combatants.append(Combatant(id: state.id.uuidString, name: state.mount.name,
                                        creature: state.mount.battleCreature,
                                        initiative: follows ? riderInitiative : roll?.total,
                                        initiativeBonus: state.mount.initiativeBonus,
                                        initiativeNatural: follows ? rider.flatMap { playerNaturals[$0] } : roll?.natural,
                                        hitPoints: state.hitPoints,
                                        conditions: (conditions[state.id] ?? []).filter { $0.isActive(atRound: round) },
                                        mount: state.mount, riderID: rider, followsRider: follows,
                                        ongoingDamage: ongoing[state.id.uuidString] ?? []))
        }
        return Fight(start: start, combatants: combatants, round: round, pointer: pointer)
    }

    /// A player's character name (their own name if they have no character), or "A player who left".
    public func characterName(of playerID: String) -> String {
        guard let member = player(id: playerID) else { return "A player who left" }
        return member.character?.name ?? member.name
    }

    /// A player the DM handed an ally to may damage and heal that ally, and nothing else.
    func allowsAllyController(_ event: CombatEvent, controllers: [UUID: String]) -> Bool {
        guard case .creatureHitPoints(_, let creatureID, _) = event.kind, !event.authorID.isEmpty else { return false }
        return controllers[creatureID] == event.authorID && player(id: event.authorID) != nil
    }
}
