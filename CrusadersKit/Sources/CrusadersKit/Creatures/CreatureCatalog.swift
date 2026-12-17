import Foundation

/// Loads the built-in SRD 5.1 creatures that ship with the app.
public enum SRDCreatures {
    private struct File: Decodable {
        let creatures: [Creature]
    }

    public static func load() throws -> [Creature] {
        guard let url = Bundle.module.url(forResource: "srd-creatures", withExtension: "json") else {
            throw ItemCatalogError.missingResource
        }
        return try decode(Data(contentsOf: url))
    }

    public static func decode(_ data: Data) throws -> [Creature] {
        try JSONDecoder().decode(File.self, from: data).creatures
    }
}

/// One drop-down header in Library > Creatures, e.g. Dragons.
public struct CreatureSection: Identifiable, Hashable, Sendable {
    public var id: CreatureType { type }
    public let type: CreatureType
    public let creatures: [Creature]
}

/// One drop-down header in Library > Custom creatures: one of the creator's categories, or Uncategorised.
public struct CustomCreatureSection: Identifiable, Hashable, Sendable {
    /// The category's name, or "" for Uncategorised.
    public var id: String { category ?? "" }
    /// Nil for Uncategorised.
    public let category: String?
    public let creatures: [Creature]

    public var title: String { category ?? "Uncategorised" }
}

/// Built-in creatures, with the creator's edits laid over them and the creator's own creatures added.
public struct CreatureCatalog: Sendable, Equatable {
    public private(set) var baseCreatures: [Creature]
    /// Creator records keyed by id: edits of SRD creatures, and new creatures.
    public private(set) var entries: [String: Creature]
    /// The creator's category list as saved, including categories with no creatures in them yet.
    public private(set) var savedCategories: [String] = []

    public init(baseCreatures: [Creature], entries: [Creature] = []) {
        self.baseCreatures = baseCreatures
        self.entries = [:]
        replaceEntries(entries)
    }

    /// Every creature, edits applied, sorted by name.
    public var creatures: [Creature] {
        let base = baseCreatures.map { entries[$0.id] ?? $0 }
        let custom = entries.values.filter { original(id: $0.id) == nil }
        return (base + custom).sorted {
            let order = $0.name.localizedCaseInsensitiveCompare($1.name)
            return order == .orderedSame ? $0.id < $1.id : order == .orderedAscending
        }
    }

    public var count: Int { creatures.count }

    /// How many SRD creatures there are (the creator's own live under Custom creatures).
    public var builtInCount: Int { baseCreatures.count }

    /// The creator's own creatures (not from the SRD).
    public var customCreatures: [Creature] {
        creatures.filter { original(id: $0.id) == nil }
    }

    public func creature(id: String) -> Creature? {
        entries[id] ?? original(id: id)
    }

    public func original(id: String) -> Creature? {
        baseCreatures.first { $0.id == id }
    }

    /// Whether this SRD creature has been changed by the creator.
    public func isEdited(_ id: String) -> Bool {
        guard let entry = entries[id], let base = original(id: id) else { return false }
        return entry != base
    }

    /// Whether the creator added this creature.
    public func isCustom(_ id: String) -> Bool {
        entries[id] != nil && original(id: id) == nil
    }

    public mutating func apply(_ creature: Creature) {
        entries[creature.id] = creature
    }

    /// Removes the creator's record: an SRD creature goes back to its built-in values, a new one disappears.
    public mutating func remove(id: String) {
        entries[id] = nil
    }

    public mutating func replaceEntries(_ creatures: [Creature]) {
        entries = [:]
        for creature in creatures { entries[creature.id] = creature }
    }

    /// Every category: the saved list plus any a creature uses, alphabetical.
    public var categories: [String] {
        CreatureCategories.sorted(savedCategories + customCreatures.compactMap(\.category))
    }

