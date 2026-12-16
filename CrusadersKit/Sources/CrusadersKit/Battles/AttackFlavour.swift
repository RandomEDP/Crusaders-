import Foundation

/// How a creature's attack on a target turned out, worked out from its roll and the target's AC.
public enum AttackOutcome: Hashable, Sendable {
    /// `margin` is how far short of the AC the roll fell (nil when the DM called it, or on a natural 1).
    case miss(margin: Int?, fumble: Bool)
    /// `hitPointsBefore` is what the target had before the hit (nil when the app doesn't know).
    case hit(damage: Int, hitPointsBefore: Int?, critical: Bool)

    public var isHit: Bool {
        if case .hit = self { return true }
        return false
    }

    /// Hit or miss for an attack roll against `armorClass`. A natural 20 always hits and a natural 1 always misses.
    /// Nil for an attack that forces a saving throw (nothing to compare), or when the AC isn't known and the DM
    /// didn't say (`calledHit` nil).
    public static func of(_ result: AttackResult, armorClass: Int?, hitPointsBefore: Int?,
                          calledHit: Bool? = nil) -> AttackOutcome? {
        guard let toHit = result.toHit else { return nil }
        let damage = max(0, result.damage?.total ?? 0)
        if toHit.isFumble { return .miss(margin: nil, fumble: true) }
        if toHit.isCritical { return .hit(damage: damage, hitPointsBefore: hitPointsBefore, critical: true) }
        if let armorClass {
            return toHit.total >= armorClass
                ? .hit(damage: damage, hitPointsBefore: hitPointsBefore, critical: false)
                : .miss(margin: armorClass - toHit.total, fumble: false)
        }
        guard let calledHit else { return nil }
        return calledHit ? .hit(damage: damage, hitPointsBefore: hitPointsBefore, critical: false)
            : .miss(margin: nil, fumble: false)
    }
}

/// Words for the party chat describing an attack, with no numbers at all (Spino's rule, for role play): how badly
/// a miss missed, and how hard a hit landed compared with the target's hit points, worded for the weapon or the
/// damage type. e.g. "Goblin's scimitar glances off Thorin's armour." or "Wolf's bite tears into Thorin."
public enum AttackFlavour {
    /// What sort of attack it is, for the wording.
    public enum Style: Hashable, Sendable {
        case blade, point, blunt, natural, ranged
        /// Fire, cold, lightning and the other non-weapon damage types, e.g. element("fire").
        case element(String)
        case generic
    }

    /// How badly a miss missed.
    public enum MissTier: Hashable, Sendable, CaseIterable {
        /// 6 or more under the AC, or a natural 1: "swings wildly".
        case wild
        case plain
        /// 1 or 2 under the AC: "glances off the armour".
        case close
    }

    /// How hard a hit landed, from the damage as a share of the target's hit points.
    public enum HitTier: Hashable, Sendable, CaseIterable, Comparable {
        /// Under a tenth of its hit points: "scratches".
        case scratch
        /// A tenth to a quarter.
        case light
        /// A quarter to a half.
        case solid
        /// Half or more: "runs through".
        case heavy
        /// Takes it to 0.
        case felled
    }

    // MARK: Working out the style and tiers

    private static let rangedWords = ["crossbow", "bow", "sling", "dart", "blowgun", "arrow", "bolt", "spit"]
    private static let naturalWords = ["bite", "claw", "talon", "beak", "gore", "horn", "tusk", "sting", "tentacle",
                                       "pincer", "fang", "mandible"]
    private static let bladeWords = ["sword", "scimitar", "sabre", "saber", "axe", "dagger", "knife", "sickle",
                                     "scythe", "glaive", "halberd", "cleaver", "blade", "katana", "machete", "kukri"]
    private static let pointWords = ["spear", "pike", "lance", "trident", "rapier", "javelin", "pick", "stiletto"]
    private static let bluntWords = ["club", "mace", "hammer", "maul", "flail", "morningstar", "staff", "fist",
                                     "unarmed", "slam", "punch", "kick", "tail", "headbutt", "hoof", "hooves", "stomp",
                                     "ram", "smash", "crush"]

