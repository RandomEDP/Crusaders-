import Foundation

// MARK: - What can be drawn

/// How thick a pen draws.
public enum MapPenSize: String, Codable, CaseIterable, Hashable, Sendable, Identifiable {
    case fine
    case medium
    case bold

    public var id: String { rawValue }

    public var label: String {
        switch self {
        case .fine: return "Fine"
        case .medium: return "Medium"
        case .bold: return "Bold"
        }
    }

    /// The line width as a share of the map's width, so a line looks the same on a phone and in full screen.
    public var widthFraction: Double {
        switch self {
        case .fine: return 0.003
        case .medium: return 0.006
        case .bold: return 0.012
        }
    }
}

/// How big a placed asset (or a label's text) is drawn.
public enum MapItemSize: String, Codable, CaseIterable, Hashable, Sendable, Identifiable {
    case small
    case medium
    case large

    public var id: String { rawValue }

    public var label: String {
        switch self {
        case .small: return "Small"
        case .medium: return "Medium"
        case .large: return "Large"
        }
    }

    /// An asset's size as a share of the map's width.
    public var stampFraction: Double {
        switch self {
        case .small: return 0.04
        case .medium: return 0.065
        case .large: return 0.1
        }
    }

    /// Text height as a share of the map's width.
    public var labelFraction: Double {
        switch self {
        case .small: return 0.025
        case .medium: return 0.038
        case .large: return 0.055
        }
    }
}

/// A spot on the map, from 0 (left / top) to 1 (right / bottom) of the map's picture or drawing.
public struct MapPoint: Codable, Hashable, Sendable {
    public var x: Double
    public var y: Double

    public init(x: Double, y: Double) {
        self.x = MapPlace.clamp(x)
        self.y = MapPlace.clamp(y)
    }

    func distance(to other: MapPoint) -> Double {
        let dx = x - other.x
        let dy = y - other.y
        return (dx * dx + dy * dy).squareRoot()
    }

    /// Distance from this point to the segment a–b.
    func distance(toSegment a: MapPoint, _ b: MapPoint) -> Double {
        let dx = b.x - a.x
        let dy = b.y - a.y
        let lengthSquared = dx * dx + dy * dy
        guard lengthSquared > 0 else { return distance(to: a) }
        let t = max(0, min(1, ((x - a.x) * dx + (y - a.y) * dy) / lengthSquared))
        return distance(to: MapPoint(x: a.x + t * dx, y: a.y + t * dy))
    }
}

/// One line drawn with a pen.
public struct MapStroke: Identifiable, Hashable, Sendable {
    public let id: UUID
    public var pen: MapPen
    public var size: MapPenSize
    public var points: [MapPoint]
    /// Hidden from players until the DM reveals it.
    public var isHidden: Bool

    public init(id: UUID = UUID(), pen: MapPen, size: MapPenSize = .medium, points: [MapPoint], isHidden: Bool = false) {
        self.id = id
        self.pen = pen
        self.size = size
        self.points = points
        self.isHidden = isHidden
    }

    /// Drops points closer than `MapDrawingLimits.minimumPointSpacing` to the last one kept, so a slow finger
    /// doesn't fill the character's iCloud record. The first and last points always stay.
    public func thinned(spacing: Double = MapDrawingLimits.minimumPointSpacing) -> MapStroke {
        guard points.count > 2 else { return self }
        var kept = [points[0]]
        for point in points.dropFirst().dropLast() where point.distance(to: kept[kept.count - 1]) >= spacing {
            kept.append(point)
        }
        kept.append(points[points.count - 1])
        var copy = self
        copy.points = kept
        return copy
    }

    /// Whether the stroke passes within `radius` of a point.
    public func passes(near point: MapPoint, radius: Double) -> Bool {
        guard let first = points.first else { return false }
        if points.count == 1 { return point.distance(to: first) <= radius }
        return zip(points, points.dropFirst()).contains { point.distance(toSegment: $0, $1) <= radius }
    }
}

