import SwiftUI
import CrusadersKit

/// The built-in map assets, drawn in ink like a hand-made map. Each drawing fills a square; shapes are given in
/// shares of its side (0 to 1, top left to bottom right).
struct BuiltInAssetGlyph: View {
    let kind: MapAssetKind
    var style: Int = 0
    var palette = MapPalette(dark: false)

    var body: some View {
        Canvas { context, size in
            let pen = AssetPen(context: context, side: min(size.width, size.height),
                               origin: CGPoint(x: (size.width - min(size.width, size.height)) / 2,
                                               y: (size.height - min(size.width, size.height)) / 2),
                               ink: palette.ink, paper: palette.paper)
            AssetDrawings.draw(kind, style: style, with: pen)
        }
        .accessibilityHidden(true)
    }
}

/// Draws shapes in a unit square scaled to the glyph's size.
struct AssetPen {
    let context: GraphicsContext
    let side: CGFloat
    let origin: CGPoint
    let ink: Color
    let paper: Color

    var weight: CGFloat { max(0.8, side * 0.045) }

    func p(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
        CGPoint(x: origin.x + x * side, y: origin.y + y * side)
    }

    func rect(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat) -> CGRect {
        CGRect(x: origin.x + x * side, y: origin.y + y * side, width: w * side, height: h * side)
    }

    func polygon(_ points: [(CGFloat, CGFloat)], closed: Bool = true) -> Path {
        var path = Path()
        guard let first = points.first else { return path }
        path.move(to: p(first.0, first.1))
        for point in points.dropFirst() { path.addLine(to: p(point.0, point.1)) }
        if closed { path.closeSubpath() }
        return path
    }

    /// Filled with paper and outlined in ink.
    func shape(_ path: Path, fill: Color? = nil) {
        context.fill(path, with: .color(fill ?? paper))
        context.stroke(path, with: .color(ink), style: StrokeStyle(lineWidth: weight, lineCap: .round, lineJoin: .round))
    }

    /// Outline only.
    func stroke(_ path: Path, width: CGFloat? = nil, color: Color? = nil) {
        context.stroke(path, with: .color(color ?? ink),
                       style: StrokeStyle(lineWidth: width ?? weight, lineCap: .round, lineJoin: .round))
    }

    func solid(_ path: Path, color: Color? = nil) {
        context.fill(path, with: .color(color ?? ink))
    }

    func box(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat, fill: Color? = nil) {
        shape(Path(rect(x, y, w, h)), fill: fill)
    }

    func circle(_ cx: CGFloat, _ cy: CGFloat, _ r: CGFloat, fill: Color? = nil) {
        shape(Path(ellipseIn: rect(cx - r, cy - r, r * 2, r * 2)), fill: fill)
    }

    /// A wall top with square teeth, from x0 to x1 at height y.
    func battlements(_ x0: CGFloat, _ x1: CGFloat, _ y: CGFloat, teeth: Int, depth: CGFloat = 0.07) {
        var points: [(CGFloat, CGFloat)] = [(x0, y + depth)]
        let step = (x1 - x0) / CGFloat(teeth * 2 - 1)
        for i in 0..<(teeth * 2 - 1) {
            let x = x0 + CGFloat(i) * step
            let top = i.isMultiple(of: 2) ? y : y + depth
            points.append((x, top))
            points.append((x + step, top))
        }
        points.append((x1, y + depth))
        shape(polygon(points + [(x1, y + depth + 0.001), (x0, y + depth + 0.001)]))
    }

    func line(_ x0: CGFloat, _ y0: CGFloat, _ x1: CGFloat, _ y1: CGFloat, width: CGFloat? = nil, color: Color? = nil) {
        stroke(polygon([(x0, y0), (x1, y1)], closed: false), width: width, color: color)
    }
}

