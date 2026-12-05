import Foundation

// Creature actions set up as buttons. In the creature form each action has a kind: an attack (to hit and
// damage), a saving throw (DC and damage), a multiattack (several of its other actions in one turn), or
// other (text only). The numbers live in `CreatureActionRoll`; the stat block text is written from them.
// Built-in SRD creatures have no `roll` and are read from their text instead (see CreatureAttacks.swift).

/// What kind of action a stat block entry is.
public enum CreatureActionKind: String, CaseIterable, Codable, Hashable, Identifiable, Sendable {
    case attack
    case savingThrow
    case multiattack
    case other

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .attack: return "Attack"
        case .savingThrow: return "Saving throw"
        case .multiattack: return "Multiattack"
        case .other: return "Other"
        }
    }
}

/// Whether an attack hits things next to it or from a distance.
public enum AttackReach: String, CaseIterable, Codable, Hashable, Identifiable, Sendable {
    case melee
    case ranged

    public var id: String { rawValue }
    public var title: String { rawValue.capitalized }
}

/// One part of a multiattack: which action, and how many times.
public struct MultiattackStep: Codable, Hashable, Identifiable, Sendable {
    public var id: String { actionName }
    /// The name of another action of the same creature, e.g. "Claw".
    public var actionName: String
    public var count: Int

    public init(actionName: String, count: Int) {
        self.actionName = actionName
        self.count = count
    }
}

/// The numbers behind an action button. Only the fields for its `kind` are used.
public struct CreatureActionRoll: Codable, Hashable, Sendable {
    public var kind: CreatureActionKind

    // Attack
    /// Added to the d20. When `attackAbility` is set it's worked out from the creature (ability modifier plus
    /// proficiency bonus, see `Creature.withComputedAttackBonuses()`); otherwise it's the number set by hand.
    public var attackBonus: Int
    /// The ability the attack uses, e.g. Strength for a bite, Dexterity for a slash. Nil keeps `attackBonus` as
    /// typed (built-in creatures whose numbers don't follow the rule, and creatures made before the picker).
    public var attackAbility: Ability?
    public var reach: AttackReach
    /// "5 ft." for a melee reach, "80/320 ft." for a range.
    public var distance: String
    /// The closest a target can be, e.g. "10 ft." for a pounce that needs a run-up. Blank for none.
    public var minimumDistance: String
    /// "one target", "one creature".
    public var target: String

    // Attack and saving throw
    /// Dice and bonus, e.g. "1d6 + 2". Blank for none.
    public var damage: String
    /// e.g. "slashing"
    public var damageType: String
    /// An attack's extra damage, e.g. "2d6" fire. Blank for none.
    public var extraDamage: String
    public var extraDamageType: String

    // Saving throw
    public var saveDC: Int
    public var saveAbility: Ability
    /// Half damage on a successful save.
    public var halfOnSave: Bool

    // Attack
    /// What happens after an attack hits, written by the creator, e.g. "The target must succeed on a
    /// DC 15 Constitution saving throw or bleed for 1d3 damage at the start of each of its turns." Shown under the
    /// attack line, never instead of it. Blank for none.
    public var onHit: String
    /// Venom or bleed that the app applies on a hit (see Battles/HitEffects.swift). Nil for none.
    public var hitEffect: HitEffect?

    // Multiattack
    public var steps: [MultiattackStep]

    public init(kind: CreatureActionKind, attackBonus: Int = 2, attackAbility: Ability? = nil, reach: AttackReach = .melee,
                distance: String = "5 ft.", minimumDistance: String = "",
                target: String = "one target", damage: String = "1d6", damageType: String = "slashing",
                extraDamage: String = "", extraDamageType: String = "", saveDC: Int = 12, saveAbility: Ability = .dex,
                halfOnSave: Bool = true, onHit: String = "", hitEffect: HitEffect? = nil, steps: [MultiattackStep] = []) {
        self.kind = kind
        self.attackBonus = attackBonus
        self.attackAbility = attackAbility
        self.reach = reach
        self.distance = distance
        self.minimumDistance = minimumDistance
        self.target = target
        self.damage = damage
        self.damageType = damageType
        self.extraDamage = extraDamage
        self.extraDamageType = extraDamageType
        self.saveDC = saveDC
        self.saveAbility = saveAbility
        self.halfOnSave = halfOnSave
        self.onHit = onHit
        self.hitEffect = hitEffect
        self.steps = steps
    }

