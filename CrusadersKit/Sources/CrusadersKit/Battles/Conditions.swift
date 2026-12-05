import Foundation

// Status effects on creatures in a fight: the 5e conditions plus the DM's own (e.g. "Webbed"), saved to the
// campaign. A condition can last a number of rounds and then drops off by itself. Some change the creature's
// attack rolls (advantage or disadvantage), its AC or its speed. Everything is stored as combat events.

extension RollMode: Codable {}

/// What a condition does to the creature that has it.
public struct ConditionEffects: Codable, Hashable, Sendable {
    /// Advantage or disadvantage on the creature's own attack rolls. Normal for neither.
    public var attackMode: RollMode
    /// Added to its AC, e.g. -2.
    public var armorClassChange: Int
    public var speedZero: Bool
    /// It can't take actions (incapacitated, stunned…). The buttons still work, with a warning.
    public var cantAct: Bool

    public init(attackMode: RollMode = .normal, armorClassChange: Int = 0, speedZero: Bool = false, cantAct: Bool = false) {
        self.attackMode = attackMode
        self.armorClassChange = armorClassChange
        self.speedZero = speedZero
        self.cantAct = cantAct
    }

    private enum CodingKeys: String, CodingKey { case attackMode, armorClassChange, speedZero, cantAct }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        attackMode = (try? c.decodeIfPresent(RollMode.self, forKey: .attackMode)) ?? .normal
        armorClassChange = try c.decodeIfPresent(Int.self, forKey: .armorClassChange) ?? 0
        speedZero = try c.decodeIfPresent(Bool.self, forKey: .speedZero) ?? false
        cantAct = try c.decodeIfPresent(Bool.self, forKey: .cantAct) ?? false
    }

    /// e.g. ["Disadvantage on its attacks", "AC −2", "Speed 0", "Can't take actions"]
    public var summary: [String] {
        var lines: [String] = []
        switch attackMode {
        case .advantage: lines.append("Advantage on its attacks")
        case .disadvantage: lines.append("Disadvantage on its attacks")
        case .normal: break
        }
        if armorClassChange != 0 {
            lines.append(armorClassChange > 0 ? "AC +\(armorClassChange)" : "AC −\(-armorClassChange)")
        }
        if speedZero { lines.append("Speed 0") }
        if cantAct { lines.append("Can't take actions") }
        return lines
    }
}

/// A status effect the DM can give a creature: one of the 5e conditions, or one the DM made.
public struct BattleCondition: Identifiable, Codable, Hashable, Sendable {
    /// Ids of conditions the DM makes start with this.
    public static let customPrefix = "custom-"

    /// "poisoned", or "custom-…".
    public let id: String
    public var name: String
    /// What it means at the table.
    public var details: String
    public var effects: ConditionEffects
    /// How many rounds it lasts unless the DM picks otherwise. Nil lasts until removed.
    public var defaultRounds: Int?

    public init(id: String, name: String, details: String = "", effects: ConditionEffects = ConditionEffects(),
                defaultRounds: Int? = nil) {
        self.id = id
        self.name = name
        self.details = details
        self.effects = effects
        self.defaultRounds = defaultRounds
    }

    /// A blank condition for the DM to fill in, with a new unique id.
    public static func newCustom(id: String = BattleCondition.customPrefix + UUID().uuidString.lowercased()) -> BattleCondition {
        BattleCondition(id: id, name: "")
    }

    public var isCustom: Bool { id.hasPrefix(Self.customPrefix) }