enum AssetDrawings {
    static func draw(_ kind: MapAssetKind, style: Int, with pen: AssetPen) {
        switch kind {
        case .capital: capital(pen)
        case .mountainRange: mountainRange(pen)
        case .desert: desert(pen)
        case .volcano: volcano(pen)
        case .lake: lake(pen)
        case .sea: sea(pen)
        case .castle: castle(pen, style: style)
        case .city: city(pen)
        case .forest: forest(pen)
        case .town: town(pen)
        case .village: village(pen)
        case .fort: fort(pen)
        case .tower: tower(pen)
        case .temple: temple(pen)
        case .ruins: ruins(pen)
        case .port: port(pen)
        case .cave: cave(pen)
        case .dock: dock(pen)
        case .bridge: bridge(pen)
        case .mountains: mountains(pen)
        case .hills: hills(pen)
        case .swamp: swamp(pen)
        case .house: house(pen, style: style)
        case .tavern: tavern(pen)
        case .blacksmith: blacksmith(pen)
        case .shop: shop(pen)
        case .marketStall: marketStall(pen)
        case .stables: stables(pen)
        case .mill: mill(pen)
        case .farm: farm(pen)
        case .well: well(pen)
        case .townWall: townWall(pen)
        case .gate: gate(pen)
        case .trees: trees(pen)
        }
    }

    // MARK: Land

    static func peak(_ pen: AssetPen, x: CGFloat, base: CGFloat, width: CGFloat, height: CGFloat) {
        let top = base - height
        pen.shape(pen.polygon([(x - width / 2, base), (x, top), (x + width / 2, base)]))
        // Shading down the right side, and a snow line.
        pen.line(x + width * 0.08, top + height * 0.3, x + width * 0.28, base - height * 0.1, width: pen.weight * 0.6)
        pen.stroke(pen.polygon([(x - width * 0.17, top + height * 0.35), (x - width * 0.05, top + height * 0.25),
                                (x + width * 0.05, top + height * 0.35), (x + width * 0.17, top + height * 0.3)],
                               closed: false), width: pen.weight * 0.6)
    }

    static func mountains(_ pen: AssetPen) {
        peak(pen, x: 0.62, base: 0.88, width: 0.55, height: 0.55)
        peak(pen, x: 0.36, base: 0.9, width: 0.6, height: 0.72)
    }

    static func mountainRange(_ pen: AssetPen) {
        peak(pen, x: 0.78, base: 0.85, width: 0.4, height: 0.45)
        peak(pen, x: 0.22, base: 0.86, width: 0.4, height: 0.5)
        peak(pen, x: 0.5, base: 0.88, width: 0.5, height: 0.72)
    }

    static func hills(_ pen: AssetPen) {
        for (x, w, h) in [(0.32, 0.5, 0.32), (0.66, 0.48, 0.26)] as [(CGFloat, CGFloat, CGFloat)] {
            var path = Path()
            path.move(to: pen.p(x - w / 2, 0.78))
            path.addQuadCurve(to: pen.p(x + w / 2, 0.78), control: pen.p(x, 0.78 - h * 2))
            pen.shape(path)
            pen.line(x + w * 0.05, 0.78 - h * 0.7, x + w * 0.22, 0.74, width: pen.weight * 0.6)
        }
    }

    static func tree(_ pen: AssetPen, x: CGFloat, base: CGFloat, height: CGFloat) {
        let width = height * 0.6
        pen.line(x, base, x, base - height * 0.25)
        pen.shape(pen.polygon([(x - width / 2, base - height * 0.2), (x, base - height),
                               (x + width / 2, base - height * 0.2)]))
    }

    static func forest(_ pen: AssetPen) {
        tree(pen, x: 0.28, base: 0.8, height: 0.55)
        tree(pen, x: 0.72, base: 0.8, height: 0.5)
        tree(pen, x: 0.5, base: 0.9, height: 0.7)
    }

    static func trees(_ pen: AssetPen) {
        for (x, r) in [(0.33, 0.2), (0.68, 0.17)] as [(CGFloat, CGFloat)] {
            pen.line(x, 0.88, x, 0.55)
            pen.circle(x, 0.45, r)
        }
    }

    static func desert(_ pen: AssetPen) {
        for (y, x0, x1) in [(0.5, 0.15, 0.6), (0.72, 0.35, 0.88)] as [(CGFloat, CGFloat, CGFloat)] {
            var dune = Path()
            dune.move(to: pen.p(x0, y))
            dune.addQuadCurve(to: pen.p(x1, y), control: pen.p((x0 + x1) / 2, y - 0.28))
            pen.stroke(dune)
        }
        for (x, y) in [(0.2, 0.8), (0.3, 0.88), (0.7, 0.4), (0.82, 0.48), (0.12, 0.6)] as [(CGFloat, CGFloat)] {
            pen.solid(Path(ellipseIn: pen.rect(x - 0.015, y - 0.015, 0.03, 0.03)))
        }
    }

