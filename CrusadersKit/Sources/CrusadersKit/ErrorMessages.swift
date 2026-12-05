import Foundation

/// Friendly messages shown in the UI when an action fails.
extension CharacterError: LocalizedError {
    public var errorDescription: String? {
        switch self {
        case .emptyName: return "Give your character a name."
        case .levelOutOfRange: return "Level must be between 1 and 20."
        case .missingRace: return "Pick a race."
        case .missingClass: return "Pick a class."
        case .invalidSubrace: return "Pick a subrace for this race."
        case .invalidAbilityScore: return "Ability scores must be between 3 and 18 before bonuses."
        case .invalidRacialBonus: return "Those racial bonus choices aren't allowed for this race."
        case .tooManySkills: return "You've picked more skills than your class allows."
        case .invalidSkill: return "One of those skills isn't on your class list."
        case .invalidExperience: return "Enter an amount of XP above zero."
        case .noImprovementPoints: return "No Ability Score Improvement points left to spend."
        case .abilityAtMaximum: return "Abilities can't go above 20."
        case .characterNotFound: return "That character no longer exists."
        case .invalidHitPointRolls: return "Roll hit points for every level, or switch to fixed hit points."
        case .noHitDiceLeft: return "No hit dice left to spend. A long rest brings half of them back."
        }
    }
}

extension CampaignError: LocalizedError {
    public var errorDescription: String? {
        switch self {
        case .emptyName: return "Give your campaign a name."
        case .emptyPlayerName: return "Enter your name so the party knows who you are."
        case .invalidJoinCode: return "Join codes are 6 digits."
        case .campaignNotFound: return "No campaign uses that code."
        case .alreadyJoined: return "You're already in that campaign."
        case .codeTaken: return "Couldn't find a free join code. Please try again."
        case .directoryUnavailable: return "Couldn't reach iCloud. Check you're online and signed in to iCloud, then try again."
        case .noCharacterSelected: return "Pick one of your characters to join with."
        case .onlyDungeonMasterCanAdd: return "Only the Dungeon Master can add items."
        case .notYourInventory: return "You can only remove items from your own character."
        case .invalidQuantity: return "Enter a quantity of 1 or more."
        case .itemNotInInventory: return "That item isn't in the inventory any more."
        case .playerNotFound: return "That player isn't in this campaign."
        case .notYourCharacter: return "You can only change your own character's equipment."
        case .notAPlayer: return "Only players leave a campaign. As its Dungeon Master you can delete it instead."
        case .onlyDungeonMasterCanDelete: return "Only the Dungeon Master can delete this campaign."
        }
    }
}

extension ChatError: LocalizedError {
    public var errorDescription: String? {
        switch self {
        case .emptyMessage: return "Write a message first."
        case .messageTooLong: return "That message is too long. Keep it under \(CampaignChat.maxLength) characters."
        case .notAllowed: return "Only the Dungeon Master and that player can read this private chat."
        case .onlyDungeonMasterCanNarrate: return "Only the Dungeon Master can narrate."
        case .privateChatNotReady: return "Your private chat opens once the Dungeon Master opens it on their phone. Pull down to check again."
        case .unavailable: return "Couldn't reach iCloud. Check you're online and signed in to iCloud, then try again."
        case .iCloud(let step, let reason): return "Couldn't \(step). \(reason)"
        case .onlyDungeonMasterCanShareMaps: return "Only the Dungeon Master can send maps."
        case .mapTooLarge: return "That map is too big to send. Try a smaller picture."
        }
    }
}

extension EquipError: LocalizedError {
    public var errorDescription: String? {
        switch self {
        case .notInInventory: return "That item isn't in the inventory any more."
        case .notEquippable: return "That item can't be worn or wielded."
        case .needsBaseItem: return "Pick which armour or weapon this magic item is first."
        case .invalidBaseItem: return "This magic item can't be made from that."
        case .wrongSlot: return "That item doesn't go there."
        case .needsBothHands(let item): return "This weapon needs both hands. Put away \(item) first."
        case .handsFull(let item): return "Your hands are full. Put away \(item) first."
        case .notVersatile: return "Only versatile weapons can be used with one or both hands."
        case .noAttunementNeeded: return "That item doesn't need attunement."
        case .attunementFull: return "You can only be attuned to \(Loadout.maxAttuned) magic items at once. End attunement to one first."
        }
    }
}

extension CombatError: LocalizedError {
    public var errorDescription: String? {
        switch self {
        case .invalidAmount: return "Enter an amount of 1 or more."
        case .onlyDungeonMaster: return "Only the Dungeon Master can do that."
        case .notYourCharacter: return "You can only do that to your own character."
        case .cantUseItem: return "That item can't be used from here."
        }
    }
}

extension CoinError: LocalizedError {
    public var errorDescription: String? {
        switch self {
        case .invalidAmount: return "Enter an amount of 1 or more."
        case .notEnoughMoney: return "Not enough coins for that."
        case .onlyDungeonMasterCanGive: return "Only the Dungeon Master can give coins."
        case .notYourPurse: return "You can only spend your own coins."
        }
    }
}

extension PDFSheetError: LocalizedError {
    public var errorDescription: String? {
        switch self {
        case .unreadable: return "That file isn't a PDF that can be opened."
        case .noValues: return "This PDF has no character sheet values. Export the sheet from D&D Beyond and try again."
        }
    }
}

extension ActionError: LocalizedError {
    public var errorDescription: String? {
        switch self {
        case .noSpellSlot(let level):
            return "No \(Spell.ordinal(level))-level spell slots left. Take a rest to get them back."
        case .noAmmunition(let kind):
            return "No \(kind.plural) left. Ask the Dungeon Master for more."
        case .noUsesLeft(let name):
            return "No uses of \(name) left. Take a rest to get them back."
        case .ammunitionNeedsCampaign:
            return "Ammunition comes from a campaign inventory. Join a campaign with this character to fire it."
        }
    }
}