extension MapStroke: Codable {
    enum CodingKeys: String, CodingKey { case id, pen, size, points, hidden }

    /// Points are packed as two 16-bit numbers each (base64 in JSON): about a tenth of the room a list of
    /// decimals would take, and still finer than any screen.
    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encode(pen, forKey: .pen)
        try container.encode(size, forKey: .size)
        try container.encode(Self.pack(points), forKey: .points)
        if isHidden { try container.encode(true, forKey: .hidden) }
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            id: (try? container.decode(UUID.self, forKey: .id)) ?? UUID(),
            pen: (try? container.decode(MapPen.self, forKey: .pen)) ?? .coast,
            size: (try? container.decode(MapPenSize.self, forKey: .size)) ?? .medium,
            points: Self.unpack((try? container.decode(Data.self, forKey: .points)) ?? Data()),
            isHidden: (try? container.decodeIfPresent(Bool.self, forKey: .hidden)) ?? false
        )
    }

    static func pack(_ points: [MapPoint]) -> Data {
        var bytes = [UInt8]()
        bytes.reserveCapacity(points.count * 4)
        for point in points {
            for value in [point.x, point.y] {
                let number = UInt16((MapPlace.clamp(value) * 65_535).rounded())
                bytes.append(UInt8(number >> 8))
                bytes.append(UInt8(number & 0xFF))
            }
        }
        return Data(bytes)
    }

    static func unpack(_ data: Data) -> [MapPoint] {
        let bytes = [UInt8](data)
        return stride(from: 0, to: bytes.count - bytes.count % 4, by: 4).map { i in
            let x = Double(UInt16(bytes[i]) << 8 | UInt16(bytes[i + 1])) / 65_535
            let y = Double(UInt16(bytes[i + 2]) << 8 | UInt16(bytes[i + 3])) / 65_535
            return MapPoint(x: x, y: y)
        }
    }
}

/// What a placed item shows: a built-in asset (in one of its styles), one of the DM's imported assets, or just
/// its name written on the map (a label, like "The Sea of Glass").
public enum MapAssetSource: Codable, Hashable, Sendable {
    case builtIn(MapAssetKind, style: Int)
    case custom(UUID)
    case label
}

/// An asset placed on the map, with an optional name shown under it.
public struct MapPlacedAsset: Identifiable, Codable, Hashable, Sendable {
    public let id: UUID
    public var source: MapAssetSource
    /// Shown under the asset. A label is only its name, so a label always has one.
    public var name: String
    public var size: MapItemSize
    public var position: MapPoint
    /// Hidden from players until the DM reveals it.
    public var isHidden: Bool

    public init(id: UUID = UUID(), source: MapAssetSource, name: String = "", size: MapItemSize = .medium,
                position: MapPoint, isHidden: Bool = false) {
        self.id = id
        self.source = source
        self.name = name
        self.size = size
        self.position = position
        self.isHidden = isHidden
    }

    enum CodingKeys: String, CodingKey { case id, source, name, size, position, hidden }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.init(id: try container.decode(UUID.self, forKey: .id),
                  source: try container.decode(MapAssetSource.self, forKey: .source),
                  name: (try? container.decode(String.self, forKey: .name)) ?? "",
                  size: (try? container.decode(MapItemSize.self, forKey: .size)) ?? .medium,
                  position: try container.decode(MapPoint.self, forKey: .position),
                  isHidden: (try? container.decodeIfPresent(Bool.self, forKey: .hidden)) ?? false)
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encode(source, forKey: .source)
        try container.encode(name, forKey: .name)
        try container.encode(size, forKey: .size)
        try container.encode(position, forKey: .position)
        if isHidden { try container.encode(true, forKey: .hidden) }
    }

    public var isLabel: Bool { source == .label }
    /// Has a picture (anything but a label). Maps draw every picture before any writing.
    public var hasPicture: Bool { !isLabel }
    /// Has writing on the map: a label's text, or an asset's name. Drawn above every picture so it stays readable.
    public var hasWriting: Bool { !name.isEmpty }

    /// How far from its centre a tap still picks it, as a share of the map's width.
    var reach: Double { (isLabel ? size.labelFraction * 2 : size.stampFraction) / 2 }
}

