import Foundation

/// How big a creature is.
public enum CreatureSize: String, CaseIterable, Codable, Hashable, Identifiable, Sendable {
    case tiny, small, medium, large, huge, gargantuan

    public var id: String { rawValue }
    public var title: String { rawValue.capitalized }
}

/// The kind of creature. Library > Creatures shows one drop-down header per type.
public enum CreatureType: String, CaseIterable, Codable, Hashable, Identifiable, Sendable {
    case aberration, beast, celestial, construct, dragon, elemental, fey, fiend, giant, humanoid
    case monstrosity, ooze, plant, swarm, undead

    public var id: String { rawValue }

    public var title: String { rawValue.capitalized }

    /// The header title: "Beasts", "Fey", "Undead".
    public var pluralTitle: String {
        switch self {
        case .fey, .undead: return title
        case .monstrosity: return "Monstrosities"
        default: return title + "s"
        }
    }

    public var systemImage: String {
        switch self {
        case .aberration: return "eye"
        case .beast: return "pawprint"
        case .celestial: return "sun.max"
        case .construct: return "gearshape.2"
        case .dragon: return "flame"
        case .elemental: return "tornado"
        case .fey: return "leaf"
        case .fiend: return "bolt.horizontal"
        case .giant: return "figure.stand"
        case .humanoid: return "person.2"
        case .monstrosity: return "tortoise"
        case .ooze: return "drop"
        case .plant: return "tree"
        case .swarm: return "ant"
        case .undead: return "moon.stars"
        }
    }
}

/// A named trait, action, bonus action, reaction or legendary action in a stat block.
public struct CreatureFeature: Codable, Hashable, Sendable, Identifiable {
    public var id: String { name + "\n" + description }
    public var name: String
    public var description: String
    /// For an action set up as a button in the creature form: its kind and numbers. Nil for traits and for
    /// built-in actions, which are read from their text.
    public var roll: CreatureActionRoll?
    /// The most times it can be used before rests bring uses back, e.g. 3 for "Charge (3/Long Rest)". Nil for no limit.
    /// Stored under its old name, "usesPerLongRest", so creatures saved before short rests existed read as they were.
    /// Mounts, creatures and NPCs count their uses down in play (see Creatures/LimitedUses.swift).
    public var usesPerRest: Int?
    /// How many uses a short rest gives back. Nil is none.
    public var shortRestRegain: Int?
    /// How many uses a long rest gives back. Nil is all of them.
    public var longRestRegain: Int?

    public init(name: String, description: String, roll: CreatureActionRoll? = nil, usesPerRest: Int? = nil,
                shortRestRegain: Int? = nil, longRestRegain: Int? = nil) {
        self.name = name
        self.description = description
        self.roll = roll
        self.usesPerRest = usesPerRest
        self.shortRestRegain = shortRestRegain
        self.longRestRegain = longRestRegain
    }

    enum CodingKeys: String, CodingKey {
        case name, description, roll
        case usesPerRest = "usesPerLongRest"
        case shortRestRegain, longRestRegain
    }
}

/// Challenge rating: how tough a creature is. 1/8, 1/4 and 1/2 are stored as 0.125, 0.25 and 0.5.
public enum ChallengeRating {
    /// Every rating from the 5e rules, lowest first.
    public static let all: [Double] = [0, 0.125, 0.25, 0.5] + (1...30).map(Double.init)

    /// "1/4", "1/2", "5".
    public static func text(_ rating: Double) -> String {
        switch rating {
        case 0.125: return "1/8"
        case 0.25: return "1/4"
        case 0.5: return "1/2"
        default: return rating == rating.rounded() ? String(Int(rating)) : String(rating)
        }
    }

    public static func isValid(_ rating: Double) -> Bool { all.contains(rating) }

    /// Experience points for defeating a creature of this rating (SRD table).
    public static func experience(_ rating: Double) -> Int {
        switch rating {
        case 0: return 10
        case 0.125: return 25
        case 0.25: return 50
        case 0.5: return 100
        default:
            let table = [200, 450, 700, 1100, 1800, 2300, 2900, 3900, 5000, 5900,
                         7200, 8400, 10000, 11500, 13000, 15000, 18000, 20000, 22000, 25000,
                         33000, 41000, 50000, 62000, 75000, 90000, 105000, 120000, 135000, 155000]
            let index = Int(rating) - 1
            return table.indices.contains(index) ? table[index] : 0
        }
    }

    /// Proficiency bonus by rating: +2 up to CR 4, then +1 every 4 ratings.
    public static func proficiencyBonus(_ rating: Double) -> Int {
        rating < 5 ? 2 : 2 + (Int(rating) - 1) / 4
    }
}

