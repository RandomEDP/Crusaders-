import SwiftUI
import CrusadersKit

// Layout for big and foldable displays (iPhone Duo, iOS 27.1). Everything here reacts live to size
// changes, because folding or unfolding resizes the app while it runs. Nothing reads the device,
// the screen or the orientation.

/// One view on a normal iPhone (and iPhone Duo's outer display); two side by side on a big display
/// (regular width and height, wide enough). On iOS 27.1 the pair is an `ArrangementView` with the split
/// style, so on a half-folded iPhone Duo the halves sit on either side of the fold and swap sides as needed.
///
/// Keep any state the screen must not lose above this view (or in the model): the branch below
/// switches when the phone is folded or unfolded.
struct AdaptiveColumns<Single: View, Primary: View, Secondary: View>: View {
    var minimumWidth: CGFloat = 640
    @ViewBuilder var single: () -> Single
    @ViewBuilder var primary: () -> Primary
    @ViewBuilder var secondary: () -> Secondary

    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(\.verticalSizeClass) private var verticalSizeClass

    var body: some View {
        GeometryReader { proxy in
            if AdaptiveLayout.showsSideBySide(regularWidth: horizontalSizeClass == .regular,
                                              regularHeight: verticalSizeClass == .regular,
                                              width: proxy.size.width, minimumWidth: minimumWidth) {
                columns
            } else {
                single()
            }
        }
    }

    @ViewBuilder
    private var columns: some View {
        if #available(iOS 27.1, *) {
            ArrangementView {
                primary()
            } secondary: {
                secondary()
            }
            .arrangementViewStyle(.split)
        } else {
            HStack(spacing: 0) {
                primary()
                Rectangle().fill(Theme.rule.opacity(0.5)).frame(width: 1)
                secondary()
            }
        }
    }
}

extension View {
    /// For a fixed strip we draw ourselves (not a List or ScrollView), such as the chat composer:
    /// moves its content into the widest part that isn't under iPhone Duo's fold (when it's partly
    /// folded) or a camera. Does nothing on other iPhones or before iOS 27.1.
    @ViewBuilder
    func clearOfReservedRegions() -> some View {
        if #available(iOS 27.1, *) {
            modifier(ReservedRegionClearance())
        } else {
            self
        }
    }

    /// Centres a sheet on big displays instead of stretching it across. Put it on the sheet's content.
    @ViewBuilder
    func centredSheet() -> some View {
        if #available(iOS 27.0, *) {
            presentationPlacement(.center)
        } else {
            self
        }
    }
}

@available(iOS 27.1, *)
private struct ReservedRegionClearance: ViewModifier {
    @State private var insets = FoldClearance.Insets.zero

    func body(content: Content) -> some View {
        content
            .padding(.leading, insets.leading)
            .padding(.trailing, insets.trailing)
            // Measured on the full strip (padding included), so the insets don't feed back into themselves.
            .background {
                GeometryReader { proxy in
                    // Only active regions: a flat-open fold isn't a division, the camera always is.
                    let frames = (proxy.reservedRegions(kind: .division) + proxy.reservedRegions(kind: .occlusion)).map(\.frame)
                    let wanted = FoldClearance.insets(in: CGRect(origin: .zero, size: proxy.size), avoiding: frames)
                    Color.clear
                        .onChange(of: wanted, initial: true) { _, new in insets = new }
                }
            }
    }
}

extension ToolbarItemPlacement {
    /// Done, Save, Create: pinned to the trailing edge on iOS 27 so it stays visible (and goes into a
    /// vertical bar on iPhone Duo); the usual confirmation spot before that.
    static var pinnedConfirmation: ToolbarItemPlacement {
        if #available(iOS 27.0, *) {
            return .topBarPinnedTrailing
        }
        return .confirmationAction
    }
}
