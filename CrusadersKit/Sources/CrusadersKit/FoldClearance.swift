import Foundation
import CoreGraphics

/// Keeps a fixed (non-scrolling) strip of controls, such as the chat composer, clear of iPhone Duo's fold
/// and cameras. The app reads the reserved regions that overlap the strip (`GeometryProxy.reservedRegions`)
/// and this works out how far to pull the strip in from each side so its content sits in the widest clear part.
public enum FoldClearance {
    /// Padding to add on the leading and trailing side.
    public struct Insets: Hashable, Sendable {
        public var leading: CGFloat
        public var trailing: CGFloat

        public init(leading: CGFloat = 0, trailing: CGFloat = 0) {
            self.leading = leading
            self.trailing = trailing
        }

        public static let zero = Insets()
    }

    /// Insets that keep content inside the widest span of `bounds` that none of `regions` covers.
    /// - Parameters:
    ///   - bounds: the strip, in its own coordinate space (leading edge at x = 0).
    ///   - regions: reserved-region frames in the same space; their margins are already included.
    /// - Returns: `.zero` when nothing overlaps the strip, or when every span is too narrow to be worth using.
    public static func insets(in bounds: CGRect, avoiding regions: [CGRect], minimumWidth: CGFloat = 120) -> Insets {
        let blocked = regions
            .map { $0.intersection(bounds) }
            .filter { !$0.isNull && $0.width > 0 && $0.height > 0 }
            .map { ($0.minX, $0.maxX) }
            .sorted { $0.0 < $1.0 }
        guard !blocked.isEmpty else { return .zero }

        // The clear spans between the blocked ones.
        var spans: [(start: CGFloat, end: CGFloat)] = []
        var cursor = bounds.minX
        for (start, end) in blocked {
            if start > cursor { spans.append((cursor, start)) }
            cursor = max(cursor, end)
        }
        if cursor < bounds.maxX { spans.append((cursor, bounds.maxX)) }

        guard let widest = spans.max(by: { ($0.end - $0.start) < ($1.end - $1.start) }),
              widest.end - widest.start >= minimumWidth else { return .zero }
        return Insets(leading: widest.start - bounds.minX, trailing: bounds.maxX - widest.end)
    }
}