/// A monster, animal or NPC stat block. Built-in ones come from the SRD 5.1; the creator can add more.
public struct Creature: Identifiable, Codable, Hashable, Sendable {
    /// Ids of creatures the creator adds start with this.
    public static let customPrefix = "custom-"

    public let id: String
    public var name: String
    public var size: CreatureSize
    public var type: CreatureType
    /// E.g. "goblinoid", "shapechanger".
    public var subtype: String?
    public var alignment: String
    public var armorClass: Int
    /// E.g. "natural armor" or "leather armor, shield".
    public var armorNote: String?
    public var hitPoints: Int
    /// E.g. "2d6" or "19d12 + 133".
    public var hitDice: String
    /// E.g. "30 ft., fly 60 ft.".
    public var speed: String
    public var abilities: AbilityScores
    /// Added to its initiative roll. Nil follows its Dexterity modifier (see `initiativeBonus`).
    public var initiativeModifier: Int?
    /// Old free-text saving throws, e.g. "Dex +5, Wis +3". Built-in creatures keep theirs; once the creator ticks
    /// save proficiencies in the form (`saveProficiencies`), it's rewritten from them so older app versions still
    /// show it. Read `savingThrowsText` and `savingThrowBonus(_:)` rather than this.
    public var savingThrows: String?
    /// The abilities it adds its proficiency bonus to when it makes a saving throw, ticked in the creature form.
    /// Nil for creatures that still use the free text in `savingThrows` (see CreatureSaves.swift).
    public var saveProficiencies: [Ability]?
    public var skills: String?
    public var damageVulnerabilities: String?
    public var damageResistances: String?
    public var damageImmunities: String?
    public var conditionImmunities: String?
    public var senses: String
    public var languages: String
    public var challengeRating: Double
    public var traits: [CreatureFeature]
    public var actions: [CreatureFeature]
    public var reactions: [CreatureFeature]
    public var legendaryActions: [CreatureFeature]
    /// Its bonus actions. Nil (rather than empty) when it has none, so creatures saved before bonus actions
    /// existed read as they were. Read and write `bonusActionList`.
    public var bonusActions: [CreatureFeature]?
    /// Lore or notes shown under the stat block.
    public var description: String?
    /// A small JPEG the creator picked (see `PictureLimits`). Nil shows the creature type's icon.
    public var picture: Data?
    /// The creator's own category for a creature they made, e.g. "Dinosaurs" or "NPC ally".
    /// Nil puts it under Uncategorised. Always nil for SRD creatures.
    public var category: String?
    /// Set when the creature is a mount the DM can give to the party: its max level and XP milestones.
    public var mount: MountProgression?
    /// Set (true) for an NPC: a named person the DM can bring into the story or a fight, listed in the NPCs
    /// section of Library > Custom creatures. Nil for everything else, so older payloads stay as they were.
    public var npc: Bool?

    public init(
        id: String, name: String, size: CreatureSize, type: CreatureType, subtype: String? = nil,
        alignment: String = "unaligned", armorClass: Int = 10, armorNote: String? = nil,
        hitPoints: Int = 1, hitDice: String = "1d8", speed: String = "30 ft.",
        abilities: AbilityScores = AbilityScores(), initiativeModifier: Int? = nil, savingThrows: String? = nil, skills: String? = nil,
        damageVulnerabilities: String? = nil, damageResistances: String? = nil, damageImmunities: String? = nil,
        conditionImmunities: String? = nil, senses: String = "passive Perception 10", languages: String = "—",
        challengeRating: Double = 0, traits: [CreatureFeature] = [], actions: [CreatureFeature] = [],
        reactions: [CreatureFeature] = [], legendaryActions: [CreatureFeature] = [], description: String? = nil,
        picture: Data? = nil, category: String? = nil, bonusActions: [CreatureFeature] = []
    ) {
        self.id = id
        self.name = name
        self.size = size
        self.type = type
        self.subtype = subtype
        self.alignment = alignment
        self.armorClass = armorClass
        self.armorNote = armorNote
        self.hitPoints = hitPoints
        self.hitDice = hitDice
        self.speed = speed
        self.abilities = abilities
        self.initiativeModifier = initiativeModifier
        self.savingThrows = savingThrows
        self.skills = skills
        self.damageVulnerabilities = damageVulnerabilities
        self.damageResistances = damageResistances
        self.damageImmunities = damageImmunities
        self.conditionImmunities = conditionImmunities
        self.senses = senses
        self.languages = languages
        self.challengeRating = challengeRating
        self.traits = traits
        self.actions = actions
        self.reactions = reactions
        self.legendaryActions = legendaryActions
        self.description = description
        self.picture = picture
        self.category = category
        self.bonusActions = bonusActions.isEmpty ? nil : bonusActions
    }

