import Foundation

/// A map the DM sends to players in the chat: a picture of what players may see, plus what they need to measure
/// on it (scale, shape and the terrain they can see). Hidden parts are never in it.
public struct SharedMap: Codable, Hashable, Sendable {
    /// The DM's map this came from, so sending it again (or revealing more) updates the players' copies.
    public var sourceMapID: UUID
    public var title: String
    /// A JPEG of the map as players see it (see `MapPictureLimits`).
    public var picture: Data
    public var scaleMiles: Double?
    /// The terrain routes are found over, with hidden parts left out. Nil: open ground everywhere.
    public var terrain: MapTerrainGrid?
    /// When the DM sent this version: a newer one replaces an older one.
    public var version: Date

    public init(sourceMapID: UUID, title: String, picture: Data, scaleMiles: Double?, terrain: MapTerrainGrid?,
                version: Date = Date()) {
        self.sourceMapID = sourceMapID
        self.title = title
        self.picture = picture
        self.scaleMiles = scaleMiles
        self.terrain = terrain
        self.version = version
    }

    /// What to send for a DM's map. `picture` is the app's picture of `map.drawing.forPlayers`; the terrain is
    /// worked out here from the same, so hidden bridges and roads aren't given away.
    public static func make(from map: WorldMap, picture: Data, pictureAspect: Double?, version: Date = Date()) -> SharedMap {
        let visible = map.drawing?.forPlayers
        let terrain = MapTerrainMap(drawing: visible, aspect: map.aspect(pictureAspect: pictureAspect)).grid
        return SharedMap(sourceMapID: map.id, title: map.title, picture: picture, scaleMiles: map.scaleMiles,
                         terrain: terrain.isEmpty ? nil : terrain, version: version)
    }

    /// The chat text shown beside the map card, and on its own in older versions of the app.
    public var chatText: String { "Shared the map \u{201C}\(title)\u{201D}." }
}

/// Where a player's copy of a DM's map came from.
public struct SharedMapSource: Codable, Hashable, Sendable {
    public var mapID: UUID
    public var version: Date

    public init(mapID: UUID, version: Date) {
        self.mapID = mapID
        self.version = version
    }
}

extension WorldMapBook {
    /// The player's copy of a DM's map, if they've added it.
    public func copy(of sourceMapID: UUID) -> WorldMap? {
        maps.first { $0.sharedFrom?.mapID == sourceMapID }
    }

    /// Adds a map the DM sent, or updates the copy already there (keeping the player's own pins on it).
    /// An older version never replaces a newer one.
    @discardableResult
    public mutating func add(_ shared: SharedMap) throws -> WorldMap {
        guard MapPictureLimits.accepts(shared.picture) else { throw CampaignLibraryError.pictureTooLarge }
        var updated = copy(of: shared.sourceMapID) ?? WorldMap(title: shared.title)
        if let current = updated.sharedFrom, current.version >= shared.version { return updated }
        let isNew = updated.sharedFrom == nil
        updated.title = shared.title
        updated.picture = shared.picture
        updated.scaleMiles = shared.scaleMiles.map(MapScale.clamp)
        updated.drawing = shared.terrain.map { MapDrawing(terrain: $0) }
        updated.background = nil
        updated.sharedFrom = SharedMapSource(mapID: shared.sourceMapID, version: shared.version)
        var copy = self
        if isNew {
            copy.maps.append(updated)
        } else if let index = copy.maps.firstIndex(where: { $0.id == updated.id }) {
            copy.maps[index] = updated
        }
        if let allowance = pictureAllowance, copy.pictureBytes > allowance { throw CampaignLibraryError.mapPicturesFull }
        self = copy
        return updated
    }
}

extension ChatMessage {
    /// Whether this is a newer version of a map than the copy a player has.
    public func updates(_ map: WorldMap) -> Bool {
        guard let shared = sharedMap, let source = map.sharedFrom, source.mapID == shared.sourceMapID else { return false }
        return shared.version > source.version
    }
}

extension WorldMapBook {
    /// Remembers that the DM sent a map to a chat, so revealing a hidden part later sends the new version there too.
    public mutating func markSent(_ mapID: UUID, to channel: ChatChannel) throws {
        guard let map = map(id: mapID) else { throw CampaignLibraryError.mapNotFound }
        guard !map.sharedTo.contains(channel) else { return }
        try changeMap(mapID) { $0.sharedTo.append(channel) }
    }
}
