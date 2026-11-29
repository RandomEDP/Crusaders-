import Foundation

/// The coins a character carries, by type.
public struct CoinPurse: Hashable, Sendable {
    public private(set) var counts: [Coin: Int]

    public init(_ counts: [Coin: Int] = [:]) {
        self.counts = counts.filter { $0.value != 0 }
    }

    public subscript(coin: Coin) -> Int { counts[coin] ?? 0 }

    public var isEmpty: Bool { counts.values.allSatisfy { $0 == 0 } }

    /// Everything, in copper (house rule rates, see `Coin.copperValue`).
    public var totalCopper: Int {
        counts.reduce(0) { $0 + $1.key.copperValue * $1.value }
    }

    /// e.g. "12 gp, 40 sp, 3 cp", biggest coins first.
    public var text: String {
        let parts = Coin.allCases.reversed().compactMap { coin -> String? in
            let count = self[coin]
            return count > 0 ? "\(count) \(coin.rawValue)" : nil
        }
        return parts.isEmpty ? "No coins" : parts.joined(separator: ", ")
    }

    /// The purse after `deltas`, or nil if any coin would go below zero.
    public func adding(_ deltas: [Coin: Int]) -> CoinPurse? {
        var next = counts
        for (coin, delta) in deltas {
            let value = (next[coin] ?? 0) + delta
            guard value >= 0 else { return nil }
            next[coin] = value
        }
        return CoinPurse(next)
    }

    /// Copper as gold, silver and copper, fewest coins first (change is never given in electrum or platinum).
    public static func change(forCopper copper: Int) -> [Coin: Int] {
        var left = max(0, copper)
        var coins: [Coin: Int] = [:]
        for coin in [Coin.gp, .sp, .cp] {
            let count = left / coin.copperValue
            if count > 0 { coins[coin] = count }
            left -= count * coin.copperValue
        }
        return coins
    }

    /// The coins that change hands to pay `cost`: exact coins where possible (smallest first), otherwise
    /// breaking a bigger coin and getting change back. Negative numbers leave the purse, positive ones are change.
    /// Nil if there isn't enough money.
    public func payment(for cost: Cost) -> [Coin: Int]? {
        let price = cost.inCopper
        guard price > 0, totalCopper >= price else { return nil }
        // Paid with the same coin if there are enough of them.
        if self[cost.coin] >= cost.amount { return [cost.coin: -cost.amount] }

        var left = counts
        var paid: [Coin: Int] = [:]
        var remaining = price
        // Exact payment with smaller coins first, never overpaying.
        for coin in Coin.allCases.sorted(by: { $0.copperValue < $1.copperValue }) {
            let use = min(left[coin] ?? 0, remaining / coin.copperValue)
            if use > 0 {
                paid[coin, default: 0] += use
                left[coin, default: 0] -= use
                remaining -= use * coin.copperValue
            }
        }
        // Then break bigger coins: the smallest one that covers what's left, or the biggest there is.
        while remaining > 0 {
            let available = Coin.allCases.filter { (left[$0] ?? 0) > 0 }.sorted { $0.copperValue < $1.copperValue }
            guard let coin = available.first(where: { $0.copperValue >= remaining }) ?? available.last else { return nil }
            paid[coin, default: 0] += 1
            left[coin, default: 0] -= 1
            remaining -= coin.copperValue
        }
        var deltas = paid.mapValues { -$0 }
        for (coin, count) in Self.change(forCopper: -remaining) {
            deltas[coin, default: 0] += count
        }
        return deltas.filter { $0.value != 0 }
    }
}

/// Coins added to or taken from a character's purse, as one record (an exchange or payment with change is one change).
public struct CoinChange: Identifiable, Hashable, Codable, Sendable {
    public let id: UUID
    public var playerID: String
    public var deltas: [Coin: Int]
    public var authorID: String
    public var date: Date
    /// e.g. "Paid 5 gp", "Given by the DM"
    public var note: String?

    public init(id: UUID = UUID(), playerID: String, deltas: [Coin: Int], authorID: String, date: Date = Date(),
                note: String? = nil) {
        self.id = id
        self.playerID = playerID
        self.deltas = deltas
        self.authorID = authorID
        self.date = date
        self.note = note
    }

    /// The note on the change that brings an imported character sheet's coins into a campaign purse.
    public static let importedCoinsNote = "Coins from the imported character sheet"

    /// Coins a player brought from their imported character sheet. Players may add these to their own purse once,
    /// before any other coins (see `Campaign.purse(of:)`). Stored as an ordinary CoinChange record, marked by its note.
    public var isImportedCoins: Bool { note == Self.importedCoinsNote }

    /// The change that puts an imported sheet's coins into a player's purse in one campaign. Its id comes from the
    /// campaign, player and character, so the same sheet is only ever brought once, even from two phones.
    public static func importedCoins(_ purse: CoinPurse, playerID: String, characterID: UUID, joinCode: String,
                                     date: Date = Date()) -> CoinChange {
        CoinChange(id: stableID("\(joinCode)|\(playerID)|\(characterID.uuidString)"), playerID: playerID,
                   deltas: purse.counts, authorID: playerID, date: date, note: importedCoinsNote)
    }

    /// The same UUID for the same text (two FNV-1a hashes), marked as a version 4 style UUID.
    static func stableID(_ text: String) -> UUID {
        func fnv(_ seed: UInt64) -> UInt64 {
            var hash = seed
            for byte in text.utf8 {
                hash ^= UInt64(byte)
                hash = hash &* 0x100_0000_01b3
            }
            return hash
        }
        var bytes: [UInt8] = []
        for seed: UInt64 in [0xcbf2_9ce4_8422_2325, 0x8422_2325_cbf2_9ce4] {
            let hash = fnv(seed)
            bytes += (0..<8).map { UInt8(truncatingIfNeeded: hash >> (56 - 8 * $0)) }
        }
        bytes[6] = (bytes[6] & 0x0f) | 0x40
        bytes[8] = (bytes[8] & 0x3f) | 0x80
        return UUID(uuid: (bytes[0], bytes[1], bytes[2], bytes[3], bytes[4], bytes[5], bytes[6], bytes[7],
                           bytes[8], bytes[9], bytes[10], bytes[11], bytes[12], bytes[13], bytes[14], bytes[15]))
    }

    /// Change in total worth, in copper.
    public var valueCopper: Int {
        deltas.reduce(0) { $0 + $1.key.copperValue * $1.value }
    }
}

public enum CoinError: Error, Equatable, Sendable {
    case invalidAmount
    case notEnoughMoney
    case onlyDungeonMasterCanGive
    case notYourPurse
}
