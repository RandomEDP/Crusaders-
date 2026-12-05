import Foundation

/// The drop-down headers inside Library > Items.
public enum ItemCategory: String, Codable, CaseIterable, Identifiable, Sendable {
    case weapons, armour, ammunition, potions, gear, tools
    /// Loot and crafting materials a DM makes for their campaign, e.g. a scorpion claw. No SRD items use it.
    case other

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .weapons: return "Weapons"
        case .armour: return "Armour"
        case .ammunition: return "Ammunition"
        case .potions: return "Potions"
        case .gear: return "Adventuring Gear"
        case .tools: return "Tools"
        case .other: return "Treasure & Materials"
        }
    }

    public var systemImage: String {
        switch self {
        case .weapons: return "hammer"
        case .armour: return "shield"
        case .ammunition: return "arrow.up.right"
        case .potions: return "flask"
        case .gear: return "backpack"
        case .tools: return "wrench.and.screwdriver"
        case .other: return "diamond"
        }
    }
}

public enum Coin: String, Codable, CaseIterable, Identifiable, Sendable {
    case cp, sp, ep, gp, pp

    public var id: String { rawValue }

    /// Value in copper pieces, using this table's house rule: 1 gp = 100 sp and 1 sp = 100 cp
    /// (5e uses 10 for both). Electrum and platinum keep their 5e worth against gold: 1 ep = ½ gp, 1 pp = 10 gp.
    public var copperValue: Int {
        switch self {
        case .cp: return 1
        case .sp: return 100
        case .ep: return 5_000
        case .gp: return 10_000
        case .pp: return 100_000
        }
    }

    /// e.g. "Gold"
    public var title: String {
        switch self {
        case .cp: return "Copper"
        case .sp: return "Silver"
        case .ep: return "Electrum"
        case .gp: return "Gold"
        case .pp: return "Platinum"
        }
    }
}

public struct Cost: Codable, Hashable, Sendable {
    public var amount: Int
    public var coin: Coin

    public init(amount: Int, coin: Coin) {
        self.amount = amount
        self.coin = coin
    }

    public var inCopper: Int { amount * coin.copperValue }

    public var text: String { "\(amount) \(coin.rawValue)" }
}

public enum Rarity: String, Codable, CaseIterable, Identifiable, Sendable {
    case common, uncommon, rare, veryRare, legendary, artifact

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .veryRare: return "Very rare"
        default: return rawValue.capitalized
        }
    }
}

public enum DamageType: String, Codable, CaseIterable, Identifiable, Sendable {
    case none, acid, bludgeoning, cold, fire, force, lightning, necrotic, piercing, poison, psychic, radiant, slashing, thunder
    /// Crusaders' own damage types (Spino's house rules), on top of the 13 of the 5e rules.
    case aqua, botanic, demonic, divine, rock, wind

    public var id: String { rawValue }
    public var title: String { self == .none ? "None" : rawValue.capitalized }

    /// The 13 damage types of the 5e rules.
    public static let rules: [DamageType] = [.acid, .bludgeoning, .cold, .fire, .force, .lightning, .necrotic, .piercing,
                                             .poison, .psychic, .radiant, .slashing, .thunder]
    /// Crusaders' own damage types.
    public static let houseRules: [DamageType] = [.aqua, .botanic, .demonic, .divine, .rock, .wind]

    /// For a house damage type, a similar 5e type whose sound plays if its own sound is ever missing (each ships
    /// with its own built-in sound, so this is only a safety net).
    public var soundStandIn: DamageType? {
        switch self {
        case .aqua: return .cold
        case .botanic: return .poison
        case .demonic: return .necrotic
        case .divine: return .radiant
        case .rock: return .bludgeoning
        case .wind: return .thunder
        default: return nil
        }
    }
}

public enum WeaponProperty: String, Codable, CaseIterable, Identifiable, Sendable {
    case ammunition, finesse, heavy, light, loading, reach, special, thrown, twoHanded, versatile

    public var id: String { rawValue }
    public var title: String { self == .twoHanded ? "Two-handed" : rawValue.capitalized }
}

public struct WeaponStats: Codable, Hashable, Sendable {
    /// Dice such as "1d8", "2d6", a flat number such as "1", or "0" for no damage.
    public var damage: String
    public var damageType: DamageType
    public var properties: [WeaponProperty]
    public var normalRange: Int?
    public var longRange: Int?
    public var versatileDamage: String?

    public init(damage: String, damageType: DamageType, properties: [WeaponProperty] = [],
                normalRange: Int? = nil, longRange: Int? = nil, versatileDamage: String? = nil) {
        self.damage = damage
        self.damageType = damageType
        self.properties = properties
        self.normalRange = normalRange
        self.longRange = longRange
        self.versatileDamage = versatileDamage
    }

    public var damageText: String {
        guard damage != "0", damageType != .none else { return "No damage" }
        return "\(damage) \(damageType.rawValue)"
    }