    static func volcano(_ pen: AssetPen) {
        pen.shape(pen.polygon([(0.12, 0.9), (0.4, 0.42), (0.6, 0.42), (0.88, 0.9)]))
        pen.solid(pen.polygon([(0.4, 0.42), (0.47, 0.55), (0.52, 0.48), (0.6, 0.42)]), color: Theme.crimson)
        for (x, y, r) in [(0.48, 0.3, 0.07), (0.58, 0.2, 0.09), (0.45, 0.12, 0.06)] as [(CGFloat, CGFloat, CGFloat)] {
            pen.circle(x, y, r)
        }
    }

    static func waves(_ pen: AssetPen, y: CGFloat, x0: CGFloat, x1: CGFloat, color: Color? = nil) {
        var path = Path()
        let count = 3
        let step = (x1 - x0) / CGFloat(count)
        path.move(to: pen.p(x0, y))
        for i in 0..<count {
            let start = x0 + CGFloat(i) * step
            path.addQuadCurve(to: pen.p(start + step, y), control: pen.p(start + step / 2, y - 0.1))
        }
        pen.stroke(path, color: color)
    }

    static func lake(_ pen: AssetPen) {
        pen.shape(Path(ellipseIn: pen.rect(0.1, 0.28, 0.8, 0.46)), fill: MapPalette.water)
        waves(pen, y: 0.5, x0: 0.3, x1: 0.7, color: MapPalette.river)
    }

    static func sea(_ pen: AssetPen) {
        waves(pen, y: 0.35, x0: 0.1, x1: 0.7, color: MapPalette.river)
        waves(pen, y: 0.55, x0: 0.3, x1: 0.9, color: MapPalette.river)
        waves(pen, y: 0.75, x0: 0.05, x1: 0.65, color: MapPalette.river)
    }

    static func swamp(_ pen: AssetPen) {
        for y in [0.62, 0.8] as [CGFloat] {
            pen.line(0.15, y, 0.4, y, color: MapPalette.river)
            pen.line(0.55, y, 0.85, y, color: MapPalette.river)
        }
        for x in [0.3, 0.45, 0.62, 0.74] as [CGFloat] {
            pen.line(x, 0.6, x - 0.04, 0.25)
            pen.line(x, 0.6, x + 0.05, 0.32)
        }
    }

    // MARK: Castles and big places

    static func flag(_ pen: AssetPen, x: CGFloat, top: CGFloat) {
        pen.line(x, top + 0.14, x, top)
        pen.solid(pen.polygon([(x, top), (x + 0.12, top + 0.035), (x, top + 0.07)]), color: Theme.crimson)
    }

    static func castle(_ pen: AssetPen, style: Int) {
        switch style {
        case 1:
            // A round keep with a pointed roof.
            pen.box(0.32, 0.38, 0.36, 0.52)
            pen.shape(pen.polygon([(0.26, 0.4), (0.5, 0.1), (0.74, 0.4)]), fill: Theme.crimson)
            pen.box(0.45, 0.66, 0.1, 0.24, fill: pen.ink)
            pen.box(0.46, 0.48, 0.08, 0.08, fill: pen.ink)
            flag(pen, x: 0.5, top: -0.02)
        case 2:
            // A long curtain wall between three towers.
            pen.box(0.12, 0.5, 0.76, 0.38)
            pen.battlements(0.12, 0.88, 0.44, teeth: 5)
            for x in [0.06, 0.4, 0.74] as [CGFloat] {
                pen.box(x, 0.3, 0.2, 0.58)
                pen.battlements(x, x + 0.2, 0.24, teeth: 2)
            }
            pen.box(0.44, 0.7, 0.12, 0.18, fill: pen.ink)
            flag(pen, x: 0.5, top: 0.08)
        default:
            // A keep between two towers.
            pen.box(0.3, 0.42, 0.4, 0.46)
            pen.battlements(0.3, 0.7, 0.36, teeth: 3)
            for x in [0.12, 0.66] as [CGFloat] {
                pen.box(x, 0.26, 0.22, 0.62)
                pen.battlements(x, x + 0.22, 0.2, teeth: 2)
            }
            pen.box(0.43, 0.66, 0.14, 0.22, fill: pen.ink)
            flag(pen, x: 0.5, top: 0.18)
        }
    }

