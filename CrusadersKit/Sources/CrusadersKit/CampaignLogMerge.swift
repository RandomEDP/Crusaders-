import Foundation

/// One entry of a campaign's append-only logs: it has an id and a date, and the logs keep entries in date order.
protocol CampaignLogEntry: Identifiable where ID == UUID {
    var date: Date { get }
}

extension InventoryChange: CampaignLogEntry {}
extension LoadoutChange: CampaignLogEntry {}
extension CombatEvent: CampaignLogEntry {}
extension CoinChange: CampaignLogEntry {}
extension CustomItemChange: CampaignLogEntry {}
extension PortraitChange: CampaignLogEntry {}

extension Campaign {
    /// Adds every log entry `other` has that this copy is missing (inventory, equipment, combat, coins, campaign
    /// items and pictures), keeping each log in date order. The name and the party list stay as they are here.
    ///
    /// The logs only ever grow, so two copies of a campaign never disagree about an entry: one just may not have
    /// it yet. iCloud's search can lag a few seconds behind a save, so a copy fetched straight after a save can be
    /// missing changes this phone made a moment before. Merging keeps them instead of briefly losing them.
    public mutating func mergeLogs(from other: Campaign) {
        inventoryChanges = Self.merged(inventoryChanges, other.inventoryChanges)
        loadoutChanges = Self.merged(loadoutChanges, other.loadoutChanges)
        combatEvents = Self.merged(combatEvents, other.combatEvents)
        coinChanges = Self.merged(coinChanges, other.coinChanges)
        customItemChanges = Self.merged(customItemChanges, other.customItemChanges)
        portraitChanges = Self.merged(portraitChanges, other.portraitChanges)
    }

    /// Both logs as one, each entry once, sorted the way `apply` sorts them. Sorted once, so long logs stay quick.
    static func merged<Entry: CampaignLogEntry>(_ log: [Entry], _ other: [Entry]) -> [Entry] {
        var seen = Set(log.map(\.id))
        let missing = other.filter { seen.insert($0.id).inserted }
        guard !missing.isEmpty else { return log }
        return (log + missing).sorted { ($0.date, $0.id.uuidString) < ($1.date, $1.id.uuidString) }
    }
}
