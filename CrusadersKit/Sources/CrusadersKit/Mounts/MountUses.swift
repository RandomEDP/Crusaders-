import Foundation

// Limited uses for a mount's traits and actions, e.g. "Charge (3/Long Rest)". The creator sets the number and
// the rest in the creature form (see Creatures/LimitedUses.swift). In play every use is a combat event, so the
// count is the same on every phone; a long rest that heals the mount (see `Campaign.mountReplay`) gives them all
// back, and the DM's short rest for the creatures gives back its short-rest uses.

extension MountState {
    /// How uses are filed (see `FeatureUses.key`).
    public static func useKey(_ name: String) -> String {
        FeatureUses.key(name)
    }

    /// Uses of `feature` left before its rest. Nil when it has no limit.
    public func usesLeft(of feature: CreatureFeature) -> Int? {
        uses.usesLeft(of: feature)
    }

    /// Whether `feature` can still be used: it has no limit, or has uses left.
    public func canUse(_ feature: CreatureFeature) -> Bool {
        uses.canUse(feature)
    }

    /// "2 of 3 left", or nil when it has no limit.
    public func usesLeftText(of feature: CreatureFeature) -> String? {
        uses.usesLeftText(of: feature)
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
