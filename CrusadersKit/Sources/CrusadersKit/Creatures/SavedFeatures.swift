import Foundation

/// Which part of a stat block a feature goes in, for the "List" picker in the creature and mount form.
public enum CreatureFeatureKind: String, CaseIterable, Identifiable, Sendable {
    case trait, action, bonusAction, reaction

    public var id: String { rawValue }

    /// "trait", "action", "bonus action", "reaction".
    public var noun: String { self == .bonusAction ? "bonus action" : rawValue }

    public var pluralTitle: String {
        switch self {
        case .trait: return "Traits"
        case .action: return "Actions"
        case .bonusAction: return "Bonus actions"
        case .reaction: return "Reactions"
        }
    }

    /// The creature's list of this kind.
    public func features(of creature: Creature) -> [CreatureFeature] {
        switch self {
        case .trait: return creature.traits
        case .action: return creature.actions
        case .bonusAction: return creature.bonusActionList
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
    /// the "List" picker: one row per name (case and spacing ignored, so "Mounted combat" and "Mounted Combat"
    /// are one), alphabetical. Where creatures word it differently, the fullest description is kept. Nameless
    /// ones are left out.
    public func savedFeatures(_ kind: CreatureFeatureKind) -> [CreatureFeature] {
        var byName: [String: CreatureFeature] = [:]
        for creature in customCreatures {
            for feature in kind.features(of: creature) {
                let name = SavedFeatures.tidy(feature.name)
                guard !name.isEmpty else { continue }
                var tidied = feature
                tidied.name = name
                let key = SavedFeatures.key(tidied)
                if let kept = byName[key], !SavedFeatures.isFuller(tidied, than: kept) { continue }
                byName[key] = tidied
            }
        }
        return byName.values.sorted {
            let order = $0.name.localizedStandardCompare($1.name)
            return order == .orderedSame ? $0.name < $1.name : order == .orderedAscending
        }
    }
}

/// Searching the "List" picker and adding a picked feature to a creature.
public enum SavedFeatures {
    /// The name with spaces at the ends dropped and runs of spaces made one: "  Battle   Trained " is "Battle Trained".
    static func tidy(_ name: String) -> String {
        name.split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }

    /// Features with the same name, whatever its case or spacing, count as one.
    static func key(_ feature: CreatureFeature) -> String {
        tidy(feature.name).lowercased()
    }

    /// Which of two same-named features the list keeps: the one with more written, then the one with numbers set
    /// up, then whichever sorts first so the choice doesn't depend on the order creatures load in.
    static func isFuller(_ candidate: CreatureFeature, than kept: CreatureFeature) -> Bool {
        let a = candidate.displayText.trimmingCharacters(in: .whitespacesAndNewlines)
        let b = kept.displayText.trimmingCharacters(in: .whitespacesAndNewlines)
        if a.count != b.count { return a.count > b.count }
        if (candidate.roll == nil) != (kept.roll == nil) { return candidate.roll != nil }
        return (candidate.name, a) < (kept.name, b)
    }

    /// The features whose name contains the search (case ignored). A blank search shows them all.
    public static func filter(_ features: [CreatureFeature], query: String) -> [CreatureFeature] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return features }
        return features.filter { $0.name.localizedCaseInsensitiveContains(trimmed) }
    }

    /// Whether the creature already has a feature by this name (case and spacing ignored) in that part of its stat block.
    public static func creature(_ creature: Creature, has feature: CreatureFeature, as kind: CreatureFeatureKind) -> Bool {
        let wanted = key(feature)
        return kind.features(of: creature).contains { key($0) == wanted }
    }

    /// The creature with the picked feature added to the end of that part of its stat block. An attack that
    /// works its to-hit out from an ability uses this creature's ability and proficiency bonus.
    public static func adding(_ feature: CreatureFeature, as kind: CreatureFeatureKind, to creature: Creature) -> Creature {
        var updated = creature
        switch kind {
        // Its limited uses come with it: they're part of what the feature is.
        case .trait: updated.traits.append(plain(feature))
        case .bonusAction: updated.bonusActionList.append(plain(feature))
        case .reaction: updated.reactions.append(plain(feature))
        case .action:
            updated.actions.append(feature)
            updated = updated.withComputedAttackBonuses()
        }
        return updated
    }

    /// A picked trait, bonus action or reaction: its name, text and limited uses, without action-button numbers.
    private static func plain(_ feature: CreatureFeature) -> CreatureFeature {
        CreatureFeature(name: feature.name, description: feature.description)
            .withUses(feature.usesPerRest, shortRestRegain: feature.shortRestRegain, longRestRegain: feature.longRestRegain)
    }
}
