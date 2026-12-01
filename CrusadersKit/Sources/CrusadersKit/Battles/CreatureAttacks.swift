import Foundation

extension AttackOption {
    /// An action from a creature's stat block that the DM can tap to roll, read from its text, e.g.
    /// "Melee Weapon Attack: +4 to hit, reach 5 ft., one target. Hit: 5 (1d6 + 2) slashing damage."
    /// Extra damage ("plus 7 (2d6) fire damage") is added on. Actions that force a saving throw roll their
    /// damage only, with the DC shown. Nil when there's nothing to roll (e.g. Multiattack).
    public init?(creatureAction feature: CreatureFeature, index: Int) {
        let text = feature.description
            .replacingOccurrences(of: "−", with: "-")
            .replacingOccurrences(of: "–", with: "-")
        let toHit = Self.firstMatch(#"([+-]\s?\d+)\s+to hit"#, in: text).flatMap {
            Int($0[0].replacingOccurrences(of: " ", with: ""))
        }
        var damage: DamageDice?
        var types: [String] = []
        var saveText: String?

        if toHit != nil {
            // The damage after "Hit:", and any "plus …" straight after it.
            var cursor = Self.matchEnd(#"Hit:\s*"#, in: text)
            var isFirst = true
            while let start = cursor,
                  let match = Self.anchoredMatch(
                    isFirst ? Self.damagePattern : #"\s*,?\s*plus\s+"# + Self.damagePattern,
                    in: text, at: start) {
                let groups = match.groups
                if let dice = Self.dice(groups) {
                    damage = damage.map { $0.adding(dice) } ?? dice
                    if !groups[2].isEmpty { types.append(groups[2]) }
                }
                cursor = match.end
                isFirst = false
            }
        } else {
            if let save = Self.firstMatch(#"DC\s+(\d+)\s+([A-Z][a-z]+)\s+saving throw"#, in: text) {
                saveText = "DC \(save[0]) \(save[1])"
            }
            if let groups = Self.firstMatch(Self.damagePattern, in: text), let dice = Self.dice(groups) {
                damage = dice
                if !groups[2].isEmpty { types.append(groups[2]) }
            }
        }
        guard toHit != nil || damage != nil else { return nil }
        self.init(id: "creature-\(index)-\(feature.name)", name: feature.name, attackBonus: toHit,
                  saveText: saveText, damage: damage, damageType: types.isEmpty ? nil : types.joined(separator: " + "))
    }

    /// "5 (1d6 + 2) slashing damage" or "1 piercing damage": average, dice (optional), type.
    private static let damagePattern = #"(\d+)\s*(?:\(([^)]+)\))?\s*([a-z]+)\s+damage"#

    /// The dice in brackets, or the flat amount when there are none.
    private static func dice(_ groups: [String]) -> DamageDice? {
        if !groups[1].isEmpty, let dice = DamageDice(groups[1]) { return dice }
        return DamageDice(groups[0])
    }

    /// The capture groups of the first match (an empty string for a group that didn't take part).
    private static func firstMatch(_ pattern: String, in text: String) -> [String]? {
        guard let regex = try? NSRegularExpression(pattern: pattern),
              let match = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) else { return nil }
        return groups(of: match, in: text)
    }

    /// Where the first match ends.
    private static func matchEnd(_ pattern: String, in text: String) -> String.Index? {
        guard let regex = try? NSRegularExpression(pattern: pattern),
              let match = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
              let range = Range(match.range, in: text) else { return nil }
        return range.upperBound
    }

    /// A match that starts exactly at `start`: its groups and where it ends.
    private static func anchoredMatch(_ pattern: String, in text: String,
                                      at start: String.Index) -> (groups: [String], end: String.Index)? {
        guard let regex = try? NSRegularExpression(pattern: pattern),
              let match = regex.firstMatch(in: text, options: [.anchored], range: NSRange(start..., in: text)),
              let range = Range(match.range, in: text) else { return nil }
        return (groups(of: match, in: text), range.upperBound)
    }

    private static func groups(of match: NSTextCheckingResult, in text: String) -> [String] {
        (1..<match.numberOfRanges).map { index in
            Range(match.range(at: index), in: text).map { String(text[$0]) } ?? ""
        }
    }
}

extension Creature {
    /// Every action in the stat block that can be tapped to roll: set up in the creature form, or read from its text.
    public var attackOptions: [AttackOption] {
        actions.enumerated().compactMap { index, feature in
            if let roll = feature.roll { return AttackOption(creatureAction: feature, roll: roll, index: index) }
            return AttackOption(creatureAction: feature, index: index)
        }
    }
}
