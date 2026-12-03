import Foundation

// Saving throws for creatures and mounts. In the creature form each ability score has a proficiency box; a
// creature's save is its ability modifier, plus its proficiency bonus when the box is ticked. Built-in SRD
// creatures (and ones made before the boxes) still have their saves as text, e.g. "Dex +5, Wis +3", which is
// read for the boxes and the numbers until the creator changes them.

extension Ability {
    /// "Str", "Dex", "Con", as stat blocks write them.
    public var shortName: String { rawValue.capitalized }
}

extension Creature {
    /// Reads saving throws written as text, e.g. "Dex +5, Wis +3" or "Constitution +6": each ability named, with
    /// its bonus. Pieces that don't name an ability or a number are skipped.
    public static func readSavingThrows(_ text: String?) -> [Ability: Int] {
        guard let text else { return [:] }
        var found: [Ability: Int] = [:]
        let cleaned = text.replacingOccurrences(of: "−", with: "-").replacingOccurrences(of: "–", with: "-")
        for piece in cleaned.split(whereSeparator: { $0 == "," || $0 == ";" }) {
            let words = piece.trimmingCharacters(in: .whitespaces).lowercased()
            guard let ability = Ability.allCases.first(where: {
                words.hasPrefix($0.name.lowercased()) || words.hasPrefix($0.rawValue)
            }) else { continue }
            let digits = words.drop { $0 != "+" && $0 != "-" && !$0.isNumber }
                .replacingOccurrences(of: " ", with: "")
            guard let bonus = Int(digits.hasPrefix("+") ? String(digits.dropFirst()) : digits) else { continue }
            found[ability] = bonus
        }
        return found
    }

    /// The abilities it's proficient in for saving throws: the ticked boxes, or the ones its old text names.
    public var proficientSaves: Set<Ability> {
        if let saveProficiencies { return Set(saveProficiencies) }
        return Set(Self.readSavingThrows(savingThrows).keys)
    }

    public func isProficientInSave(_ ability: Ability) -> Bool {
        proficientSaves.contains(ability)
    }

    /// What it adds to a saving throw: its ability modifier, plus its proficiency bonus if proficient. A creature
    /// still using old text keeps the bonus printed there (some built-in creatures have their own numbers).
    public func savingThrowBonus(_ ability: Ability) -> Int {
        if saveProficiencies == nil, let printed = Self.readSavingThrows(savingThrows)[ability] {
            return printed
        }
        return abilities.modifier(ability) + (isProficientInSave(ability) ? proficiencyBonus : 0)
    }

    /// The stat block's saving throws line, e.g. "Dex +5, Wis +3": the proficient ones, worked out from the
    /// boxes, or the old text. Nil when it has none.
    public var savingThrowsText: String? {
        guard saveProficiencies != nil else {
            let text = savingThrows?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            return text.isEmpty ? nil : text
        }
        let parts = Ability.allCases.filter(isProficientInSave).map {
            "\($0.shortName) \(AbilityScores.signed(savingThrowBonus($0)))"
        }
        return parts.isEmpty ? nil : parts.joined(separator: ", ")
    }

    /// Ticks or clears an ability's proficiency box. From then on its saves are worked out from the boxes.
    public mutating func setSaveProficiency(_ ability: Ability, _ isProficient: Bool) {
        var abilities = proficientSaves
        if isProficient { abilities.insert(ability) } else { abilities.remove(ability) }
        saveProficiencies = Ability.allCases.filter(abilities.contains)
    }

    /// One button per ability, for rolling its saving throws in a battle or on a mount.
    public var savingThrowOptions: [CreatureSave] {
        Ability.allCases.map { CreatureSave(ability: $0, bonus: savingThrowBonus($0), isProficient: isProficientInSave($0)) }
    }
}

/// A creature's saving throw for one ability, which the DM (or a mount's controller) taps to roll.
public struct CreatureSave: Identifiable, Hashable, Sendable {
    public let ability: Ability
    public let bonus: Int
    public let isProficient: Bool

    public var id: String { ability.rawValue }

    public init(ability: Ability, bonus: Int, isProficient: Bool) {
        self.ability = ability
        self.bonus = bonus
        self.isProficient = isProficient
    }

    /// "DEX +5"
    public var label: String { "\(ability.abbreviation) \(AbilityScores.signed(bonus))" }

    public func roll(mode: RollMode = .normal, using roller: DiceRoller) -> D20Roll {
        D20Roll.roll(bonus: bonus, mode: mode, using: roller, purpose: "\(ability.name) save")
    }

    /// The text for the DM's screen and the party chat, e.g.
    /// "🛡️ Smilodon makes a Constitution saving throw\nTotal: 14 (d20: 11 + 3)".
    public func chatText(_ roll: D20Roll, by name: String) -> String {
        "🛡️ \(name) makes a \(ability.name) saving throw\nTotal: \(roll.breakdown)"
    }
}
