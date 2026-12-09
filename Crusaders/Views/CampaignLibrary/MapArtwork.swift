import SwiftUI
import UIKit
import CrusadersKit

/// Colours for drawing on a map, light or dark to suit its background.
struct MapPalette {
    let ink: Color
    /// Fills the inside of built-in assets, so lines behind them don't show through.
    let paper: Color

    init(dark: Bool) {
        ink = dark ? Color(red: 0.93, green: 0.87, blue: 0.72) : Theme.ink
        paper = dark ? Color(red: 0.24, green: 0.16, blue: 0.11) : Color(red: 0.96, green: 0.92, blue: 0.82)
    }

    init(map: WorldMap) {
        self.init(dark: map.picture == nil && (map.background?.isDark ?? false))
    }

    static let river = Color(red: 0.18, green: 0.42, blue: 0.66)

    /// The wash painted terrain shows in.
    static func terrainColor(_ terrain: MapTerrain) -> Color {
        switch terrain {
        case .open: return .clear
        case .road: return road
        case .forest: return Color(red: 0.25, green: 0.5, blue: 0.24)
        case .hills: return Color(red: 0.62, green: 0.56, blue: 0.3)
        case .desert: return Color(red: 0.92, green: 0.76, blue: 0.42)
        case .swamp: return Color(red: 0.38, green: 0.44, blue: 0.28)
        case .mountains: return Color(red: 0.48, green: 0.43, blue: 0.4)
        case .water: return Color(red: 0.33, green: 0.55, blue: 0.76)
        case .volcanic: return Color(red: 0.08, green: 0.07, blue: 0.07)
        case .lava: return Color(red: 0.86, green: 0.2, blue: 0.06)
        }
    }
    static let road = Color(red: 0.52, green: 0.34, blue: 0.17)
    static let water = Color(red: 0.55, green: 0.71, blue: 0.82)

    func color(for pen: MapPen) -> Color {
        switch pen {
        case .coast, .street: return ink
        case .river: return Self.river
        case .road: return Self.road
        case .border: return Theme.crimson
        }
    }

    /// Dashes as multiples of the line width. Empty: a solid line.
    static func dashes(for pen: MapPen) -> [CGFloat] {
        switch pen {
        case .coast, .river: return []
        case .street: return []
        case .road: return [3, 2]
        case .border: return [4, 2, 1, 2]
        }
    }
}

/// One of the built-in backgrounds.
struct MapBackgroundView: View {
    let background: MapBackground

    var body: some View {
        switch background {
        case .parchment:
            Image("Parchment").resizable().scaledToFill()
        case .agedParchment:
            Image("Parchment").resizable().scaledToFill()
                .overlay(Color(red: 0.55, green: 0.38, blue: 0.18).opacity(0.28))
                .overlay(RadialGradient(colors: [.clear, Color(red: 0.35, green: 0.22, blue: 0.1).opacity(0.55)],
                                        center: .center, startRadius: 40, endRadius: 400))
        case .seaChart:
            LinearGradient(colors: [Color(red: 0.62, green: 0.76, blue: 0.84), Color(red: 0.48, green: 0.65, blue: 0.77)],
                           startPoint: .top, endPoint: .bottom)
                .overlay(Image("Parchment").resizable().scaledToFill().opacity(0.25))
        case .darkLeather:
            RadialGradient(colors: [Color(red: 0.36, green: 0.24, blue: 0.16), Color(red: 0.18, green: 0.11, blue: 0.07)],
                           center: .center, startRadius: 20, endRadius: 420)
        }
    }
}

/// A map's picture or background with everything drawn and placed on it, at the map's shape.
struct MapArtworkView: View {
    let map: WorldMap
    let shelf: MapAssetShelf
    /// A drawing being edited, shown instead of the saved one.
    var drawing: MapDrawing? = nil
    /// A background being picked in the builder, shown instead of the saved one.
    var background: MapBackground?? = nil
    var selectedID: UUID? = nil
    /// A line still being drawn in the builder.
    var liveStroke: MapStroke? = nil
    var terrainOpacity = MapDrawingLayer.terrainWash
    /// How hidden parts look: faded for the DM, or covered in fog on the players' copy.
    var hiddenStyle = MapDrawingLayer.HiddenStyle.faded

    private var image: UIImage? { map.picture.flatMap(UIImage.init(data:)) }

    var aspect: Double { map.aspect(pictureAspect: image.map { Double($0.size.width / max(1, $0.size.height)) }) }

