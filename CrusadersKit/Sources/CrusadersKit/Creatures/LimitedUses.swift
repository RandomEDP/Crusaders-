import Foundation

// Limited uses for the traits, actions, bonus actions and reactions of custom creatures, mounts and NPCs, e.g.
// "Charge (3/Long Rest)" or "Shield Bash (3 uses: 1 back on a Short Rest, 3 on a Long Rest)" (Spino, 2026-12-07).
// The creator sets the most uses and how many each kind of rest gives back in the creature form. In play every
// use is a combat event, so the count is the same on every phone:
// - a party mount counts on its own (`MountState.uses`, see Mounts/MountUses.swift);
// - an NPC counts once for the whole campaign, so it doesn't get its uses back by joining another fight;
// - any other creature in a fight counts for that one creature, e.g. "Goblin 2".
// The DM spends and gives back uses, and rests every creature, NPC and mount at once. A player the DM handed a
// mount or an ally to can spend its uses and rest it (their own character's rests rest it too), but only the DM
// gives uses back outside a rest.

/// A short or a long rest.
public enum UsesReset: String, Codable, CaseIterable, Identifiable, Hashable, Sendable {
    case shortRest, longRest

    public var id: String { rawValue }

    /// "Short rest", "Long rest".
    public var title: String {
        switch self {
        case .shortRest: return "Short rest"
        case .longRest: return "Long rest"
        }
    }

    /// "Short Rest", "Long Rest", as a stat block prints it.
    public var statBlockTitle: String {
        switch self {
        case .shortRest: return "Short Rest"
        case .longRest: return "Long Rest"
        }
    }
}

extension CreatureFeature {
    /// The numbers the creature form accepts for the most uses.
    public static let usesRange = 1...20

    /// Its most uses, or nil when it has no limit (0 or less counts as none).
    public var limitedUses: Int? {
        guard let uses = usesPerRest, uses > 0 else { return nil }
        return uses
    }

    /// How many uses a rest gives back: a short rest none unless the creator set some, a long rest all of them
    /// unless the creator set fewer.
    public func regain(on rest: UsesReset) -> Int {
        guard let limit = limitedUses else { return 0 }
        switch rest {
        case .shortRest: return min(limit, max(0, shortRestRegain ?? 0))
        case .longRest: return min(limit, max(0, longRestRegain ?? limit))
        }
    }

    /// "(3/Long Rest)", "(2/Short Rest)", "(3 uses: 1 back on a Short Rest, 3 on a Long Rest)", or nil when it
    /// has no limit.
    public var usesText: String? {
        guard let limit = limitedUses else { return nil }
        let short = regain(on: .shortRest)
        let long = regain(on: .longRest)
        if short >= limit { return "(\(limit)/Short Rest)" }
        if short == 0 && long >= limit { return "(\(limit)/Long Rest)" }
        let uses = limit == 1 ? "1 use" : "\(limit) uses"
        switch (short, long) {
        case (0, 0): return "(\(uses), not regained on a rest)"
        case (0, _): return "(\(uses): \(long) back on a Long Rest)"
        case (_, 0): return "(\(uses): \(short) back on a Short Rest)"
        default: return "(\(uses): \(short) back on a Short Rest, \(long) on a Long Rest)"
        }
    }

    /// The name as a stat block prints it: "Charge (3/Long Rest)". A name that already says how often it can be
    /// used, e.g. "Breath Weapon (Recharge 5–6)" or "Charge (3/Day)", is left as it is.
    public var nameWithUses: String {
        guard let usesText, !name.contains("/") else { return name }
        return name.trimmed.isEmpty ? usesText : "\(name.trimmed) \(usesText)"
    }

    /// The same feature with new limits, stored the way older app versions read them: no limit (nil or 0) clears
    /// the rests too, a short rest giving back none is nil, and a long rest giving back all of them is nil.
    public func withUses(_ uses: Int?, shortRestRegain short: Int? = nil, longRestRegain long: Int? = nil) -> CreatureFeature {
        var feature = self
        feature.usesPerRest = uses.flatMap { $0 > 0 ? $0 : nil }
        guard let limit = feature.usesPerRest else {
            feature.shortRestRegain = nil
            feature.longRestRegain = nil
            return feature
        }
        let shortBack = min(limit, max(0, short ?? 0))
        let longBack = min(limit, max(0, long ?? limit))
        feature.shortRestRegain = shortBack == 0 ? nil : shortBack
        feature.longRestRegain = longBack == limit ? nil : longBack
        return feature
    }

