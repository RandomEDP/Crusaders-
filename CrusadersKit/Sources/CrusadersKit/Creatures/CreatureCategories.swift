import Foundation

/// The creator's own categories for the creatures they make (Library > Custom creatures), e.g. "Dinosaurs",
/// "NPC enemy", "NPC ally" or "Yuan-ti". A creature's category is saved inside the creature; the list itself is
/// saved too, so a new category stays even before any creature is put in it.
public enum CreatureCategories {
    public static let maxLength = 40

    /// Trims the name and squashes runs of spaces, so "  NPC   ally " becomes "NPC ally".
    public static func tidy(_ name: String) -> String {
        name.split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }

    /// Checks a new name, or a new name for `renaming`, against the categories there already are.
    /// Returns the tidied name.
    public static func validated(_ name: String, existing: [String], renaming: String? = nil) throws -> String {
        let tidied = tidy(name)
        guard !tidied.isEmpty else { throw CreatureCategoryError.emptyName }
        guard tidied.count <= maxLength else { throw CreatureCategoryError.tooLong }
        // Renaming a category to a new spelling of itself ("npc ally" to "NPC ally") is fine.
        let others = existing.filter { other in !(renaming.map { same($0, other) } ?? false) }
        if let clash = others.first(where: { same($0, tidied) }) { throw CreatureCategoryError.duplicate(clash) }
        return tidied
    }

    /// Category names match whatever their case: "Dinosaurs" and "dinosaurs" are the same category.
    public static func same(_ a: String, _ b: String) -> Bool {
        a.compare(b, options: [.caseInsensitive, .diacriticInsensitive]) == .orderedSame
    }

    /// Names in alphabetical order with case-insensitive duplicates removed (the first spelling wins).
    public static func sorted(_ names: [String]) -> [String] {
        var unique: [String] = []
        for name in names.map(tidy) where !name.isEmpty && !unique.contains(where: { same($0, name) }) {
            unique.append(name)
        }
        return unique.sorted { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending }
    }
}

public enum CreatureCategoryError: Error, Equatable {
    case emptyName
    case tooLong
    case duplicate(String)
    case unknownCategory
}

extension CreatureCategoryError: LocalizedError {
    public var errorDescription: String? {
        switch self {
        case .emptyName: return "Give the category a name."
        case .tooLong: return "Category names can be up to \(CreatureCategories.maxLength) characters."
        case .duplicate(let name): return "There's already a category called \(name)."
        case .unknownCategory: return "That category isn't in the library any more."
        }
    }
}