// MARK: - The drawing

/// Size rules for drawings. A character's maps ride in their own iCloud record (1 MB at most), so a drawing
/// counts towards the same room as map pictures (`MapPictureLimits.totalBytes`).
public enum MapDrawingLimits {
    /// The most one map's drawing may take, about as much as a map picture.
    public static let maxBytes = 200_000
    /// The longest name or label.
    public static let maxLabelLength = 60
    /// Points closer than this (a share of the map's width) are dropped when a line is finished.
    public static let minimumPointSpacing = 0.002
}

/// Everything the DM drew, placed and painted on one world map: lines, assets and terrain. Places pinned on the
/// map stay in `WorldMap.places`.
public struct MapDrawing: Codable, Hashable, Sendable {
    public var strokes: [MapStroke]
    public var assets: [MapPlacedAsset]
    /// Ground the DM painted (forest, swamp, water...), which slows or blocks travel. Nil: none painted.
    public var terrain: MapTerrainGrid?
    /// Regions the DM keeps hidden from players: everything inside is left off the players' map.
    public var hiddenAreas: [MapHiddenArea]

    public init(strokes: [MapStroke] = [], assets: [MapPlacedAsset] = [], terrain: MapTerrainGrid? = nil,
                hiddenAreas: [MapHiddenArea] = []) {
        self.strokes = strokes
        self.assets = assets
        self.terrain = terrain
        self.hiddenAreas = hiddenAreas
    }

    enum CodingKeys: String, CodingKey { case strokes, assets, terrain, hiddenAreas }

