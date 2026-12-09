import Foundation
import UniformTypeIdentifiers
import CrusadersKit

extension UTType {
    /// A map saved to the phone (`MapFile`). Declared in project.yml (UTExportedTypeDeclarations).
    static let crusadersMap = UTType(exportedAs: "com.randomedp.crusaders.map", conformingTo: .data)
}

/// A map file opened from Files (or shared to the app), waiting for a library to go in.
struct PendingMapFile: Identifiable {
    let id = UUID()
    var file: MapFile
}

/// A library a map file can be opened into.
struct MapDestination: Identifiable, Hashable {
    var owner: MapOwner
    var title: String
    var subtitle: String
    var id: MapOwner { owner }
}

/// Saving maps to the phone as files, and opening them again, so maps can be deleted in the app to free room.
extension AppModel {
    /// The file for one of the user's maps, with the imported assets it uses.
    func mapFile(_ mapID: UUID, of owner: MapOwner, now: Date = Date()) throws -> MapFile {
        guard let map = maps(of: owner).map(id: mapID) else { throw CampaignLibraryError.mapNotFound }
        return MapFile.make(from: map, shelf: mapAssetShelf, campaignCode: owner.code, savedAt: now)
    }

    /// Whether a URL the app was asked to open is a saved map (anything else is treated as a character sheet PDF).
    static func isMapFile(_ url: URL) -> Bool {
        url.pathExtension.lowercased() == MapFile.fileExtension
    }

    /// Reads a map file opened from Files or shared to the app. It waits in `pendingMapFile` until the user picks
    /// a library for it.
    func openMapFile(at url: URL) {
        do {
            pendingMapFile = PendingMapFile(file: try readMapFile(at: url))
            importProblem = nil
        } catch {
            importProblem = error.localizedDescription
        }
    }

    /// Reads a map file, cleaning up the copy iOS puts in Documents/Inbox.
    func readMapFile(at url: URL) throws -> MapFile {
        let scoped = url.startAccessingSecurityScopedResource()
        defer {
            if scoped { url.stopAccessingSecurityScopedResource() }
            if url.pathComponents.contains("Inbox") { try? FileManager.default.removeItem(at: url) }
        }
        let data: Data
        do {
            data = try Data(contentsOf: url)
        } catch {
            throw MapFileError.notAMapFile
        }
        return try MapFile.decode(data)
    }

    /// Where a map can go: the DM library of each campaign the user runs (first, since only there can it be
    /// edited in the builder), then each character's library in the campaigns they play.
    var mapDestinations: [MapDestination] {
        let me = campaigns.me.id
        var running: [MapDestination] = []
        var playing: [MapDestination] = []
        for campaign in campaigns.campaigns {
            if campaigns.role(in: campaign) == .dungeonMaster {
                running.append(MapDestination(owner: .dungeonMaster(code: campaign.joinCode), title: campaign.name,
                                              subtitle: "Your DM maps (you can edit it in the map builder)"))
            } else if let characterID = campaign.player(id: me)?.character?.id, character(id: characterID) != nil {
                let name = character(id: characterID)?.name ?? "Your character"
                playing.append(MapDestination(owner: .character(characterID, code: campaign.joinCode), title: campaign.name,
                                              subtitle: "\(name)'s maps"))
            }
        }
        return running + playing
    }

    /// Adds a saved map to a library, putting any imported assets it uses back on the DM's shelf. Opened in the
    /// campaign it was saved from, a DM map keeps the chats it was sent to, so sending it again updates players.
    @discardableResult
    func addSavedMap(_ file: MapFile, to owner: MapOwner) throws -> WorldMap {
        var shelf = mapAssetShelf
        let newAssets = try shelf.addAssets(from: file)
        let added: WorldMap
        switch owner {
        case .dungeonMaster(let code):
            added = try updateMaps(of: owner) {
                try $0.addSaved(file.map, keepSharing: file.campaignCode == code, keepSource: false)
            }
        case .character:
            added = try updateMaps(of: owner) { try $0.addSaved(file.map, keepSharing: false) }
        }
        if !newAssets.isEmpty, let store = dungeonMasterLibraryStore as? MapAssetStore {
            for asset in newAssets { try? store.saveMapAsset(asset) }
        }
        mapAssetShelf = shelf
        return added
    }
}
