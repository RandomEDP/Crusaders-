import Foundation

/// A region of a map the DM keeps hidden: a rectangle, in shares of the map's width and height.
public struct MapHiddenArea: Identifiable, Codable, Hashable, Sendable {
    public let id: UUID
    /// What the DM calls it in the Reveal list ("The Cursed Wood"). Never shown to players.
    public var name: String
    public var x: Double
    public var y: Double
    public var width: Double
    public var height: Double

    public init(id: UUID = UUID(), name: String, from a: MapPoint, to b: MapPoint) {
        self.id = id
        self.name = name
        x = min(a.x, b.x)
        y = min(a.y, b.y)
        width = abs(a.x - b.x)
        height = abs(a.y - b.y)
    }

    public func contains(_ point: MapPoint) -> Bool {
        point.x >= x && point.x <= x + width && point.y >= y && point.y <= y + height
    }

    /// Too small to have been meant (a tap rather than a drag).
    public var isTiny: Bool { width < 0.02 || height < 0.02 }
}

/// One thing in the DM's Reveal list.
public struct MapHiddenItem: Identifiable, Hashable, Sendable {
    public enum Kind: Hashable, Sendable { case asset, line, area }

    public let id: UUID
    public let kind: Kind
    public let title: String
}

extension MapDrawing {
    /// Everything hidden from players, for the Reveal list: areas first, then assets and lines, in the order
    /// they were made.
    public func hiddenItems(shelf: MapAssetShelf = MapAssetShelf()) -> [MapHiddenItem] {
        let areas = hiddenAreas.map {
            MapHiddenItem(id: $0.id, kind: .area, title: $0.name.isEmpty ? "Hidden area" : $0.name)
        }
        let hiddenAssets = assets.filter(\.isHidden).map { asset -> MapHiddenItem in
            let what: String
            switch asset.source {
            case .label: what = "Label"
            case .builtIn(let kind, _): what = kind.label
            case .custom(let id): what = shelf.asset(id: id)?.name ?? "Imported asset"
            }
            let title = asset.isLabel ? "Label: \(asset.name)" : (asset.name.isEmpty ? what : "\(what): \(asset.name)")
            return MapHiddenItem(id: asset.id, kind: .asset, title: title)
        }
        let lines = strokes.filter(\.isHidden).map { MapHiddenItem(id: $0.id, kind: .line, title: "\($0.pen.label) line") }
        return areas + hiddenAssets + lines
    }

    public var hasHiddenParts: Bool {
        !hiddenAreas.isEmpty || assets.contains(where: \.isHidden) || strokes.contains(where: \.isHidden)
    }

    /// Hides or shows an asset or line.
    public mutating func setHidden(_ id: UUID, _ hidden: Bool) {
        if let index = assets.firstIndex(where: { $0.id == id }) { assets[index].isHidden = hidden }
        if let index = strokes.firstIndex(where: { $0.id == id }) { strokes[index].isHidden = hidden }
    }

    /// Covers a region of the map. A tap-sized area is ignored. The name is only for the DM's Reveal list.
    @discardableResult
    public mutating func hideArea(named rawName: String, from a: MapPoint, to b: MapPoint) -> MapHiddenArea? {
        let name = String(rawName.trimmingCharacters(in: .whitespacesAndNewlines).prefix(MapDrawingLimits.maxLabelLength))
        let area = MapHiddenArea(name: name.isEmpty ? "Hidden area \(hiddenAreas.count + 1)" : name, from: a, to: b)
        guard !area.isTiny else { return nil }
        hiddenAreas.append(area)
        return area
    }

    public mutating func renameHiddenArea(_ id: UUID, to rawName: String) {
        guard let index = hiddenAreas.firstIndex(where: { $0.id == id }) else { return }
        let name = rawName.trimmingCharacters(in: .whitespacesAndNewlines)
        if !name.isEmpty { hiddenAreas[index].name = String(name.prefix(MapDrawingLimits.maxLabelLength)) }
    }

    /// Shows one hidden part to players: an asset or line stops being hidden, an area is lifted.
    public mutating func reveal(_ id: UUID) {
        setHidden(id, false)
        hiddenAreas.removeAll { $0.id == id }
    }

    public mutating func revealAll() {
        for index in assets.indices { assets[index].isHidden = false }
        for index in strokes.indices { strokes[index].isHidden = false }
        hiddenAreas.removeAll()
    }

    /// What players may see: hidden assets and lines left out, and nothing inside a hidden area (the areas stay,
    /// unnamed, so the players' map can show them as blank). Terrain inside a hidden area reads as open ground.
    public var forPlayers: MapDrawing {
        let areas = hiddenAreas
        func hidden(_ point: MapPoint) -> Bool { areas.contains { $0.contains(point) } }
        var visible = MapDrawing()
        visible.assets = assets.filter { !$0.isHidden && !hidden($0.position) }
        // Lines are cut where they go into a hidden area, so the visible stretches stay.
        for stroke in strokes where !stroke.isHidden {
            var run: [MapPoint] = []
            var piece = 0
            func finish() {
                if !run.isEmpty {
                    let id = piece == 0 ? stroke.id : UUID()
                    visible.strokes.append(MapStroke(id: id, pen: stroke.pen, size: stroke.size, points: run))
                    piece += 1
                }
                run = []
            }
            for point in stroke.points {
                if hidden(point) { finish() } else { run.append(point) }
            }
            finish()
        }
        if var grid = terrain {
            if !areas.isEmpty {
                for row in 0..<grid.rows {
                    for column in 0..<grid.columns where hidden(grid.centre(column: column, row: row)) {
                        grid.set(.open, column: column, row: row)
                    }
                }
            }
            visible.terrain = grid.isEmpty ? nil : grid
        }
        visible.hiddenAreas = areas.map {
            MapHiddenArea(id: $0.id, name: "", from: MapPoint(x: $0.x, y: $0.y),
                          to: MapPoint(x: $0.x + $0.width, y: $0.y + $0.height))
        }
        return visible
    }
}

extension MapTerrainGrid {
    mutating func set(_ terrain: MapTerrain, column: Int, row: Int) {
        guard column >= 0, column < columns, row >= 0, row < rows else { return }
        cells[row * columns + column] = terrain
    }
}
