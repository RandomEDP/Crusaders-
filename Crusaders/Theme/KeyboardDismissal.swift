import SwiftUI
import UIKit

/// The keyboard can be put away everywhere in the app, without each screen doing anything:
/// - tapping anywhere outside the text box being typed in closes the keyboard (this class),
/// - every screen has a Done button above the keyboard, and swiping a list or form down closes it too
///   (both in `parchmentScreen()`). SwiftUI manages text boxes' accessory views itself, so Done is a SwiftUI
///   keyboard toolbar item rather than a UIKit one.
///
/// It watches for any text field or text view starting to edit, so screens and sheets added later get it too.
@MainActor
final class KeyboardDismissal: NSObject, UIGestureRecognizerDelegate {
    static let shared = KeyboardDismissal()

    /// The Done button's accessibility identifier (`parchmentScreen()`), for UI tests.
    static let doneIdentifier = "keyboard.done"

    private var observers: [NSObjectProtocol] = []
    /// Windows that already have the tap-outside recognizer.
    private var windows: [ObjectIdentifier: UITapGestureRecognizer] = [:]
    /// Whether some text box is being typed in, so taps are only watched while the keyboard could be up.
    private var isEditing = false

    /// Starts watching. Safe to call more than once.
    func start() {
        guard observers.isEmpty else { return }
        let center = NotificationCenter.default
        for name in [UITextField.textDidBeginEditingNotification, UITextView.textDidBeginEditingNotification] {
            observers.append(center.addObserver(forName: name, object: nil, queue: .main) { [weak self] note in
                let object = note.object
                MainActor.assumeIsolated { self?.began(editing: object) }
            })
        }
        for name in [UITextField.textDidEndEditingNotification, UITextView.textDidEndEditingNotification] {
            observers.append(center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.isEditing = false }
            })
        }
    }

    private func began(editing object: Any?) {
        isEditing = true
        watchTaps(in: (object as? UIView)?.window)
    }

    private func watchTaps(in window: UIWindow?) {
        guard let window, windows[ObjectIdentifier(window)] == nil else { return }
        let tap = UITapGestureRecognizer(target: self, action: #selector(tappedOutside(_:)))
        // The tap still reaches whatever was tapped (a button, a row): this only closes the keyboard as well.
        tap.cancelsTouchesInView = false
        tap.delaysTouchesEnded = false
        tap.delegate = self
        window.addGestureRecognizer(tap)
        windows[ObjectIdentifier(window)] = tap
    }

    @objc private func tappedOutside(_ recognizer: UITapGestureRecognizer) {
        guard isEditing else { return }
        recognizer.view?.endEditing(true)
    }

    static func closeKeyboard() {
        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
    }

    // MARK: UIGestureRecognizerDelegate

    /// Taps on a text box (to move the cursor, or to start typing in another one) don't close the keyboard.
    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
        guard isEditing else { return false }
        var view = touch.view
        while let current = view {
            if current is UITextField || current is UITextView { return false }
            view = current.superview
        }
        return true
    }

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                           shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool {
        true
    }
}
