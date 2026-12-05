import Foundation
import CrusadersKit

/// Whose maps a map screen shows: a character's in their campaign library, or the DM's in their DM library.
enum MapOwner: Hashable {
    case character(PlayerCharacter.ID, code: String)
    case dungeonMaster(code: String)

    var code: String {
        switch self {
        case .character(_, let code), .dungeonMaster(let code): return code
        }
    }
}

/// The DM library on the DM's campaign page: maps, sessions with notes pages, the narrative plan
/// and private notes on each player. Saved in the DM's private iCloud, so only the DM sees it.
extension AppModel {
    func reloadDungeonMasterLibraries() {
        guard let dungeonMasterLibraryStore else { return }
        do {
            dungeonMasterLibraries = try dungeonMasterLibraryStore.loadDungeonMasterLibraries()
            dungeonMasterLibraryProblem = nil
        } catch {
            dungeonMasterLibraryProblem = "Couldn't load your DM library: \(error.localizedDescription)"
        }
        reloadMapAssets()
    }

    /// True when this user runs the campaign, so it has a DM library.
    func isDungeonMaster(code: String) -> Bool {
        guard let campaign = campaigns.campaign(code: code) else { return false }
        return campaigns.role(in: campaign) == .dungeonMaster
    }

    func dungeonMasterLibrary(code: String) -> DungeonMasterLibrary {
        dungeonMasterLibraries[code] ?? DungeonMasterLibrary()
    }

    /// Changes the DM's library in a campaign and saves it. Nothing changes if `change` throws,
    /// or if the writing would grow too big for its iCloud record.
    @discardableResult
    func updateDungeonMasterLibrary<T>(code: String, _ change: (inout DungeonMasterLibrary) throws -> T) throws -> T {
        guard isDungeonMaster(code: code) else { throw DungeonMasterLibraryError.onlyDungeonMaster }
        var library = dungeonMasterLibrary(code: code)
        let result = try change(&library)
        try library.checkSize()
        dungeonMasterLibraries[code] = library.isEmpty ? nil : library
        if let dungeonMasterLibraryStore {
            do {
                try dungeonMasterLibraryStore.saveDungeonMasterLibrary(library, code: code)
                dungeonMasterLibraryProblem = nil
            } catch {
                dungeonMasterLibraryProblem = "Couldn't save your DM library: \(error.localizedDescription)"
            }
        }
        return result
    }

    // MARK: Maps (shared with the character's campaign library)

    func maps(of owner: MapOwner) -> WorldMapBook {
        switch owner {
        case .character(let characterID, let code):
            let others = character(id: characterID)?.mapPictureBytes(excluding: code) ?? 0
            return campaignLibrary(for: characterID, code: code).mapBook(otherCharacterBytes: others)
        case .dungeonMaster(let code):
            return dungeonMasterLibrary(code: code).mapBook
        }
    }

    @discardableResult
    func updateMaps<T>(of owner: MapOwner, _ change: (inout WorldMapBook) throws -> T) throws -> T {
        switch owner {
        case .character(let characterID, let code):
            return try updateCampaignLibrary(for: characterID, code: code) { library, others in
                try library.changeMaps(otherCharacterBytes: others, change)
            }
        case .dungeonMaster(let code):
            return try updateDungeonMasterLibrary(code: code) { try $0.changeMaps(change) }
        }
    }

    // MARK: Sessions and players

    /// When a session started, for the session list. Session 1 has no start: it's the campaign's beginning.
    func sessionStart(_ session: Int, code: String) -> SessionStart? {
        campaigns.campaign(code: code)?.sessionStarts.first { $0.number == session }
    }

    @discardableResult
    func saveSessionPage(id: UUID?, title: String, text: String, session: Int, code: String) throws -> DMPage {
        try updateDungeonMasterLibrary(code: code) {
            try $0.saveSessionPage(id: id, title: title, text: text, session: session)
        }
    }

    /// Writes or changes a private note about a player, tagged with the session being played.
    @discardableResult
    func savePlayerNote(id: UUID?, title: String, text: String, playerID: String, code: String) throws -> DMPage {
        guard let campaign = campaigns.campaign(code: code) else { throw DungeonMasterLibraryError.onlyDungeonMaster }
        let notebook = dungeonMasterLibrary(code: code).notebook(for: playerID)
        let player = campaign.player(id: playerID)
            ?? CampaignMember(id: playerID, name: notebook?.playerName ?? "Former player")
        return try updateDungeonMasterLibrary(code: code) {
            try $0.savePlayerNote(id: id, title: title, text: text, about: player, session: campaign.currentSession)
        }
    }
}