    static func capital(_ pen: AssetPen) {
        castle(pen, style: 0)
        pen.shape(pen.polygon([(0.36, 0.17), (0.36, 0.04), (0.43, 0.11), (0.5, 0.0), (0.57, 0.11), (0.64, 0.04), (0.64, 0.17)]),
                  fill: Color(red: 0.85, green: 0.67, blue: 0.2))
    }

    static func gabled(_ pen: AssetPen, x: CGFloat, base: CGFloat, width: CGFloat, height: CGFloat, roof: Color? = nil) {
        let wallTop = base - height * 0.55
        pen.box(x, wallTop, width, height * 0.55)
        pen.shape(pen.polygon([(x - width * 0.08, wallTop), (x + width / 2, base - height), (x + width * 1.08, wallTop)]),
                  fill: roof ?? Theme.crimson.opacity(0.85))
        pen.box(x + width * 0.4, base - height * 0.3, width * 0.2, height * 0.3, fill: pen.ink)
    }

    static func city(_ pen: AssetPen) {
        pen.box(0.12, 0.5, 0.2, 0.4)
        pen.box(0.62, 0.46, 0.24, 0.44)
        // A cathedral spire in the middle.
        pen.box(0.38, 0.36, 0.22, 0.54)
        pen.shape(pen.polygon([(0.36, 0.38), (0.49, 0.06), (0.62, 0.38)]), fill: Theme.crimson.opacity(0.85))
        pen.box(0.45, 0.7, 0.08, 0.2, fill: pen.ink)
        for (x, y) in [(0.17, 0.58), (0.68, 0.55), (0.76, 0.66)] as [(CGFloat, CGFloat)] {
            pen.box(x, y, 0.05, 0.06, fill: pen.ink)
        }
    }

    static func town(_ pen: AssetPen) {
        gabled(pen, x: 0.1, base: 0.88, width: 0.28, height: 0.42)
        gabled(pen, x: 0.62, base: 0.88, width: 0.28, height: 0.46)
        gabled(pen, x: 0.36, base: 0.9, width: 0.3, height: 0.6)
    }

    static func village(_ pen: AssetPen) {
        gabled(pen, x: 0.14, base: 0.86, width: 0.3, height: 0.44)
        gabled(pen, x: 0.56, base: 0.86, width: 0.28, height: 0.38)
    }

    static func fort(_ pen: AssetPen) {
        // A square stockade of pointed stakes.
        var stakes: [(CGFloat, CGFloat)] = [(0.1, 0.88)]
        let count = 8
        for i in 0..<count {
            let x0 = 0.1 + CGFloat(i) * 0.1
            stakes += [(x0, 0.42), (x0 + 0.05, 0.32), (x0 + 0.1, 0.42)]
        }
        stakes.append((0.9, 0.88))
        pen.shape(pen.polygon(stakes), fill: MapPalette.road.opacity(0.35))
        pen.box(0.42, 0.62, 0.16, 0.26, fill: pen.ink)
        flag(pen, x: 0.5, top: 0.1)
    }

    static func tower(_ pen: AssetPen) {
        pen.box(0.38, 0.3, 0.24, 0.6)
        pen.shape(pen.polygon([(0.33, 0.32), (0.5, 0.04), (0.67, 0.32)]), fill: Theme.crimson.opacity(0.85))
        pen.box(0.46, 0.44, 0.08, 0.1, fill: pen.ink)
        pen.box(0.45, 0.72, 0.1, 0.18, fill: pen.ink)
    }

    static func temple(_ pen: AssetPen) {
        pen.shape(pen.polygon([(0.12, 0.36), (0.5, 0.12), (0.88, 0.36)]))
        pen.box(0.14, 0.36, 0.72, 0.06)
        for x in [0.2, 0.38, 0.56, 0.74] as [CGFloat] {
            pen.box(x, 0.42, 0.06, 0.38)
        }
        pen.box(0.1, 0.8, 0.8, 0.08)
    }