    /// What uses its rests give back, for a button that can't be pressed any more: "Used up until a short rest".
    public var usedUpText: String {
        if regain(on: .shortRest) > 0 { return "Used up until a short rest" }
        if regain(on: .longRest) > 0 { return "Used up until a long rest" }
        return "Used up"
    }
}

extension Creature {
    /// Everything in its stat block with limited uses: traits, actions, bonus actions, reactions, then legendary
    /// actions. Uses are counted by name, so a name used twice (ignoring case, e.g. a "Charge" trait and a
    /// "charge" action) is listed once, as `feature(named:)` finds it.
    public var limitedFeatures: [CreatureFeature] {
        var seen = Set<String>()
        return allFeatures.compactMap { feature in
            let key = FeatureUses.key(feature.name)
            guard feature.limitedUses != nil, !key.isEmpty, seen.insert(key).inserted else { return nil }
            return self.feature(named: feature.name).flatMap { $0.limitedUses == nil ? nil : $0 } ?? feature
        }
    }

    /// Every part of its stat block in the order it's printed.
    public var allFeatures: [CreatureFeature] {
        traits + actions + bonusActionList + reactions + legendaryActions
    }

    /// The trait or action called `name`, ignoring case. Actions are looked at first, since buttons roll those.
    public func feature(named name: String) -> CreatureFeature? {
        let key = FeatureUses.key(name)
        return (actions + bonusActionList + traits + reactions + legendaryActions).first { FeatureUses.key($0.name) == key }
    }
}

/// Uses spent of one mount's, creature's or NPC's limited features, worked out from the combat log. It keeps the
/// uses and rests in order, since how much a rest gives back depends on each feature's own numbers.
public struct FeatureUses: Hashable, Sendable {
    public enum Entry: Hashable, Sendable {
        /// Uses spent of the feature filed under `key`; a negative count gave some back.
        case spent(key: String, count: Int)
        case rested(UsesReset)
    }

    public private(set) var entries: [Entry]

    public init(entries: [Entry] = []) {
        self.entries = entries
    }

    public static let none = FeatureUses()

    /// How uses are filed: the name in lower case without spaces around it, so "Charge" and "charge " match.
    public static func key(_ name: String) -> String {
        name.trimmed.lowercased()
    }

    /// Spends `count` uses of the feature called `name`; a negative count gives them back.
    public mutating func spend(_ name: String, count: Int = 1) {
        guard count != 0 else { return }
        entries.append(.spent(key: Self.key(name), count: count))
    }

    /// A rest gives back as many uses of each feature as the feature says.
    public mutating func rest(_ rest: UsesReset) {
        // A rest with nothing spent before it changes nothing.
        guard entries.contains(where: { if case .spent = $0 { return true } else { return false } }) else { return }
        entries.append(.rested(rest))
    }

    /// Uses of `feature` spent now: never below none or above its limit.
    public func spent(of feature: CreatureFeature) -> Int {
        guard let limit = feature.limitedUses else { return 0 }
        let key = Self.key(feature.name)
        var spent = 0
        for entry in entries {
            switch entry {
            case .spent(let name, let count) where name == key:
                spent = min(limit, max(0, spent + count))
            case .rested(let rest):
                spent = max(0, spent - feature.regain(on: rest))
            default:
                break
            }
        }
        return spent
    }

    /// Uses of `feature` left. Nil when it has no limit.
    public func usesLeft(of feature: CreatureFeature) -> Int? {
        guard let limit = feature.limitedUses else { return nil }
        return max(0, limit - spent(of: feature))
    }

    /// Whether `feature` can still be used: it has no limit, or has uses left.
    public func canUse(_ feature: CreatureFeature) -> Bool {
        (usesLeft(of: feature) ?? 1) > 0
    }