    private enum CodingKeys: String, CodingKey {
        case kind, attackBonus, attackAbility, reach, distance, minimumDistance, target, damage, damageType
        case extraDamage, extraDamageType, saveDC, saveAbility, halfOnSave, onHit, hitEffect, steps
    }

    /// Missing fields take their defaults, so later versions can add more.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let blank = CreatureActionRoll(kind: .other)
        kind = (try? c.decodeIfPresent(CreatureActionKind.self, forKey: .kind)) ?? .other
        attackBonus = try c.decodeIfPresent(Int.self, forKey: .attackBonus) ?? blank.attackBonus
        attackAbility = try? c.decodeIfPresent(Ability.self, forKey: .attackAbility)
        reach = (try? c.decodeIfPresent(AttackReach.self, forKey: .reach)) ?? blank.reach
        distance = try c.decodeIfPresent(String.self, forKey: .distance) ?? blank.distance
        minimumDistance = try c.decodeIfPresent(String.self, forKey: .minimumDistance) ?? ""
        target = try c.decodeIfPresent(String.self, forKey: .target) ?? blank.target
        damage = try c.decodeIfPresent(String.self, forKey: .damage) ?? ""
        damageType = try c.decodeIfPresent(String.self, forKey: .damageType) ?? ""
        extraDamage = try c.decodeIfPresent(String.self, forKey: .extraDamage) ?? ""
        extraDamageType = try c.decodeIfPresent(String.self, forKey: .extraDamageType) ?? ""
        saveDC = try c.decodeIfPresent(Int.self, forKey: .saveDC) ?? blank.saveDC
        saveAbility = (try? c.decodeIfPresent(Ability.self, forKey: .saveAbility)) ?? blank.saveAbility
        halfOnSave = try c.decodeIfPresent(Bool.self, forKey: .halfOnSave) ?? blank.halfOnSave
        onHit = try c.decodeIfPresent(String.self, forKey: .onHit) ?? ""
        hitEffect = try? c.decodeIfPresent(HitEffect.self, forKey: .hitEffect)
        steps = try c.decodeIfPresent([MultiattackStep].self, forKey: .steps) ?? []
    }

    /// A fresh action of a kind, with example numbers to change.
    public static func starter(_ kind: CreatureActionKind) -> CreatureActionRoll {
        switch kind {
        case .attack:
            return CreatureActionRoll(kind: .attack, attackBonus: 4, attackAbility: .str, damage: "1d6 + 2", damageType: "slashing")
        case .savingThrow:
            return CreatureActionRoll(kind: .savingThrow, damage: "2d6", damageType: "fire", saveDC: 12, saveAbility: .dex)
        case .multiattack:
            return CreatureActionRoll(kind: .multiattack, damage: "", damageType: "")
        case .other:
            return CreatureActionRoll(kind: .other, damage: "", damageType: "")
        }
    }

    // MARK: Dice

    /// The main damage, nil when blank or unreadable.
    public var damageDice: DamageDice? { Self.dice(damage) }
    public var extraDamageDice: DamageDice? { Self.dice(extraDamage) }

    private static func dice(_ text: String) -> DamageDice? {
        let trimmed = text.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty, let dice = DamageDice(trimmed), !dice.isZero else { return nil }
        return dice
    }

    /// Whether the damage fields can be read (blank is fine).
    public var damageIsReadable: Bool {
        let main = damage.trimmingCharacters(in: .whitespaces)
        let extra = extraDamage.trimmingCharacters(in: .whitespaces)
        return (main.isEmpty || DamageDice(main) != nil) && (extra.isEmpty || DamageDice(extra) != nil)
    }

    /// The average of some dice as a stat block prints it, rounded down: 1d6 + 2 is 5.
    public static func average(_ dice: DamageDice) -> Int {
        let doubled = dice.terms.reduce(0) { $0 + $1.count * ($1.sides + 1) } + 2 * dice.bonus
        return max(0, doubled / 2)
    }

    /// "5 (1d6 + 2) slashing damage", or "1 piercing damage" for a flat amount.
    private static func damagePhrase(_ dice: DamageDice, type: String) -> String {
        let type = type.trimmingCharacters(in: .whitespaces)
        let amount = dice.terms.isEmpty ? "\(dice.bonus)" : "\(average(dice)) (\(dice.text))"
        return type.isEmpty ? "\(amount) damage" : "\(amount) \(type) damage"
    }

    // MARK: Stat block text

    /// The stat block line these numbers make, e.g.
    /// "Melee Weapon Attack: +4 to hit, reach 5 ft., one target. Hit: 5 (1d6 + 2) slashing damage."
    /// Empty for an Other action (its text is written by hand).
    public var statBlockText: String {
        switch kind {
        case .attack:
            var reachText = reach == .melee ? "reach \(distance.trimmed)" : "range \(distance.trimmed)"
            if let minimum = minimumDistanceText { reachText += ", min \(minimum)" }
            var text = "\(reach.title) Weapon Attack: \(AbilityScores.signed(attackBonus)) to hit, \(reachText), \(target.trimmed.isEmpty ? "one target" : target.trimmed)."
            if let dice = damageDice {
                text += " Hit: " + Self.damagePhrase(dice, type: damageType)
                if let extra = extraDamageDice {
                    text += ", plus " + Self.damagePhrase(extra, type: extraDamageType)
                }
                text += "."
            }
            return text
        case .savingThrow:
            var text = "The target must make a DC \(saveDC) \(saveAbility.name) saving throw"
            if let dice = damageDice {
                text += ", taking " + Self.damagePhrase(dice, type: damageType) + " on a failed save"
                text += halfOnSave ? ", or half as much damage on a successful one." : "."
            } else {
                text += "."
            }
            return text
        case .multiattack:
            let used = steps.filter { $0.count > 0 }
            guard !used.isEmpty else { return "" }
            let total = used.reduce(0) { $0 + $1.count }
            let parts = used.map { "\($0.actionName) \(Self.times($0.count))" }
            let list = parts.count > 1 ? parts.dropLast().joined(separator: ", ") + " and " + parts.last! : parts[0]
            return "It makes \(total) attack\(total == 1 ? "" : "s"): \(list)."
        case .other:
            return ""
        }
    }

    /// "10 ft." for a minimum range typed as "10 ft." or just "10". Nil when blank.
    public var minimumDistanceText: String? {
        let typed = minimumDistance.trimmed
        guard !typed.isEmpty else { return nil }
        return typed.allSatisfy(\.isNumber) ? typed + " ft." : typed
    }

    /// "once", "twice", "3 times".
    static func times(_ count: Int) -> String {
        switch count {
        case 1: return "once"
        case 2: return "twice"
        default: return "\(count) times"
        }
    }
}

