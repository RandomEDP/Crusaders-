import SwiftUI
import CoreData
import CrusadersKit

@main
struct CrusadersApp: App {
    /// Answers which way the screen may turn: upright, or sideways on the map screens (MapOrientation).
    @UIApplicationDelegateAdaptor(CrusadersAppDelegate.self) private var appDelegate
    @State private var model = AppModel.live()
    @Environment(\.scenePhase) private var scenePhase

    /// Set by the UI tests (`XCUIApplication.forTesting()`). Animations are switched off so the tests never
    /// wait on one: on the CI simulators a sheet or push sometimes never reports its animation as done, and
    /// every such wait costs the test a full minute.
    static let isUITesting = ProcessInfo.processInfo.environment["CRUSADERS_UI_TESTS"] == "1"

    init() {
        Theme.applyAppearance()
        // Done above every keyboard, and tapping outside a text box closes it.
        KeyboardDismissal.shared.start()
        if Self.isUITesting {
            UIView.setAnimationsEnabled(false)
        }
    }

    var body: some Scene {
        WindowGroup {
            HomeView()
                // iCloud brings in characters edited on other devices.
                .onReceive(NotificationCenter.default.publisher(for: .NSPersistentStoreRemoteChange).receive(on: RunLoop.main)) { _ in
                    model.reloadCharacters()
                }
                // A PDF shared to the app (Share → Crusaders, from D&D Beyond or Files), or a map saved to the phone.
                .onOpenURL { url in
                    guard url.isFileURL else { return }
                    if AppModel.isMapFile(url) { model.openMapFile(at: url) } else { model.openSheetPDF(at: url) }
                }
                .background {
                    Color.clear.sheet(item: $model.pendingMapFile) { pending in
                        MapFileDestinationView(pending: pending)
                            .dialogHost()
                            .environment(model)
                            .crusadersTheme()
                    }
                }
                .sheet(item: $model.pendingImport) { pending in
                    ImportReviewView(result: pending.result)
                        .dialogHost()
                        .environment(model)
                        .crusadersTheme()
                }
                .themedDialog(isPresented: Binding(
                    get: { model.importProblem != nil },
                    set: { if !$0 { model.importProblem = nil } }
                )) {
                    .notice("Couldn't import", message: model.importProblem, systemImage: "doc.badge.exclamationmark")
                }
                // Changes are saved to iCloud in the background; say so if one couldn't be (it was undone).
                .themedDialog(isPresented: Binding(
                    get: { model.campaigns.saveProblem != nil },
                    set: { if !$0 { model.campaigns.saveProblem = nil } }
                )) {
                    .notice("Not saved", message: model.campaigns.saveProblem, systemImage: "exclamationmark.icloud",
                            identifier: "campaigns.saveProblem")
                }
                .themedDialog(isPresented: Binding(
                    get: { model.chatProblem != nil },
                    set: { if !$0 { model.chatProblem = nil } }
                )) {
                    .notice("Not posted", message: model.chatProblem, systemImage: "bubble.left.and.exclamationmark.bubble.right",
                            identifier: "chat.postProblem")
                }
                // Parchment dialogs and the dice prompt show above everything in the window.
                .dialogHost()
                .environment(model)
                .crusadersTheme()
                .transaction { transaction in
                    if Self.isUITesting { transaction.disablesAnimations = true }
                }
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active {
                model.reloadCharacters()
            }
        }
    }
}