    static func ruins(_ pen: AssetPen) {
        pen.shape(pen.polygon([(0.12, 0.88), (0.12, 0.4), (0.2, 0.34), (0.26, 0.46), (0.3, 0.88)]))
        pen.shape(pen.polygon([(0.42, 0.88), (0.42, 0.22), (0.52, 0.3), (0.58, 0.2), (0.6, 0.88)]))
        pen.shape(pen.polygon([(0.72, 0.88), (0.72, 0.6), (0.8, 0.54), (0.88, 0.66), (0.88, 0.88)]))
        pen.box(0.3, 0.8, 0.12, 0.08)
        pen.line(0.08, 0.9, 0.92, 0.9)
    }

    static func port(_ pen: AssetPen) {
        // An anchor.
        pen.circle(0.5, 0.18, 0.07)
        pen.line(0.5, 0.25, 0.5, 0.84, width: pen.weight * 1.4)
        pen.line(0.32, 0.36, 0.68, 0.36, width: pen.weight * 1.4)
        var hook = Path()
        hook.move(to: pen.p(0.2, 0.62))
        hook.addQuadCurve(to: pen.p(0.8, 0.62), control: pen.p(0.5, 1.05))
        pen.stroke(hook, width: pen.weight * 1.4)
        pen.solid(pen.polygon([(0.14, 0.58), (0.26, 0.56), (0.2, 0.68)]))
        pen.solid(pen.polygon([(0.86, 0.58), (0.74, 0.56), (0.8, 0.68)]))
    }

    static func dock(_ pen: AssetPen) {
        // A wooden jetty on posts running out over the water, with a small boat moored alongside.
        waves(pen, y: 0.86, x0: 0.08, x1: 0.92, color: MapPalette.river)
        pen.box(0.08, 0.42, 0.62, 0.1)
        for x in [0.14, 0.3, 0.46, 0.62] as [CGFloat] { pen.line(x, 0.52, x, 0.74) }
        for x in [0.24, 0.4, 0.56] as [CGFloat] { pen.line(x, 0.42, x, 0.52, width: pen.weight * 0.5) }
        var hull = Path()
        hull.move(to: pen.p(0.6, 0.62))
        hull.addLine(to: pen.p(0.94, 0.62))
        hull.addQuadCurve(to: pen.p(0.66, 0.74), control: pen.p(0.88, 0.76))
        hull.closeSubpath()
        pen.shape(hull)
        pen.line(0.78, 0.62, 0.78, 0.22)
        pen.shape(pen.polygon([(0.8, 0.26), (0.92, 0.56), (0.8, 0.56)]))
    }

    static func cave(_ pen: AssetPen) {
        var mound = Path()
        mound.move(to: pen.p(0.06, 0.88))
        mound.addQuadCurve(to: pen.p(0.94, 0.88), control: pen.p(0.5, 0.0))
        pen.shape(mound)
        var mouth = Path()
        mouth.move(to: pen.p(0.32, 0.88))
        mouth.addQuadCurve(to: pen.p(0.68, 0.88), control: pen.p(0.5, 0.36))
        pen.solid(mouth)
    }

    static func bridge(_ pen: AssetPen) {
        pen.waves(y: 0.86, x0: 0.1, x1: 0.9)
        var arch = Path()
        arch.move(to: pen.p(0.06, 0.48))
        arch.addLine(to: pen.p(0.94, 0.48))
        arch.addLine(to: pen.p(0.94, 0.74))
        arch.addLine(to: pen.p(0.8, 0.74))
        arch.addQuadCurve(to: pen.p(0.2, 0.74), control: pen.p(0.5, 0.36))
        arch.addLine(to: pen.p(0.06, 0.74))
        arch.closeSubpath()
        pen.shape(arch)
        for x in [0.12, 0.3, 0.5, 0.7, 0.88] as [CGFloat] {
            pen.line(x, 0.48, x, 0.4)
        }
        pen.line(0.08, 0.4, 0.92, 0.4)
    }

    // MARK: Town buildings