    /// A blank creature for the creator to fill in, with a new unique id. Its hit points are a flat number.
    public static func newCustom(id: String = Creature.customPrefix + UUID().uuidString.lowercased(),
                                 category: String? = nil) -> Creature {
        var creature = Creature(id: id, name: "", size: .medium, type: .humanoid, alignment: "neutral", hitPoints: 10, hitDice: "",
                 actions: [CreatureFeature(name: "Club", description: "").withRoll(
                CreatureActionRoll(kind: .attack, attackBonus: 2, attackAbility: .str, damage: "1d4", damageType: "bludgeoning"))])
        creature.category = category
        return creature
    }

    /// A blank NPC for the creator to fill in: a Medium humanoid with a weapon, listed under NPCs.
    public static func newNPC(id: String = Creature.customPrefix + UUID().uuidString.lowercased(),
                              category: String? = nil) -> Creature {
        var creature = Creature(id: id, name: "", size: .medium, type: .humanoid, alignment: "neutral", armorClass: 12,
                                hitPoints: 11, hitDice: "", languages: "Common",
                                actions: [CreatureFeature(name: "Shortsword", description: "").withRoll(
                                    CreatureActionRoll(kind: .attack, attackBonus: 3, attackAbility: .dex, damage: "1d6 + 1",
                                                       damageType: "piercing"))])
        creature.category = category
        creature.npc = true
        return creature
    }

    /// Its bonus actions, empty when it has none.
    public var bonusActionList: [CreatureFeature] {
        get { bonusActions ?? [] }
        set { bonusActions = newValue.isEmpty ? nil : newValue }
    }

    /// Whether it's an NPC (see `npc`). A mount is never also an NPC.
    public var isNPC: Bool {
        get { npc == true && mount == nil }
        set { npc = newValue ? true : nil }
    }

    /// Whether the creator added this creature (rather than it coming from the SRD).
    public var isCustom: Bool { id.hasPrefix(Self.customPrefix) }

    /// "Medium humanoid (goblinoid), neutral evil".
    public var typeLine: String {
        var line = "\(size.title) "
        if type == .swarm {
            line += "swarm of \(subtype ?? "Tiny creatures")"
        } else {
            line += type.rawValue
            if let subtype, !subtype.isEmpty { line += " (\(subtype))" }
        }
        return line + ", " + alignment
    }

    /// "Small humanoid · CR 1/4", for list rows.
    public var summary: String {
        "\(size.title) \(type == .swarm ? "swarm" : type.rawValue) · CR \(challengeRatingText)"
    }

    public var challengeRatingText: String { ChallengeRating.text(challengeRating) }
    public var experience: Int { ChallengeRating.experience(challengeRating) }
    public var proficiencyBonus: Int { ChallengeRating.proficiencyBonus(challengeRating) }

    /// What its sheet shows as its category: "Mount" for a mount, "NPC" for an NPC, else the creator's category or "Uncategorised".
    public var categoryTitle: String {
        if mount != nil { return "Mount" }
        if isNPC { return "NPC" }
        let trimmed = category?.trimmingCharacters(in: .whitespaces) ?? ""
        return trimmed.isEmpty ? "Uncategorised" : trimmed
    }

    /// "15 (leather armor, shield)".
    public var armorClassText: String {
        guard let armorNote, !armorNote.isEmpty else { return "\(armorClass)" }
        return "\(armorClass) (\(armorNote))"
    }

    /// Creatures the creator makes or edits have flat hit points, with no hit dice. An SRD creature keeps its
    /// built-in dice (shown as "7 (2d6)") only while its hit points are unchanged, since the dice would no longer match.
    public func keepingHitDice(from original: Creature?) -> Creature {
        var creature = self
        if let original, original.hitPoints == hitPoints {
            creature.hitDice = original.hitDice
        } else {
            creature.hitDice = ""
        }
        return creature
    }

    /// "7 (2d6)", or just "7" for flat hit points.
    public var hitPointsText: String {
        hitDice.isEmpty ? "\(hitPoints)" : "\(hitPoints) (\(hitDice))"
    }

    /// "+2", or "+2 (Dex)" while it follows the Dexterity modifier.
    public var initiativeText: String {
        let bonus = AbilityScores.signed(initiativeBonus)
        return initiativeModifier == nil ? "\(bonus) (Dex)" : bonus
    }

    /// Whether the stat block says it can't be given a condition, e.g. "poisoned" in "poisoned, frightened".
    public func isImmune(toCondition name: String) -> Bool {
        guard let immunities = conditionImmunities?.lowercased(), !name.isEmpty else { return false }
        let words = immunities.components(separatedBy: CharacterSet.letters.inverted).filter { !$0.isEmpty }
        return words.contains(name.lowercased())
    }

    /// "14 (+2)".
    public func abilityText(_ ability: Ability) -> String {
        "\(abilities[ability]) (\(AbilityScores.signed(abilities.modifier(ability))))"
    }
}