    /// The 5e conditions (SRD 5.1), in alphabetical order.
    public static let standard: [BattleCondition] = [
        BattleCondition(id: "blinded", name: "Blinded",
                        details: "Can't see. Attacks against it have advantage, and its attacks have disadvantage.",
                        effects: ConditionEffects(attackMode: .disadvantage)),
        BattleCondition(id: "charmed", name: "Charmed",
                        details: "Can't attack the charmer. The charmer has advantage on social checks against it."),
        BattleCondition(id: "deafened", name: "Deafened", details: "Can't hear and fails checks that need hearing."),
        BattleCondition(id: "exhaustion", name: "Exhaustion",
                        details: "Disadvantage on ability checks; worse at higher levels (3+ gives disadvantage on attacks)."),
        BattleCondition(id: "frightened", name: "Frightened",
                        details: "Disadvantage on checks and attacks while the source is in sight. Can't move closer to it.",
                        effects: ConditionEffects(attackMode: .disadvantage)),
        BattleCondition(id: "grappled", name: "Grappled", details: "Its speed is 0.",
                        effects: ConditionEffects(speedZero: true)),
        BattleCondition(id: "incapacitated", name: "Incapacitated", details: "Can't take actions or reactions.",
                        effects: ConditionEffects(cantAct: true)),
        BattleCondition(id: "invisible", name: "Invisible",
                        details: "Can't be seen. Attacks against it have disadvantage, and its attacks have advantage.",
                        effects: ConditionEffects(attackMode: .advantage)),
        BattleCondition(id: "paralyzed", name: "Paralyzed",
                        details: "Incapacitated and can't move or speak. Fails Str and Dex saves. Attacks against it have advantage; hits from within 5 ft. are critical.",
                        effects: ConditionEffects(speedZero: true, cantAct: true)),
        BattleCondition(id: "petrified", name: "Petrified",
                        details: "Turned to stone: incapacitated, can't move or speak, resistant to all damage.",
                        effects: ConditionEffects(speedZero: true, cantAct: true)),
        BattleCondition(id: "poisoned", name: "Poisoned", details: "Disadvantage on attack rolls and ability checks.",
                        effects: ConditionEffects(attackMode: .disadvantage)),
        BattleCondition(id: "prone", name: "Prone",
                        details: "Its attacks have disadvantage. Melee attacks against it have advantage, ranged ones disadvantage.",
                        effects: ConditionEffects(attackMode: .disadvantage)),
        BattleCondition(id: "restrained", name: "Restrained",
                        details: "Speed 0. Its attacks and Dex saves have disadvantage; attacks against it have advantage.",
                        effects: ConditionEffects(attackMode: .disadvantage, speedZero: true)),
        BattleCondition(id: "stunned", name: "Stunned",
                        details: "Incapacitated, can't move, fails Str and Dex saves. Attacks against it have advantage.",
                        effects: ConditionEffects(speedZero: true, cantAct: true)),
        BattleCondition(id: "unconscious", name: "Unconscious",
                        details: "Incapacitated, drops what it holds and falls prone. Attacks against it have advantage; hits from within 5 ft. are critical.",
                        effects: ConditionEffects(speedZero: true, cantAct: true))
    ]

    /// Rounds the app accepts for a condition's length (600 rounds is an hour).
    public static let roundsRange = 1...600
    /// AC changes the app accepts.
    public static let armorClassRange = -10...10
}

/// A condition on one creature in a fight: which one, when it started and how long it lasts.
public struct AppliedCondition: Identifiable, Codable, Hashable, Sendable {
    public let id: UUID
    /// A copy, so it still works if the DM later changes or deletes their own condition.
    public var condition: BattleCondition
    /// The fight's round when it was given.
    public var startRound: Int
    /// Nil lasts until the DM removes it.
    public var rounds: Int?

    public init(id: UUID = UUID(), condition: BattleCondition, startRound: Int, rounds: Int?) {
        self.id = id
        self.condition = condition
        self.startRound = startRound
        self.rounds = rounds
    }

    /// Rounds left in the fight's `round`, counting this one. Nil when it lasts until removed.
    public func roundsLeft(atRound round: Int) -> Int? {
        rounds.map { startRound + $0 - round }
    }

    public func isActive(atRound round: Int) -> Bool {
        (roundsLeft(atRound: round) ?? 1) > 0
    }

    /// "Poisoned · 2 rounds left", "Prone".
    public func label(atRound round: Int) -> String {
        guard let left = roundsLeft(atRound: round) else { return condition.name }
        return "\(condition.name) · \(left == 1 ? "1 round" : "\(left) rounds") left"
    }
}

