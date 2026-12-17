import Foundation

/// One change to a campaign's logs, waiting to be saved: what `CampaignManager` puts on the phone straight away
/// and then sends to iCloud (see `CampaignManager.savesInBackground`).
enum CampaignLogChange: Sendable {
    case inventory(InventoryChange)
    case loadout(LoadoutChange)
    case combat([CombatEvent])
    case coins(CoinChange)
    case customItem(CustomItemChange)
    case portrait(PortraitChange)

    /// The ids of the log entries it adds, so a failed save can take them back off.
    var ids: Set<UUID> {
        switch self {
        case .inventory(let change): return [change.id]
        case .loadout(let change): return [change.id]
        case .combat(let events): return Set(events.map(\.id))
        case .coins(let change): return [change.id]
        case .customItem(let change): return [change.id]
        case .portrait(let change): return [change.id]
        }
    }

    func apply(to campaign: inout Campaign) {
        switch self {
        case .inventory(let change): campaign.apply(change)
        case .loadout(let change): campaign.apply(change)
        case .combat(let events): for event in events { campaign.apply(event) }
        case .coins(let change): campaign.apply(change)
        case .customItem(let change): campaign.apply(change)
        case .portrait(let change): campaign.apply(change)
        }
    }

    /// Saves it and fetches the campaign back with it applied.
    func record(in directory: CampaignDirectory, code: String) async throws -> Campaign {
        switch self {
        case .inventory(let change): return try await directory.record(change, inCampaignWithCode: code)
        case .loadout(let change): return try await directory.record(change, inCampaignWithCode: code)
        case .combat(let events): return try await directory.record(events, inCampaignWithCode: code)
        case .coins(let change): return try await directory.record(change, inCampaignWithCode: code)
        case .customItem(let change): return try await directory.record(change, inCampaignWithCode: code)
        case .portrait(let change): return try await directory.record(change, inCampaignWithCode: code)
        }
    }

    /// Only saves it: one trip to iCloud.
    func save(in directory: CampaignDirectory, code: String) async throws {
        switch self {
        case .inventory(let change): try await directory.save(change, inCampaignWithCode: code)
        case .loadout(let change): try await directory.save(change, inCampaignWithCode: code)
        case .combat(let events): try await directory.save(events, inCampaignWithCode: code)
        case .coins(let change): try await directory.save(change, inCampaignWithCode: code)
        case .customItem(let change): try await directory.save(change, inCampaignWithCode: code)
        case .portrait(let change): try await directory.save(change, inCampaignWithCode: code)
        }
    }
}

extension Campaign {
    /// Takes log entries back off this copy, e.g. a change that couldn't be saved. Everything shown is worked out
    /// from the logs, so the change is undone everywhere on this phone.
    public mutating func removeLogEntries(_ ids: Set<UUID>) {
        guard !ids.isEmpty else { return }
        inventoryChanges.removeAll { ids.contains($0.id) }
        loadoutChanges.removeAll { ids.contains($0.id) }
        combatEvents.removeAll { ids.contains($0.id) }
        coinChanges.removeAll { ids.contains($0.id) }
        customItemChanges.removeAll { ids.contains($0.id) }
        portraitChanges.removeAll { ids.contains($0.id) }
    }
}
