import Foundation

// The damage type drop-down in the creature and mount attack form. Rolls still store the type as text (so no
// stored data changes), but the form offers only the damage types the game knows: the 13 of the 5e rules plus Crusaders' own. A type written by hand
// before the drop-down existed is read as one of them when it matches ("Fire", " PIERCING ", "fire damage");
// anything else, such as "magical slashing", is kept and shown as its own choice until the creator picks another.

public enum DamageTypeChoice {
    /// Every damage type, alphabetical: the 13 of the 5e rules and Crusaders' own (aqua, botanic, demonic,
    /// divine, rock, wind).
    public static let all: [DamageType] = DamageType.allCases.filter { $0 != .none }.sorted { $0.rawValue < $1.rawValue }

    /// The damage type this text names, or nil for blank or unknown text.
    public static func type(in text: String) -> DamageType? {
        var word = text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if word.hasSuffix(" damage") { word = String(word.dropLast(" damage".count)).trimmingCharacters(in: .whitespaces) }
        guard let type = DamageType(rawValue: word), type != .none else { return nil }
        return type
    }

    /// What the drop-down shows as picked: a 5e type's name in lower case, "" for none, or the hand-written text
    /// when it isn't a known type.
    public static func selection(for text: String) -> String {
        if let type = type(in: text) { return type.rawValue }
        return text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// A choice that isn't a known damage type (or none): a type written by hand before the drop-down. Nil otherwise.
    public static func handWritten(_ text: String) -> String? {
        let picked = selection(for: text)
        guard !picked.isEmpty, type(in: picked) == nil else { return nil }
        return picked
    }

    /// The label for a choice in the drop-down.
    public static func title(for selection: String) -> String {
        if selection.isEmpty { return "None" }
        if let type = type(in: selection) { return type.title }
        return "\(selection) (written)"
    }
}