    /// The style of an attack: from a weapon or body part in its name ("Scimitar", "Bite"), otherwise from its
    /// damage type ("slashing" reads like a blade, "fire" like fire).
    public static func style(attackName: String, damageType: String?) -> Style {
        let words = attackName.lowercased()
        if rangedWords.contains(where: { words.contains($0) }) { return .ranged }
        if naturalWords.contains(where: { words.contains($0) }) { return .natural }
        if bladeWords.contains(where: { words.contains($0) }) { return .blade }
        if pointWords.contains(where: { words.contains($0) }) { return .point }
        if bluntWords.contains(where: { words.contains($0) }) { return .blunt }
        let type = firstType(damageType)
        switch type {
        case "slashing"?: return .blade
        case "piercing"?: return .point
        case "bludgeoning"?: return .blunt
        case let other? where !other.isEmpty: return .element(other)
        default: return .generic
        }
    }

    /// "piercing + poison" → "piercing".
    private static func firstType(_ damageType: String?) -> String? {
        guard let damageType else { return nil }
        let first = damageType.lowercased().split(whereSeparator: { "+,/".contains($0) }).first
        return first.map { $0.trimmingCharacters(in: .whitespaces) }
    }

    public static func missTier(margin: Int?, fumble: Bool) -> MissTier {
        if fumble { return .wild }
        guard let margin else { return .plain }
        if margin >= 6 { return .wild }
        if margin <= 2 { return .close }
        return .plain
    }

    /// From the damage against what the target had. Without its hit points, from the damage alone.
    public static func hitTier(damage: Int, hitPointsBefore: Int?) -> HitTier {
        if let before = hitPointsBefore, before > 0 {
            if damage >= before { return .felled }
            let share = Double(damage) / Double(before)
            if share >= 0.5 { return .heavy }
            if share >= 0.25 { return .solid }
            if share >= 0.1 { return .light }
            return .scratch
        }
        switch damage {
        case ..<4: return .scratch
        case ..<8: return .light
        case ..<15: return .solid
        default: return .heavy
        }
    }

    // MARK: The words

    /// One line for the party chat. `pick(n)` chooses one of `n` ways of saying it (random in the app; tests fix it).
    public static func line(attacker: String, attackName: String, damageType: String?, target: String,
                            outcome: AttackOutcome, pick: (Int) -> Int = { Int.random(in: 0..<max(1, $0)) }) -> String {
        let style = style(attackName: attackName, damageType: damageType)
        let templates: [String]
        var opening = ""
        switch outcome {
        case .miss(let margin, let fumble):
            let tier = missTier(margin: margin, fumble: fumble)
            templates = fumble ? fumbleLines(style) : missLines(style, tier)
        case .hit(let damage, let before, let critical):
            templates = hitLines(style, hitTier(damage: damage, hitPointsBefore: before))
            if critical { opening = criticalOpenings[clamped(pick(criticalOpenings.count), criticalOpenings.count)] + " " }
        }
        let template = templates[clamped(pick(templates.count), templates.count)]
        let text = fill(template, attacker: attacker, weapon: weaponWord(attackName), target: target, style: style)
        return "⚔️ " + opening + capitalisedFirst(text)
    }

    private static func clamped(_ index: Int, _ count: Int) -> Int { min(max(0, index), max(0, count - 1)) }

    private static let criticalOpenings = ["A perfect strike!", "A devastating blow!", "Right where it hurts!"]

    /// "Longsword (Two-Handed)" → "longsword".
    static func weaponWord(_ attackName: String) -> String {
        var name = attackName
        if let paren = name.firstIndex(of: "(") { name = String(name[..<paren]) }
        name = name.trimmingCharacters(in: .whitespaces)
        return name.isEmpty ? "attack" : name.lowercased()
    }

    /// What a ranged attack fires, for "an arrow from…".
    static func projectile(_ weapon: String) -> String {
        if weapon.contains("crossbow") || weapon.contains("bolt") { return "bolt" }
        if weapon.contains("bow") || weapon.contains("arrow") { return "arrow" }
        if weapon.contains("sling") { return "stone" }
        if weapon.contains("dart") || weapon.contains("blowgun") { return "dart" }
        if weapon.contains("spit") { return "glob" }
        return "shot"
    }

    /// "Goblin's", "Marcus'".
    static func possessive(_ name: String) -> String {
        name.hasSuffix("s") ? name + "'" : name + "'s"
    }

    private static func capitalisedFirst(_ text: String) -> String {
        guard let first = text.first else { return text }
        return first.uppercased() + text.dropFirst()
    }

