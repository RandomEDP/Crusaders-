import Foundation

/// What the ground is like on a world map, which sets how fast a party crosses it.
public enum MapTerrain: UInt8, Codable, CaseIterable, Hashable, Sendable, Identifiable {
    case open = 0
    case road = 1
    case forest = 2
    case hills = 3
    case desert = 4
    case swamp = 5
    case mountains = 6
    case water = 7
    /// Black volcanic rock and ash fields. (Older app versions read it as open ground.)
    case volcanic = 8
    /// Red lava lakes and flows: like water, only crossed at a bridge. (Older app versions read it as open ground.)
    case lava = 9

    public var id: UInt8 { rawValue }

    public var label: String {
        switch self {
        case .open: return "Open ground"
        case .road: return "Road"
        case .forest: return "Forest"
        case .hills: return "Hills"
        case .desert: return "Desert"
        case .swamp: return "Swamp"
        case .mountains: return "Mountains"
        case .water: return "Water"
        case .volcanic: return "Volcanic"
        case .lava: return "Lava"
        }
    }

    /// The share of the party's (road) speed they keep on this ground. Nil: it can't be crossed on foot,
    /// only at a bridge.
    public var speedShare: Double? {
        switch self {
        case .road: return 1
        case .open: return 0.75
        // Broken lava rock and ash: as hard going as hills.
        case .forest, .hills, .desert, .volcanic: return 0.5
        case .swamp: return 1.0 / 3.0
        case .mountains: return 0.25
        case .water, .lava: return nil
        }
    }

    /// The terrains the DM can paint with the terrain brush (roads come from drawn roads and bridges).
    public static let paintable: [MapTerrain] = [.open, .forest, .hills, .desert, .swamp, .mountains, .volcanic, .lava, .water]

    /// The ground a built-in asset covers, if it sets any.
    public static func of(_ kind: MapAssetKind) -> MapTerrain? {
        switch kind {
        case .mountainRange, .mountains, .volcano: return .mountains
        case .forest, .trees: return .forest
        case .hills: return .hills
        case .desert: return .desert
        case .swamp: return .swamp
        case .lake, .sea: return .water
        case .bridge: return .road
        default: return nil
        }
    }
}

/// Terrain painted by the DM, as a grid of cells over the map. Saved run-length encoded, so a mostly open map
/// takes a few bytes.
public struct MapTerrainGrid: Hashable, Sendable {
    public let columns: Int
    public let rows: Int
    public internal(set) var cells: [MapTerrain]

    /// Cells across, whatever the map's shape: fine enough for a brush, small enough to route across quickly.
    public static let columnsAcross = 160

    public init(columns: Int, rows: Int, cells: [MapTerrain]? = nil) {
        self.columns = max(1, columns)
        self.rows = max(1, rows)
        let count = self.columns * self.rows
        if let cells, cells.count == count {
            self.cells = cells
        } else {
            self.cells = Array(repeating: .open, count: count)
        }
    }

    /// An empty grid for a map of this shape (width divided by height).
    public init(aspect: Double) {
        let ratio = aspect.isFinite && aspect > 0 ? aspect : MapBackground.aspect
        self.init(columns: Self.columnsAcross, rows: max(1, Int((Double(Self.columnsAcross) / ratio).rounded())))
    }

    public var isEmpty: Bool { cells.allSatisfy { $0 == .open } }

    /// About how many bytes the grid takes saved (base64 of its runs, plus its keys). Errs high.
    public var estimatedBytes: Int { (Self.runLengths(cells).count + 2) / 3 * 4 + 80 }

    public func cell(at point: MapPoint) -> (column: Int, row: Int) {
        (min(columns - 1, max(0, Int(point.x * Double(columns)))), min(rows - 1, max(0, Int(point.y * Double(rows)))))
    }

    public subscript(column: Int, row: Int) -> MapTerrain {
        guard column >= 0, column < columns, row >= 0, row < rows else { return .open }
        return cells[row * columns + column]
    }

    /// The middle of a cell, as a point on the map.
    public func centre(column: Int, row: Int) -> MapPoint {
        MapPoint(x: (Double(column) + 0.5) / Double(columns), y: (Double(row) + 0.5) / Double(rows))
    }

