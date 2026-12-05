import Foundation

// Effects that take hold when a creature's attack hits, so the DM doesn't have to work them out by hand:
// - Venom: a saving throw (or none), poison damage on a failure (half on a success if the creator ticks it) and
//   the Poisoned condition for some rounds.
// - Bleed: a saving throw (or none), then damage at the start of each of the target's turns, for some turns or
//   until it's healed. The app deals it when the DM presses Next turn.
// The creator sets one up on an attack in the creature form (`CreatureActionRoll.hitEffect`). In a fight the DM
// presses "Hit: apply …" under the attack, picks who it hit and whether they made the save. Everything is
// stored as combat events, so iCloud needs no new record type.

/// What an attack does on a hit, on top of its damage.
public enum HitEffectKind: String, CaseIterable, Codable, Hashable, Identifiable, Sendable {
    case venom
    case bleed

    public var id: String { rawValue }
    public var title: String { rawValue.capitalized }
}

/// An effect set up on an attack in the creature form. Only the fields for its `kind` are used.
public struct HitEffect: Codable, Hashable, Sendable {
    public var kind: HitEffectKind
    /// The save that stops it. Nil: no save, it always takes hold on a hit.
    public var saveDC: Int?
    public var saveAbility: Ability
    /// Venom: damage on a failed save. Bleed: damage at the start of each of the target's turns. e.g. "1d4".
    public var damage: String
    /// e.g. "poison". Blank for none.
    public var damageType: String
    /// Venom: half damage on a successful save (no Poisoned either way on a success).
    public var halfOnSave: Bool
    /// Venom: rounds of Poisoned on a failed save. 0 for none.
    public var poisonedRounds: Int
    /// Bleed: how many of the target's turns it bleeds. Nil: until it's healed or the DM stops it.
    public var turns: Int?
    /// Bleed: any healing stops it.
    public var endsOnHealing: Bool

    public init(kind: HitEffectKind, saveDC: Int? = 12, saveAbility: Ability = .con, damage: String = "",
                damageType: String = "", halfOnSave: Bool = true, poisonedRounds: Int = 10, turns: Int? = nil,
                endsOnHealing: Bool = true) {
        self.kind = kind
        self.saveDC = saveDC
        self.saveAbility = saveAbility
        self.damage = damage
        self.damageType = damageType
        self.halfOnSave = halfOnSave
        self.poisonedRounds = poisonedRounds
        self.turns = turns
        self.endsOnHealing = endsOnHealing
    }

    /// A fresh effect with example numbers to change.
    public static func starter(_ kind: HitEffectKind) -> HitEffect {
        switch kind {
        case .venom:
            return HitEffect(kind: .venom, saveDC: 11, saveAbility: .con, damage: "2d8", damageType: "poison",
                             halfOnSave: true, poisonedRounds: 10)
        case .bleed:
            return HitEffect(kind: .bleed, saveDC: 12, saveAbility: .con, damage: "1d4", damageType: "",
                             halfOnSave: false, poisonedRounds: 0, turns: nil, endsOnHealing: true)
        }
    }

    private enum CodingKeys: String, CodingKey {
        case kind, saveDC, saveAbility, damage, damageType, halfOnSave, poisonedRounds, turns, endsOnHealing
    }