    /// Items a newer version of the app added (a kind of asset this version doesn't know) are skipped, not fatal.
    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            strokes: (try? container.decodeIfPresent(Lossy<MapStroke>.self, forKey: .strokes))?.items ?? [],
            assets: (try? container.decodeIfPresent(Lossy<MapPlacedAsset>.self, forKey: .assets))?.items ?? [],
            terrain: try? container.decodeIfPresent(MapTerrainGrid.self, forKey: .terrain),
            hiddenAreas: (try? container.decodeIfPresent(Lossy<MapHiddenArea>.self, forKey: .hiddenAreas))?.items ?? []
        )
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(strokes, forKey: .strokes)
        try container.encode(assets, forKey: .assets)
        try container.encodeIfPresent(terrain, forKey: .terrain)
        if !hiddenAreas.isEmpty { try container.encode(hiddenAreas, forKey: .hiddenAreas) }
    }

    public var isEmpty: Bool {
        strokes.isEmpty && assets.isEmpty && (terrain?.isEmpty ?? true) && hiddenAreas.isEmpty
    }

    /// About how many bytes the drawing takes in its iCloud record (JSON with base64 points). Errs high.
    public var estimatedBytes: Int {
        // Base64 of 4 bytes a point, plus a sixteenth for the "/" JSON escapes; then each item's keys and numbers.
        let strokeBytes = strokes.reduce(0) { total, stroke in
            let base64 = (stroke.points.count * 4 + 2) / 3 * 4
            return total + base64 + base64 / 16 + 100
        }
        let assetBytes = assets.reduce(0) { $0 + 260 + $1.name.utf8.count * 6 }
        let terrainBytes = terrain.map { $0.isEmpty ? 0 : $0.estimatedBytes } ?? 0
        let areaBytes = hiddenAreas.reduce(0) { $0 + 260 + $1.name.utf8.count * 6 }
        return strokeBytes + assetBytes + terrainBytes + areaBytes + 40
    }

    public func asset(id: UUID) -> MapPlacedAsset? {
        assets.first { $0.id == id }
    }

    // MARK: Changes

    /// Adds a finished line, thinned so it doesn't take more room than it needs. A line with no points is ignored.
    /// A line drawn zoomed in passes a smaller `pointSpacing` (see `MapViewport.pointSpacing`) to keep its detail.
    public mutating func addStroke(_ stroke: MapStroke, pointSpacing: Double = MapDrawingLimits.minimumPointSpacing) {
        let thinned = stroke.thinned(spacing: pointSpacing)
        guard !thinned.points.isEmpty else { return }
        strokes.append(thinned)
    }

    /// Places an asset. The name is optional, except for a label, which is only its name.
    @discardableResult
    public mutating func place(_ source: MapAssetSource, name: String = "", size: MapItemSize = .medium,
                               at position: MapPoint) throws -> MapPlacedAsset {
        let placed = MapPlacedAsset(source: Self.cleanStyle(source), name: try Self.cleanName(name, for: source),
                                    size: size, position: position)
        assets.append(placed)
        return placed
    }

    /// Renames, resizes or restyles a placed asset. A blank name takes the name off (a label can't be blank).
    public mutating func edit(_ id: UUID, name: String, size: MapItemSize, style: Int? = nil) throws {
        guard let index = assets.firstIndex(where: { $0.id == id }) else { throw MapDrawingError.itemNotFound }
        let current = assets[index]
        var source = current.source
        if let style, case .builtIn(let kind, _) = source {
            source = Self.cleanStyle(.builtIn(kind, style: style))
        }
        assets[index].name = try Self.cleanName(name, for: source)
        assets[index].size = size
        assets[index].source = source
    }

    static func cleanName(_ rawName: String, for source: MapAssetSource) throws -> String {
        let name = rawName.trimmingCharacters(in: .whitespacesAndNewlines)
        if name.isEmpty && source == .label { throw MapDrawingError.emptyLabel }
        guard name.count <= MapDrawingLimits.maxLabelLength else {
            throw MapDrawingError.labelTooLong(limit: MapDrawingLimits.maxLabelLength)
        }
        return name
    }

    /// Keeps a built-in asset's style within the styles it has.
    static func cleanStyle(_ source: MapAssetSource) -> MapAssetSource {
        guard case .builtIn(let kind, let style) = source else { return source }
        return .builtIn(kind, style: min(max(0, style), kind.styleCount - 1))
    }

    /// Paints terrain along a brush stroke (a single dab when `from` and `to` are the same). `radius` is a share of
    /// the map's width; `aspect` is the map's width divided by its height.
    public mutating func paintTerrain(_ ground: MapTerrain, from a: MapPoint, to b: MapPoint, radius: Double, aspect: Double) {
        var grid = terrain ?? MapTerrainGrid(aspect: aspect)
        grid.paint(ground, from: a, to: b, radius: radius, aspect: aspect)
        terrain = grid.isEmpty ? nil : grid
    }

    /// Moves a placed asset to a new spot. Lines don't move.
    public mutating func moveItem(_ id: UUID, to position: MapPoint) {
        guard let index = assets.firstIndex(where: { $0.id == id }) else { return }
        assets[index].position = position
    }

    public mutating func removeItem(_ id: UUID) {
        strokes.removeAll { $0.id == id }
        assets.removeAll { $0.id == id }
        hiddenAreas.removeAll { $0.id == id }
    }

    /// Takes off every placed copy of one of the DM's imported assets (when they delete it from their shelf).
    public mutating func removeCustomAsset(_ assetID: UUID) {
        assets.removeAll { $0.source == .custom(assetID) }
    }

    /// The eraser: takes away every line and placed asset within `radius` of the point.
    /// Returns whether anything was erased.
    @discardableResult
    public mutating func erase(near point: MapPoint, radius: Double) -> Bool {
        let before = (strokes.count, assets.count)
        strokes.removeAll { $0.passes(near: point, radius: radius) }
        assets.removeAll { $0.position.distance(to: point) <= radius + $0.reach }
        return before != (strokes.count, assets.count)
    }

    /// The placed asset nearest a tap, if one is close enough to have been meant (for moving or editing it).
    public func item(near point: MapPoint, radius: Double = 0.03) -> UUID? {
        assets.map { ($0.id, $0.position.distance(to: point) - $0.reach) }
            .filter { $0.1 <= radius }
            .min { $0.1 < $1.1 }?.0
    }
}