    /// Paints a round dab. `radius` is a share of the map's width.
    public mutating func paint(_ terrain: MapTerrain, at point: MapPoint, radius: Double, aspect: Double) {
        let ratio = aspect.isFinite && aspect > 0 ? aspect : MapBackground.aspect
        let reachX = Int((radius * Double(columns)).rounded(.up))
        let reachY = Int((radius * ratio * Double(rows)).rounded(.up))
        let (cx, cy) = cell(at: point)
        for row in max(0, cy - reachY)...min(rows - 1, cy + reachY) {
            for column in max(0, cx - reachX)...min(columns - 1, cx + reachX) {
                let centre = centre(column: column, row: row)
                let dx = centre.x - point.x
                let dy = (centre.y - point.y) / ratio
                if (dx * dx + dy * dy).squareRoot() <= radius {
                    cells[row * columns + column] = terrain
                }
            }
        }
    }

    /// Paints along a brush stroke, dab by dab, so a quick swipe leaves no gaps.
    public mutating func paint(_ terrain: MapTerrain, from a: MapPoint, to b: MapPoint, radius: Double, aspect: Double) {
        let steps = max(1, Int((a.distance(to: b) / max(0.001, radius / 2)).rounded(.up)))
        for step in 0...steps {
            let t = Double(step) / Double(steps)
            paint(terrain, at: MapPoint(x: a.x + (b.x - a.x) * t, y: a.y + (b.y - a.y) * t), radius: radius, aspect: aspect)
        }
    }
}

extension MapTerrainGrid: Codable {
    enum CodingKeys: String, CodingKey { case columns, rows, runs }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(columns, forKey: .columns)
        try container.encode(rows, forKey: .rows)
        try container.encode(Self.runLengths(cells), forKey: .runs)
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let columns = try container.decode(Int.self, forKey: .columns)
        let rows = try container.decode(Int.self, forKey: .rows)
        guard columns > 0, rows > 0, columns * rows <= 1_000_000 else {
            throw DecodingError.dataCorruptedError(forKey: .columns, in: container, debugDescription: "Bad terrain size")
        }
        let runs = (try? container.decode(Data.self, forKey: .runs)) ?? Data()
        self.init(columns: columns, rows: rows, cells: Self.cells(fromRunLengths: runs, count: columns * rows))
    }

    /// Pairs of (how many, which terrain), up to 255 cells a pair.
    static func runLengths(_ cells: [MapTerrain]) -> Data {
        var bytes: [UInt8] = []
        var index = 0
        while index < cells.count {
            let terrain = cells[index]
            var count = 1
            while index + count < cells.count, cells[index + count] == terrain, count < 255 { count += 1 }
            bytes.append(UInt8(count))
            bytes.append(terrain.rawValue)
            index += count
        }
        return Data(bytes)
    }

    static func cells(fromRunLengths data: Data, count: Int) -> [MapTerrain] {
        var cells: [MapTerrain] = []
        cells.reserveCapacity(count)
        let bytes = [UInt8](data)
        var index = 0
        while index + 1 < bytes.count, cells.count < count {
            let terrain = MapTerrain(rawValue: bytes[index + 1]) ?? .open
            cells.append(contentsOf: repeatElement(terrain, count: min(Int(bytes[index]), count - cells.count)))
            index += 2
        }
        if cells.count < count { cells.append(contentsOf: repeatElement(.open, count: count - cells.count)) }
        return cells
    }
}

// MARK: - Finding the way

/// The fastest way between two points of a map, over its terrain.
public struct MapRoute: Hashable, Sendable {
    /// An average medieval sailing ship (a cog), in miles per hour, wind and tide taken together.
    public static let shipMph = 4.0

    /// The way taken, from start to end.
    public let points: [MapPoint]
    /// How far it is along the way.
    public let miles: Double
    /// Hours of travel at the party's speed (and the ship's at sea), before rounding.
    public let hours: Double
    /// The stretches sailed from dock to dock, each from the dock it sets out from to the one it lands at.
    public let seaLegs: [[MapPoint]]
    /// How far of it is by ship.
    public let seaMiles: Double