// MARK: - Keeping the text in step with the numbers

extension CreatureFeature {
    /// Changes the action's numbers. Its text is rewritten to match while it's blank or still the text the old
    /// numbers wrote; text the creator wrote themselves is kept (`textMatchesNumbers` turns false). An Other
    /// action keeps whatever text it has, since its text is all it is.
    public func withRoll(_ roll: CreatureActionRoll?) -> CreatureFeature {
        var feature = self
        let oldText = self.roll?.statBlockText ?? ""
        let current = description.trimmingCharacters(in: .whitespacesAndNewlines)
        feature.roll = roll
        if let roll, roll.kind != .other, current.isEmpty || current == oldText {
            feature.description = roll.statBlockText
        }
        return feature
    }

    /// False when the text no longer says what the numbers do, so the form can offer to rewrite it.
    public var textMatchesNumbers: Bool {
        guard let roll, roll.kind != .other else { return true }
        return description.trimmingCharacters(in: .whitespacesAndNewlines) == roll.statBlockText
    }

    /// Writes the text from the numbers, replacing what's there.
    public func rewritingText() -> CreatureFeature {
        guard let roll, roll.kind != .other else { return self }
        var feature = self
        feature.description = roll.statBlockText
        return feature
    }

    /// Whether this is an attack set up in the form: attacks always show the line their numbers make.
    var hasNumberedLine: Bool { roll?.kind == .attack }

