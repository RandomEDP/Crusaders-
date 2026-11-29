import Foundation

/// A version of an item the DM made for one campaign (it never goes into Library > Items).
/// Every save writes a new version, and the latest one from the DM counts, so nobody edits anyone else's record.
public struct CustomItemChange: Identifiable, Hashable, Codable, Sendable {
    public let id: UUID
    public var item: EquipmentItem
    /// The DM took the item out of the campaign. Inventories keep its name, but it loses its stats.
    public var isDeleted: Bool
    public var authorID: String
    public var date: Date

    public init(id: UUID = UUID(), item: EquipmentItem, isDeleted: Bool = false, authorID: String, date: Date = Date()) {
        self.id = id
        self.item = item
        self.isDeleted = isDeleted
        self.authorID = authorID
        self.date = date
    }
}

public enum CustomItemError: Error, Equatable, Sendable {
    /// Only the DM can make, change or delete a campaign's own items.
    case onlyDungeonMaster
    case itemNotFound
    case negativeValue
    case magicBonusOutOfRange
}

/// Making a campaign's own items: simple ones (name, description, value) and full ones with stats,
/// either from scratch or copied from a Library or campaign item.
public enum CustomItems {
    /// Every campaign item's id starts with this, so it never clashes with a Library item.
    public static let idPrefix = "custom-"
    /// The sub-heading a campaign item gets when the DM leaves it blank.
    public static let defaultGroup = "Campaign items"
    public static let magicBonusRange = -3...3

    public static func newID() -> String { idPrefix + UUID().uuidString.lowercased() }

    public static func isCustom(_ itemID: String) -> Bool { itemID.hasPrefix(idPrefix) }

    /// A simple item, e.g. Scorpion claw: "A hard and tough material…", 3 sp.
    public static func simple(name: String = "", description: String = "", value: Cost? = nil) -> EquipmentItem {
        EquipmentItem(id: newID(), name: name, category: .other, group: defaultGroup, cost: value, description: description)
    }

    /// A blank weapon to build from scratch.
    public static func blankWeapon() -> EquipmentItem {
        EquipmentItem(id: newID(), name: "", category: .weapons, group: "Martial Melee",
                      weapon: WeaponStats(damage: "1d8", damageType: .slashing))
    }

    /// A blank suit of armour to build from scratch.
    public static func blankArmour() -> EquipmentItem {
        EquipmentItem(id: newID(), name: "", category: .armour, group: "Medium Armour",
                      armour: ArmourStats(kind: .medium, baseArmorClass: 14, addsDexterity: true, maxDexterityBonus: 2))
    }

    /// A new campaign item copied from `template`, to change as the DM likes. It remembers the Library item it
    /// came from, so a copy of Flame Tongue still burns and a copy of a Potion of Healing still heals.
    /// A Library magic weapon or armour with a +1 to +3 bonus brings that bonus with it.
    public static func copy(of template: EquipmentItem) -> EquipmentItem {
        var item = EquipmentItem(
            id: newID(), name: "\(template.name) (copy)", category: template.category,
            group: template.group, cost: template.cost, weight: template.weight, rarity: template.rarity,
            requiresAttunement: template.requiresAttunement, description: template.description,
            weapon: template.weapon, armour: template.armour,
            basedOn: template.basedOn ?? (isCustom(template.id) ? nil : template.id),
            magicBonus: template.magicBonus, picture: template.picture
        )
        if item.magicBonus == nil, let traits = MagicItemTraits.srd(template.id) {
            let bonus = traits.attackBonus != 0 ? traits.attackBonus : traits.armorClassBonus
            if bonus != 0 { item.magicBonus = bonus }
        }
        return item
    }

    /// Whether the item only has a name, description and value (no stats or magic), so the simple form fits it.
    public static func isSimple(_ item: EquipmentItem) -> Bool {
        item.weapon == nil && item.armour == nil && item.rarity == nil && !item.requiresAttunement
            && item.basedOn == nil && item.magicBonus == nil
    }

    /// Tidies a campaign item and checks it makes sense. A blank sub-heading becomes "Campaign items".
    public static func validated(_ item: EquipmentItem) throws -> EquipmentItem {
        guard isCustom(item.id) else { throw CustomItemError.itemNotFound }
        var item = item
        if item.group.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { item.group = defaultGroup }
        if let cost = item.cost, cost.amount < 0 { throw CustomItemError.negativeValue }
        if let bonus = item.magicBonus {
            guard magicBonusRange.contains(bonus) else { throw CustomItemError.magicBonusOutOfRange }
            if bonus == 0 { item.magicBonus = nil }
        }
        if let cost = item.cost, cost.amount == 0 { item.cost = nil }
        return try ItemValidator.validated(item)
    }
}

extension Campaign {
    /// Adds a campaign item version to the log, once.
    public mutating func apply(_ change: CustomItemChange) {
        guard !customItemChanges.contains(where: { $0.id == change.id }) else { return }
        customItemChanges.append(change)
        customItemChanges.sort { ($0.date, $0.id.uuidString) < ($1.date, $1.id.uuidString) }
    }

    /// Only the DM makes, changes and deletes the campaign's own items.
    public func allows(_ change: CustomItemChange) -> Bool {
        change.authorID == dungeonMaster.id && CustomItems.isCustom(change.item.id)
    }

    /// The items the DM made for this campaign, latest version of each, in the order they were first made.
    public var customItems: [EquipmentItem] {
        var order: [String] = []
        var latest: [String: CustomItemChange] = [:]
        for change in customItemChanges where allows(change) {
            if latest[change.item.id] == nil { order.append(change.item.id) }
            latest[change.item.id] = change
        }
        return order.compactMap { id in
            guard let change = latest[id], !change.isDeleted else { return nil }
            return change.item
        }
    }

    public func customItem(id: String) -> EquipmentItem? {
        customItems.first { $0.id == id }
    }

    /// The Library's items plus this campaign's own, for equipping, attacks and ammunition.
    public func itemCatalog(base: ItemCatalog) -> ItemCatalog {
        base.adding(customItems)
    }
}

extension ItemCatalog {
    /// This catalog with more items after the built-in ones. An item with the same id as one already
    /// added this way replaces it (a newer version of a campaign item).
    public func adding(_ extra: [EquipmentItem]) -> ItemCatalog {
        guard !extra.isEmpty else { return self }
        let ids = Set(extra.map(\.id))
        var catalog = self
        catalog.appendBaseItems(extra, replacing: ids)
        return catalog
    }
}

extension CustomItemError: LocalizedError {
    public var errorDescription: String? {
        switch self {
        case .onlyDungeonMaster: return "Only the Dungeon Master can make or change this campaign's items."
        case .itemNotFound: return "That item isn't in this campaign any more."
        case .negativeValue: return "Value can't be negative."
        case .magicBonusOutOfRange: return "The magic bonus must be between −3 and +3."
        }
    }
}
