import Foundation

/// The built-in assets the DM can place on a world map. Which ones are offered depends on the map's scale
/// (`MapAssetSet`); some come in more than one style.
public enum MapAssetKind: String, Codable, CaseIterable, Hashable, Sendable, Identifiable {
    // World and continent
    case capital
    case mountainRange
    case desert
    case volcano
    /// No longer offered (swamps took its place); kept so maps that already have one still show it.
    case lake
    case sea
    // Shared by bigger scales
    case castle
    case city
    case forest
    // Kingdom and region
    case town
    case village
    case fort
    case tower
    case temple
    case ruins
    case port
    case cave
    /// Where a party can board a ship. Offered at every scale.
    case dock
    case bridge
    case mountains
    case hills
    case swamp
    // Town and village
    case house
    case tavern
    case blacksmith
    case shop
    case marketStall
    case stables
    case mill
    case farm
    case well
    case townWall
    case gate
    case trees

    public var id: String { rawValue }

    public var label: String {
        switch self {
        case .capital: return "Kingdom capital"
        case .mountainRange: return "Mountain range"
        case .desert: return "Desert"
        case .volcano: return "Volcano"
        case .lake: return "Lake"
        case .sea: return "Sea"
        case .castle: return "Castle"
        case .city: return "City"
        case .forest: return "Forest"
        case .town: return "Town"
        case .village: return "Village"
        case .fort: return "Fort"
        case .tower: return "Tower"
        case .temple: return "Temple"
        case .ruins: return "Ruins"
        case .port: return "Port"
        case .cave: return "Cave or dungeon"
        case .dock: return "Dock"
        case .bridge: return "Bridge"
        case .mountains: return "Mountains"
        case .hills: return "Hills"
        case .swamp: return "Swamp"
        case .house: return "House"
        case .tavern: return "Tavern or inn"
        case .blacksmith: return "Blacksmith"
        case .shop: return "Shop"
        case .marketStall: return "Market stall"
        case .stables: return "Stables"
        case .mill: return "Mill"
        case .farm: return "Farm"
        case .well: return "Well"
        case .townWall: return "Town wall"
        case .gate: return "Gate"
        case .trees: return "Trees"
        }
    }

    /// The scales this asset is offered at.
    public var sets: Set<MapAssetSet> {
        switch self {
        case .capital, .mountainRange, .desert, .sea: return [.world]
        // Retired: swamps are offered on the big maps instead.
        case .lake: return []
        case .swamp: return [.world, .kingdom]
        case .dock: return [.world, .kingdom, .town]
        // A volcano stands out on a region or kingdom map as well as a continent.
        case .castle, .city, .forest, .volcano: return [.world, .kingdom]
        case .town, .village, .fort, .tower, .ruins, .port, .cave, .bridge, .mountains, .hills: return [.kingdom]
        case .temple: return [.kingdom, .town]
        case .house, .tavern, .blacksmith, .shop, .marketStall, .stables, .mill, .farm, .well, .townWall, .gate, .trees:
            return [.town]
        }
    }

    /// How many looks the asset has (castles and houses have three).
    public var styleCount: Int {
        switch self {
        case .castle, .house: return 3
        default: return 1
        }
    }

    /// The built-in assets offered at a scale, in the order of the tray.
    public static func offered(in set: MapAssetSet) -> [MapAssetKind] {
        allCases.filter { $0.sets.contains(set) }
    }
}

/// The lines the DM can draw. Like assets, which pens are offered depends on the scale.
public enum MapPen: String, Codable, CaseIterable, Hashable, Sendable, Identifiable {
    /// Coasts, lake shores and anything else: plain ink. Offered at every scale.
    case coast
    case river
    case road
    case border
    case street

    public var id: String { rawValue }

    public var label: String {
        switch self {
        case .coast: return "Coast"
        case .river: return "River"
        case .road: return "Road"
        case .border: return "Border"
        case .street: return "Street"
        }
    }

    public static func offered(in set: MapAssetSet) -> [MapPen] {
        switch set {
        case .world: return [.coast, .river, .border]
        case .kingdom: return [.coast, .river, .road, .border]
        case .town: return [.coast, .street, .river]
        }
    }
}

/// The built-in backgrounds a new map can start from. An imported picture (`WorldMap.picture`) is used instead
/// when there is one.
public enum MapBackground: String, Codable, CaseIterable, Hashable, Sendable, Identifiable {
    case parchment
    case agedParchment
    case seaChart
    case darkLeather

    public var id: String { rawValue }

    public var label: String {
        switch self {
        case .parchment: return "Parchment"
        case .agedParchment: return "Aged parchment"
        case .seaChart: return "Sea chart"
        case .darkLeather: return "Dark leather"
        }
    }

    /// Lines and names are drawn light on a dark background.
    public var isDark: Bool { self == .darkLeather }

    /// Built-in backgrounds are 4:3, wider than tall.
    public static let aspect = 4.0 / 3.0
}

// MARK: - The DM's own assets

/// A picture the DM imported to use as an asset. It stays on their asset shelf for any of their maps,
/// in any campaign, until they delete it.
public struct MapCustomAsset: Identifiable, Codable, Hashable, Sendable {
    public let id: UUID
    public var name: String
    /// A PNG with a clear background (see `MapAssetShelf.hasClearBackground`), at most `MapAssetShelf.maxPixelSize`.
    public var picture: Data
    /// The scales it's offered at.
    public var sets: Set<MapAssetSet>

