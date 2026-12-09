import Foundation

/// A map saved to the phone (Files) as a `.crusadersmap` file, so it can be deleted in the app to free room and
/// opened again later, still editable. It holds the whole map (picture, drawing with hidden parts, places, scale)
/// and the DM's imported assets it uses, so it looks the same on a phone whose shelf doesn't have them.
public struct MapFile: Codable, Hashable, Sendable {
    /// The file name ending, and the newest file layout this version of the app writes.
    public static let fileExtension = "crusadersmap"
    public static let currentFormat = 1

    public var format: Int
    public var map: WorldMap
    /// The imported assets placed on the map (`MapAssetSource.custom`).
    public var assets: [MapCustomAsset]
    /// The campaign the map was saved from, so opening it in the same campaign keeps the chats it was sent to.
    public var campaignCode: String?
    public var savedAt: Date

    public init(map: WorldMap, assets: [MapCustomAsset] = [], campaignCode: String? = nil, savedAt: Date = Date()) {
        self.format = Self.currentFormat
        self.map = map
        self.assets = assets
        self.campaignCode = campaignCode
        self.savedAt = savedAt
    }

    /// The file for a map, with just the shelf assets it uses.
    public static func make(from map: WorldMap, shelf: MapAssetShelf, campaignCode: String?, savedAt: Date = Date()) -> MapFile {
        let used = Set(map.drawing?.assets.compactMap { placed -> UUID? in
            if case .custom(let id) = placed.source { return id }
            return nil
        } ?? [])
        return MapFile(map: map, assets: shelf.assets.filter { used.contains($0.id) }, campaignCode: campaignCode,
                       savedAt: savedAt)
    }

    public func encoded() throws -> Data {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.sortedKeys]
        return try encoder.encode(self)
    }

    public static func decode(_ data: Data) throws -> MapFile {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let file: MapFile
        do {
            file = try decoder.decode(MapFile.self, from: data)
        } catch {
            throw MapFileError.notAMapFile
        }
        guard file.format <= currentFormat else { throw MapFileError.newerVersion }
        return file
    }

    /// A file name made from the map's title, without characters Files won't take.
    public var fileName: String { Self.fileName(for: map.title) }

    public static func fileName(for title: String) -> String {
        let banned = CharacterSet(charactersIn: "/\\:?%*|\"<>").union(.controlCharacters).union(.newlines)
        let cleaned = title.unicodeScalars.map { banned.contains($0) ? "-" : String($0) }.joined()
            .trimmingCharacters(in: .whitespaces)
        let name = cleaned.isEmpty ? "Map" : String(cleaned.prefix(80))
        return "\(name).\(fileExtension)"
    }

    enum CodingKeys: String, CodingKey { case format, map, assets, campaignCode, savedAt }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        format = try container.decode(Int.self, forKey: .format)
        map = try container.decode(WorldMap.self, forKey: .map)
        assets = (try? container.decodeIfPresent([MapCustomAsset].self, forKey: .assets)) ?? []
        campaignCode = try? container.decodeIfPresent(String.self, forKey: .campaignCode)
        savedAt = (try? container.decodeIfPresent(Date.self, forKey: .savedAt)) ?? Date()
    }
}

public enum MapFileError: Error, Equatable, Sendable {
    case notAMapFile
    case newerVersion
    /// The DM's shelf has no room for the imported assets the map uses.
    case shelfFull(needed: Int, limit: Int)
    /// Nowhere to put the map: no campaign to add it to.
    case noPlaceForIt
}

extension MapFileError: LocalizedError {
    public var errorDescription: String? {
        switch self {
        case .notAMapFile: return "That file isn't a Crusaders map, or it's damaged."
        case .newerVersion: return "That map was saved by a newer version of Crusaders. Update the app to open it."
        case .shelfFull(let needed, let limit):
            return "The map uses \(needed) of your imported assets that aren't on your shelf, and the shelf holds \(limit). Delete some imported assets first."
        case .noPlaceForIt: return "Join or create a campaign first: maps live in a campaign's library."
        }
    }
}

extension WorldMapBook {
    /// Adds a map opened from a file. It keeps its id (so players' copies of a DM map still update when it's sent
    /// again) unless a map with that id is already here, when it becomes a second copy with a new id.
    /// `keepSharing`: the chats it was sent to still apply (opened in the campaign it was saved from).
    @discardableResult
    public mutating func addSaved(_ saved: WorldMap, keepSharing: Bool, keepSource: Bool = true) throws -> WorldMap {
        guard MapPictureLimits.accepts(saved.picture) else { throw CampaignLibraryError.pictureTooLarge }
        if let drawing = saved.drawing, drawing.estimatedBytes > MapDrawingLimits.maxBytes { throw MapDrawingError.drawingTooBig }
        let title = saved.title.trimmingCharacters(in: .whitespacesAndNewlines)
        let clash = map(id: saved.id) != nil
        var added = WorldMap(id: clash ? UUID() : saved.id, title: title.isEmpty ? "Map" : title, picture: saved.picture,
                             places: saved.places, drawing: saved.drawing, background: saved.background,
                             scaleMiles: saved.scaleMiles, sharedFrom: saved.sharedFrom,
                             sharedTo: keepSharing && !clash ? saved.sharedTo : [])
        // A second copy of a DM's map would fight the first for updates: only one copy follows the DM.
        if !keepSource || added.sharedFrom.map({ copy(of: $0.mapID) != nil }) == true { added.sharedFrom = nil }
        if let allowance = pictureAllowance, pictureBytes + added.artworkBytes > allowance {
            throw CampaignLibraryError.mapPicturesFull
        }
        maps.append(added)
        return added
    }
}

extension MapAssetShelf {
    /// The assets a map file brings that aren't on this shelf yet.
    public func missing(from file: MapFile) -> [MapCustomAsset] {
        file.assets.filter { asset(id: $0.id) == nil }
    }

    /// Puts a map file's assets on the shelf (ones already there are kept as they are). Nothing changes if
    /// they don't all fit.
    @discardableResult
    public mutating func addAssets(from file: MapFile) throws -> [MapCustomAsset] {
        let missing = missing(from: file).filter { !$0.picture.isEmpty && $0.picture.count <= Self.maxBytes }
        guard assets.count + missing.count <= Self.maxAssets else {
            throw MapFileError.shelfFull(needed: missing.count, limit: Self.maxAssets)
        }
        missing.forEach { restore($0) }
        return missing
    }
}