    /// Missing fields take their defaults, so later versions can add more.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        kind = (try? c.decodeIfPresent(HitEffectKind.self, forKey: .kind)) ?? .venom
        saveDC = try c.decodeIfPresent(Int.self, forKey: .saveDC)
        saveAbility = (try? c.decodeIfPresent(Ability.self, forKey: .saveAbility)) ?? .con
        damage = try c.decodeIfPresent(String.self, forKey: .damage) ?? ""
        damageType = try c.decodeIfPresent(String.self, forKey: .damageType) ?? ""
        halfOnSave = try c.decodeIfPresent(Bool.self, forKey: .halfOnSave) ?? (kind == .venom)
        poisonedRounds = try c.decodeIfPresent(Int.self, forKey: .poisonedRounds) ?? 0
        turns = try c.decodeIfPresent(Int.self, forKey: .turns)
        endsOnHealing = try c.decodeIfPresent(Bool.self, forKey: .endsOnHealing) ?? true
    }

    /// Rounds and turns the form accepts (600 rounds is an hour).
    public static let roundsRange = 1...600
    public static let saveDCRange = 1...30

    /// The damage dice, nil when blank or unreadable.
    public var damageDice: DamageDice? {
        let trimmed = damage.trimmed
        guard !trimmed.isEmpty, let dice = DamageDice(trimmed), !dice.isZero else { return nil }
        return dice
    }

    /// Whether the damage can be read (blank is fine for venom that only poisons).
    public var damageIsReadable: Bool {
        damage.trimmed.isEmpty || DamageDice(damage.trimmed) != nil
    }

    /// Whether it does anything: venom needs damage or Poisoned, bleed needs damage.
    public var isUsable: Bool {
        switch kind {
        case .venom: return damageDice != nil || poisonedRounds > 0
        case .bleed: return damageDice != nil
        }
    }

    /// "DC 11 Constitution save", or nil with no save.
    public var saveText: String? {
        saveDC.map { "DC \($0) \(saveAbility.name) save" }
    }

    /// "9 (2d8) poison damage"
    private var damagePhrase: String? {
        guard let dice = damageDice else { return nil }
        let amount = dice.terms.isEmpty ? "\(dice.bonus)" : "\(CreatureActionRoll.average(dice)) (\(dice.text))"
        let type = damageType.trimmed
        return type.isEmpty ? "\(amount) damage" : "\(amount) \(type) damage"
    }

    /// "10 rounds", "1 round"
    static func rounds(_ count: Int, unit: String = "round") -> String {
        count == 1 ? "1 \(unit)" : "\(count) \(unit)s"
    }

    /// What it does, for the stat block and the roll, e.g.
    /// "Venom: DC 11 Constitution save or take 9 (2d8) poison damage and be poisoned for 10 rounds; half damage on a success."
    /// "Bleed: DC 12 Constitution save or bleed 2 (1d4) damage at the start of each of its turns until healed."
    public var summary: String {
        switch kind {
        case .venom:
            var parts: [String] = []
            if let damagePhrase { parts.append("take \(damagePhrase)") }
            if poisonedRounds > 0 { parts.append("be poisoned for \(Self.rounds(poisonedRounds))") }
            let what = parts.isEmpty ? "nothing happens" : parts.joined(separator: " and ")
            guard let saveText else { return "Venom: it must \(what)." }
            var text = "Venom: \(saveText) or \(what)"
            if halfOnSave, damagePhrase != nil { text += "; half damage on a success" }
            return text + "."
        case .bleed:
            let amount = damagePhrase ?? "damage"
            var length = turns.map { "for \(Self.rounds($0, unit: "turn"))" } ?? "until it's stopped"
            if endsOnHealing { length += turns == nil ? " or healed" : " or until healed" }
            let what = "bleed \(amount) at the start of each of its turns \(length)"
            guard let saveText else { return "Bleed: it must \(what)." }
            return "Bleed: \(saveText) or \(what)."
        }
    }
}

/// Damage someone in a fight takes at the start of each of their turns, e.g. bleeding from a bite.
public struct OngoingDamage: Identifiable, Codable, Hashable, Sendable {
    public let id: UUID
    /// e.g. "Bleeding (Wolf: Bite)"
    public var name: String
    /// e.g. "1d4"
    public var damage: String
    /// e.g. "slashing". Blank for none.
    public var damageType: String
    /// Turns of it left. Nil: until healed or stopped.
    public var turnsLeft: Int?
    /// Any healing stops it.
    public var endsOnHealing: Bool

    public init(id: UUID = UUID(), name: String, damage: String, damageType: String = "", turnsLeft: Int? = nil,
                endsOnHealing: Bool = true) {
        self.id = id
        self.name = name
        self.damage = damage
        self.damageType = damageType
        self.turnsLeft = turnsLeft
        self.endsOnHealing = endsOnHealing
    }

    public var damageDice: DamageDice? { DamageDice(damage.trimmed) }

    /// "Bleeding (Wolf: Bite) · 1d4 · 2 turns left", "… · until healed"
    public var label: String {
        var parts = [name, damage.trimmed]
        if let turnsLeft {
            parts.append(turnsLeft == 1 ? "1 turn left" : "\(turnsLeft) turns left")
        } else {
            parts.append(endsOnHealing ? "until healed" : "until stopped")
        }
        return parts.filter { !$0.isEmpty }.joined(separator: " · ")
    }
}

extension CreatureFeature {
    /// The effect an attack set up in the form takes on a hit, if any.
    public var hitEffect: HitEffect? {
        guard let roll, roll.kind == .attack, let effect = roll.hitEffect, effect.isUsable else { return nil }
        return effect
    }
}

extension Creature {
    /// Its attacks that have an effect on a hit, as (attack name, effect), in stat block order.
    public var hitEffects: [(name: String, effect: HitEffect)] {
        actions.compactMap { feature in feature.hitEffect.map { (feature.name, $0) } }
    }
}