    /// The main line the stat block shows: for an attack set up in the form, always the one its numbers make ("Melee Weapon Attack: +5 to hit, reach 5 ft., min 10 ft., one target. Hit: …"), so writing an
    /// after-effect can never hide it. Anything else shows its text.
    public var statBlockLine: String {
        guard hasNumberedLine, let roll else { return description.trimmed }
        return roll.statBlockText
    }

    /// What happens after a hit, shown under the attack line: the "On hit effect" box, or for creatures saved
    /// before that box existed, whatever was written in the text beyond the attack line.
    public var effectText: String {
        guard hasNumberedLine, let roll else { return "" }
        let typed = roll.onHit.trimmed
        if !typed.isEmpty { return typed }
        return Self.leftover(description.trimmed, after: roll)
    }

    /// The attack line with its effect underneath, as one text (what older app versions read too).
    public var displayText: String {
        [statBlockLine, effectText].filter { !$0.isEmpty }.joined(separator: "\n")
    }

    /// The part of a hand-written text that isn't the attack line: the rest after the line the numbers make, or
    /// after the "Hit: … damage." sentence of a printed line, otherwise the whole text.
    static func leftover(_ text: String, after roll: CreatureActionRoll) -> String {
        let line = roll.statBlockText
        guard !text.isEmpty, text != line else { return "" }
        if !line.isEmpty, text.hasPrefix(line) {
            return String(text.dropFirst(line.count)).trimmed
        }
        if roll.kind == .attack,
           let regex = try? NSRegularExpression(pattern: #"^.*?\bto hit\b.*?Hit:[^.]*\."#, options: [.dotMatchesLineSeparators]),
           let match = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
           let range = Range(match.range, in: text) {
            return String(text[range.upperBound...]).trimmed
        }
        return text
    }

    /// Moves an older creature's after-effect text into the "On hit effect" box, for the form.
    public func withEffectInItsOwnBox() -> CreatureFeature {
        guard hasNumberedLine, var roll, roll.onHit.trimmed.isEmpty else { return self }
        let effect = effectText
        guard !effect.isEmpty else { return self }
        roll.onHit = effect
        var feature = self
        feature.roll = roll
        feature.description = displayText
        return feature
    }

    /// Whether this is a Multiattack entry, set up or only written in its text.
    public var isMultiattack: Bool {
        if let roll { return roll.kind == .multiattack }
        return name.lowercased().hasPrefix("multiattack")
    }
}

// MARK: - Reading built-in actions into the form

extension CreatureActionRoll {
    /// Fills in the numbers of a stat block action that only has text (the built-in creatures), so the form can
    /// show and change them. `actionNames` are the creature's other actions, for a multiattack.
    public init(reading feature: CreatureFeature, actionNames: [String]) {
        if feature.isMultiattack {
            // One that can't be read stays as text, for the creator to set up by hand.
            if let steps = Self.multiattackSteps(in: feature.description, actionNames: actionNames) {
                self = .starter(.multiattack)
                self.steps = steps
            } else {
                self = .starter(.other)
            }
            return
        }
        guard let option = AttackOption(creatureAction: feature, index: 0) else {
            self = .starter(.other)
            return
        }
        let text = feature.description.replacingOccurrences(of: "−", with: "-")
        if let bonus = option.attackBonus {
            self = .starter(.attack)
            attackBonus = bonus
            // The creature fills in the ability its to-hit matches, if any (`withActionNumbersFilledIn`).
            attackAbility = nil
            reach = text.range(of: "Ranged", options: .caseInsensitive) != nil
                && text.range(of: "Melee", options: .caseInsensitive) == nil ? .ranged : .melee
            if let found = Self.firstGroup(#"(?:reach|range)\s+([\d/]+\s*ft\.)"#, in: text) { distance = found }
            if let found = Self.firstGroup(#"ft\.,\s*([^.]+?)\.\s*Hit:"#, in: text) { target = found }
        } else {
            self = .starter(.savingThrow)
            if let save = option.saveText,
               let dc = Self.firstGroup(#"DC\s+(\d+)"#, in: save).flatMap(Int.init) {
                saveDC = dc
                saveAbility = Ability.allCases.first { save.hasSuffix($0.name) } ?? .dex
            }
            halfOnSave = text.range(of: "half as much", options: .caseInsensitive) != nil
        }
        damage = option.damage?.text ?? ""
        damageType = option.damageType ?? ""
        extraDamage = ""
        extraDamageType = ""
    }

    private static let numberWords = ["one": 1, "two": 2, "three": 3, "four": 4, "five": 5, "six": 6,
                                      "seven": 7, "eight": 8, "nine": 9, "ten": 10]

    private static func number(_ word: String) -> Int? {
        numberWords[word] ?? Int(word)
    }

    /// Reads a Multiattack's text into which actions it uses, e.g. "The dragon makes three attacks: one with its
    /// bite and two with its claws." or "The aboleth makes three tentacle attacks." Only the first choice is read
    /// ("…or two with its longbow" is left out). Nil when it can't be matched to the creature's actions.
    public static func multiattackSteps(in rawText: String, actionNames: [String]) -> [MultiattackStep]? {
        let text = rawText.lowercased()
        let sentences = text.components(separatedBy: ". ")
        guard var sentence = sentences.first(where: { $0.contains("makes ") }) else { return nil }
        if let or = sentence.range(of: " or ") { sentence = String(sentence[..<or.lowerBound]) }
        sentence = sentence.trimmingCharacters(in: CharacterSet(charactersIn: ". "))
        let numberPattern = #"(one|two|three|four|five|six|seven|eight|nine|ten|\d+)"#

        var found: [(count: Int, name: String)] = []
        let listPattern = numberPattern + #" with (?:its|his|her|their) ([a-z' -]+?)(?=,| and |$)"#
        for groups in allGroups(listPattern, in: sentence) {
            guard let count = number(groups[0]) else { return nil }
            found.append((count, groups[1]))
        }
        let statedTotal = firstGroup("makes " + numberPattern, in: sentence).flatMap(number)
        if found.isEmpty {
            let simple = "makes " + numberPattern + #" (?:([a-z' -]+?) )?attacks?(?: with (?:its|his|her|their) ([a-z' -]+?))?$"#
            guard let groups = allGroups(simple, in: sentence).first, let count = number(groups[0]) else { return nil }
            let name = groups[2].isEmpty ? groups[1] : groups[2]
            guard !name.isEmpty else { return nil }
            found = [(count, name)]
        }
        if let statedTotal, statedTotal != found.reduce(0, { $0 + $1.count }) { return nil }

        var steps: [MultiattackStep] = []
        for (count, word) in found {
            guard let name = matchingAction(word, in: actionNames) else { return nil }
            if let index = steps.firstIndex(where: { $0.actionName == name }) {
                steps[index].count += count
            } else {
                steps.append(MultiattackStep(actionName: name, count: count))
            }
        }
        return steps.isEmpty ? nil : steps
    }

    /// The creature's action called `word`, ignoring case, plurals ("claws" is Claw) and brackets in the name.
    static func matchingAction(_ word: String, in names: [String]) -> String? {
        func base(_ text: String) -> String {
            var plain = text.lowercased()
            if let bracket = plain.firstIndex(of: "(") { plain = String(plain[..<bracket]) }
            return plain.trimmingCharacters(in: .whitespaces)
        }
        let wanted = base(word)
        let candidates = names.filter { !$0.lowercased().hasPrefix("multiattack") }
        for name in candidates {
            let have = base(name)
            if have == wanted || have + "s" == wanted || wanted + "s" == have || have + "es" == wanted || wanted + "es" == have {
                return name
            }
        }
        return nil
    }

    private static func firstGroup(_ pattern: String, in text: String) -> String? {
        allGroups(pattern, in: text).first?.first.flatMap { $0.isEmpty ? nil : $0 }
    }

    /// Every match's capture groups (an empty string for a group that didn't take part).
    private static func allGroups(_ pattern: String, in text: String) -> [[String]] {
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else { return [] }
        return regex.matches(in: text, range: NSRange(text.startIndex..., in: text)).map { match in
            (1..<match.numberOfRanges).map { index in
                Range(match.range(at: index), in: text).map { String(text[$0]) } ?? ""
            }
        }
    }
}

extension Creature {
    /// The creature with every action's numbers filled in from its text, for the form. A multiattack that names
    /// something that isn't an attack button stays as text.
    public func withActionNumbersFilledIn() -> Creature {
        var creature = self
        let names = actions.map(\.name)
        creature.actions = actions.map { feature in
            guard feature.roll == nil else { return feature }
            var copy = feature
            copy.roll = CreatureActionRoll(reading: feature, actionNames: names)
            return copy
        }
        let attackNames = Set(creature.attackOptions.map { $0.name.lowercased() })
        for index in creature.actions.indices {
            guard let roll = creature.actions[index].roll, roll.kind == .multiattack,
                  !roll.steps.allSatisfy({ attackNames.contains($0.actionName.lowercased()) }) else { continue }
            creature.actions[index].roll = .starter(.other)
        }
        for index in creature.actions.indices {
            // Attacks made before the ability picker get the ability their to-hit already matches.
            if var roll = creature.actions[index].roll, roll.kind == .attack, roll.attackAbility == nil,
               let ability = creature.abilityMatching(attackBonus: roll.attackBonus) {
                roll.attackAbility = ability
                creature.actions[index].roll = roll
            }
            creature.actions[index] = creature.actions[index].withEffectInItsOwnBox()
        }
        return creature
    }

    /// The to-hit an attack using `ability` has: its modifier plus the proficiency bonus.
    public func attackBonus(using ability: Ability) -> Int {
        abilities.modifier(ability) + proficiencyBonus
    }

    /// The ability whose modifier plus proficiency bonus makes this to-hit, Strength first. Nil when none does.
    public func abilityMatching(attackBonus: Int) -> Ability? {
        let order: [Ability] = [.str, .dex] + Ability.allCases.filter { $0 != .str && $0 != .dex }
        return order.first { self.attackBonus(using: $0) == attackBonus }
    }

    /// Works out the to-hit of every attack that uses an ability, after the abilities or challenge rating change.
    public func withComputedAttackBonuses() -> Creature {
        var creature = self
        creature.actions = actions.map { feature in
            guard var roll = feature.roll, roll.kind == .attack, let ability = roll.attackAbility else { return feature }
            let bonus = attackBonus(using: ability)
            guard roll.attackBonus != bonus else { return feature }
            roll.attackBonus = bonus
            return feature.withRoll(roll)
        }
        return creature
    }

    /// Undoes `withActionNumbersFilledIn` for actions the creator didn't touch, so saving a built-in creature
    /// without changes leaves it as it was.
    public func droppingUntouchedActionNumbers(original: Creature?) -> Creature {
        guard let original else { return self }
        let filled = original.withActionNumbersFilledIn()
        var creature = self
        creature.actions = actions.map { feature in
            guard let index = filled.actions.firstIndex(of: feature), original.actions.indices.contains(index),
                  original.actions[index].roll == nil else { return feature }
            return original.actions[index]
        }
        return creature
    }
}

// MARK: - Buttons in a fight

/// A multiattack the DM can press to roll every attack in it.
public struct CreatureMultiattack: Identifiable, Hashable, Sendable {
    public let id: String
    /// e.g. "Multiattack"
    public let name: String
    /// Each attack in order, repeated: Bite, Claw, Claw.
    public let attacks: [AttackOption]

    public init(id: String, name: String, attacks: [AttackOption]) {
        self.id = id
        self.name = name
        self.attacks = attacks
    }

    /// "Bite, Claw × 2"
    public var summary: String {
        var parts: [(String, Int)] = []
        for attack in attacks {
            if let index = parts.firstIndex(where: { $0.0 == attack.name }) {
                parts[index].1 += 1
            } else {
                parts.append((attack.name, 1))
            }
        }
        return parts.map { $0.1 == 1 ? $0.0 : "\($0.0) × \($0.1)" }.joined(separator: ", ")
    }

    /// Rolls every attack, each with its own advantage or disadvantage (missing modes roll normally).
    public func roll(modes: [RollMode], using roller: DiceRoller) -> [AttackResult] {
        attacks.enumerated().map { index, attack in
            attack.roll(mode: modes.indices.contains(index) ? modes[index] : .normal, using: roller)
        }
    }

    /// The text for the DM's screen and the party chat: a heading, then each attack.
    public static func chatText(_ results: [AttackResult], characterName: String, name: String = "Multiattack") -> String {
        let header = "⚔️ \(characterName) uses \(name)"
        let parts = results.map { $0.chatText(characterName: characterName) }
        return ([header] + parts).joined(separator: "\n\n")
    }
}

extension AttackOption {
    /// An action set up in the creature form. Nil for multiattacks, Other actions and saves with no damage.
    public init?(creatureAction feature: CreatureFeature, roll: CreatureActionRoll, index: Int) {
        let id = "creature-\(index)-\(feature.name)"
        switch roll.kind {
        case .attack:
            var damage = roll.damageDice
            var types: [String] = []
            if damage != nil, !roll.damageType.trimmed.isEmpty { types.append(roll.damageType.trimmed) }
            if let extra = roll.extraDamageDice {
                damage = damage.map { $0.adding(extra) } ?? extra
                if !roll.extraDamageType.trimmed.isEmpty { types.append(roll.extraDamageType.trimmed) }
            }
            let effects = [feature.effectText, feature.hitEffect?.summary ?? ""].filter { !$0.isEmpty }
            self.init(id: id, name: feature.name, attackBonus: roll.attackBonus, damage: damage,
                      damageType: types.isEmpty ? nil : types.joined(separator: " + "),
                      effect: effects.isEmpty ? nil : effects.joined(separator: "\n"))
        case .savingThrow:
            guard let damage = roll.damageDice else { return nil }
            self.init(id: id, name: feature.name, attackBonus: nil,
                      saveText: "DC \(roll.saveDC) \(roll.saveAbility.name)", damage: damage,
                      damageType: roll.damageType.trimmed.isEmpty ? nil : roll.damageType.trimmed,
                      notes: roll.halfOnSave ? ["Half damage on a successful save"] : [])
        case .multiattack, .other:
            return nil
        }
    }
}

extension Creature {
    /// What the creature adds to its initiative roll: the number set in the form, otherwise its Dexterity modifier.
    public var initiativeBonus: Int {
        initiativeModifier ?? abilities.modifier(.dex)
    }

    /// The creature's multiattacks that can be pressed to roll all of their attacks.
    public var multiattacks: [CreatureMultiattack] {
        let options = attackOptions
        let names = actions.map(\.name)
        return actions.enumerated().compactMap { index, feature -> CreatureMultiattack? in
            guard feature.isMultiattack else { return nil }
            let steps: [MultiattackStep]?
            if let roll = feature.roll {
                steps = roll.steps
            } else {
                steps = CreatureActionRoll.multiattackSteps(in: feature.description, actionNames: names)
            }
            guard let steps, !steps.isEmpty else { return nil }
            var attacks: [AttackOption] = []
            for step in steps where step.count > 0 {
                guard let option = options.first(where: { $0.name.caseInsensitiveCompare(step.actionName) == .orderedSame })
                else { return nil }
                attacks += Array(repeating: option, count: step.count)
            }
            guard !attacks.isEmpty else { return nil }
            return CreatureMultiattack(id: "multiattack-\(index)-\(feature.name)", name: feature.name, attacks: attacks)
        }
    }
}
