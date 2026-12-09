import SwiftUI
import UIKit
import CrusadersKit

/// Maps the DM sends in the chat: the DM sends what players may see, players add it to their character's maps,
/// and a newer send (or a reveal) updates every copy.
extension AppModel {
    // MARK: Players

    /// The character this user plays in a campaign, whose maps a sent map goes into.
    func myCharacterID(inCampaign code: String) -> PlayerCharacter.ID? {
        campaigns.campaign(code: code)?.player(id: campaigns.me.id)?.character?.id
    }

    enum SharedMapStatus: Equatable {
        /// Not in the player's maps yet.
        case notAdded
        /// In the player's maps, as this version or newer.
        case added
        /// In the player's maps, but this is newer.
        case updateAvailable
        /// The DM themselves, or someone with no character in the campaign.
        case unavailable
    }

    func status(of shared: SharedMap, code: String) -> SharedMapStatus {
        guard let characterID = myCharacterID(inCampaign: code) else { return .unavailable }
        guard let copy = maps(of: .character(characterID, code: code)).copy(of: shared.sourceMapID),
              let source = copy.sharedFrom else { return .notAdded }
        return source.version < shared.version ? .updateAvailable : .added
    }

    /// "Add to my maps": puts the map in the character's campaign maps, or updates the copy already there.
    @discardableResult
    func addSharedMap(_ shared: SharedMap, code: String) throws -> WorldMap {
        guard let characterID = myCharacterID(inCampaign: code) else { throw CampaignLibraryError.notInCampaign }
        return try updateMaps(of: .character(characterID, code: code)) { try $0.add(shared) }
    }

    /// Brings every map the player already added up to the newest version sent in the loaded chats.
    /// Maps they never added stay out: adding is their choice.
    func updateSharedMapCopies(code: String) {
        guard let campaign = campaigns.campaign(code: code), let characterID = myCharacterID(inCampaign: code) else { return }
        let book = maps(of: .character(characterID, code: code))
        for shared in chat.newestSharedMaps(in: campaign).values {
            guard let copy = book.copy(of: shared.sourceMapID), let source = copy.sharedFrom,
                  source.version < shared.version else { continue }
            try? addSharedMap(shared, code: code)
        }
    }

    // MARK: The DM

    /// Sends the players' version of a DM map to a chat: hidden parts left out and covered in fog.
    @discardableResult
    func sendMap(_ mapID: UUID, code: String, to channel: ChatChannel, now: Date = Date()) async throws -> ChatMessage {
        guard let campaign = campaigns.campaign(code: code) else { throw ChatError.notAllowed }
        guard let map = maps(of: .dungeonMaster(code: code)).map(id: mapID) else { throw CampaignLibraryError.mapNotFound }
        guard let snapshot = MapSnapshot.render(map, shelf: mapAssetShelf) else { throw ChatError.mapTooLarge }
        let shared = SharedMap.make(from: map, picture: snapshot.picture, pictureAspect: snapshot.aspect, version: now)
        let message = try await chat.sendMap(shared, in: channel, campaign: campaign, as: campaigns.me, now: now)
        try updateMaps(of: .dungeonMaster(code: code)) { try $0.markSent(mapID, to: channel) }
        return message
    }

    /// Reveals hidden parts of a DM map, then sends the new version to every chat it was sent to before,
    /// so players' copies update by themselves. `ids` empty: reveal everything.
    func reveal(_ ids: [UUID], onMap mapID: UUID, code: String) async throws {
        try updateMaps(of: .dungeonMaster(code: code)) { book in
            guard var drawing = book.map(id: mapID)?.drawing else { throw CampaignLibraryError.mapNotFound }
            if ids.isEmpty { drawing.revealAll() } else { ids.forEach { drawing.reveal($0) } }
            try book.setDrawing(drawing, ofMap: mapID)
        }
        try await resendMap(mapID, code: code)
    }

    /// Sends a DM map again to every chat it went to, e.g. after the DM changes it in the builder.
    func resendMap(_ mapID: UUID, code: String) async throws {
        guard let map = maps(of: .dungeonMaster(code: code)).map(id: mapID) else { return }
        for channel in map.sharedTo {
            try await sendMap(mapID, code: code, to: channel)
        }
    }
}

/// A picture of the players' version of a map, made on the DM's phone to send in the chat.
enum MapSnapshot {
    /// The longest side of the picture players get.
    static let side: CGFloat = 1400

    @MainActor
    static func render(_ map: WorldMap, shelf: MapAssetShelf) -> (picture: Data, aspect: Double)? {
        let pictureAspect = map.picture.flatMap(UIImage.init(data:)).map { Double($0.size.width / max(1, $0.size.height)) }
        let aspect = map.aspect(pictureAspect: pictureAspect)
        let size = aspect >= 1 ? CGSize(width: side, height: side / aspect) : CGSize(width: side * aspect, height: side)
        var playersMap = map
        playersMap.drawing = map.drawing?.forPlayers
        // The terrain paint is part of the picture (at the same wash the DM sees), so players see forests, hills and
        // water too. Under hidden areas it was turned back to open ground by `forPlayers`, and fog covers it anyway.
        let view = MapArtworkView(map: playersMap, shelf: shelf, hiddenStyle: .fog)
            .frame(width: size.width, height: size.height)
        let renderer = ImageRenderer(content: view)
        renderer.scale = 1
        guard let image = renderer.uiImage, let picture = MapPictureProcessing.prepare(image) else { return nil }
        return (picture, aspect)
    }
}