// MARK: - Applying an effect

/// What happened when the DM applied an effect, for the DM's screen.
public struct AppliedHitEffect: Sendable {
    public let campaign: Campaign
    /// e.g. "Thorn took 7 poison damage (2d8: [3, 4]) and is poisoned for 10 rounds."
    public let message: String
}

public enum HitEffectError: Error, Equatable, Sendable {
    case notInFight
    case nothingToApply
}

extension HitEffectError: LocalizedError {
    public var errorDescription: String? {
        switch self {
        case .notInFight: return "They're not in the fight any more."
        case .nothingToApply: return "This effect has no damage or condition set up. Edit the creature to fill it in."
        }
    }
}

extension CampaignManager {
    /// Applies an attack's effect to someone it hit in the fight going on (a player, a creature or a mount).
    /// `savePassed` is whether they made the save; it's ignored when the effect has no save.
    /// `source` names it in the log, e.g. "Giant Spider: Bite". With `library`, a creature whose stat block says
    /// it can't be poisoned isn't.
    @discardableResult
    public func applyHitEffect(_ effect: HitEffect, source: String, to targetID: String, savePassed: Bool,
                               inCampaign code: String, library: CreatureCatalog? = nil,
                               roller: DiceRoller = .random) async throws -> AppliedHitEffect {
        let campaign = try requireDungeonMaster(code)
        guard let fight = campaign.activeFight else { throw BattleError.noFight }
        guard let target = fight.combatant(id: targetID) else { throw HitEffectError.notInFight }
        guard effect.isUsable else { throw HitEffectError.nothingToApply }
        let passed = effect.saveDC != nil && savePassed
        var date = nextDate(campaign)
        func nextStamp() -> Date {
            defer { date = date.addingTimeInterval(0.001) }
            return date
        }
        var events: [CombatEvent] = []
        let message: String

        switch effect.kind {
        case .venom:
            var parts: [String] = []
            if let dice = effect.damageDice, !(passed && !effect.halfOnSave) {
                let rolled = dice.roll(using: roller, purpose: "\(source) venom")
                let amount = passed ? rolled.total / 2 : rolled.total
                if amount > 0 {
                    let type = effect.damageType.trimmed
                    let typeText = type.isEmpty ? "" : " \(type)"
                    let half = passed ? ", halved" : ""
                    parts.append("took \(amount)\(typeText) damage (\(rolled.breakdown)\(half))")
                    events += damageEvents(amount, type: type, to: target, in: fight,
                                           note: "\(target.name) took \(amount)\(typeText) damage from \(source)",
                                           date: nextStamp())
                }
            }
            if !passed, effect.poisonedRounds > 0 {
                let immune = target.creature.flatMap { library?.creature(id: $0.creatureID) }?
                    .isImmune(toCondition: "poisoned") ?? false
                if immune {
                    parts.append("is immune to being poisoned")
                } else {
                    parts.append("is poisoned for \(HitEffect.rounds(effect.poisonedRounds))")
                    events.append(poisonedEvent(effect.poisonedRounds, source: source, to: target, in: fight,
                                                campaign: campaign, date: nextStamp()))
                }
            }
            if parts.isEmpty {
                message = passed ? "\(target.name) made the save: no effect." : "\(target.name): no effect."
            } else {
                if passed { parts.insert("made the save", at: 0) }
                message = "\(target.name) " + Self.joined(parts) + "."
            }
        case .bleed:
            if passed {
                message = "\(target.name) made the save: no bleeding."
            } else {
                let damage = OngoingDamage(name: "Bleeding (\(source))", damage: effect.damageDice?.text ?? effect.damage.trimmed,
                                           damageType: effect.damageType.trimmed, turnsLeft: effect.turns,
                                           endsOnHealing: effect.endsOnHealing)
                events.append(CombatEvent(playerID: "", kind: .ongoingDamageSaved(fightID: fight.id, targetID: target.id,
                                                                                damage: damage),
                                          authorID: me.id, date: nextStamp(),
                                          note: "\(target.name) is bleeding (\(source))"))
                message = "\(target.name) is bleeding: \(damage.damage) damage at the start of each of their turns."
            }
        }
        let updated = events.isEmpty ? campaign : try await record(events, code: code)
        return AppliedHitEffect(campaign: updated, message: message)
    }

