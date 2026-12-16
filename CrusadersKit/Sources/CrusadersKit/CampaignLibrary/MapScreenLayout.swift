import Foundation

/// Which screens may turn sideways. The app is upright everywhere except the map screens (looking at a map and
/// the map builder), which ask for landscape while they show. Each screen that shows asks with its own token and
/// gives it back when it goes, so one closing never locks out another still open.
public struct LandscapeRequests: Sendable {
    private var tokens: Set<UUID> = []

    public init() {}

    /// True while any map screen is showing.
    public var allowsLandscape: Bool { !tokens.isEmpty }

    /// A screen that may turn sideways appeared.
    public mutating func begin(_ token: UUID) { tokens.insert(token) }

    /// That screen went. Returns true when this was the last one, so the app turns back upright.
    @discardableResult
    public mutating func end(_ token: UUID) -> Bool {
        guard tokens.remove(token) != nil else { return false }
        return tokens.isEmpty
    }
}

/// How the map screens lay themselves out in the space they have.
public enum MapScreenLayout {
    /// Narrowest space that gets the builder's options beside the map instead of under it.
    public static let minimumSideBySideWidth = 480.0

    /// The builder puts its options on the left and the map on the right when it's wider than tall (the phone
    /// turned sideways), and the options under the map when upright.
    public static func optionsBeside(width: Double, height: Double) -> Bool {
        width > height && width >= minimumSideBySideWidth
    }

    /// How wide the options column is beside the map: about a third of the screen, never cramped or huge.
    public static func optionsWidth(forWidth width: Double) -> Double {
        min(360, max(280, (width * 0.36).rounded()))
    }

    /// The biggest size a map of `aspect` (width over height) takes inside a box without being cut off.
    public static func fit(aspect: Double, width: Double, height: Double) -> (width: Double, height: Double) {
        guard width > 0, height > 0, aspect > 0 else { return (0, 0) }
        let fittedWidth = min(width, height * aspect)
        return (fittedWidth, fittedWidth / aspect)
    }
}

/// What the map builder edits besides the drawing's undo history: the background, the scale and the drawing.
/// The builder keeps the values it opened with, so Cancel only asks "Throw away your changes?" when something
/// really changed (a new map opens on parchment at the default scale, which isn't a change).
public struct MapBuilderSettings: Hashable, Sendable {
    public var background: MapBackground?
    public var scaleMiles: Double
    public var drawing: MapDrawing

    public init(background: MapBackground?, scaleMiles: Double, drawing: MapDrawing) {
        self.background = background
        self.scaleMiles = scaleMiles
        self.drawing = drawing
    }

    /// What the builder shows for a map when it opens: its own background (parchment when it has neither a
    /// background nor a picture), its scale (a kingdom when it has none) and its drawing.
    public init(map: WorldMap) {
        self.init(background: map.background ?? (map.picture == nil ? .parchment : nil),
                  scaleMiles: map.scaleMiles ?? MapScale.defaultMiles,
                  drawing: map.drawing ?? MapDrawing())
    }
}