    public init(points: [MapPoint], miles: Double, hours: Double, seaLegs: [[MapPoint]] = [], seaMiles: Double = 0) {
        self.points = points
        self.miles = miles
        self.hours = hours
        self.seaLegs = seaLegs
        self.seaMiles = seaMiles
    }

    public var travelTime: TravelTime { TravelTime(totalHours: Int(hours.rounded())) }
    public var goesBySea: Bool { !seaLegs.isEmpty }
}

/// Works out each cell's terrain from everything on the map, then finds the fastest route across it.
public struct MapTerrainMap: Sendable {
    public let grid: MapTerrainGrid
    let aspect: Double
    /// The cells under a dock, where a party can board or leave a ship.
    public let docks: Set<Int>

    /// Builds the terrain the route finder uses. What wins, from strongest: bridges, then water (rivers, lakes,
    /// seas, painted water), then roads and streets, then ground under assets (mountains, forests...), then
    /// painted ground, then open ground.
    public init(drawing: MapDrawing?, aspect: Double) {
        let ratio = aspect.isFinite && aspect > 0 ? aspect : MapBackground.aspect
        self.aspect = ratio
        let drawing = drawing ?? MapDrawing()
        var grid = drawing.terrain ?? MapTerrainGrid(aspect: ratio)
        var cells = grid.cells
        let columns = grid.columns
        let rows = grid.rows
        func set(_ column: Int, _ row: Int, _ terrain: MapTerrain) {
            guard column >= 0, column < columns, row >= 0, row < rows else { return }
            cells[row * columns + column] = terrain
        }
        func footprint(_ asset: MapPlacedAsset, terrain: MapTerrain) {
            var dab = MapTerrainGrid(columns: columns, rows: rows, cells: cells)
            dab.paint(terrain, at: asset.position, radius: asset.size.stampFraction / 2, aspect: ratio)
            cells = dab.cells
        }
        func line(_ stroke: MapStroke, terrain: MapTerrain) {
            for cell in Self.cellsAlong(stroke.points, columns: columns, rows: rows) { set(cell.0, cell.1, terrain) }
        }
        // Ground under assets, over painted ground.
        for asset in drawing.assets {
            if case .builtIn(let kind, _) = asset.source, let terrain = MapTerrain.of(kind), terrain != .water, terrain != .road {
                footprint(asset, terrain: terrain)
            }
        }
        for stroke in drawing.strokes where stroke.pen == .road || stroke.pen == .street { line(stroke, terrain: .road) }
        for asset in drawing.assets {
            if case .builtIn(let kind, _) = asset.source, MapTerrain.of(kind) == .water { footprint(asset, terrain: .water) }
        }
        for stroke in drawing.strokes where stroke.pen == .river { line(stroke, terrain: .water) }
        for asset in drawing.assets {
            if case .builtIn(.bridge, _) = asset.source { footprint(asset, terrain: .road) }
        }
        grid = MapTerrainGrid(columns: columns, rows: rows, cells: cells)
        self.grid = grid
        var docks = Set<Int>()
        for asset in drawing.assets {
            guard case .builtIn(.dock, _) = asset.source else { continue }
            var dab = MapTerrainGrid(columns: columns, rows: rows, cells: Array(repeating: .open, count: columns * rows))
            dab.paint(.road, at: asset.position, radius: asset.size.stampFraction / 2, aspect: ratio)
            // Even the smallest dock covers its own cell.
            let (cx, cy) = grid.cell(at: asset.position)
            docks.insert(cy * columns + cx)
            for (index, cell) in dab.cells.enumerated() where cell == .road { docks.insert(index) }
        }
        self.docks = docks
    }

