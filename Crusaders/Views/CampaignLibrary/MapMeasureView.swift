import SwiftUI
import UIKit
import CrusadersKit

/// Tap two points on a map to see the fastest way between them over its terrain (roads, mountains, rivers
/// crossed only at bridges, sailing from dock to dock...), how far it is, and how long it takes at the party's speed
/// (12 hours of travel a day).
struct MapMeasureView: View {
    @Environment(\.dismiss) private var dismiss
    let map: WorldMap
    var shelf = MapAssetShelf()

    @State private var start: MapPoint?
    @State private var end: MapPoint?
    /// The party's speed, remembered between maps.
    @AppStorage("map.travelSpeed") private var speedText = "3"
    /// The fastest way between the two points at the party's speed (a ship's speed doesn't change with it, so
    /// the way is worked out again when the speed changes).
    @State private var route: MapRoute?
    @State private var terrain: MapTerrainMap?

    private var aspect: Double {
        map.aspect(pictureAspect: map.picture.flatMap(UIImage.init(data:)).map { Double($0.size.width / max(1, $0.size.height)) })
    }

    /// As the crow flies.
    private var miles: Double? {
        guard let start, let end, let scale = map.scaleMiles else { return nil }
        return MapDistance.miles(from: start, to: end, mapMiles: scale, aspect: aspect)
    }

    private func findRoute() {
        guard let start, let end, let scale = map.scaleMiles else {
            route = nil
            return
        }
        let terrain = self.terrain ?? MapTerrainMap(drawing: map.drawing, aspect: aspect)
        self.terrain = terrain
        route = terrain.route(from: start, to: end, mapMiles: scale, mph: TravelTime.speed(from: speedText) ?? 3)
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                GeometryReader { proxy in
                    let size = MapBuilderView.fit(aspect: aspect, in: CGSize(width: proxy.size.width - 16,
                                                                             height: proxy.size.height - 16))
                    MapArtworkView(map: map, shelf: shelf)
                        .frame(width: size.width, height: size.height)
                        .overlay { measureMarks(size: size) }
                        .overlay(Rectangle().stroke(Theme.rule, lineWidth: 1))
                        .contentShape(Rectangle())
                        .onTapGesture(coordinateSpace: .local) { location in
                            tapped(MapPoint(x: location.x / max(1, size.width), y: location.y / max(1, size.height)))
                        }
                        .accessibilityElement(children: .contain)
                        .accessibilityIdentifier("measure.canvas")
                        .position(x: proxy.size.width / 2, y: proxy.size.height / 2)
                }
                Divider()
                results
            }
            .onChange(of: speedText) { findRoute() }
            .navigationTitle("Measure")
            .navigationBarTitleDisplayMode(.inline)
            .parchmentScreen()
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Done", systemImage: "xmark") { dismiss() }.accessibilityIdentifier("measure.done")
                }
                ToolbarItem(placement: .primaryAction) {
                    Button("Clear", systemImage: "arrow.counterclockwise") {
                        start = nil
                        end = nil
                        route = nil
                    }
                    .disabled(start == nil)
                    .accessibilityIdentifier("measure.clear")
                }
            }
        }
    }

    private func tapped(_ point: MapPoint) {
        if start == nil || end != nil {
            start = point
            end = nil
        } else {
            end = point
        }
        findRoute()
    }

    @ViewBuilder
    private func measureMarks(size: CGSize) -> some View {
        let position = { (p: MapPoint) in CGPoint(x: p.x * size.width, y: p.y * size.height) }
        ZStack {
            if let start, let end {
                Path { path in
                    path.move(to: position(start))
                    path.addLine(to: position(end))
                }
                .stroke(Theme.ink.opacity(0.45), style: StrokeStyle(lineWidth: 1.5, lineCap: .round, dash: [4, 4]))
            }
            if let route, route.points.count > 1 {
                Path { path in
                    path.move(to: position(route.points[0]))
                    for point in route.points.dropFirst() { path.addLine(to: position(point)) }
                }
                .stroke(Theme.crimson, style: StrokeStyle(lineWidth: 3, lineCap: .round, lineJoin: .round, dash: [8, 5]))
                .accessibilityHidden(true)
                // The stretches at sea, in sea blue over the red.
                ForEach(Array(route.seaLegs.enumerated()), id: \.offset) { _, leg in
                    Path { path in
                        path.move(to: position(leg[0]))
                        for point in leg.dropFirst() { path.addLine(to: position(point)) }
                    }
                    .stroke(MapPalette.river, style: StrokeStyle(lineWidth: 3, lineCap: .round, lineJoin: .round, dash: [8, 5]))
                }
                .accessibilityHidden(true)
            }
            ForEach(Array([start, end].compactMap { $0 }.enumerated()), id: \.offset) { index, point in
                Circle()
                    .fill(Theme.crimson)
                    .overlay(Circle().stroke(Theme.parchment, lineWidth: 2))
                    .frame(width: 16, height: 16)
                    .position(position(point))
                    .accessibilityLabel(index == 0 ? "Start" : "End")
            }
        }
        .allowsHitTesting(false)
    }

    private var results: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let miles, end != nil, route == nil {
                Text("No way through")
                    .font(.serifBold(.title2))
                    .accessibilityIdentifier("measure.noRoute")
                Text("Water or lava is in the way and there's no bridge, or no dock on each side to sail between. It's \(MapDistance.format(miles)) as the crow flies.")
                    .font(.serif(.footnote)).foregroundStyle(Theme.inkSoft)
            } else if let miles, let route {
                Text(MapDistance.format(route.miles))
                    .font(.serifBold(.title2))
                    .accessibilityIdentifier("measure.distance")
                Text("by the fastest way · \(MapDistance.format(miles)) as the crow flies")
                    .font(.serif(.footnote)).foregroundStyle(Theme.inkSoft)
                    .accessibilityIdentifier("measure.straight")
                HStack {
                    Text("Party speed")
                    TextField("3", text: $speedText)
                        .keyboardType(.decimalPad)
                        .textFieldStyle(.roundedBorder)
                        .frame(width: 70)
                        .accessibilityIdentifier("measure.speed")
                    Text("mph")
                }
                .font(.serif(.body))
                if TravelTime.speed(from: speedText) != nil {
                    Text(route.travelTime.description)
                        .font(.serifBold(.headline))
                        .accessibilityIdentifier("measure.time")
                    Text("At \(speedText.trimmingCharacters(in: .whitespaces)) mph on roads, slower over rough ground, with \(TravelTime.travelHoursPerDay) hours of travel a day.")
                        .font(.serif(.footnote)).foregroundStyle(Theme.inkSoft)
                    if route.goesBySea {
                        Text("Includes \(MapDistance.format(route.seaMiles)) by ship from dock to dock, at \(Int(MapRoute.shipMph)) mph (an average medieval sailing ship).")
                            .font(.serif(.footnote)).foregroundStyle(Theme.inkSoft)
                            .accessibilityIdentifier("measure.sea")
                    }
                } else {
                    Text("Type the party's speed in miles per hour (mounts and carriages are faster).")
                        .font(.serif(.footnote)).foregroundStyle(Theme.inkSoft)
                }
            } else {
                Text(start == nil ? "Tap where the journey starts." : "Now tap where it ends.")
                    .font(.serif(.body))
                    .accessibilityIdentifier("measure.hint")
                if let scale = map.scaleMiles {
                    Text("This map is \(MapScale.describe(scale)).").font(.serif(.footnote)).foregroundStyle(Theme.inkSoft)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .background(Theme.card)
    }
}
