import SwiftUI
import UIKit
import UIKit.UIGestureRecognizerSubclass
import CrusadersKit

/// One step of a two-finger pinch on the map: how much the fingers spread apart, and where their middle went,
/// in points in the canvas's own space.
struct MapPinchStep {
    var scale: Double
    var from: CGPoint
    var to: CGPoint
}

/// Recognizes two fingers on the map, whether they pinch, spread or slide together. One finger alone is left
/// to the map's tools (it never recognizes and never holds touches back).
final class TwoFingerMapRecognizer: UIGestureRecognizer {
    private var fingers: [UITouch] = []

    override init(target: Any?, action: Selector?) {
        super.init(target: target, action: action)
        cancelsTouchesInView = false
        delaysTouchesBegan = false
        delaysTouchesEnded = false
    }

    /// How far apart the first two fingers are, in window points.
    var spread: CGFloat {
        guard fingers.count >= 2 else { return 0 }
        let a = fingers[0].location(in: nil)
        let b = fingers[1].location(in: nil)
        return hypot(a.x - b.x, a.y - b.y)
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
        super.touchesBegan(touches, with: event)
        fingers.append(contentsOf: touches)
        if fingers.count >= 2, state == .possible { state = .began }
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent) {
        super.touchesMoved(touches, with: event)
        if state == .began || state == .changed { state = .changed }
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent) {
        super.touchesEnded(touches, with: event)
        lift(touches)
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent) {
        super.touchesCancelled(touches, with: event)
        lift(touches)
    }

    private func lift(_ touches: Set<UITouch>) {
        fingers.removeAll { touches.contains($0) }
        if state == .began || state == .changed {
            if fingers.count < 2 { state = .ended }
        } else if fingers.isEmpty {
            state = .failed
        }
    }

    override func reset() {
        super.reset()
        fingers = []
    }
}

/// The two-finger recognizer for SwiftUI, running alongside the map's one-finger tools.
@available(iOS 18.0, *)
struct MapPinchGesture: UIGestureRecognizerRepresentable {
    var onBegin: () -> Void
    var onChange: (MapPinchStep) -> Void
    var onEnd: () -> Void

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        var lastMiddle: CGPoint = .zero
        var lastSpread: CGFloat = 0

        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                               shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool { true }
    }

    func makeCoordinator(converter: CoordinateSpaceConverter) -> Coordinator { Coordinator() }

    func makeUIGestureRecognizer(context: Context) -> TwoFingerMapRecognizer {
        let recognizer = TwoFingerMapRecognizer(target: nil, action: nil)
        recognizer.delegate = context.coordinator
        return recognizer
    }

    func handleUIGestureRecognizerAction(_ recognizer: TwoFingerMapRecognizer, context: Context) {
        let middle = context.converter.localLocation
        let coordinator = context.coordinator
        switch recognizer.state {
        case .began:
            coordinator.lastMiddle = middle
            coordinator.lastSpread = recognizer.spread
            onBegin()
        case .changed:
            let spread = recognizer.spread
            let scale = coordinator.lastSpread > 1 && spread > 1 ? Double(spread / coordinator.lastSpread) : 1
            onChange(MapPinchStep(scale: scale, from: coordinator.lastMiddle, to: middle))
            coordinator.lastMiddle = middle
            coordinator.lastSpread = spread
        case .ended, .cancelled, .failed:
            onEnd()
        default:
            break
        }
    }
}

extension View {
    /// Pinch to zoom and slide with two fingers. Before iOS 18 a pinch zooms around where it started (sliding
    /// around then uses the Map tool or one finger in it).
    @ViewBuilder
    func mapPinch(onBegin: @escaping () -> Void, onChange: @escaping (MapPinchStep) -> Void,
                  onEnd: @escaping () -> Void) -> some View {
        if #available(iOS 18.0, *) {
            gesture(MapPinchGesture(onBegin: onBegin, onChange: onChange, onEnd: onEnd))
        } else {
            modifier(LegacyMapPinch(onBegin: onBegin, onChange: onChange, onEnd: onEnd))
        }
    }
}

/// iOS 17: SwiftUI's own pinch, which can't follow two fingers sliding.
private struct LegacyMapPinch: ViewModifier {
    var onBegin: () -> Void
    var onChange: (MapPinchStep) -> Void
    var onEnd: () -> Void
    @State private var lastMagnification: Double?

    func body(content: Content) -> some View {
        content.simultaneousGesture(
            MagnifyGesture()
                .onChanged { value in
                    if lastMagnification == nil {
                        lastMagnification = 1
                        onBegin()
                    }
                    let scale = value.magnification / max(0.01, lastMagnification ?? 1)
                    lastMagnification = value.magnification
                    onChange(MapPinchStep(scale: scale, from: value.startLocation, to: value.startLocation))
                }
                .onEnded { _ in
                    lastMagnification = nil
                    onEnd()
                }
        )
    }
}

/// The zoom buttons in the map's corner: out, how far in, and in. Tapping the level goes back to the whole map.
struct MapZoomControls: View {
    @Binding var viewport: MapViewport

    var body: some View {
        HStack(spacing: 0) {
            Button {
                withAnimation(.easeOut(duration: 0.2)) { viewport.zoom(by: 1 / MapViewport.buttonStep) }
            } label: {
                icon("minus.magnifyingglass")
            }
            .accessibilityLabel("Zoom out")
            .disabled(!viewport.isZoomedIn)
            .accessibilityIdentifier("mapBuilder.zoomOut")
            Button {
                withAnimation(.easeOut(duration: 0.2)) { viewport.reset() }
            } label: {
                Text(viewport.label)
                    .font(.serifBold(.footnote))
                    .monospacedDigit()
                    .frame(minWidth: 34, minHeight: 36)
                    .contentShape(Rectangle())
            }
            .disabled(!viewport.isZoomedIn)
            .accessibilityLabel(viewport.isZoomedIn ? "Zoomed \(viewport.label). Show the whole map" : "Whole map showing")
            .accessibilityIdentifier("mapBuilder.zoomLevel")
            Button {
                withAnimation(.easeOut(duration: 0.2)) { viewport.zoom(by: MapViewport.buttonStep) }
            } label: {
                icon("plus.magnifyingglass")
            }
            .accessibilityLabel("Zoom in")
            .disabled(!viewport.canZoomIn)
            .accessibilityIdentifier("mapBuilder.zoomIn")
        }
        .buttonStyle(.plain)
        .foregroundStyle(Theme.ink)
        .frame(height: 36)
        .padding(.horizontal, 4)
        .background(Theme.card.opacity(0.92), in: Capsule())
        .overlay(Capsule().stroke(Theme.rule, lineWidth: 1))
        .shadow(color: Theme.ink.opacity(0.15), radius: 2, y: 1)
    }

    private func icon(_ name: String) -> some View {
        Image(systemName: name)
            .font(.system(size: 17, weight: .semibold))
            .frame(width: 40, height: 36)
            .contentShape(Rectangle())
    }
}
