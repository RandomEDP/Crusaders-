import Foundation

// Battle folders: the DM plans each session's fights ahead of time. A folder (e.g. "Session 3") holds one
// or more encounters ("Goblin ambush", "The bridge troll"), and each encounter holds the creatures that fight
// in it, picked from Library > Creatures. Starting an encounter rolls every creature's initiative and opens
// the fight (see Fight.swift).

/// One creature in an encounter, e.g. "Goblin 2". It keeps a copy of the numbers combat needs, so the fight
/// still works if the Library creature is later edited or removed; the full stat block is looked up by `creatureID`.
public struct BattleCreature: Identifiable, Codable, Hashable, Sendable {
    public let id: UUID
    /// The Library creature, e.g. "goblin" or "custom-…".
    public var creatureID: String
    /// The Library creature's name, e.g. "Goblin".
    public var creatureName: String
    /// What it's called in this fight, e.g. "Goblin 2".
    public var name: String
    public var armorClass: Int
    public var maxHitPoints: Int
    /// Added to its initiative roll: its initiative modifier (Dexterity unless the creature form sets one).
    /// Refreshed from the Library when the fight starts.
    public var initiativeBonus: Int

    public init(id: UUID = UUID(), creatureID: String, creatureName: String, name: String,
                armorClass: Int, maxHitPoints: Int, initiativeBonus: Int) {
        self.id = id
        self.creatureID = creatureID
        self.creatureName = creatureName
        self.name = name
        self.armorClass = armorClass
        self.maxHitPoints = max(1, maxHitPoints)
        self.initiativeBonus = initiativeBonus
    }

    public init(_ creature: Creature, name: String? = nil, id: UUID = UUID()) {
        self.init(id: id, creatureID: creature.id, creatureName: creature.name, name: name ?? creature.name,
                  armorClass: creature.armorClass, maxHitPoints: creature.hitPoints,
                  initiativeBonus: creature.initiativeBonus)
    }
}

/// One fight the DM has planned, e.g. "Goblin ambush" with 4 goblins and a wolf.
public struct Encounter: Identifiable, Codable, Hashable, Sendable {
    public let id: UUID
    public var name: String
    public var creatures: [BattleCreature]
    /// Anything the DM wants to remember, e.g. "They attack from the trees".
    public var notes: String

    public init(id: UUID = UUID(), name: String, creatures: [BattleCreature] = [], notes: String = "") {
        self.id = id
        self.name = name
        self.creatures = creatures
        self.notes = notes
    }

    /// Adds `count` of a creature. Creatures of the same kind are numbered so the DM can tell them apart:
    /// one goblin is "Goblin"; add another and they become "Goblin 1" and "Goblin 2".
    public mutating func add(_ creature: Creature, count: Int = 1) {
        guard count > 0 else { return }
        let existing = creatures.indices.filter { creatures[$0].creatureID == creature.id }
        if existing.isEmpty && count == 1 {
            creatures.append(BattleCreature(creature))
            return
        }
        if existing.count == 1, creatures[existing[0]].name == creature.name {
            creatures[existing[0]].name = "\(creature.name) 1"
        }
        let highest = existing.compactMap { Self.number(in: creatures[$0].name, base: creature.name) }.max()
        var next = (highest ?? existing.count) + 1
        for _ in 0..<count {
            creatures.append(BattleCreature(creature, name: "\(creature.name) \(next)"))
            next += 1
        }
    }

    public mutating func remove(_ creatureID: UUID) {
        creatures.removeAll { $0.id == creatureID }
    }

    /// The number at the end of an auto-made name, e.g. 2 for "Goblin 2".
    static func number(in name: String, base: String) -> Int? {
        guard name.hasPrefix(base + " ") else { return nil }
        return Int(name.dropFirst(base.count + 1))
    }

    /// e.g. "4 × Goblin, Wolf", or "No creatures yet".
    public var summary: String {
        var order: [String] = []
        var counts: [String: (name: String, count: Int)] = [:]
        for creature in creatures {
            if counts[creature.creatureID] == nil {
                order.append(creature.creatureID)
                counts[creature.creatureID] = (creature.creatureName, 0)
            }
            counts[creature.creatureID]?.count += 1
        }
        guard !order.isEmpty else { return "No creatures yet" }
        return order.compactMap { id in
            counts[id].map { $0.count == 1 ? $0.name : "\($0.count) × \($0.name)" }
        }.joined(separator: ", ")
    }
}

/// A session's fights, e.g. "Session 3: The Sunken Citadel" with an ambush on the road and a boss at the end.
public struct BattleFolder: Identifiable, Codable, Hashable, Sendable {
    public let id: UUID
    public var name: String
    public var encounters: [Encounter]
    public var createdAt: Date

    public init(id: UUID = UUID(), name: String, encounters: [Encounter] = [], createdAt: Date = Date()) {
        self.id = id
        self.name = name
        self.encounters = encounters
        self.createdAt = createdAt
    }

    public func encounter(id: UUID) -> Encounter? {
        encounters.first { $0.id == id }
    }

    /// e.g. "2 fights", "No fights yet".
    public var summary: String {
        switch encounters.count {
        case 0: return "No fights yet"
        case 1: return "1 fight"
        default: return "\(encounters.count) fights"
        }
    }
}

public enum BattleError: Error, Equatable, Sendable {
    case emptyName
    /// Only the DM plans and runs battles.
    case onlyDungeonMaster
    case folderNotFound
    case encounterNotFound
    /// An encounter needs at least one creature to start.
    case noCreatures
    /// There's no fight going on.
    case noFight
    /// That player or creature isn't in the fight.
    case notInFight
    /// Initiative totals are whole numbers between -10 and 50.
    case invalidInitiative
    case invalidAmount
    /// A condition's length is 1 to 600 rounds.
    case invalidRounds
    /// A condition needs a name that isn't already a 5e condition's.
    case conditionNameTaken
    case conditionNotFound
    /// An AC change from a condition is between -10 and +10.
    case invalidArmorClassChange
}

extension BattleError: LocalizedError {
    public var errorDescription: String? {
        switch self {
        case .emptyName: return "Give it a name."
        case .onlyDungeonMaster: return "Only the Dungeon Master can do that."
        case .folderNotFound: return "That battle folder no longer exists."
        case .encounterNotFound: return "That fight no longer exists."
        case .noCreatures: return "Add at least one creature before starting the fight."
        case .noFight: return "There's no fight going on."
        case .notInFight: return "They aren't in this fight."
        case .invalidInitiative: return "Enter an initiative between -10 and 50."
        case .invalidAmount: return "Enter an amount of 1 or more."
        case .invalidRounds: return "A condition lasts between 1 and 600 rounds (an hour)."
        case .conditionNameTaken: return "There's already a condition with that name."
        case .conditionNotFound: return "That condition no longer exists."
        case .invalidArmorClassChange: return "The AC change must be between −10 and +10."
        }
    }
}
