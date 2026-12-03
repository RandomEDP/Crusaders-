import SwiftUI
import CoreData
import CrusadersKit

@main
struct CrusadersApp: App {
    @State private var model = AppModel.live()
    @Environment(\.scenePhase) private var scenePhase

    init() {
        Theme.applyAppearance()
        // Done above every keyboard, and tapping outside a text box closes it.
        KeyboardDismissal.shared.start()
    }

    var body: some Scene {
        WindowGroup {
            HomeView()
                // iCloud brings in characters edited on other devices.
                .onReceive(NotificationCenter.default.publisher(for: .NSPersistentStoreRemoteChange).receive(on: RunLoop.main)) { _ in
                    model.reloadCharacters()
                }
                // A PDF shared to the app (Share → Crusaders, from D&D Beyond or Files).
                .onOpenURL { url in
                    if url.isFileURL { model.openSheetPDF(at: url) }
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
                // Parchment dialogs and the dice prompt show above everything in the window.
                .dialogHost()
                .environment(model)
                .crusadersTheme()
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active {
                model.reloadCharacters()
            }
        }
    }
}