    public init(id: UUID = UUID(), name: String, picture: Data, sets: Set<MapAssetSet> = Set(MapAssetSet.allCases)) {
        self.id = id
        self.name = name
        self.picture = picture
        self.sets = sets
    }
}

public enum MapAssetError: Error, Equatable, Sendable {
    case emptyName
    case nameTooLong(limit: Int)
    case noClearBackground
    case pictureTooLarge
    case shelfFull(limit: Int)
    case noScaleChosen
    case assetNotFound
}

extension MapAssetError: LocalizedError {
    public var errorDescription: String? {
        switch self {
        case .emptyName: return "Give the asset a name."
        case .nameTooLong(let limit): return "Keep the name to \(limit) letters."
        case .noClearBackground:
            return "That picture has a solid background. Use a picture with a clear background, like a PNG cut-out."
        case .pictureTooLarge: return "That picture is too big to save. Try a simpler one."
        case .shelfFull(let limit): return "You have \(limit) imported assets, the most you can keep. Delete one to add another."
        case .noScaleChosen: return "Pick at least one scale for it to show up in."
        case .assetNotFound: return "That asset isn't on your shelf any more."
        }
    }
}

/// Every asset the DM has imported. Kept in the DM's private iCloud, one record per asset.
public struct MapAssetShelf: Hashable, Sendable {
    public static let maxAssets = 40
    public static let maxPixelSize = 512
    public static let maxBytes = 150_000
    public static let maxNameLength = 40
    /// At least this share of the picture must be see-through for it to count as having a clear background.
    public static let minimumClearShare = 0.05

    public private(set) var assets: [MapCustomAsset]

    public init(assets: [MapCustomAsset] = []) {
        self.assets = assets
    }

    public func asset(id: UUID) -> MapCustomAsset? {
        assets.first { $0.id == id }
    }

    /// The imported assets offered at a scale, in the order they were imported.
    public func offered(in set: MapAssetSet) -> [MapCustomAsset] {
        assets.filter { $0.sets.contains(set) }
    }

    /// Whether a picture has a clear background, from the alpha (opacity) value of every pixel: enough of it
    /// must be (nearly) see-through. A picture with no alpha at all has no clear background.
    public static func hasClearBackground(alpha: [UInt8]) -> Bool {
        guard !alpha.isEmpty else { return false }
        let clear = alpha.reduce(0) { $0 + ($1 < 16 ? 1 : 0) }
        return Double(clear) / Double(alpha.count) >= minimumClearShare
    }

    /// Checks and adds an import. `clearBackground` comes from `hasClearBackground(alpha:)` on the picture's pixels.
    @discardableResult
    public mutating func add(name rawName: String, picture: Data, clearBackground: Bool,
                             sets: Set<MapAssetSet>) throws -> MapCustomAsset {
        guard assets.count < Self.maxAssets else { throw MapAssetError.shelfFull(limit: Self.maxAssets) }
        let name = try Self.cleanName(rawName)
        guard clearBackground else { throw MapAssetError.noClearBackground }
        guard !picture.isEmpty, picture.count <= Self.maxBytes else { throw MapAssetError.pictureTooLarge }
        guard !sets.isEmpty else { throw MapAssetError.noScaleChosen }
        let asset = MapCustomAsset(name: name, picture: picture, sets: sets)
        assets.append(asset)
        return asset
    }

    public mutating func edit(_ id: UUID, name rawName: String, sets: Set<MapAssetSet>) throws {
        let name = try Self.cleanName(rawName)
        guard !sets.isEmpty else { throw MapAssetError.noScaleChosen }
        guard let index = assets.firstIndex(where: { $0.id == id }) else { throw MapAssetError.assetNotFound }
        assets[index].name = name
        assets[index].sets = sets
    }

    public mutating func delete(_ id: UUID) {
        assets.removeAll { $0.id == id }
    }

    /// Puts back an asset that was on a shelf before (from a saved map file), keeping its id so the maps that
    /// place it find it. One with that id already here is left as it is.
    mutating func restore(_ asset: MapCustomAsset) {
        guard self.asset(id: asset.id) == nil else { return }
        assets.append(asset)
    }

    static func cleanName(_ rawName: String) throws -> String {
        let name = rawName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { throw MapAssetError.emptyName }
        guard name.count <= maxNameLength else { throw MapAssetError.nameTooLong(limit: maxNameLength) }
        return name
    }
}

/// How the DM's imported assets are kept between launches.
@MainActor
public protocol MapAssetStore: AnyObject {
    func loadMapAssets() throws -> [MapCustomAsset]
    /// Adds or replaces one asset.
    func saveMapAsset(_ asset: MapCustomAsset) throws
    func deleteMapAsset(id: UUID) throws
}

/// Keeps imported assets in memory only. For previews and tests.
@MainActor
public final class InMemoryMapAssetStore: MapAssetStore {
    public private(set) var assets: [MapCustomAsset]
    public var failure: Error?

    public init(assets: [MapCustomAsset] = []) {
        self.assets = assets
    }

    public func loadMapAssets() throws -> [MapCustomAsset] {
        if let failure { throw failure }
        return assets
    }

    public func saveMapAsset(_ asset: MapCustomAsset) throws {
        if let failure { throw failure }
        if let index = assets.firstIndex(where: { $0.id == asset.id }) {
            assets[index] = asset
        } else {
            assets.append(asset)
        }
    }

    public func deleteMapAsset(id: UUID) throws {
        if let failure { throw failure }
        assets.removeAll { $0.id == id }
    }
}