    /// Fills in {A} attacker, {A's} attacker's, {T} target, {T's} target's, {W} weapon, {P} projectile, and the
    /// element's own words {hurts} (a light hit), {wounds} (a heavy one) and {element} (e.g. "the flames").
    private static func fill(_ template: String, attacker: String, weapon: String, target: String, style: Style) -> String {
        var text = template
            .replacingOccurrences(of: "{A's}", with: possessive(attacker))
            .replacingOccurrences(of: "{T's}", with: possessive(target))
            .replacingOccurrences(of: "{A}", with: attacker)
            .replacingOccurrences(of: "{T}", with: target)
            .replacingOccurrences(of: "{W}", with: weapon)
            .replacingOccurrences(of: "{P}", with: projectile(weapon))
        if case .element(let type) = style {
            let words = elementWords[type] ?? defaultElementWords
            text = text.replacingOccurrences(of: "{hurts}", with: words.light)
                .replacingOccurrences(of: "{wounds}", with: words.heavy)
                .replacingOccurrences(of: "{element}", with: words.name)
        }
        return text
    }

    private struct ElementWords {
        /// A verb for a light hit, e.g. "singes".
        let light: String
        /// A verb for a heavy hit, e.g. "engulfs".
        let heavy: String
        /// What it is, e.g. "the flames".
        let name: String
    }

    private static let defaultElementWords = ElementWords(light: "stings", heavy: "blasts", name: "the magic")
    private static let elementWords: [String: ElementWords] = [
        "fire": ElementWords(light: "singes", heavy: "engulfs", name: "the flames"),
        "cold": ElementWords(light: "nips at", heavy: "freezes", name: "the frost"),
        "lightning": ElementWords(light: "stings", heavy: "blasts", name: "the lightning"),
        "acid": ElementWords(light: "spatters", heavy: "eats deep into", name: "the acid"),
        "poison": ElementWords(light: "sickens", heavy: "floods", name: "the venom"),
        "necrotic": ElementWords(light: "withers", heavy: "drains the life from", name: "the dark magic"),
        "radiant": ElementWords(light: "sears", heavy: "burns through", name: "the blinding light"),
        "thunder": ElementWords(light: "jolts", heavy: "batters", name: "the thunder"),
        "psychic": ElementWords(light: "unsettles", heavy: "tears through the mind of", name: "the psychic assault"),
        "force": ElementWords(light: "jolts", heavy: "hammers", name: "the force"),
        "aqua": ElementWords(light: "splashes", heavy: "crashes over", name: "the water"),
        "botanic": ElementWords(light: "lashes", heavy: "entangles and crushes", name: "the thorny vines"),
        "demonic": ElementWords(light: "scorches", heavy: "sears", name: "the hellish power"),
        "divine": ElementWords(light: "stings", heavy: "smites", name: "the holy power"),
        "rock": ElementWords(light: "pelts", heavy: "crushes", name: "the stone"),
        "wind": ElementWords(light: "buffets", heavy: "hurls back", name: "the howling gust"),
    ]

    private static func fumbleLines(_ style: Style) -> [String] {
        switch style {
        case .ranged:
            return ["{A} fumbles the {W}, and the {P} clatters to the ground nowhere near {T}.",
                    "{A's} {P} flies off into the distance, nowhere near {T}."]
        case .element:
            return ["{A's} {W} fizzles out before it gets anywhere near {T}.",
                    "{A} loses control of the {W}, and {element} goes nowhere near {T}."]
        default:
            return ["{A} stumbles, and the {W} hits nothing but dirt.",
                    "{A} overreaches with the {W} and nearly falls over. {T} isn't touched.",
                    "{A} swings wildly at {T} and hits nothing but air."]
        }
    }

