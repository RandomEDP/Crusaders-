import Foundation
import CrusadersKit

/// The campaign library inside a character's profile: maps, creatures, characters and notes the character keeps
/// in one campaign. Saved with the character in their private iCloud, so only the player sees it.
extension AppModel {
    /// The campaign, if this user plays the character in it. The library only exists there.
    func libraryCampaign(for characterID: PlayerCharacter.ID, code: String) -> Campaign? {
        campaigns(playing: characterID).first { $0.joinCode == code }
    }

    func campaignLibrary(for characterID: PlayerCharacter.ID, code: String) -> CampaignLibrary {
        character(id: characterID)?.campaignLibrary(code) ?? CampaignLibrary()
    }

    /// How much the character can write, from their sheet in that campaign.
    func libraryLimits(for characterID: PlayerCharacter.ID, code: String) -> LibraryWordLimits? {
        sheet(for: characterID, campaignCode: code).map(LibraryWordLimits.init(sheet:))
    }

    /// The campaign's current session number (1 until the DM presses "New session").
    func currentSession(code: String) -> Int {
        campaigns.campaign(code: code)?.currentSession ?? 1
    }

    /// Changes the character's library in a campaign and saves the character. Nothing is saved if `change` throws.
    @discardableResult
    func updateCampaignLibrary<T>(for characterID: PlayerCharacter.ID, code: String,
                                  _ change: (inout CampaignLibrary, _ otherMapBytes: Int) throws -> T) throws -> T {
        guard libraryCampaign(for: characterID, code: code) != nil else { throw CampaignLibraryError.notInCampaign }
        var result: T?
        try updateCharacterThrowing(characterID) { character in
            let others = character.mapPictureBytes(excluding: code)
            result = try character.updateCampaignLibrary(code) { try change(&$0, others) }
        }
        guard let result else { throw CharacterError.characterNotFound }
        return result
    }

    /// Writes or changes a creature, character or note, checking the word limits.
    @discardableResult
    func saveLibraryEntry(id: UUID?, title: String, text: String, in shelf: LibraryShelf,
                          characterID: PlayerCharacter.ID, code: String) throws -> LibraryEntry {
        guard let limits = libraryLimits(for: characterID, code: code) else { throw CharacterError.characterNotFound }
        let session = currentSession(code: code)
        return try updateCampaignLibrary(for: characterID, code: code) { library, _ in
            try library.save(id: id, title: title, text: text, in: shelf, limits: limits, session: session)
        }
    }

    /// The DM starts the next session: a line in the chat, and a fresh notes allowance for everyone.
    func startNewSession(inCampaign code: String) async throws {
        try await campaigns.startNewSession(inCampaign: code)
    }
}