    public var propertiesText: String {
        let parts = properties.map { property -> String in
            switch property {
            case .ammunition, .thrown:
                if let normal = normalRange, let long = longRange {
                    return "\(property.title) (range \(normal)/\(long))"
                }
                return property.title
            case .versatile:
                if let versatile = versatileDamage { return "Versatile (\(versatile))" }
                return property.title
            default:
                return property.title
            }
        }
        return parts.isEmpty ? "None" : parts.joined(separator: ", ")
    }
}

public enum ArmourKind: String, Codable, CaseIterable, Identifiable, Sendable {
    case light, medium, heavy, shield

    public var id: String { rawValue }
    public var title: String { rawValue.capitalized }
}

public struct ArmourStats: Codable, Hashable, Sendable {
    public var kind: ArmourKind
    /// Base AC for armour, or the bonus for a shield.
    public var baseArmorClass: Int
    public var addsDexterity: Bool
    public var maxDexterityBonus: Int?
    public var strengthRequirement: Int?
    public var stealthDisadvantage: Bool

    public init(kind: ArmourKind, baseArmorClass: Int, addsDexterity: Bool, maxDexterityBonus: Int? = nil,
                strengthRequirement: Int? = nil, stealthDisadvantage: Bool = false) {
        self.kind = kind
        self.baseArmorClass = baseArmorClass
        self.addsDexterity = addsDexterity
        self.maxDexterityBonus = maxDexterityBonus
        self.strengthRequirement = strengthRequirement
        self.stealthDisadvantage = stealthDisadvantage
    }

    public var armorClassText: String {
        if kind == .shield { return "+\(baseArmorClass)" }
        guard addsDexterity else { return "\(baseArmorClass)" }
        if let max = maxDexterityBonus { return "\(baseArmorClass) + Dex modifier (max \(max))" }
        return "\(baseArmorClass) + Dex modifier"
    }

    /// Armor Class a wearer with the given Dexterity modifier gets (for a shield, the bonus).
    public func armorClass(dexterityModifier: Int) -> Int {
        guard kind != .shield, addsDexterity else { return baseArmorClass }
        let dex = maxDexterityBonus.map { min(dexterityModifier, $0) } ?? dexterityModifier
        return baseArmorClass + dex
    }
}

/// One weapon, suit of armour, potion, piece of ammunition, gear or tool in Library > Items.
/// Every field is editable by the app's creator.
public struct EquipmentItem: Identifiable, Codable, Hashable, Sendable {
    public let id: String
    public var name: String
    public var category: ItemCategory
    /// Sub-heading within the category, such as "Martial Melee" or "Heavy Armour".
    public var group: String
    public var cost: Cost?
    /// Weight in pounds.
    public var weight: Double?
    public var rarity: Rarity?
    public var requiresAttunement: Bool
    public var description: String
    public var weapon: WeaponStats?
    public var armour: ArmourStats?
    /// For a campaign's own items: the Library item it was copied from, so it keeps that item's magic
    /// (e.g. Flame Tongue's fire, a potion's healing) and weapon proficiency. Nil for Library items.
    public var basedOn: String?
    /// For a campaign's own items: a magic +1 to +3. Added to attack and damage rolls for a weapon,
    /// or to Armor Class for armour and shields. Replaces the copied item's own bonus.
    public var magicBonus: Int?
    /// A small JPEG the creator or DM picked (see `PictureLimits`). Nil shows the category's icon.
    public var picture: Data?

    public init(id: String, name: String, category: ItemCategory, group: String, cost: Cost? = nil, weight: Double? = nil,
                rarity: Rarity? = nil, requiresAttunement: Bool = false, description: String = "",
                weapon: WeaponStats? = nil, armour: ArmourStats? = nil, basedOn: String? = nil, magicBonus: Int? = nil,
                picture: Data? = nil) {
        self.id = id
        self.name = name
        self.category = category
        self.group = group
        self.cost = cost
        self.weight = weight
        self.rarity = rarity
        self.requiresAttunement = requiresAttunement
        self.description = description
        self.weapon = weapon
        self.armour = armour
        self.basedOn = basedOn
        self.magicBonus = magicBonus
        self.picture = picture
    }

    public var isMagic: Bool { rarity != nil }

    /// The id whose SRD magic (weapon and armour traits, potion effects) this item has: its own,
    /// or the Library item a campaign item was copied from.
    public var traitsID: String { basedOn ?? id }

    public var weightText: String? {
        guard let weight, weight > 0 else { return nil }
        let number = weight.formatted(.number.precision(.fractionLength(0...2)))
        return "\(number) lb"
    }

    /// A one-line summary shown under the item's name in lists.
    public var summary: String {
        var parts: [String] = []
        if let weapon { parts.append(weapon.damageText) }
        if let armour { parts.append("AC \(armour.armorClassText)") }
        if let magicBonus, magicBonus != 0 { parts.append(magicBonus > 0 ? "+\(magicBonus)" : "\(magicBonus)") }
        if let rarity {
            parts.append(requiresAttunement ? "\(rarity.title), attunement" : rarity.title)
        }
        if let cost { parts.append(cost.text) }
        if parts.isEmpty, let weightText { parts.append(weightText) }
        return parts.joined(separator: " · ")
    }
}