    /// The DM stops someone's ongoing damage, e.g. a friend bandaged the wound.
    @discardableResult
    public func endOngoingDamage(_ damageID: UUID, on targetID: String, inCampaign code: String) async throws -> Campaign {
        let campaign = try requireDungeonMaster(code)
        guard let fight = campaign.activeFight else { throw BattleError.noFight }
        guard let target = fight.combatant(id: targetID),
              let damage = target.ongoingDamage.first(where: { $0.id == damageID }) else { throw HitEffectError.notInFight }
        return try await record([CombatEvent(playerID: "", kind: .ongoingDamageEnded(fightID: fight.id, targetID: targetID,
                                                                                    damageID: damageID),
                                             authorID: me.id, date: nextDate(campaign),
                                             note: "\(target.name) stopped \(damage.name.lowercased())")], code: code)
    }

    /// The damage at the start of `target`'s turn from everything they're bleeding from, and the new turn counts.
    func ongoingDamageEvents(for target: Combatant, in fight: Fight, roller: DiceRoller, date start: Date) -> [CombatEvent] {
        var date = start
        var events: [CombatEvent] = []
        for ongoing in target.ongoingDamage {
            if let dice = ongoing.damageDice {
                let rolled = dice.roll(using: roller, purpose: ongoing.name)
                if rolled.total > 0 {
                    let type = ongoing.damageType.trimmed
                    events += damageEvents(rolled.total, type: type, to: target, in: fight,
                                           note: "\(target.name) took \(rolled.total)\(type.isEmpty ? "" : " \(type)") damage: \(ongoing.name)",
                                           date: date)
                    date = date.addingTimeInterval(0.001)
                }
            }
            if let left = ongoing.turnsLeft {
                if left <= 1 {
                    events.append(CombatEvent(playerID: "", kind: .ongoingDamageEnded(fightID: fight.id, targetID: target.id,
                                                                                    damageID: ongoing.id),
                                              authorID: me.id, date: date, note: "\(target.name) stopped bleeding"))
                } else {
                    var updated = ongoing
                    updated.turnsLeft = left - 1
                    events.append(CombatEvent(playerID: "", kind: .ongoingDamageSaved(fightID: fight.id, targetID: target.id,
                                                                                    damage: updated),
                                              authorID: me.id, date: date))
                }
                date = date.addingTimeInterval(0.001)
            }
        }
        return events
    }

    /// The event that takes `amount` hit points from a player, creature or mount in the fight.
    private func damageEvents(_ amount: Int, type: String, to target: Combatant, in fight: Fight, note: String,
                              date: Date) -> [CombatEvent] {
        guard amount > 0 else { return [] }
        if let mount = target.mount {
            return [CombatEvent(playerID: "", kind: .mountHitPoints(mountID: mount.id, change: -amount), authorID: me.id,
                                date: date, note: note)]
        }
        if let creature = target.creature {
            return [CombatEvent(playerID: "", kind: .creatureHitPoints(fightID: fight.id, creatureID: creature.id, change: -amount),
                                authorID: me.id, date: date, note: note)]
        }
        return [CombatEvent(playerID: target.id, kind: .damage(amount: amount, type: DamageType(rawValue: type.lowercased()) ?? .none),
                            authorID: me.id, date: date, note: note)]
    }

    /// Poisoned for `rounds`: a condition on a creature or mount, a timed effect on a player's character.
    private func poisonedEvent(_ rounds: Int, source: String, to target: Combatant, in fight: Fight,
                               campaign: Campaign, date: Date) -> CombatEvent {
        let poisoned = BattleCondition.standard.first { $0.id == "poisoned" }
            ?? BattleCondition(id: "poisoned", name: "Poisoned", effects: ConditionEffects(attackMode: .disadvantage))
        if target.creature != nil, let id = UUID(uuidString: target.id) {
            let applied = AppliedCondition(condition: poisoned, startRound: fight.round, rounds: rounds)
            return CombatEvent(playerID: "", kind: .creatureConditionAdded(fightID: fight.id, creatureID: id, condition: applied),
                               authorID: me.id, date: date, note: "\(target.name) is poisoned (\(source))")
        }
        let effect = ActiveEffect(name: "Poisoned (\(source))", startRound: campaign.round, durationRounds: rounds,
                                  modifiers: EffectModifiers(notes: ["Disadvantage on attack rolls and ability checks"]))
        return CombatEvent(playerID: target.id, kind: .effectStarted(effect), authorID: me.id, date: date,
                           note: "Poisoned for \(HitEffect.rounds(rounds)) (\(source))")
    }

    /// "a, b and c"
    static func joined(_ parts: [String]) -> String {
        guard parts.count > 1 else { return parts.first ?? "" }
        return parts.dropLast().joined(separator: ", ") + " and " + parts.last!
    }
}
