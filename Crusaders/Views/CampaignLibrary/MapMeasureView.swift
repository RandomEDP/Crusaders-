import SwiftUI
import UIKit
import CrusadersKit

/// Tap two points on a map to see how far apart they are, and how long the journey takes at the party's speed
/// (12 hours of travel a day).
struct MapMeasureView: View {
    @Environment(\.dismiss) private var dismiss
    let map: WorldMap
    var shelf = MapAssetShelf()

    @State private var start: MapPoint?
    @State private var end: MapPoint?
    /// The party's speed, remembered between maps.
    @AppStorage("map.travelSpeed") private var speedText = "3"

    private var aspect: Double {
        map.aspect(pictureAspect: map.picture.flatMap(UIImage.init(data:)).map { Double($0.size.width / max(1, $0.size.height)) })
    }

    private var miles: Double? {
        guard let start, let end, let scale = map.scaleMiles else { return nil }
        return MapDistance.miles(from: start, to: end, mapMiles: scale, aspect: aspect)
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
                .stroke(Theme.crimson, style: StrokeStyle(lineWidth: 3, lineCap: .round, dash: [8, 5]))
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
            if let miles {
                Text(MapDistance.format(miles))
                    .font(.serifBold(.title2))
                    .accessibilityIdentifier("measure.distance")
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
                if let speed = TravelTime.speed(from: speedText), let time = TravelTime(miles: miles, mph: speed) {
                    Text(time.description)
                        .font(.serifBold(.headline))
                        .accessibilityIdentifier("measure.time")
                    Text("At \(speedText.trimmingCharacters(in: .whitespaces)) mph with \(TravelTime.travelHoursPerDay) hours of travel a day, as the crow flies.")
                        .font(.serif(.footnote)).foregroundStyle(Theme.inkSoft)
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