    /// The category's name as the library spells it, or nil if there's no such category.
    public func category(named name: String) -> String? {
        categories.first { CreatureCategories.same($0, CreatureCategories.tidy(name)) }
    }

    /// The creator's mounts (creatures with levels and XP), alphabetical, filtered by a search like `sections`.
    /// They have their own Mounts section in Library > Custom creatures, so the categories leave them out.
    public func customMounts(matching query: String = "") -> [Creature] {
        customCreatures.filter { $0.mount != nil && Self.matches($0, query: query) }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    /// The creator's NPCs, alphabetical, filtered by a search like `sections`. They have their own NPCs section
    /// in Library > Custom creatures, so the categories leave them out.
    public func customNPCs(matching query: String = "") -> [Creature] {
        customCreatures.filter { $0.isNPC && Self.matches($0, query: query) }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    /// What the battle folder's creature picker lists for a search: the creator's NPCs first (for either side of a
    /// fight), then every other creature, alphabetical, with the NPCs left out so none shows twice.
    public func fightPicker(matching query: String = "") -> (npcs: [Creature], others: [Creature]) {
        let npcs = customNPCs(matching: query)
        let others = sections(matching: query).flatMap(\.creatures)
            .filter { !$0.isNPC }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        return (npcs, others)
    }

    /// The creator's creatures in a category (nil for Uncategorised). Mounts and NPCs are listed on their own.
    public func customCreatures(in category: String?) -> [Creature] {
        customCreatures.filter { creature in
            guard creature.mount == nil, !creature.isNPC else { return false }
            switch (creature.category, category) {
            case (nil, nil): return true
            case let (own?, wanted?): return CreatureCategories.same(own, wanted)
            default: return false
            }
        }
    }

    public mutating func replaceCategories(_ names: [String]) {
        savedCategories = CreatureCategories.sorted(names)
    }

    /// Creatures under their type headers, filtered by a search query on name, type, subtype or CR ("cr 5").
    /// `includeCustom: false` leaves out the creator's own creatures, which Library > Custom creatures lists.
    public func sections(matching query: String = "", includeCustom: Bool = true) -> [CreatureSection] {
        let matching = creatures.filter {
            (includeCustom || original(id: $0.id) != nil) && Self.matches($0, query: query)
        }
        return CreatureType.allCases.compactMap { type in
            let ofType = matching.filter { $0.type == type }
            return ofType.isEmpty ? nil : CreatureSection(type: type, creatures: ofType)
        }
    }

    /// The creator's creatures under their category headers (alphabetical, Uncategorised last), filtered by a
    /// search on name, type, subtype, CR or category. Empty categories show while nothing is searched for.
    public func customSections(matching query: String = "") -> [CustomCreatureSection] {
        let searching = !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        let named: [CustomCreatureSection] = categories.compactMap { category in
            let categoryMatches = searching && category.localizedCaseInsensitiveContains(query.trimmingCharacters(in: .whitespacesAndNewlines))
            let inCategory = customCreatures(in: category).filter { categoryMatches || Self.matches($0, query: query) }
            if searching && inCategory.isEmpty && !categoryMatches { return nil }
            return CustomCreatureSection(category: category, creatures: inCategory)
        }
        let loose = customCreatures(in: nil).filter { Self.matches($0, query: query) }
        return loose.isEmpty ? named : named + [CustomCreatureSection(category: nil, creatures: loose)]
    }

    static func matches(_ creature: Creature, query: String) -> Bool {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return true }
        let lower = trimmed.lowercased()
        if lower.hasPrefix("cr ") {
            return creature.challengeRatingText == lower.dropFirst(3).trimmingCharacters(in: .whitespaces)
        }
        return creature.name.localizedCaseInsensitiveContains(trimmed)
            || creature.type.rawValue.localizedCaseInsensitiveContains(trimmed)
            || (creature.subtype?.localizedCaseInsensitiveContains(trimmed) ?? false)
    }
}