/// Decodes a list, skipping entries this version of the app can't read.
struct Lossy<Element: Decodable>: Decodable {
    var items: [Element]

    private struct Skip: Decodable {}

    init(from decoder: Decoder) throws {
        var container = try decoder.unkeyedContainer()
        var items: [Element] = []
        while !container.isAtEnd {
            if let item = try? container.decode(Element.self) {
                items.append(item)
            } else if (try? container.decode(Skip.self)) == nil {
                break // Not even an object: stop rather than loop on it.
            }
        }
        self.items = items
    }
}

public enum MapDrawingError: Error, Equatable, Sendable {
    case emptyLabel
    case labelTooLong(limit: Int)
    case itemNotFound
    /// This map's drawing is bigger than `MapDrawingLimits.maxBytes`.
    case drawingTooBig
}

extension MapDrawingError: LocalizedError {
    public var errorDescription: String? {
        switch self {
        case .emptyLabel: return "Write the label first."
        case .labelTooLong(let limit): return "Keep it to \(limit) letters so it fits on the map."
        case .itemNotFound: return "That isn't on the map any more."
        case .drawingTooBig: return "This map is too full to save. Erase some lines and try again."
        }
    }
}

// MARK: - Undo and redo while drawing

/// The drawing being edited on the map editor screen, with undo and redo. Nothing is saved until the editor
/// hands `drawing` back.
public struct MapDrawingSession: Hashable, Sendable {
    public private(set) var drawing: MapDrawing
    private var undoStack: [MapDrawing] = []
    private var redoStack: [MapDrawing] = []
    private var liveStart: MapDrawing?
    /// How many steps back undo can go.
    public static let undoLimit = 50

    public init(drawing: MapDrawing = MapDrawing()) {
        self.drawing = drawing
    }

    public var canUndo: Bool { !undoStack.isEmpty }
    public var canRedo: Bool { !redoStack.isEmpty }

    /// Makes one change that undo can take back. A change that leaves the drawing as it was isn't recorded.
    @discardableResult
    public mutating func change<T>(_ edit: (inout MapDrawing) throws -> T) rethrows -> T {
        endLiveChange()
        var copy = drawing
        let result = try edit(&copy)
        guard copy != drawing else { return result }
        undoStack.append(drawing)
        if undoStack.count > Self.undoLimit { undoStack.removeFirst(undoStack.count - Self.undoLimit) }
        redoStack.removeAll()
        drawing = copy
        return result
    }

    /// A change made bit by bit during one finger drag (rubbing out, moving an asset). Each bit shows straight
    /// away; `endLiveChange` then records the whole drag as one step for undo.
    public mutating func liveChange(_ edit: (inout MapDrawing) -> Void) {
        if liveStart == nil { liveStart = drawing }
        edit(&drawing)
    }

    public mutating func endLiveChange() {
        guard let start = liveStart else { return }
        liveStart = nil
        guard start != drawing else { return }
        undoStack.append(start)
        if undoStack.count > Self.undoLimit { undoStack.removeFirst(undoStack.count - Self.undoLimit) }
        redoStack.removeAll()
    }

    /// Throws away a drag's change so far, leaving the drawing as it was before the drag (a second finger turned it
    /// into a pinch to zoom). Nothing is recorded for undo.
    public mutating func cancelLiveChange() {
        guard let start = liveStart else { return }
        liveStart = nil
        drawing = start
    }

    public mutating func undo() {
        endLiveChange()
        guard let previous = undoStack.popLast() else { return }
        redoStack.append(drawing)
        drawing = previous
    }

    public mutating func redo() {
        endLiveChange()
        guard let next = redoStack.popLast() else { return }
        undoStack.append(drawing)
        drawing = next
    }
}