    var body: some View {
        let shownBackground = background ?? map.background
        let palette = MapPalette(dark: image == nil && (shownBackground?.isDark ?? false))
        Color.clear
            .aspectRatio(aspect, contentMode: .fit)
            .background {
                if let image {
                    Image(uiImage: image).resizable().scaledToFill()
                } else {
                    MapBackgroundView(background: shownBackground ?? .parchment)
                }
            }
            .overlay {
                MapDrawingLayer(drawing: drawing ?? map.drawing ?? MapDrawing(), shelf: shelf, palette: palette,
                                selectedID: selectedID, liveStroke: liveStroke,
                                // On a player's copy of a DM's map the terrain paint is already in its picture; the copy's own terrain
                                // is only for working out routes, so drawing it again would paint it twice.
                                terrainOpacity: map.sharedFrom == nil ? terrainOpacity : 0,
                                hiddenStyle: hiddenStyle)
            }
            .clipped()
    }
}

/// Lines and placed assets, drawn over whatever size the map has on screen.
struct MapDrawingLayer: View {
    let drawing: MapDrawing
    let shelf: MapAssetShelf
    let palette: MapPalette
    var selectedID: UUID? = nil
    /// A line still being drawn by a finger.
    var liveStroke: MapStroke? = nil
    /// How strongly painted terrain shows.
    var terrainOpacity = MapDrawingLayer.terrainWash
    static let terrainWash = 0.22
    var hiddenStyle = HiddenStyle.faded

    enum HiddenStyle {
        /// The DM's view: hidden things show faded, hidden areas shaded with their name.
        case faded
        /// What players get: hidden areas covered in fog (hidden things themselves are already left out).
        case fog
    }

    /// How see-through a hidden asset or line is on the DM's map.
    static let hiddenOpacity = 0.35

    var body: some View {
        GeometryReader { proxy in
            let size = proxy.size
            ZStack(alignment: .topLeading) {
                if let terrain = drawing.terrain, terrainOpacity > 0 {
                    Canvas { context, size in drawTerrain(terrain, in: &context, size: size) }
                        .opacity(terrainOpacity)
                        .accessibilityHidden(true)
                }
                Canvas { context, size in
                    for stroke in drawing.strokes + (liveStroke.map { [$0] } ?? []) {
                        var layer = context
                        if stroke.isHidden { layer.opacity = Self.hiddenOpacity }
                        draw(stroke, in: &layer, size: size)
                    }
                }
                .accessibilityElement()
                .accessibilityLabel(drawing.strokes.count == 1 ? "1 line" : "\(drawing.strokes.count) lines")
                .accessibilityIdentifier("map.lines")

                // Pictures first, then every label and name on top, so a forest or a mountain range placed
                // after a label never covers its writing.
                ForEach(drawing.assets.filter(\.hasPicture)) { asset in
                    PlacedAssetView(asset: asset, shelf: shelf, palette: palette, mapWidth: size.width,
                                    isSelected: asset.id == selectedID, part: .picture)
                        .opacity(asset.isHidden ? Self.hiddenOpacity : 1)
                        .position(x: asset.position.x * size.width, y: asset.position.y * size.height)
                }
                ForEach(drawing.assets.filter(\.hasWriting)) { asset in
                    PlacedAssetView(asset: asset, shelf: shelf, palette: palette, mapWidth: size.width,
                                    isSelected: asset.isLabel && asset.id == selectedID, part: .writing)
                        .opacity(asset.isHidden ? Self.hiddenOpacity : 1)
                        .position(x: asset.position.x * size.width, y: asset.position.y * size.height)
                }

                ForEach(drawing.hiddenAreas) { area in
                    HiddenAreaView(area: area, style: hiddenStyle, palette: palette)
                        .frame(width: area.width * size.width, height: area.height * size.height)
                        .position(x: (area.x + area.width / 2) * size.width, y: (area.y + area.height / 2) * size.height)
                }
            }
        }
    }

    /// Painted terrain, one rectangle per run of the same ground along each row.
    private func drawTerrain(_ grid: MapTerrainGrid, in context: inout GraphicsContext, size: CGSize) {
        let cellWidth = size.width / CGFloat(grid.columns)
        let cellHeight = size.height / CGFloat(grid.rows)
        for row in 0..<grid.rows {
            var column = 0
            while column < grid.columns {
                let ground = grid[column, row]
                var end = column + 1
                while end < grid.columns, grid[end, row] == ground { end += 1 }
                if ground != .open {
                    let rect = CGRect(x: CGFloat(column) * cellWidth, y: CGFloat(row) * cellHeight,
                                      width: CGFloat(end - column) * cellWidth + 0.5, height: cellHeight + 0.5)
                    context.fill(Path(rect), with: .color(MapPalette.terrainColor(ground)))
                }
                column = end
            }
        }
    }

