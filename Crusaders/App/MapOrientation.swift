import SwiftUI
import UIKit
import CrusadersKit

/// Lets the map screens turn sideways while the rest of the app stays upright.
///
/// Info.plist lists landscape as well as portrait, and the app delegate answers "portrait only" unless a map
/// screen is showing. When the last one closes, the system turns the window back upright.
@MainActor
enum MapOrientation {
    private(set) static var requests = LandscapeRequests()

    static var supported: UIInterfaceOrientationMask {
        requests.allowsLandscape ? .allButUpsideDown : .portrait
    }

    static func begin(_ token: UUID) {
        requests.begin(token)
        refresh()
    }

    static func end(_ token: UUID) {
        if requests.end(token) { refresh() }
    }

    /// Tells every screen the allowed directions changed. When sideways is no longer allowed, the system turns
    /// the window back upright by itself. (Layout never reads the orientation: see scripts/check-adaptive-layout.sh.)
    private static func refresh() {
        for case let scene as UIWindowScene in UIApplication.shared.connectedScenes {
            for window in scene.windows {
                var controller = window.rootViewController
                while let current = controller {
                    current.setNeedsUpdateOfSupportedInterfaceOrientations()
                    controller = current.presentedViewController
                }
            }
        }
    }
}

final class CrusadersAppDelegate: NSObject, UIApplicationDelegate {
    func application(_ application: UIApplication,
                     supportedInterfaceOrientationsFor window: UIWindow?) -> UIInterfaceOrientationMask {
        MapOrientation.supported
    }
}

extension View {
    /// This screen may turn sideways while it shows (the rest of the app stays upright).
    func allowsLandscape() -> some View {
        modifier(AllowsLandscape())
    }
}

private struct AllowsLandscape: ViewModifier {
    @State private var token = UUID()

    func body(content: Content) -> some View {
        content
            .onAppear { MapOrientation.begin(token) }
            .onDisappear { MapOrientation.end(token) }
    }
}