    /// Every cell a line passes through, without gaps even at corners (so a river is watertight).
    static func cellsAlong(_ points: [MapPoint], columns: Int, rows: Int) -> [(Int, Int)] {
        func cell(_ p: MapPoint) -> (Int, Int) {
            (min(columns - 1, max(0, Int(p.x * Double(columns)))), min(rows - 1, max(0, Int(p.y * Double(rows)))))
        }
        guard let first = points.first else { return [] }
        var result = [cell(first)]
        for (a, b) in zip(points, points.dropFirst()) {
            var (x, y) = cell(a)
            let (x1, y1) = cell(b)
            // Step one cell at a time towards the end, sideways or up/down (never diagonally).
            let ax = a.x * Double(columns), ay = a.y * Double(rows)
            let bx = b.x * Double(columns), by = b.y * Double(rows)
            var guardSteps = 0
            while (x, y) != (x1, y1), guardSteps < columns + rows + 4 {
                guardSteps += 1
                let stepX = x1 > x ? 1 : (x1 < x ? -1 : 0)
                let stepY = y1 > y ? 1 : (y1 < y ? -1 : 0)
                if stepX != 0 && stepY != 0 {
                    // Pick whichever neighbour the line passes nearer to.
                    let nextX = Self.distance(fromCell: (x + stepX, y), lineFrom: (ax, ay), to: (bx, by))
                    let nextY = Self.distance(fromCell: (x, y + stepY), lineFrom: (ax, ay), to: (bx, by))
                    if nextX <= nextY { x += stepX } else { y += stepY }
                } else {
                    x += stepX
                    y += stepY
                }
                result.append((x, y))
            }
        }
        return result
    }

    private static func distance(fromCell cell: (Int, Int), lineFrom a: (Double, Double), to b: (Double, Double)) -> Double {
        let px = Double(cell.0) + 0.5, py = Double(cell.1) + 0.5
        let dx = b.0 - a.0, dy = b.1 - a.1
        let length = (dx * dx + dy * dy).squareRoot()
        guard length > 0 else { return ((px - a.0) * (px - a.0) + (py - a.1) * (py - a.1)).squareRoot() }
        return abs(dy * px - dx * py + b.0 * a.1 - b.1 * a.0) / length
    }