    /// "2 of 3 left", or nil when it has no limit.
    public func usesLeftText(of feature: CreatureFeature) -> String? {
        guard let limit = feature.limitedUses, let left = usesLeft(of: feature) else { return nil }
        return "\(left) of \(limit) left"
    }
}

// MARK: - Creatures and NPCs in fights

public enum CreatureUseError: Error, Equatable, Sendable {
    /// Only the DM gives uses back, or uses and rests a creature the DM hasn't handed to the player.
    case onlyDungeonMaster
    /// There's no fight on, or that creature isn't in it.
    case notInFight
    /// That feature has no limited uses to count.
    case noUseLimit
    /// Every use of it is spent.
    case noUsesLeft(name: String)
}

extension CreatureUseError: LocalizedError {
    public var errorDescription: String? {
        switch self {
        case .onlyDungeonMaster: return "Only the Dungeon Master can do that."
        case .notInFight: return "That creature isn't in the fight any more."
        case .noUseLimit: return "That has no limited uses to count."
        case .noUsesLeft(let name): return "\(name.isEmpty ? "That" : name) has no uses left. A rest may bring some back."
        }
    }
}

extension BattleCreature {
    /// Whose uses a creature in a fight counts against: an NPC's are its own across the whole campaign ("npc:" and
    /// its Library id); any other creature's (a party mount's too) are its own id.
    public func usesHolderID(isNPC: Bool) -> String {
        isNPC ? "npc:" + creatureID : id.uuidString
    }
}

extension Campaign {
    /// Uses spent by creatures and NPCs, by `BattleCreature.usesHolderID(isNPC:)`. The DM spends and gives back
    /// uses, and rests them all. A player spends uses of, and rests, an ally in the fight the DM handed them; their
    /// own long rest rests it too.
    public var creatureUses: [String: FeatureUses] {
        var uses: [String: FeatureUses] = [:]
        var start: FightStart?
        var controllers: [UUID: String] = [:]
        /// The holders of the allies `playerID` runs in the fight going on now.
        func holders(runBy playerID: String) -> [String] {
            guard let start, player(id: playerID) != nil else { return [] }
            return start.creatures.filter { $0.isAlly && controllers[$0.id] == playerID }
                .flatMap { [$0.id.uuidString, "npc:" + $0.creatureID] }
        }
        for event in combatEvents where allows(event) {
            let byDM = event.authorID == dungeonMaster.id
            switch event.kind {
            case .fightStarted(let started):
                start = started
                controllers = [:]
            case .fightEnded(let id) where id == start?.fightID:
                start = nil
                controllers = [:]
            case .allyControlGiven(let id, let creatureID) where id == start?.fightID && byDM:
                guard start?.creatures.contains(where: { $0.id == creatureID && $0.isAlly }) == true else { break }
                controllers[creatureID] = event.playerID.isEmpty ? nil : event.playerID
            case .creatureFeatureUsed(let holderID, let name, let count):
                // A player only spends uses, for an ally they run.
                guard byDM || (count > 0 && holders(runBy: event.playerID).contains(holderID)) else { break }
                uses[holderID, default: .none].spend(name, count: count)
            case .creaturesRested(let rest, let holderID):
                let allowed = byDM ? Array(uses.keys) : holders(runBy: event.playerID)
                for key in allowed where holderID == nil || holderID == key { uses[key]?.rest(rest) }
            case .longRest where !byDM:
                // A player's own long rest rests the allies they run (the DM's long rest for a character doesn't).
                for key in holders(runBy: event.playerID) { uses[key]?.rest(.longRest) }
            default:
                break
            }
        }
        return uses
    }

    /// The uses a creature in a fight has spent.
    public func uses(of creature: BattleCreature, isNPC: Bool) -> FeatureUses {
        creatureUses[creature.usesHolderID(isNPC: isNPC)] ?? .none
    }
}