    private func draw(_ stroke: MapStroke, in context: inout GraphicsContext, size: CGSize) {
        guard let first = stroke.points.first else { return }
        let width = max(1, stroke.size.widthFraction * size.width * (stroke.pen == .street ? 1.6 : 1))
        let point = { (p: MapPoint) in CGPoint(x: p.x * size.width, y: p.y * size.height) }
        var path = Path()
        if stroke.points.count == 1 {
            let centre = point(first)
            path.addEllipse(in: CGRect(x: centre.x - width / 2, y: centre.y - width / 2, width: width, height: width))
            context.fill(path, with: .color(palette.color(for: stroke.pen)))
            return
        }
        // Smooth curves through the midpoints, so a shaky finger still draws a flowing river.
        path.move(to: point(first))
        let points = stroke.points.map(point)
        for index in 1..<points.count {
            let mid = CGPoint(x: (points[index - 1].x + points[index].x) / 2, y: (points[index - 1].y + points[index].y) / 2)
            path.addQuadCurve(to: mid, control: points[index - 1])
        }
        path.addLine(to: points[points.count - 1])
        let style = StrokeStyle(lineWidth: width, lineCap: .round, lineJoin: .round,
                                dash: MapPalette.dashes(for: stroke.pen).map { $0 * width })
        context.stroke(path, with: .color(palette.color(for: stroke.pen)), style: style)
    }
}

/// A hidden area: shaded and named on the DM's map, solid fog on the players' copy.
struct HiddenAreaView: View {
    let area: MapHiddenArea
    let style: MapDrawingLayer.HiddenStyle
    let palette: MapPalette

    var body: some View {
        switch style {
        case .faded:
            Rectangle()
                .fill(palette.ink.opacity(0.12))
                .overlay { Rectangle().strokeBorder(palette.ink.opacity(0.6), style: StrokeStyle(lineWidth: 1.5, dash: [6, 4])) }
                .overlay(alignment: .topLeading) {
                    Label(area.name, systemImage: "eye.slash")
                        .font(.serif(.caption2))
                        .foregroundStyle(palette.ink)
                        .padding(3)
                        .lineLimit(1)
                }
                .allowsHitTesting(false)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("Hidden: \(area.name)")
                .accessibilityIdentifier("map.hiddenArea")
        case .fog:
            Rectangle()
                .fill(LinearGradient(colors: [palette.paper, palette.paper.opacity(0.92)], startPoint: .top, endPoint: .bottom))
                .overlay { Rectangle().stroke(palette.ink.opacity(0.25), lineWidth: 1) }
                .overlay {
                    Image(systemName: "cloud.fog")
                        .font(.title3)
                        .foregroundStyle(palette.ink.opacity(0.35))
                }
                .allowsHitTesting(false)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("Unexplored")
                .accessibilityIdentifier("map.fog")
        }
    }
}

/// One placed asset: its picture (or just its text, for a label) with its name underneath.
struct PlacedAssetView: View {
    let asset: MapPlacedAsset
    let shelf: MapAssetShelf
    let palette: MapPalette
    let mapWidth: CGFloat
    var isSelected = false
    /// Which part to draw. The map draws every picture first and every label and name after, on top. Each part
    /// keeps the room of the other, so the name still sits right under its picture.
    var part = Part.whole

    enum Part {
        case whole, picture, writing
    }

    private var showsPicture: Bool { part != .writing }
    private var showsWriting: Bool { part != .picture }

