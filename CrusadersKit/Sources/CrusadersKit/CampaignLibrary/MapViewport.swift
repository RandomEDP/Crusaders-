import Foundation

/// How far the map editor is zoomed in, and which part of the map is showing. Everything is in shares of the
/// map or of the canvas (0 to 1), so it works the same whatever size the screen is.
///
/// At zoom 1 the whole map fills the canvas. Zoomed in, the canvas shows a window `1 / zoom` of the map wide and
/// tall, whose top-left corner is `origin`. The window never leaves the map.
public struct MapViewport: Hashable, Sendable {
    public static let minimumZoom = 1.0
    public static let maximumZoom = 6.0
    /// How much one press of the zoom buttons zooms.
    public static let buttonStep = 1.5

    public private(set) var zoom: Double
    /// The map point at the canvas's top-left corner.
    public private(set) var originX: Double
    public private(set) var originY: Double

    public init(zoom: Double = 1, originX: Double = 0, originY: Double = 0) {
        self.zoom = 1
        self.originX = 0
        self.originY = 0
        self.zoom = Self.clampZoom(zoom)
        self.originX = originX
        self.originY = originY
        clampOrigin()
    }

    public var isZoomedIn: Bool { zoom > Self.minimumZoom + 0.001 }
    public var canZoomIn: Bool { zoom < Self.maximumZoom - 0.001 }

    /// "2.5×", for the zoom badge.
    public var label: String {
        let rounded = (zoom * 10).rounded() / 10
        return rounded == rounded.rounded() ? "\(Int(rounded))×" : String(format: "%.1f×", rounded)
    }

    /// The map point under a spot on the canvas (`x` and `y` are shares of the canvas's width and height).
    public func mapPoint(canvasX x: Double, canvasY y: Double) -> MapPoint {
        MapPoint(x: originX + x / zoom, y: originY + y / zoom)
    }

    /// Where a map point is on the canvas, as shares of the canvas (outside 0 to 1 when it's off screen).
    public func canvasPosition(of point: MapPoint) -> (x: Double, y: Double) {
        ((point.x - originX) * zoom, (point.y - originY) * zoom)
    }

    /// Zooms by `factor` (2 doubles it), keeping the map point under the canvas spot (`anchorX`, `anchorY`) where it is,
    /// the way a pinch keeps the map under your fingers.
    public mutating func zoom(by factor: Double, anchorX: Double = 0.5, anchorY: Double = 0.5) {
        guard factor.isFinite, factor > 0 else { return }
        let anchored = mapPoint(canvasX: anchorX, canvasY: anchorY)
        zoom = Self.clampZoom(zoom * factor)
        originX = anchored.x - anchorX / zoom
        originY = anchored.y - anchorY / zoom
        clampOrigin()
    }

    /// Slides the map with a finger that moved (`dx`, `dy`) shares of the canvas: the map follows the finger.
    public mutating func pan(dx: Double, dy: Double) {
        guard dx.isFinite, dy.isFinite else { return }
        originX -= dx / zoom
        originY -= dy / zoom
        clampOrigin()
    }

    /// One step of a two-finger pinch: the fingers' middle moved from (`fromX`, `fromY`) to (`toX`, `toY`) on the
    /// canvas and their spread changed by `scale`. The map under the fingers stays under them.
    public mutating func pinch(scale: Double, fromX: Double, fromY: Double, toX: Double, toY: Double) {
        zoom(by: scale, anchorX: fromX, anchorY: fromY)
        pan(dx: toX - fromX, dy: toY - fromY)
    }

    /// Back to the whole map.
    public mutating func reset() {
        self = MapViewport()
    }

    // MARK: Tools at any zoom

    /// A reach measured on screen (a fingertip for the eraser or picking an asset) as a share of the map, so tools
    /// feel the same size under the finger whatever the zoom.
    public func mapReach(_ screenReach: Double) -> Double {
        screenReach / zoom
    }

    /// The terrain brush's radius on the map: smaller when zoomed in so detail can be painted, but never smaller
    /// than one terrain cell, so a dab always paints something.
    public func brushRadius(_ brush: Double) -> Double {
        max(brush / zoom, Self.smallestBrush)
    }

    /// Just over half a terrain cell's diagonal: a dab this big always covers the cell it lands in.
    public static let smallestBrush = 0.75 / Double(MapTerrainGrid.columnsAcross)

    /// How close points of a finished line may be. Zoomed in, lines keep finer detail.
    public var pointSpacing: Double {
        MapDrawingLimits.minimumPointSpacing / zoom
    }

    // MARK: Keeping it on the map

    private static func clampZoom(_ zoom: Double) -> Double {
        guard zoom.isFinite else { return minimumZoom }
        return min(maximumZoom, max(minimumZoom, zoom))
    }

    private mutating func clampOrigin() {
        let farthest = max(0, 1 - 1 / zoom)
        originX = originX.isFinite ? min(farthest, max(0, originX)) : 0
        originY = originY.isFinite ? min(farthest, max(0, originY)) : 0
    }
}