extension Combatant {
    /// Advantage or disadvantage its conditions give its attacks. One of each cancels out, as in 5e.
    public var attackMode: RollMode {
        let modes = Set(conditions.map(\.condition.effects.attackMode))
        let advantage = modes.contains(.advantage)
        let disadvantage = modes.contains(.disadvantage)
        if advantage == disadvantage { return .normal }
        return advantage ? .advantage : .disadvantage
    }

    /// Why its attacks have advantage or disadvantage, e.g. "Poisoned, Prone". Nil when they don't.
    public var attackModeReason: String? {
        let mode = attackMode
        guard mode != .normal else { return nil }
        return conditions.filter { $0.condition.effects.attackMode == mode }.map(\.condition.name).joined(separator: ", ")
    }

    /// Its AC with its conditions. Nil for players.
    public var armorClass: Int? {
        creature.map { $0.armorClass + conditions.reduce(0) { $0 + $1.condition.effects.armorClassChange } }
    }

    public var speedIsZero: Bool { conditions.contains { $0.condition.effects.speedZero } }

    /// The 5e conditions that make a creature fail Strength and Dexterity saves without rolling.
    static let failsStrengthAndDexteritySaves: Set<String> = ["paralyzed", "petrified", "stunned", "unconscious"]
    /// The 5e conditions that give disadvantage on Dexterity saves.
    static let hindersDexteritySaves: Set<String> = ["restrained"]

    /// Its conditions that make it fail this saving throw automatically, e.g. ["Stunned"] for a Dexterity save.
    public func conditionsFailingSave(_ ability: Ability) -> [String] {
        guard ability == .str || ability == .dex else { return [] }
        return conditions.filter { Self.failsStrengthAndDexteritySaves.contains($0.condition.id) }.map(\.condition.name)
    }

    /// Its conditions that give this saving throw disadvantage, e.g. ["Restrained"] for a Dexterity save.
    public func conditionsHinderingSave(_ ability: Ability) -> [String] {
        guard ability == .dex else { return [] }
        return conditions.filter { Self.hindersDexteritySaves.contains($0.condition.id) }.map(\.condition.name)
    }

    /// How its conditions suggest rolling this save: disadvantage while restrained (Dexterity), otherwise normally.
    public func suggestedSaveMode(_ ability: Ability) -> RollMode {
        conditionsHinderingSave(ability).isEmpty ? .normal : .disadvantage
    }

    /// What its conditions do to this save, for the roll dialog, e.g. "Stunned: it fails Dexterity saves
    /// automatically." Nil when they do nothing to it.
    public func savingThrowNote(_ ability: Ability) -> String? {
        let failing = conditionsFailingSave(ability)
        if !failing.isEmpty {
            return "\(failing.joined(separator: ", ")): it fails \(ability.name) saves automatically."
        }
        let hindering = conditionsHinderingSave(ability)
        if !hindering.isEmpty {
            return "\(hindering.joined(separator: ", ")): disadvantage on \(ability.name) saves is suggested."
        }
        return nil
    }

    /// The conditions stopping it acting, e.g. "Stunned". Nil when it can act.
    public var cantActReason: String? {
        let names = conditions.filter(\.condition.effects.cantAct).map(\.condition.name)
        return names.isEmpty ? nil : names.joined(separator: ", ")
    }
}

extension Campaign {
    /// Conditions the DM made for this campaign, by name.
    public var customConditions: [BattleCondition] {
        var conditions: [String: BattleCondition] = [:]
        for event in combatEvents where event.authorID == dungeonMaster.id {
            switch event.kind {
            case .customConditionSaved(let condition): conditions[condition.id] = condition
            case .customConditionDeleted(let id): conditions[id] = nil
            default: break
            }
        }
        return conditions.values.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    /// Everything the DM can pick from: the 5e conditions, then their own.
    public var conditionChoices: [BattleCondition] {
        BattleCondition.standard + customConditions
    }
}