    private static func missLines(_ style: Style, _ tier: MissTier) -> [String] {
        switch (style, tier) {
        case (.ranged, .wild):
            return ["{A's} {P} goes wide of {T}, nowhere close.",
                    "{A} looses a {P} at {T} and it sails off over their head."]
        case (.ranged, .plain):
            return ["{A's} {P} whistles past {T}.", "{T} ducks, and {A's} {P} flies on by."]
        case (.ranged, .close):
            return ["{A's} {P} glances off {T's} armour.", "{A's} {P} thuds into {T's} armour and drops away harmlessly."]
        case (.element, .wild):
            return ["{A's} {W} goes wide of {T}, nowhere near the mark.",
                    "{A} lets loose the {W}, but {element} misses {T} by a mile."]
        case (.element, .plain):
            return ["{T} dodges {A's} {W}.", "{element} from {A's} {W} rushes past {T}."]
        case (.element, .close):
            return ["{T} twists away from {A's} {W} just in time.",
                    "{element} from {A's} {W} washes over {T's} armour without harm."]
        case (.natural, .wild):
            return ["{A} lunges at {T} with its {W} and snaps at empty air.",
                    "{A} goes for {T} with its {W} but misses wildly."]
        case (.natural, .plain):
            return ["{T} pulls back from {A's} {W}.", "{A's} {W} misses {T}."]
        case (.natural, .close):
            return ["{A's} {W} scrapes harmlessly across {T's} armour.",
                    "{A's} {W} glances off {T's} armour."]
        case (_, .wild):
            return ["{A} swings wildly at {T} and hits nothing but air.",
                    "{A's} {W} goes nowhere near {T}.",
                    "{A} flails at {T} with the {W}, far off the mark."]
        case (.blunt, .close):
            return ["{A's} {W} clangs off {T's} armour.", "{T} takes {A's} {W} on the armour, and it bounces off."]
        case (_, .close):
            return ["{A's} {W} glances off {T's} armour.", "{T} turns {A's} {W} aside at the last moment.",
                    "{A's} {W} skids off {T's} armour."]
        case (_, .plain):
            return ["{T} sidesteps {A's} {W}.", "{A's} {W} misses {T}.", "{T} ducks under {A's} {W}."]
        }
    }

    private static func hitLines(_ style: Style, _ tier: HitTier) -> [String] {
        switch (style, tier) {
        // Blades
        case (.blade, .scratch): return ["{A's} {W} leaves a shallow scratch on {T}.", "{A's} {W} nicks {T}."]
        case (.blade, .light): return ["{A's} {W} cuts {T}.", "{A's} {W} slices across {T's} arm."]
        case (.blade, .solid): return ["{A's} {W} bites deep into {T}.", "{A's} {W} opens a nasty gash on {T}."]
        case (.blade, .heavy): return ["{A's} {W} carves a terrible wound across {T}.", "{A's} {W} hacks into {T} with brutal force."]
        case (.blade, .felled): return ["{A's} {W} cuts {T} down.", "{A's} {W} strikes {T}, and {T} falls."]
        // Points
        case (.point, .scratch): return ["{A's} {W} pricks {T}.", "{A's} {W} grazes {T}."]
        case (.point, .light): return ["{A's} {W} jabs into {T}.", "{A's} {W} pierces {T's} side."]
        case (.point, .solid): return ["{A's} {W} sinks deep into {T}.", "{A's} {W} punches through {T's} guard."]
        case (.point, .heavy): return ["{A's} {W} runs {T} through.", "{A's} {W} skewers {T}."]
        case (.point, .felled): return ["{A's} {W} runs {T} through, and {T} falls.", "{A's} {W} pins {T} to the ground."]
        // Blunt
        case (.blunt, .scratch): return ["{A's} {W} glances {T} with a dull thud.", "{A's} {W} clips {T}."]
        case (.blunt, .light): return ["{A's} {W} thumps into {T}.", "{A's} {W} bruises {T}."]
        case (.blunt, .solid): return ["{A's} {W} slams into {T} with a crunch.", "{A's} {W} knocks the wind out of {T}."]
        case (.blunt, .heavy): return ["{A's} {W} smashes into {T}, and bones crack.", "{A's} {W} sends {T} reeling."]
        case (.blunt, .felled): return ["{A's} {W} batters {T} to the ground.", "{A's} {W} crashes down and {T} drops."]
        // Natural weapons
        case (.natural, .scratch): return ["{A's} {W} scratches {T}.", "{A's} {W} catches {T}, barely."]
        case (.natural, .light): return ["{A's} {W} rakes {T}.", "{A} catches {T} with its {W}."]
        case (.natural, .solid): return ["{A} sinks its {W} into {T}.", "{A's} {W} tears a chunk out of {T}."]
        case (.natural, .heavy): return ["{A's} {W} tears into {T} savagely.", "{A} mauls {T} with its {W}."]
        case (.natural, .felled): return ["{A's} {W} drags {T} to the ground.", "{A} brings {T} down with its {W}."]
        // Ranged
        case (.ranged, .scratch): return ["{A's} {P} grazes {T}.", "{A's} {P} nicks {T} as it flies past."]
        case (.ranged, .light): return ["{A's} {P} strikes {T}.", "{A's} {P} lodges in {T's} shoulder."]
        case (.ranged, .solid): return ["{A's} {P} strikes {T} squarely.", "{A's} {P} thuds deep into {T}."]
        case (.ranged, .heavy): return ["{A's} {P} buries itself deep in {T}.", "{A's} {P} punches clean through {T's} armour."]
        case (.ranged, .felled): return ["{A's} {P} drops {T}.", "{A's} {P} finds its mark, and {T} falls."]
        // Fire, cold and the rest
        case (.element, .scratch): return ["{A's} {W} barely {hurts} {T}.", "{element} from {A's} {W} brushes {T}."]
        case (.element, .light): return ["{A's} {W} {hurts} {T}.", "{element} from {A's} {W} catches {T}."]
        case (.element, .solid): return ["{A's} {W} {wounds} {T}.", "{element} from {A's} {W} hits {T} hard."]
        case (.element, .heavy): return ["{A's} {W} {wounds} {T}, who staggers.", "{element} from {A's} {W} overwhelms {T}."]
        case (.element, .felled): return ["{A's} {W} {wounds} {T}, and {T} falls.", "{T} falls to {element} from {A's} {W}."]
        // Anything else
        case (_, .scratch): return ["{A's} {W} barely touches {T}.", "{A's} {W} scratches {T}."]
        case (_, .light): return ["{A's} {W} hits {T}.", "{A's} {W} catches {T}."]
        case (_, .solid): return ["{A's} {W} hits {T} hard.", "{A's} {W} lands a solid blow on {T}."]
        case (_, .heavy): return ["{A's} {W} strikes {T} with terrible force.", "{A's} {W} leaves {T} badly hurt."]
        case (_, .felled): return ["{A's} {W} strikes {T} down.", "{T} falls to {A's} {W}."]
        }
    }
}

