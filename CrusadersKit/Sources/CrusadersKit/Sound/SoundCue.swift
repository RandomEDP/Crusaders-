import Foundation

/// Something that happened at the table and should make a sound: a spell cast, an attack or an ability,
/// read from the roll a player (or the DM, for a creature) posted in the party chat.
///
/// Reading the chat means no new iCloud fields: every roll already lands there (see `AttackResult.chatText`,
/// `SpellCastResult.chatText`, `CharacterResource.useText`).
public struct SoundCue: Hashable, Sendable {
    public enum Action: String, Hashable, Sendable, CaseIterable {
        case spell, attack, ability
    }

    public enum Outcome: Hashable, Sendable {
        case normal, critical, fumble
    }

    public var action: Action
    /// The spell, weapon or ability, e.g. "Ray of Frost".
    public var name: String
    /// Who did it, e.g. "Ominakna Thirke" or a creature's name.
    public var actor: String
    public var damageType: DamageType?
    public var isHealing: Bool
    public var outcome: Outcome

    public init(action: Action, name: String, actor: String, damageType: DamageType? = nil,
                isHealing: Bool = false, outcome: Outcome = .normal) {
        self.action = action
        self.name = name
        self.actor = actor
        self.damageType = damageType
        self.isHealing = isHealing
        self.outcome = outcome
    }

    /// Reads a roll posted in the chat, or nil when the message isn't a spell, attack or ability.
    public init?(chatText text: String) {
        let lines = text.split(separator: "\n", omittingEmptySubsequences: true).map(String.init)
        guard let first = lines.first else { return nil }
        let parsed: (Action, String, String)?
        if let match = Self.match(first, prefixes: ["✨ "], verb: " casts ") {
            parsed = (.spell, match.actor, Self.dropTrailingParenthesis(match.rest, when: "-level slot"))
        } else if let match = Self.match(first, prefixes: ["⚔️ ", "⚔ "], verb: " attacks with ") {
            parsed = (.attack, match.actor, match.rest)
        } else if let match = Self.match(first, prefixes: ["🔥 "], verb: " uses ") {
            parsed = (.ability, match.actor, Self.dropTrailingParenthesis(match.rest, when: " left"))
        } else {
            parsed = nil
        }
        guard let (action, actor, name) = parsed, !name.isEmpty else { return nil }
        self.init(action: action, name: name, actor: actor)
        for line in lines.dropFirst() {
            if line.hasPrefix("Damage: ") || line.hasPrefix("Roll: ") {
                damageType = Self.damageType(in: line)
            } else if line.hasPrefix("Healing: ") {
                isHealing = true
            }
            if line.contains("Critical hit!") {
                outcome = .critical
            } else if line.contains("Natural 1") {
                outcome = .fumble
            }
        }
        // Abilities print their damage type in the detail line too, e.g. "DC 12 Dex, 1d10 Acid".
        if damageType == nil, action == .ability, lines.count > 1 {
            damageType = Self.damageType(in: lines[1], anyWord: true)
        }
    }

    // MARK: Parsing helpers

    private static func match(_ line: String, prefixes: [String], verb: String) -> (actor: String, rest: String)? {
        guard let prefix = prefixes.first(where: { line.hasPrefix($0) }) else { return nil }
        let body = line.dropFirst(prefix.count)
        guard let range = body.range(of: verb) else { return nil }
        let actor = body[..<range.lowerBound].trimmingCharacters(in: .whitespaces)
        let rest = body[range.upperBound...].trimmingCharacters(in: .whitespaces)
        guard !actor.isEmpty else { return nil }
        return (actor, rest)
    }

    /// "Fireball (3rd-level slot, 1 left)" → "Fireball".
    private static func dropTrailingParenthesis(_ text: String, when marker: String) -> String {
        guard text.hasSuffix(")"), let open = text.range(of: " (", options: .backwards),
              text[open.upperBound...].contains(marker) else { return text }
        return String(text[..<open.lowerBound]).trimmingCharacters(in: .whitespaces)
    }

    /// "Damage: 7 piercing (1d8: [4] + 3)" → .piercing. With `anyWord`, the first damage type anywhere in the line.
    private static func damageType(in line: String, anyWord: Bool = false) -> DamageType? {
        if anyWord {
            // A type written straight after a number or dice ("1d10 Acid", "2d6 rock") is the damage. Otherwise only
            // the 5e types count: Crusaders' own (aqua, botanic, demonic, divine, rock, wind) are everyday words, so
            // "calls on divine power" or "a gust of wind" mustn't pick their damage sound.
            let tokens = line.lowercased().split(whereSeparator: { !$0.isLetter && !$0.isNumber }).map(String.init)
            for (previous, word) in zip(tokens, tokens.dropFirst()) {
                guard previous.first?.isNumber == true, let type = DamageType(rawValue: word), type != .none else { continue }
                return type
            }
            return tokens.lazy.compactMap { DamageType(rawValue: $0) }.first { DamageType.rules.contains($0) }
        }
        // The word after the total.
        guard let colon = line.firstIndex(of: ":") else { return nil }
        let after = line[line.index(after: colon)...].split(separator: " ")
        guard after.count >= 2 else { return nil }
        let type = DamageType(rawValue: after[1].lowercased().trimmingCharacters(in: .punctuationCharacters))
        return type == DamageType.none ? nil : type
    }
}