    var body: some View {
        let side = max(12, asset.size.stampFraction * mapWidth)
        VStack(spacing: 1) {
            switch asset.source {
            case .label:
                Text(asset.name)
                    .font(.custom(ThemeFont.serifBold.rawValue, size: max(9, asset.size.labelFraction * mapWidth)))
                    .italic()
                    .foregroundStyle(palette.ink)
                    .shadow(color: palette.paper.opacity(0.9), radius: 1.5)
                    .shadow(color: palette.paper.opacity(0.7), radius: 3)
                    .fixedSize()
                    .opacity(showsWriting ? 1 : 0)
            case .builtIn(let kind, let style):
                Group {
                    if showsPicture {
                        BuiltInAssetGlyph(kind: kind, style: style, palette: palette)
                    } else {
                        Color.clear
                    }
                }
                .frame(width: side, height: side)
            case .custom(let id):
                if !showsPicture {
                    Color.clear.frame(width: side, height: side)
                } else if let asset = shelf.asset(id: id), let image = UIImage(data: asset.picture) {
                    Image(uiImage: image).resizable().scaledToFit().frame(width: side, height: side)
                } else {
                    Image(systemName: "questionmark.square.dashed")
                        .resizable().scaledToFit()
                        .foregroundStyle(palette.ink.opacity(0.5))
                        .frame(width: side * 0.7, height: side * 0.7)
                        .frame(width: side, height: side)
                }
            }
            if !asset.isLabel && !asset.name.isEmpty {
                Text(asset.name)
                    .font(.custom(ThemeFont.serifBold.rawValue, size: max(8, 0.02 * mapWidth)))
                    .foregroundStyle(palette.ink)
                    .padding(.horizontal, 3)
                    .background(palette.paper.opacity(0.85), in: Capsule())
                    .lineLimit(1)
                    .fixedSize()
                    .opacity(showsWriting ? 1 : 0)
            }
        }
        .padding(2)
        .overlay {
            if isSelected {
                RoundedRectangle(cornerRadius: 4).stroke(Theme.crimson, style: StrokeStyle(lineWidth: 2, dash: [4, 3]))
            }
        }
        .modifier(AssetAccessibility(text: accessibilityText,
                                     // One element per asset: the picture part, or the writing for a label.
                                     isElement: part == .whole || (part == .picture) != asset.isLabel))
    }

    private var accessibilityText: String {
        let what: String
        switch asset.source {
        case .label: return "Label: \(asset.name)"
        case .builtIn(let kind, _): what = kind.label
        case .custom(let id): what = shelf.asset(id: id)?.name ?? "Missing picture"
        }
        return asset.name.isEmpty ? what : "\(what): \(asset.name)"
    }
}

/// An asset reads out once on the map, though its picture and its writing are drawn apart.
private struct AssetAccessibility: ViewModifier {
    let text: String
    let isElement: Bool

    func body(content: Content) -> some View {
        if isElement {
            content
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(text)
                .accessibilityIdentifier("map.asset")
        } else {
            content.accessibilityHidden(true)
        }
    }
}

/// Shrinks and checks a picture the DM imports as an asset.
enum MapAssetPicture {
    struct Prepared {
        let png: Data
        let clearBackground: Bool
    }

    /// Shrinks the picture to `MapAssetShelf.maxPixelSize` as a PNG (keeping its see-through parts) and checks
    /// that it has a clear background. Nil if it isn't a picture.
    static func prepare(data: Data) -> Prepared? {
        guard let image = UIImage(data: data) else { return nil }
        var side = MapAssetShelf.maxPixelSize
        while side >= 96 {
            let resized = resize(image, maxSide: side)
            if let png = resized.pngData(), png.count <= MapAssetShelf.maxBytes {
                return Prepared(png: png, clearBackground: MapAssetShelf.hasClearBackground(alpha: alphaValues(of: resized)))
            }
            side = side * 3 / 4
        }
        return nil
    }

    private static func resize(_ image: UIImage, maxSide: Int) -> UIImage {
        let width = image.size.width * image.scale
        let height = image.size.height * image.scale
        guard width > 0, height > 0 else { return image }
        let scale = min(1, CGFloat(maxSide) / max(width, height))
        let size = CGSize(width: max(1, (width * scale).rounded()), height: max(1, (height * scale).rounded()))
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = false
        return UIGraphicsImageRenderer(size: size, format: format).image { _ in
            image.draw(in: CGRect(origin: .zero, size: size))
        }
    }

    /// The opacity of every pixel, read by drawing the picture into a plain RGBA buffer.
    static func alphaValues(of image: UIImage) -> [UInt8] {
        guard let cgImage = image.cgImage else { return [] }
        let width = cgImage.width
        let height = cgImage.height
        guard width > 0, height > 0 else { return [] }
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        let drawn: Bool = pixels.withUnsafeMutableBytes { buffer in
            guard let context = CGContext(data: buffer.baseAddress, width: width, height: height, bitsPerComponent: 8,
                                          bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(),
                                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
            context.draw(cgImage, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        guard drawn else { return [] }
        return stride(from: 3, to: pixels.count, by: 4).map { pixels[$0] }
    }
}