// MARK: - On the map

extension WorldMap {
    /// Whether there's anything to look at: a picture, a background or a drawing.
    public var hasArtwork: Bool { picture != nil || background != nil || !(drawing?.isEmpty ?? true) }

    /// Bytes the map's picture and drawing take in their iCloud record.
    public var artworkBytes: Int { (picture?.count ?? 0) + (drawing.map { $0.isEmpty ? 0 : $0.estimatedBytes } ?? 0) }

    /// The terrain routes are found over: what the DM painted, plus what the drawing implies (rivers, roads,
    /// bridges, mountains...). `pictureAspect` is the picture's shape, which only the app can read.
    public func terrainMap(pictureAspect: Double?) -> MapTerrainMap {
        MapTerrainMap(drawing: drawing, aspect: aspect(pictureAspect: pictureAspect))
    }

    /// Which assets and pens the map offers, from its scale (a map with no scale is treated as a kingdom).
    public var assetSet: MapAssetSet { MapScale.assetSet(forMiles: scaleMiles ?? MapScale.defaultMiles) }

    /// Width divided by height: the picture's, or 4:3 for a built-in background. `pictureAspect` is the
    /// picture's, which only the app can read from the image.
    public func aspect(pictureAspect: Double?) -> Double {
        if picture != nil, let pictureAspect, pictureAspect.isFinite, pictureAspect > 0 { return pictureAspect }
        return MapBackground.aspect
    }
}

extension WorldMapBook {
    /// Saves a map's drawing (an empty one removes it), keeping every map within `pictureAllowance`.
    public mutating func setDrawing(_ drawing: MapDrawing?, ofMap id: UUID) throws {
        guard let map = map(id: id) else { throw CampaignLibraryError.mapNotFound }
        let cleaned = (drawing?.isEmpty ?? true) ? nil : drawing
        let newBytes = cleaned?.estimatedBytes ?? 0
        if newBytes > MapDrawingLimits.maxBytes { throw MapDrawingError.drawingTooBig }
        if cleaned != nil, let allowance = pictureAllowance {
            var updated = map
            updated.drawing = cleaned
            if pictureBytes - map.artworkBytes + updated.artworkBytes > allowance {
                throw CampaignLibraryError.mapPicturesFull
            }
        }
        guard let index = maps.firstIndex(where: { $0.id == id }) else { throw CampaignLibraryError.mapNotFound }
        maps[index].drawing = cleaned
    }

    /// Sets how many miles a map is across (kept between a village and the whole world).
    public mutating func setScale(_ miles: Double, ofMap id: UUID) throws {
        guard let index = maps.firstIndex(where: { $0.id == id }) else { throw CampaignLibraryError.mapNotFound }
        maps[index].scaleMiles = MapScale.clamp(miles)
    }

    /// Picks a built-in background. The map's imported picture, if any, still shows instead until removed.
    public mutating func setBackground(_ background: MapBackground?, ofMap id: UUID) throws {
        guard let index = maps.firstIndex(where: { $0.id == id }) else { throw CampaignLibraryError.mapNotFound }
        maps[index].background = background
    }

    /// Saves everything the map builder changes at once: background, scale and drawing. Nothing changes if any
    /// part is refused.
    public mutating func saveBuilder(ofMap id: UUID, background: MapBackground?, scaleMiles: Double,
                                     drawing: MapDrawing) throws {
        var copy = self
        try copy.setBackground(background, ofMap: id)
        try copy.setScale(scaleMiles, ofMap: id)
        try copy.setDrawing(drawing, ofMap: id)
        self = copy
    }

    /// Takes every placed copy of an imported asset off these maps.
    public mutating func removeCustomAsset(_ assetID: UUID) {
        for index in maps.indices where maps[index].drawing != nil {
            maps[index].drawing?.removeCustomAsset(assetID)
            if maps[index].drawing?.isEmpty == true { maps[index].drawing = nil }
        }
    }
}
