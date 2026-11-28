import Foundation

/// Layout rules for big displays, such as iPhone Duo's inner display (regular width and height, like an iPad).
/// Decisions come only from size classes and the space the view actually has, never from the device
/// or orientation, because folding or unfolding resizes the app while it runs.
public enum AdaptiveLayout {
    /// Whether a screen with a natural pair (character sheet stats + actions, campaign + party chat)
    /// shows both halves side by side.
    /// - Parameters:
    ///   - regularWidth: the horizontal size class is regular.
    ///   - regularHeight: the vertical size class is regular.
    ///   - width: the width the screen has right now, in points.
    ///   - minimumWidth: below this each half would be too narrow to read.
    public static func showsSideBySide(regularWidth: Bool, regularHeight: Bool, width: Double, minimumWidth: Double) -> Bool {
        regularWidth && regularHeight && width >= minimumWidth
    }
}