    static func house(_ pen: AssetPen, style: Int) {
        switch style {
        case 1:
            // With a chimney.
            pen.box(0.62, 0.2, 0.1, 0.22)
            gabled(pen, x: 0.2, base: 0.9, width: 0.6, height: 0.72, roof: Color(red: 0.45, green: 0.32, blue: 0.2))
            pen.box(0.28, 0.6, 0.1, 0.1, fill: pen.ink)
        case 2:
            // Two storeys, timber-framed.
            pen.box(0.22, 0.32, 0.56, 0.58)
            pen.line(0.22, 0.6, 0.78, 0.6)
            pen.line(0.22, 0.32, 0.5, 0.6)
            pen.line(0.78, 0.32, 0.5, 0.6)
            pen.shape(pen.polygon([(0.16, 0.34), (0.5, 0.08), (0.84, 0.34)]), fill: Theme.crimson.opacity(0.85))
            pen.box(0.44, 0.72, 0.12, 0.18, fill: pen.ink)
        default:
            gabled(pen, x: 0.2, base: 0.9, width: 0.6, height: 0.72)
        }
    }

    static func tavern(_ pen: AssetPen) {
        gabled(pen, x: 0.1, base: 0.9, width: 0.56, height: 0.7)
        // A hanging sign with a tankard.
        pen.line(0.66, 0.42, 0.9, 0.42)
        pen.line(0.84, 0.42, 0.84, 0.48)
        pen.box(0.74, 0.48, 0.18, 0.18)
        pen.box(0.79, 0.52, 0.07, 0.1, fill: Color(red: 0.85, green: 0.67, blue: 0.2))
    }

    static func blacksmith(_ pen: AssetPen) {
        // An anvil.
        pen.shape(pen.polygon([(0.1, 0.36), (0.78, 0.36), (0.9, 0.3), (0.9, 0.42), (0.72, 0.5), (0.62, 0.5), (0.62, 0.66),
                               (0.76, 0.84), (0.24, 0.84), (0.38, 0.66), (0.38, 0.5), (0.24, 0.5), (0.1, 0.44)]), fill: pen.ink.opacity(0.7))
        pen.solid(pen.polygon([(0.62, 0.18), (0.74, 0.1), (0.78, 0.16), (0.66, 0.24)]), color: Theme.crimson)
    }

    static func shop(_ pen: AssetPen) {
        pen.box(0.16, 0.3, 0.68, 0.6)
        // A striped awning.
        for i in 0..<4 {
            let x = 0.12 + CGFloat(i) * 0.19
            pen.shape(pen.polygon([(x, 0.3), (x + 0.19, 0.3), (x + 0.19, 0.44), (x, 0.44)]),
                      fill: i.isMultiple(of: 2) ? Theme.crimson.opacity(0.85) : pen.paper)
        }
        pen.box(0.42, 0.62, 0.16, 0.28, fill: pen.ink)
        pen.box(0.22, 0.54, 0.14, 0.14)
        pen.box(0.64, 0.54, 0.14, 0.14)
    }

    static func marketStall(_ pen: AssetPen) {
        pen.line(0.18, 0.4, 0.18, 0.9)
        pen.line(0.82, 0.4, 0.82, 0.9)
        for i in 0..<4 {
            let x = 0.1 + CGFloat(i) * 0.2
            pen.shape(pen.polygon([(x, 0.4), (x + 0.04, 0.22), (x + 0.24, 0.22), (x + 0.2, 0.4)]),
                      fill: i.isMultiple(of: 2) ? Theme.crimson.opacity(0.85) : pen.paper)
        }
        pen.box(0.12, 0.62, 0.76, 0.1)
        pen.circle(0.32, 0.57, 0.05, fill: Color(red: 0.85, green: 0.67, blue: 0.2))
        pen.circle(0.5, 0.57, 0.05, fill: MapPalette.river)
        pen.circle(0.68, 0.57, 0.05, fill: Theme.crimson)
    }

    static func stables(_ pen: AssetPen) {
        // A long barn with a gambrel roof and two stall doors.
        pen.box(0.08, 0.5, 0.84, 0.4)
        pen.shape(pen.polygon([(0.04, 0.52), (0.18, 0.3), (0.5, 0.18), (0.82, 0.3), (0.96, 0.52)]),
                  fill: Color(red: 0.45, green: 0.32, blue: 0.2))
        for x in [0.2, 0.6] as [CGFloat] {
            pen.box(x, 0.62, 0.2, 0.28)
            pen.line(x, 0.62, x + 0.2, 0.9)
            pen.line(x + 0.2, 0.62, x, 0.9)
        }
    }

