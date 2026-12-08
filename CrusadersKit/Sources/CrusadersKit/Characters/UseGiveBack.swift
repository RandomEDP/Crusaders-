import Foundation

// In a campaign only the DM gives a player's character back a use of an ability or a spell slot (outside rests
// and potions), so players can't quietly undo what they spent (Spino, 2026-12-07). The player's phone reports
// what the character has left; the DM picks one to give back, and the player's phone applies it once.

/// What a player's character has left, as their phone last reported it, so the DM can give one back.
public struct PlayerUsesReport: Codable, Hashable, Sendable {
    public struct Resource: Codable, Hashable, Sendable, Identifiable {
        public var id: UUID
        public var name: String
        public var left: Int
        public var uses: Int

        public init(id: UUID, name: String, left: Int, uses: Int) {
            self.id = id
            self.name = name
            self.left = left
            self.uses = uses
        }
    }

    public struct SpellSlots: Codable, Hashable, Sendable, Identifiable {
        /// 1st to 9th.
        public var level: Int
        public var left: Int
        public var maximum: Int

        public var id: Int { level }

        public init(level: Int, left: Int, maximum: Int) {
            self.level = level
            self.left = left
            self.maximum = maximum
        }
    }

    public var resources: [Resource]
    public var spellSlots: [SpellSlots]

    public init(resources: [Resource] = [], spellSlots: [SpellSlots] = []) {
        self.resources = resources
        self.spellSlots = spellSlots
    }

    /// The report for a character: its limited abilities, and its spell slots at each level it has any.
    public init(character: PlayerCharacter, spellSlotMaximums: [Int]) {
        resources = character.resources.filter { !$0.name.trimmed.isEmpty && $0.uses > 0 }
            .map { Resource(id: $0.id, name: $0.name.trimmed, left: $0.remaining, uses: $0.uses) }
        spellSlots = spellSlotMaximums.enumerated().compactMap { index, maximum in
            guard maximum > 0 else { return nil }
            let level = index + 1
            return SpellSlots(level: level, left: max(0, maximum - character.spellSlotsUsed(atLevel: level)), maximum: maximum)
        }
    }

    public var isEmpty: Bool { resources.isEmpty && spellSlots.isEmpty }
}

/// One use the DM gives back to a player's character: of an ability, or a spell slot of a level.
public struct UseGiveBack: Codable, Hashable, Sendable {
    public var resourceID: UUID?
    public var spellSlotLevel: Int?
    /// "Rage", or "1st-level spell slot", for the log.
    public var name: String

    public init(resourceID: UUID? = nil, spellSlotLevel: Int? = nil, name: String) {
        self.resourceID = resourceID
        self.spellSlotLevel = spellSlotLevel
        self.name = name
    }

    public static func resource(_ resource: PlayerUsesReport.Resource) -> UseGiveBack {
        UseGiveBack(resourceID: resource.id, name: resource.name)
    }

    public static func spellSlot(level: Int) -> UseGiveBack {
        UseGiveBack(spellSlotLevel: level, name: "\(Spell.ordinal(level))-level spell slot")
    }
}

extension PlayerCharacter {
    /// Applies a use the DM gave back.
    public mutating func apply(_ giveBack: UseGiveBack) {
        if let id = giveBack.resourceID { restoreResource(id) }
        if let level = giveBack.spellSlotLevel { restoreSpellSlot(level: level) }
    }
}

extension Campaign {
    /// What a player's character has left, as their phone last reported it.
    public func usesReport(of playerID: String) -> PlayerUsesReport? {
        for event in combatEvents.reversed() where event.playerID == playerID && event.authorID == playerID {
            if case .usesReported(let report) = event.kind { return report }
        }
        return nil
    }
}

extension CampaignManager {
    /// The player's phone reports what their character has left, so the DM can give a use back. Nothing is sent if
    /// the last report already says the same.
    @discardableResult
    public func reportUses(_ report: PlayerUsesReport, inCampaign code: String) async throws -> Campaign? {
        let campaign = try requireCampaign(code)
        guard campaign.role(of: me.id) == .player, campaign.usesReport(of: me.id) != report else { return nil }
        return try await record([CombatEvent(playerID: me.id, kind: .usesReported(report), authorID: me.id,
                                             date: nextDate(campaign))], code: code)
    }

    /// The DM gives a player's character back one use of an ability or a spell slot.
    @discardableResult
    public func giveBackUse(_ giveBack: UseGiveBack, to playerID: String, inCampaign code: String) async throws -> Campaign {
        let campaign = try requireCampaign(code)
        guard campaign.role(of: me.id) == .dungeonMaster else { throw CombatError.onlyDungeonMaster }
        guard campaign.player(id: playerID) != nil else { throw CampaignError.playerNotFound }
        let name = campaign.characterName(of: playerID)
        return try await record([CombatEvent(playerID: playerID, kind: .useGivenBack(giveBack), authorID: me.id,
                                             date: nextDate(campaign), note: "Gave \(name) back one \(giveBack.name)")],
                                code: code)
    }
}
