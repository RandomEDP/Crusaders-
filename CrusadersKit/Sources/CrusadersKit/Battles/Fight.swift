import Foundation

/// A creature's initiative, rolled when the fight starts.
public struct CreatureInitiative: Codable, Hashable, Sendable {
    public var creatureID: UUID
    /// What the d20 showed.
    public var natural: Int
    /// The d20 plus the creature's Dexterity modifier.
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

    /// Starts `encounter`, rolling a d20 plus Dexterity modifier for every creature.
    public static func rolling(_ encounter: Encounter, folderID: UUID, playerIDs: [String],
                               fightID: UUID = UUID(), roller: DiceRoller) -> FightStart {
        let rolls = encounter.creatures.map { creature -> CreatureInitiative in
            let natural = roller.roll(20, purpose: "\(creature.name) initiative")
            return CreatureInitiative(creatureID: creature.id, natural: natural, total: natural + creature.initiativeBonus)
        }
        return FightStart(fightID: fightID, folderID: folderID, encounterID: encounter.id, name: encounter.name,
                          creatures: encounter.creatures, creatureInitiatives: rolls, playerIDs: playerIDs)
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
    /// Breaks ties: the higher Dexterity modifier goes first.
    public var initiativeBonus: Int
    /// A creature's hit points now. Nil for players (their hit points are on the Combat tab).
    public var hitPoints: Int?

    public init(id: String, name: String, creature: BattleCreature? = nil, player: CampaignMember? = nil,
                initiative: Int?, initiativeBonus: Int = 0, hitPoints: Int? = nil) {
        self.id = id
        self.name = name
        self.creature = creature
        self.player = player
        self.initiative = initiative
        self.initiativeBonus = initiativeBonus
        self.hitPoints = hitPoints
    }

    public var isCreature: Bool { creature != nil }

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
        self.combatants = Self.sorted(combatants)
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

    public func combatant(id: String) -> Combatant? {
        combatants.first { $0.id == id }
    }

    /// Everyone with initiative, in order, including defeated creatures.
    public var ranked: [Combatant] { combatants.filter { $0.initiative != nil } }

    /// Players who haven't rolled initiative yet.
    public var waiting: [Combatant] { combatants.filter { $0.initiative == nil } }

    /// Who takes turns: everyone with initiative who isn't defeated.
    public var turnOrder: [Combatant] { ranked.filter { !$0.isDefeated } }

    /// Whose turn it is. If that creature was just defeated, the turn is the next one still standing.
    public var current: Combatant? {
        let ranked = ranked
        guard let pointer, let index = ranked.firstIndex(where: { $0.id == pointer }) else { return turnOrder.first }
        for step in 0..<ranked.count {
            let candidate = ranked[(index + step) % ranked.count]
            if !candidate.isDefeated { return candidate }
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

    /// The fight is won when every creature is down.
    public var allCreaturesDefeated: Bool {
        let creatures = combatants.filter(\.isCreature)
        return !creatures.isEmpty && creatures.allSatisfy(\.isDefeated)
    }

    /// Experience for the creatures in this fight, from the Library's challenge ratings.
    public func experience(catalog: CreatureCatalog) -> Int {
        start.creatures.reduce(0) { $0 + (catalog.creature(id: $1.creatureID)?.experience ?? 0) }
    }
}

// MARK: - Working battles out from the combat log

extension Campaign {
    /// Whether an event belongs to battles (folders and fights) rather than a character's hit points.
    static func isBattle(_ kind: CombatEvent.Kind) -> Bool {
        switch kind {
        case .battleFolderSaved, .battleFolderDeleted, .fightStarted, .initiativeRolled,
             .turnPassed, .creatureHitPoints, .fightEnded:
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
        var hitPoints: [UUID: Int] = [:]
        var pointer: String?
        var round = 1
        for event in combatEvents where allows(event) {
            switch event.kind {
            case .fightStarted(let started):
                start = started
                playerRolls = [:]
                pointer = nil
                round = 1
                hitPoints = Dictionary(started.creatures.map { ($0.id, $0.maxHitPoints) }, uniquingKeysWith: { a, _ in a })
            case .fightEnded(let id) where id == start?.fightID:
                start = nil
            case .initiativeRolled(let id, let total, _) where id == start?.fightID:
                playerRolls[event.playerID] = total
            case .turnPassed(let id, let combatantID, let newRound) where id == start?.fightID:
                pointer = combatantID
                round = newRound
            case .creatureHitPoints(let id, let creatureID, let change) where id == start?.fightID:
                guard let max = start?.creatures.first(where: { $0.id == creatureID })?.maxHitPoints,
                      let now = hitPoints[creatureID] else { break }
                hitPoints[creatureID] = Swift.min(max, Swift.max(0, now + change))
            default:
                break
            }
        }
        guard let start else { return nil }

        var combatants: [Combatant] = start.creatures.map { creature in
            Combatant(id: creature.id.uuidString, name: creature.name, creature: creature,
                      initiative: start.creatureInitiatives.first { $0.creatureID == creature.id }?.total,
                      initiativeBonus: creature.initiativeBonus, hitPoints: hitPoints[creature.id] ?? creature.maxHitPoints)
        }
        // Everyone in the party when it started, then anyone who joined since (so they're asked to roll too).
        var playerIDs = start.playerIDs
        for id in players.map(\.id) + playerRolls.keys.sorted() where !playerIDs.contains(id) { playerIDs.append(id) }
        for id in playerIDs {
            guard let member = player(id: id) else { continue }
            combatants.append(Combatant(id: id, name: member.character?.name ?? member.name, player: member,
                                        initiative: playerRolls[id]))
        }
        return Fight(start: start, combatants: combatants, round: round, pointer: pointer)
    }
}