    static func mill(_ pen: AssetPen) {
        pen.shape(pen.polygon([(0.36, 0.9), (0.42, 0.42), (0.58, 0.42), (0.64, 0.9)]))
        pen.shape(pen.polygon([(0.38, 0.44), (0.5, 0.32), (0.62, 0.44)]), fill: Theme.crimson.opacity(0.85))
        // Four sails.
        let hub = (x: CGFloat(0.5), y: CGFloat(0.4))
        for (dx, dy) in [(-1, -1), (1, -1), (1, 1), (-1, 1)] as [(CGFloat, CGFloat)] {
            pen.line(hub.x, hub.y, hub.x + dx * 0.32, hub.y + dy * 0.32)
            pen.shape(pen.polygon([(hub.x + dx * 0.12, hub.y + dy * 0.12), (hub.x + dx * 0.32, hub.y + dy * 0.32),
                                   (hub.x + dx * 0.32 + dy * 0.06, hub.y + dy * 0.32 - dx * 0.06),
                                   (hub.x + dx * 0.12 + dy * 0.06, hub.y + dy * 0.12 - dx * 0.06)]))
        }
        pen.circle(hub.x, hub.y, 0.03, fill: pen.ink)
    }

    static func farm(_ pen: AssetPen) {
        // Ploughed fields with a small barn.
        pen.shape(pen.polygon([(0.06, 0.92), (0.22, 0.5), (0.94, 0.5), (0.94, 0.92)]), fill: Color(red: 0.78, green: 0.72, blue: 0.45))
        for i in 1..<5 {
            let t = CGFloat(i) / 5
            pen.line(0.06 + 0.16 * (1 - t) + 0.0, 0.92 - 0.42 * t + 0.0, 0.94, 0.92 - 0.42 * t, width: pen.weight * 0.5)
        }
        gabled(pen, x: 0.12, base: 0.48, width: 0.3, height: 0.4, roof: Color(red: 0.45, green: 0.32, blue: 0.2))
    }

    static func well(_ pen: AssetPen) {
        pen.line(0.26, 0.6, 0.26, 0.28)
        pen.line(0.74, 0.6, 0.74, 0.28)
        pen.shape(pen.polygon([(0.16, 0.32), (0.5, 0.1), (0.84, 0.32)]), fill: Theme.crimson.opacity(0.85))
        pen.line(0.5, 0.32, 0.5, 0.5)
        pen.box(0.44, 0.48, 0.12, 0.1)
        pen.box(0.2, 0.6, 0.6, 0.28)
        pen.line(0.2, 0.74, 0.8, 0.74, width: pen.weight * 0.5)
    }

    static func townWall(_ pen: AssetPen) {
        pen.box(0.04, 0.46, 0.92, 0.38)
        pen.battlements(0.04, 0.96, 0.38, teeth: 6)
        for (x, y) in [(0.15, 0.56), (0.45, 0.66), (0.75, 0.56)] as [(CGFloat, CGFloat)] {
            pen.line(x, y, x + 0.12, y, width: pen.weight * 0.5)
        }
    }

    static func gate(_ pen: AssetPen) {
        for x in [0.06, 0.7] as [CGFloat] {
            pen.box(x, 0.28, 0.24, 0.62)
            pen.battlements(x, x + 0.24, 0.22, teeth: 2)
        }
        pen.box(0.3, 0.42, 0.4, 0.48)
        pen.battlements(0.3, 0.7, 0.36, teeth: 3)
        var arch = Path()
        arch.move(to: pen.p(0.38, 0.9))
        arch.addLine(to: pen.p(0.38, 0.64))
        arch.addQuadCurve(to: pen.p(0.62, 0.64), control: pen.p(0.5, 0.48))
        arch.addLine(to: pen.p(0.62, 0.9))
        arch.closeSubpath()
        pen.solid(arch)
        for x in [0.44, 0.5, 0.56] as [CGFloat] {
            pen.line(x, 0.6, x, 0.9, width: pen.weight * 0.5, color: pen.paper)
        }
    }
}

private extension AssetPen {
    func waves(y: CGFloat, x0: CGFloat, x1: CGFloat) {
        AssetDrawings.waves(self, y: y, x0: x0, x1: x1, color: MapPalette.river)
    }
}