    /// The fastest route from `start` to `end` for a party moving at `mph` on a road, on a map `mapMiles` across.
    /// A party can board a ship at a dock and sail over water to another dock at `MapRoute.shipMph`.
    /// Nil if there's no way through (water all round, with no bridge or docks) or no usable speed.
    public func route(from start: MapPoint, to end: MapPoint, mapMiles: Double, mph: Double) -> MapRoute? {
        guard mph.isFinite, mph > 0 else { return nil }
        let columns = grid.columns
        let rows = grid.rows
        let count = columns * rows
        let cellMilesX = MapScale.clamp(mapMiles) / Double(columns)
        let cellMilesY = MapScale.clamp(mapMiles) / aspect / Double(rows)
        let (sx, sy) = grid.cell(at: start)
        let (ex, ey) = grid.cell(at: end)
        let startIndex = sy * columns + sx
        let endIndex = ey * columns + ex
        let ship = MapRoute.shipMph
        // A dock's planks can be walked on even where it stands over the water.
        func share(_ index: Int) -> Double? { grid.cells[index].speedShare ?? (docks.contains(index) ? 0.75 : nil) }
        // The start and end cells always count as passable, so a party standing on a riverbank can still set out.
        func onFoot(_ index: Int) -> Bool { index == startIndex || index == endIndex || share(index) != nil }
        // A ship keeps to water, and to the docks it puts in at.
        func afloat(_ index: Int) -> Bool { grid.cells[index] == .water || docks.contains(index) }
        guard startIndex != endIndex else {
            return MapRoute(points: [start, end], miles: 0, hours: 0)
        }

        // Each cell twice: states below `count` are on foot, the rest aboard a ship.
        var best = [Double](repeating: .infinity, count: count * 2)
        var from = [Int](repeating: -1, count: count * 2)
        var heap = MinHeap()
        best[startIndex] = 0
        heap.push(0, startIndex)
        let fastest = max(mph, ship) // used to keep A* estimates honest
        func estimate(_ index: Int) -> Double {
            let dx = Double(index % columns - ex) * cellMilesX
            let dy = Double(index / columns - ey) * cellMilesY
            return (dx * dx + dy * dy).squareRoot() / fastest
        }
        func relax(_ next: Int, _ index: Int, _ hours: Double) {
            let total = best[index] + hours
            if total < best[next] {
                best[next] = total
                from[next] = index
                heap.push(total + estimate(next % count), next)
            }
        }
        let moves = [(1, 0), (-1, 0), (0, 1), (0, -1), (1, 1), (1, -1), (-1, 1), (-1, -1)]
        while let (_, state) = heap.pop() {
            if state == endIndex { break }
            let aboard = state >= count
            let index = state % count
            // Boarding or going ashore at a dock.
            if docks.contains(index) { relax(aboard ? index : index + count, state, 0) }
            let passable: (Int) -> Bool = aboard ? afloat : onFoot
            let x = index % columns, y = index / columns
            let here = share(index) ?? 0.75
            for (dx, dy) in moves {
                let nx = x + dx, ny = y + dy
                guard nx >= 0, nx < columns, ny >= 0, ny < rows else { continue }
                let next = ny * columns + nx
                guard passable(next) else { continue }
                // No slipping diagonally between two impassable cells (through a river's corner, or a ship over a spit of land).
                if dx != 0 && dy != 0 && (!passable(y * columns + nx) || !passable(ny * columns + x)) { continue }
                let miles = ((Double(dx) * cellMilesX) * (Double(dx) * cellMilesX)
                    + (Double(dy) * cellMilesY) * (Double(dy) * cellMilesY)).squareRoot()
                if aboard {
                    relax(next + count, state, miles / ship)
                } else {
                    let there = share(next) ?? 0.75
                    // Half the step on each cell's ground.
                    relax(next, state, miles / 2 / (mph * here) + miles / 2 / (mph * there))
                }
            }
        }
        guard best[endIndex].isFinite else { return nil }

        var statesTaken: [Int] = [endIndex]
        while let last = statesTaken.last, last != startIndex, from[last] >= 0 { statesTaken.append(from[last]) }
        statesTaken.reverse()
        var miles = 0.0
        var seaMiles = 0.0
        var seaLegs: [[MapPoint]] = []
        func centre(_ index: Int) -> MapPoint { grid.centre(column: index % columns, row: index / columns) }
        for (a, b) in zip(statesTaken, statesTaken.dropFirst()) {
            let ca = a % count, cb = b % count
            if ca == cb {
                // Boarding starts a new leg at sea.
                if b >= count { seaLegs.append([centre(cb)]) }
                continue
            }
            let dx = Double(cb % columns - ca % columns) * cellMilesX
            let dy = Double(cb / columns - ca / columns) * cellMilesY
            let step = (dx * dx + dy * dy).squareRoot()
            miles += step
            if b >= count {
                seaMiles += step
                seaLegs[seaLegs.count - 1].append(centre(cb))
            }
        }
        // The same cell can appear twice (boarding, going ashore): draw it once.
        var cellsTaken: [Int] = []
        for state in statesTaken where cellsTaken.last != state % count { cellsTaken.append(state % count) }
        let middle = cellsTaken.dropFirst().dropLast().map(centre)
        return MapRoute(points: [start] + middle + [end], miles: miles, hours: best[endIndex],
                        seaLegs: seaLegs.filter { $0.count > 1 }, seaMiles: seaMiles)
    }
}

/// A small binary heap of (priority, cell), smallest priority first.
struct MinHeap {
    private var items: [(Double, Int)] = []

    mutating func push(_ priority: Double, _ value: Int) {
        items.append((priority, value))
        var child = items.count - 1
        while child > 0 {
            let parent = (child - 1) / 2
            guard items[child].0 < items[parent].0 else { break }
            items.swapAt(child, parent)
            child = parent
        }
    }

    mutating func pop() -> (Double, Int)? {
        guard !items.isEmpty else { return nil }
        items.swapAt(0, items.count - 1)
        let top = items.removeLast()
        var parent = 0
        while true {
            let left = parent * 2 + 1, right = left + 1
            var smallest = parent
            if left < items.count, items[left].0 < items[smallest].0 { smallest = left }
            if right < items.count, items[right].0 < items[smallest].0 { smallest = right }
            if smallest == parent { break }
            items.swapAt(parent, smallest)
            parent = smallest
        }
        return top
    }
}
