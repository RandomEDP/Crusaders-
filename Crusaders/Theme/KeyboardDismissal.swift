import SwiftUI
import UIKit

/// The keyboard can be put away everywhere in the app, without each screen doing anything:
/// - every text box gets a bar above the keyboard with a Done button (number pads have no return key),
/// - tapping anywhere outside the text box being typed in closes the keyboard,
/// - and swiping a list or form down closes it too (see `parchmentScreen()`).
///
/// It watches for any text field or text view starting to edit, so screens and sheets added later get it too.
@MainActor
final class KeyboardDismissal: NSObject, UIGestureRecognizerDelegate {
    static let shared = KeyboardDismissal()

    /// The Done button's accessibility identifier, for UI tests.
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
        if let field = object as? UITextField {
            if field.inputAccessoryView == nil {
                field.inputAccessoryView = makeDoneBar()
                field.reloadInputViews()
            }
            watchTaps(in: field.window)
        } else if let view = object as? UITextView, view.isEditable {
            if view.inputAccessoryView == nil {
                view.inputAccessoryView = makeDoneBar()
                view.reloadInputViews()
            }
            watchTaps(in: view.window)
        }
    }

    /// A slim bar with Done on the right, in the app's crimson.
    private func makeDoneBar() -> UIView {
        let bar = UIToolbar(frame: CGRect(x: 0, y: 0, width: 320, height: 44))
        let done = UIBarButtonItem(title: "Done", primaryAction: UIAction { _ in
            Self.closeKeyboard()
        })
        done.style = .done
        done.accessibilityIdentifier = Self.doneIdentifier
        done.tintColor = UIColor(Theme.crimson)
        bar.items = [UIBarButtonItem(systemItem: .flexibleSpace), done]
        bar.sizeToFit()
        return bar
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