extension CampaignManager {
    /// Spends one use of a creature's or NPC's limited feature in the fight going on now. The DM can always; a
    /// player only for an ally the DM handed them. Throws when it has no limit or none are left.
    @discardableResult
    public func useCreatureFeature(_ feature: CreatureFeature, of creature: BattleCreature, isNPC: Bool,
                                   inCampaign code: String) async throws -> Campaign {
        let campaign = try requireCampaign(code)
        let isDM = campaign.role(of: me.id) == .dungeonMaster
        guard let fight = campaign.activeFight, let combatant = fight.combatant(id: creature.id.uuidString) else {
            throw CreatureUseError.notInFight
        }
        guard isDM || combatant.isControlled(by: me.id) else { throw CreatureUseError.onlyDungeonMaster }
        let uses = campaign.uses(of: creature, isNPC: isNPC)
        guard let limit = feature.limitedUses, let left = uses.usesLeft(of: feature) else { throw CreatureUseError.noUseLimit }
        guard left > 0 else { throw CreatureUseError.noUsesLeft(name: feature.name.trimmed) }
        let note = "\(creature.name) used \(feature.name.trimmed) (\(left - 1) of \(limit) left)"
        return try await record([CombatEvent(playerID: isDM ? "" : me.id,
                                             kind: .creatureFeatureUsed(holderID: creature.usesHolderID(isNPC: isNPC),
                                                                        featureName: feature.name.trimmed, count: 1),
                                             authorID: me.id, date: nextDate(campaign), note: note)], code: code)
    }

    /// The DM gives back one use of a creature's or NPC's limited feature, e.g. after pressing a button by mistake.
    @discardableResult
    public func giveBackCreatureUse(_ feature: CreatureFeature, of creature: BattleCreature, isNPC: Bool,
                                    inCampaign code: String) async throws -> Campaign {
        let campaign = try requireCampaign(code)
        guard campaign.role(of: me.id) == .dungeonMaster else { throw CreatureUseError.onlyDungeonMaster }
        let uses = campaign.uses(of: creature, isNPC: isNPC)
        guard let limit = feature.limitedUses, let left = uses.usesLeft(of: feature) else { throw CreatureUseError.noUseLimit }
        guard left < limit else { return campaign }
        let note = "\(creature.name) got a use of \(feature.name.trimmed) back (\(left + 1) of \(limit) left)"
        return try await record([CombatEvent(playerID: "",
                                             kind: .creatureFeatureUsed(holderID: creature.usesHolderID(isNPC: isNPC),
                                                                        featureName: feature.name.trimmed, count: -1),
                                             authorID: me.id, date: nextDate(campaign), note: note)], code: code)
    }

    /// A short or long rest for the creatures, NPCs and party mounts. The DM rests every one of them (`holderID`
    /// nil) or just one; a player rests what the DM handed them: every mount and ally they control (nil), or one.
    /// A long rest also heals the mounts it rests.
    @discardableResult
    public func restCreatures(_ rest: UsesReset, holderID: String? = nil, name: String? = nil,
                              inCampaign code: String) async throws -> Campaign {
        let campaign = try requireCampaign(code)
        let isDM = campaign.role(of: me.id) == .dungeonMaster
        if !isDM {
            guard campaign.player(id: me.id) != nil else { throw CreatureUseError.onlyDungeonMaster }
            let mine = campaign.restableHolders(for: me.id)
            guard holderID.map(mine.contains) ?? !mine.isEmpty else { throw CreatureUseError.onlyDungeonMaster }
        }
        let what = name ?? (isDM ? "creatures, NPCs and mounts" : "mounts and allies")
        let note = "\(rest.title) for \(what)"
        return try await record([CombatEvent(playerID: isDM ? "" : me.id,
                                             kind: .creaturesRested(rest: rest, holderID: holderID), authorID: me.id,
                                             date: nextDate(campaign), note: note)], code: code)
    }
}

extension Campaign {
    /// The mounts and allies `playerID` controls and so can rest: their uses holders (a mount's is its id).
    public func restableHolders(for playerID: String) -> [String] {
        var holders = mounts.filter { $0.mount.isUsable(by: playerID) }.map { $0.id.uuidString }
        if let fight = activeFight {
            for ally in fight.allies(controlledBy: playerID) {
                guard let creature = ally.creature else { continue }
                holders += [creature.id.uuidString, "npc:" + creature.creatureID]
            }
        }
        return holders
    }
}
