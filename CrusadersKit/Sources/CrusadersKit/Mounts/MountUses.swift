import Foundation

// Limited uses for a mount's traits and actions, e.g. "Charge (3/Long Rest)". The creator sets the number in
// the creature form (`CreatureFeature.usesPerLongRest`). In play every use is a combat event, so the count is
// the same on every phone; a long rest that heals the mount (see `Campaign.mountReplay`) gives them all back.

extension CreatureFeature {
    /// The numbers the creature form accepts for uses per long rest.
    public static let usesRange = 1...20

    /// Its uses per long rest, or nil when it has no limit (0 or less counts as none).
    public var limitedUses: Int? {
        guard let uses = usesPerLongRest, uses > 0 else { return nil }
        return uses
    }

    /// "(3/Long Rest)", or nil when it has no limit.
    public var usesText: String? {
        limitedUses.map { "(\($0)/Long Rest)" }
    }

    /// The name as a stat block prints it: "Charge (3/Long Rest)". A name that already says how often it can be
    /// used, e.g. "Breath Weapon (Recharge 5–6)" or "Charge (3/Day)", is left as it is.
    public var nameWithUses: String {
        guard let usesText, !name.contains("/") else { return name }
        return name.trimmed.isEmpty ? usesText : "\(name.trimmed) \(usesText)"
    }
}

extension Creature {
    /// Everything in its stat block with a number of uses per long rest: traits, actions, reactions, then
    /// legendary actions.
    public var limitedFeatures: [CreatureFeature] {
        (traits + actions + reactions + legendaryActions).filter { $0.limitedUses != nil && !$0.name.trimmed.isEmpty }
    }

    /// The trait or action called `name`, ignoring case. Actions are looked at first, since buttons roll those.
    public func feature(named name: String) -> CreatureFeature? {
        let key = MountState.useKey(name)
        return (actions + traits + reactions + legendaryActions).first { MountState.useKey($0.name) == key }
    }
}

extension MountState {
    /// How uses are filed: the name in lower case without spaces around it, so "Charge" and "charge " match.
    public static func useKey(_ name: String) -> String {
        name.trimmed.lowercased()
    }

    /// Uses of `feature` left before a long rest. Nil when it has no limit.
    public func usesLeft(of feature: CreatureFeature) -> Int? {
        guard let limit = feature.limitedUses else { return nil }
        return max(0, limit - (usesSpent[Self.useKey(feature.name)] ?? 0))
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

extension CampaignManager {
    /// Spends one use of a mount's trait or action, e.g. its Charge. The DM can always; a player only for a mount
    /// the DM handed them. Throws when it has no limit or none are left.
    @discardableResult
    public func useMountFeature(_ feature: CreatureFeature, of mountID: UUID, inCampaign code: String) async throws -> Campaign {
        let campaign = try requireCampaign(code)
        let isDM = campaign.role(of: me.id) == .dungeonMaster
        guard let state = campaign.mount(id: mountID) else { throw MountError.mountNotFound }
        guard isDM || state.mount.isUsable(by: me.id) else { throw MountError.notYourMount }
        guard let limit = feature.limitedUses, let left = state.usesLeft(of: feature) else { throw MountError.noUseLimit }
        guard left > 0 else { throw MountError.noUsesLeft(name: feature.name.trimmed) }
        let note = "\(state.mount.name) used \(feature.name.trimmed) (\(left - 1) of \(limit) left)"
        return try await record([CombatEvent(playerID: isDM ? "" : me.id,
                                             kind: .mountFeatureUsed(mountID: mountID, featureName: feature.name.trimmed, count: 1),
                                             authorID: me.id, date: nextDate(campaign), note: note)], code: code)
    }

    /// The DM gives back one use, e.g. after pressing a button by mistake.
    @discardableResult
    public func giveBackMountUse(_ feature: CreatureFeature, of mountID: UUID, inCampaign code: String) async throws -> Campaign {
        let campaign = try requireCampaign(code)
        guard campaign.role(of: me.id) == .dungeonMaster else { throw MountError.onlyDungeonMaster }
        guard let state = campaign.mount(id: mountID) else { throw MountError.mountNotFound }
        guard let limit = feature.limitedUses, let left = state.usesLeft(of: feature) else { throw MountError.noUseLimit }
        guard left < limit else { return campaign }
        let note = "\(state.mount.name) got a use of \(feature.name.trimmed) back (\(left + 1) of \(limit) left)"
        return try await record([CombatEvent(playerID: "",
                                             kind: .mountFeatureUsed(mountID: mountID, featureName: feature.name.trimmed, count: -1),
                                             authorID: me.id, date: nextDate(campaign), note: note)], code: code)
    }
}
