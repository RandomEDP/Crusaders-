import Foundation

/// Which part of a stat block a feature goes in, for the "List" picker in the creature and mount form.
public enum CreatureFeatureKind: String, CaseIterable, Identifiable, Sendable {
    case trait, action, reaction

    public var id: String { rawValue }

    /// "trait", "action", "reaction".
    public var noun: String { rawValue }

    public var pluralTitle: String {
        switch self {
        case .trait: return "Traits"
        case .action: return "Actions"
        case .reaction: return "Reactions"
        }
    }

    /// The creature's list of this kind.
    public func features(of creature: Creature) -> [CreatureFeature] {
        switch self {
        case .trait: return creature.traits
        case .action: return creature.actions
        case .reaction: return creature.reactions
        }
    }
}

extension CreatureFeature {
    /// The text the "List" picker shows under the name when its arrow is opened: an attack's line and its
    /// on-hit effect, or whatever the feature says.
    public var pickerDescription: String {
        let text = displayText.trimmingCharacters(in: .whitespacesAndNewlines)
        return text.isEmpty ? "No description written." : text
    }
}

extension CreatureCatalog {
    /// The traits, actions or reactions the creator has already written on their own creatures and mounts, for
    /// the "List" picker: one of each (same name and text), alphabetical by name. Nameless ones are left out.
    public func savedFeatures(_ kind: CreatureFeatureKind) -> [CreatureFeature] {
        var seen = Set<String>()
        var result: [CreatureFeature] = []
        for creature in customCreatures {
            for feature in kind.features(of: creature) {
                let name = feature.name.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !name.isEmpty else { continue }
                let key = SavedFeatures.key(feature)
                guard seen.insert(key).inserted else { continue }
                var tidied = feature
                tidied.name = name
                result.append(tidied)
            }
        }
        return result.sorted {
            let order = $0.name.localizedStandardCompare($1.name)
            return order == .orderedSame ? $0.description < $1.description : order == .orderedAscending
        }
    }
}

/// Searching the "List" picker and adding a picked feature to a creature.
public enum SavedFeatures {
    /// Same name (ignoring case and spaces at the ends) and the same text count as one feature.
    static func key(_ feature: CreatureFeature) -> String {
        feature.name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() + "\n"
            + feature.displayText.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// The features whose name contains the search (case ignored). A blank search shows them all.
    public static func filter(_ features: [CreatureFeature], query: String) -> [CreatureFeature] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return features }
        return features.filter { $0.name.localizedCaseInsensitiveContains(trimmed) }
    }

    /// Whether the creature already has this feature (same name and text) in that part of its stat block.
    public static func creature(_ creature: Creature, has feature: CreatureFeature, as kind: CreatureFeatureKind) -> Bool {
        let wanted = key(feature)
        return kind.features(of: creature).contains { key($0) == wanted }
    }

    /// The creature with the picked feature added to the end of that part of its stat block. An attack that
    /// works its to-hit out from an ability uses this creature's ability and proficiency bonus.
    public static func adding(_ feature: CreatureFeature, as kind: CreatureFeatureKind, to creature: Creature) -> Creature {
        var updated = creature
        switch kind {
        case .trait: updated.traits.append(CreatureFeature(name: feature.name, description: feature.description))
        case .reaction: updated.reactions.append(CreatureFeature(name: feature.name, description: feature.description))
        case .action:
            updated.actions.append(feature)
            updated = updated.withComputedAttackBonuses()
        }
        return updated
    }
}