/// One creature attack against a target, for the DM's screen and the party chat.
public struct TargetedAttack: Hashable, Sendable {
    public let result: AttackResult
    public let outcome: AttackOutcome?
    /// The words for the party chat (no numbers). Nil when there's nothing to describe (a saving-throw attack).
    public let flavour: String?
}

extension AttackFlavour {
    /// Describes each attack of a creature's turn against one target, keeping track of the hit points the target has
    /// left between attacks (a second claw after a heavy bite can fell it). `calledHits` are the DM's answers when the
    /// target's AC isn't known, one per attack roll.
    public static func describe(_ results: [AttackResult], attacker: String, target: String, armorClass: Int?,
                                hitPoints: Int?, calledHits: [Bool] = [],
                                pick: (Int) -> Int = { Int.random(in: 0..<max(1, $0)) }) -> [TargetedAttack] {
        var left = hitPoints
        var answers = calledHits[...]
        return results.map { result in
            let called: Bool? = (armorClass == nil && result.toHit != nil) ? answers.popFirst() : nil
            guard let outcome = AttackOutcome.of(result, armorClass: armorClass, hitPointsBefore: left, calledHit: called) else {
                return TargetedAttack(result: result, outcome: nil, flavour: nil)
            }
            let text = line(attacker: attacker, attackName: result.attack.name, damageType: result.attack.damageType,
                            target: target, outcome: outcome, pick: pick)
            if case .hit(let damage, _, _) = outcome, let before = left { left = max(0, before - damage) }
            return TargetedAttack(result: result, outcome: outcome, flavour: text)
        }
    }

    /// The DM's private summary with the numbers, e.g. "Hit Thorin (AC 15): 7 slashing" or "Missed Thorin (AC 15)".
    public static func dungeonMasterLine(_ attack: TargetedAttack, target: String, armorClass: Int?) -> String? {
        guard let outcome = attack.outcome else { return nil }
        let ac = armorClass.map { " (AC \($0))" } ?? ""
        switch outcome {
        case .miss: return "→ Missed \(target)\(ac)"
        case .hit(let damage, _, let critical):
            let type = attack.result.attack.damageType.map { " \($0)" } ?? ""
            return "→ \(critical ? "Critical hit on" : "Hit") \(target)\(ac): \(damage)\(type)"
        }
    }

    /// The damage the hits did in all, for the DM's Deal damage button.
    public static func totalDamage(_ attacks: [TargetedAttack]) -> Int {
        attacks.reduce(0) { total, attack in
            if case .hit(let damage, _, _) = attack.outcome { return total + damage }
            return total
        }
    }
}
