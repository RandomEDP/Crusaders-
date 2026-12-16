import SwiftUI
import CrusadersKit

// Parchment dialogs in place of the system's grey alerts and action sheets.
//
// Every presentation layer (the app's window and each sheet) puts `.dialogHost()` on its outermost view.
// Views inside it reach the host through `@Environment(\.dialogs)` and either present a `ThemedDialog`
// or ask how to roll with `rollDice(_:dice:)`. A dialog shows above everything in its layer, dims what's
// behind it and hides it from VoiceOver. Layout follows Apple's alert guidance: a short title, an optional
// message, the most likely button at the top of the stack and Cancel at the bottom.

/// One button in a `ThemedDialog`.
struct DialogButton: Identifiable {
    enum Role {
        /// The most likely choice: filled crimson, listed first.
        case primary
        /// Any other choice: paper with a crimson title.
        case standard
        /// Removes or resets something. Drawn like `primary`: the person chose it on purpose (Apple's alert guidance).
        case destructive
    }

    let id = UUID()
    var title: String
    var systemImage: String?
    var role: Role = .standard
    var identifier: String?
    var action: () -> Void = {}
}

/// A parchment alert or list of choices.
struct ThemedDialog: Identifiable {
    let id = UUID()
    var title: String
    var message: String?
    var systemImage: String?
    var buttons: [DialogButton]
    /// The button that closes without doing anything. Nil for a purely informational dialog,
    /// which then has a single Done button of its own.
    var cancelTitle: String? = "Cancel"
    var identifier = "dialog"
    /// Runs whenever the dialog closes, by any button.
    var onDismiss: () -> Void = {}

    /// Something to read, closed with Done.
    static func notice(_ title: String, message: String?, systemImage: String? = nil,
                       identifier: String = "dialog", onDismiss: @escaping () -> Void = {}) -> ThemedDialog {
        ThemedDialog(title: title, message: message, systemImage: systemImage,
                     buttons: [DialogButton(title: "Done", role: .primary, identifier: "dialog.done")],
                     cancelTitle: nil, identifier: identifier, onDismiss: onDismiss)
    }
}

/// How the player chose to roll.
enum RollChoice {
    case inApp
    /// Real dice: the roller plays back the numbers they typed.
    case atTable(DiceRoller)

    /// The roller to pass to the model, or nil for the model's own in-app dice.
    var roller: DiceRoller? {
        if case .atTable(let roller) = self { return roller }
        return nil
    }
}

/// Shows the dialogs of one presentation layer, one at a time, in the order they were asked for.
@MainActor
@Observable
final class DialogPresenter {
    enum Item: Identifiable {
        case dialog(ThemedDialog)
        case dice(DiceRollFlow)

        var id: UUID {
            switch self {
            case .dialog(let dialog): return dialog.id
            case .dice(let flow): return flow.id
            }
        }
    }

    private(set) var items: [Item] = []

    var current: Item? { items.first }

    /// "Always roll in the app": when it's on, rolls skip the prompt.
    let settings: RollSettings

    init(settings: RollSettings = .shared) {
        self.settings = settings
    }

    func present(_ dialog: ThemedDialog) {
        items.append(.dialog(dialog))
    }

    /// Asks whether to roll in the app or with real dice, and walks through the real dice.
    /// Returns nil when the player cancels. Actions that roll no dice, and every roll while "Always roll in the app"
    /// is on, return `.inApp` without asking.
    /// `dice` must only roll (it's run with stand-in numbers to find out what to ask for).
    func rollDice(_ title: String, dice: @escaping (DiceRoller) -> Void) async -> RollChoice? {
        if settings.alwaysRollInApp || TableRollSession.needsNoDice(dice) { return .inApp }
        return await withCheckedContinuation { continuation in
            let flow = DiceRollFlow(title: title, dice: dice, settings: settings)
            flow.onFinish = { [weak self, weak flow] choice in
                if let flow { self?.items.removeAll { $0.id == flow.id } }
                continuation.resume(returning: choice)
            }
            items.append(.dice(flow))
        }
    }

    /// Closes a dialog after one of its buttons, then runs the button's action.
    func choose(_ button: DialogButton?, in dialog: ThemedDialog) {
        items.removeAll { $0.id == dialog.id }
        dialog.onDismiss()
        button?.action()
    }

    /// The dimmed background was tapped: closes what's showing if it has a safe way out.
    func dismissCurrent() {
        switch current {
        case .dialog(let dialog) where dialog.cancelTitle != nil || dialog.buttons.count <= 1:
            choose(nil, in: dialog)
        case .dice(let flow):
            flow.finish(nil)
        default:
            break
        }
    }
}

/// The steps of one "roll in the app or with real dice" prompt.
@MainActor
@Observable
final class DiceRollFlow: Identifiable {
    enum Stage { case choosing, entering }

    let id = UUID()
    let title: String
    /// Everything the action rolls if nothing special comes up, for the summary.
    let planned: [DiceRequest]
    private(set) var stage: Stage = .choosing
    /// The throw being typed in now.
    private(set) var request: DiceRequest?
    private(set) var step = 0
    /// What's typed in each box.
    var entries: [String] = []

    /// Ticked on the prompt: rolling in the app turns on "Always roll in the app".
    var remembersInApp = false

    private let dice: (DiceRoller) -> Void
    private let session: TableRollSession
    private let settings: RollSettings?
    @ObservationIgnored var onFinish: ((RollChoice?) -> Void)?
    @ObservationIgnored private var finished = false

    init(title: String, dice: @escaping (DiceRoller) -> Void, settings: RollSettings? = nil) {
        self.title = title
        self.dice = dice
        self.settings = settings
        self.planned = TableRollSession.plannedRequests(for: dice)
        self.session = TableRollSession(dice)
        sync()
    }

    func rollInApp() {
        if remembersInApp { settings?.alwaysRollInApp = true }
        finish(.inApp)
    }

    func rollAtTable() {
        stage = .entering
        sync()
    }

    /// The typed numbers, or nil where a box is empty or not a number.
    var numbers: [Int?] { entries.map { Int($0.trimmingCharacters(in: .whitespaces)) } }

    /// The numbers when every box holds one that fits its die.
    var validNumbers: [Int]? {
        guard let request else { return nil }
        let values = numbers.compactMap { $0 }
        guard values.count == entries.count, request.faces(for: values) != nil else { return nil }
        return values
    }

    /// Why a box's number doesn't fit, e.g. "A d8 shows 1 to 8.", or nil.
    var problem: String? {
        guard let request else { return nil }
        for (index, number) in numbers.enumerated() {
            guard let number else { continue }
            let range = request.range(ofEntry: index)
            if !range.contains(number) {
                return request.asksEachDie
                    ? "A d\(request.sides(ofDie: index)) shows \(range.lowerBound) to \(range.upperBound)."
                    : "\(request.diceText) adds up to \(range.lowerBound) to \(range.upperBound)."
            }
        }
        return nil
    }

    /// Whether the typed numbers finish the roll (so the button says Done rather than Next).
    var isLastThrow: Bool {
        guard let values = validNumbers else { return false }
        let trial = TableRollSession(dice)
        for answer in session.answers { trial.answer(answer) }
        trial.answer(values)
        return trial.isComplete
    }

    func next() {
        guard let values = validNumbers, session.answer(values) else { return }
        if session.isComplete {
            finish(.atTable(session.makeRoller()))
        } else {
            sync()
        }
    }

    /// Back one throw, or back to the choice before the first.
    func back() {
        if session.step == 0 {
            stage = .choosing
        } else {
            session.undo()
            sync()
        }
    }

    func finish(_ choice: RollChoice?) {
        guard !finished else { return }
        finished = true
        onFinish?(choice)
    }

    private func sync() {
        request = session.next
        step = session.step
        entries = Array(repeating: "", count: session.next?.entryCount ?? 0)
    }
}

// MARK: - Environment and host

private struct DialogPresenterKey: EnvironmentKey {
    static let defaultValue: DialogPresenter? = nil
}

extension EnvironmentValues {
    /// The dialog host of the current presentation layer (see `View.dialogHost()`).
    var dialogs: DialogPresenter? {
        get { self[DialogPresenterKey.self] }
        set { self[DialogPresenterKey.self] = newValue }
    }
}

extension View {
    /// Lets views in this window or sheet show parchment dialogs above it. Put it on the outermost view
    /// of the app and of every sheet.
    func dialogHost() -> some View {
        modifier(DialogHost())
    }

    /// Shows a parchment dialog while `isPresented` is true, like `.alert(isPresented:)`.
    func themedDialog(isPresented: Binding<Bool>, _ makeDialog: @escaping () -> ThemedDialog) -> some View {
        modifier(DialogBridge(isPresented: isPresented, makeDialog: makeDialog))
    }
}

private struct DialogHost: ViewModifier {
    @State private var presenter = DialogPresenter()

    func body(content: Content) -> some View {
        content
            .environment(\.dialogs, presenter)
            .accessibilityHidden(presenter.current != nil)
            .overlay { DialogLayer(presenter: presenter) }
    }
}

private struct DialogBridge: ViewModifier {
    @Environment(\.dialogs) private var dialogs
    @Binding var isPresented: Bool
    let makeDialog: () -> ThemedDialog

    func body(content: Content) -> some View {
        content.onChange(of: isPresented, initial: true) { _, shown in
            guard shown else { return }
            guard let dialogs else {
                assertionFailure("No .dialogHost() above this view")
                isPresented = false
                return
            }
            var dialog = makeDialog()
            let dismissed = dialog.onDismiss
            let binding = $isPresented
            dialog.onDismiss = {
                dismissed()
                binding.wrappedValue = false
            }
            dialogs.present(dialog)
        }
    }
}

private struct DialogLayer: View {
    let presenter: DialogPresenter
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack {
            if let item = presenter.current {
                Color(ThemePalette.ink).opacity(0.45)
                    .ignoresSafeArea()
                    .onTapGesture { presenter.dismissCurrent() }
                    .accessibilityHidden(true)
                    .transition(.opacity)
                Group {
                    switch item {
                    case .dialog(let dialog):
                        DialogCard(dialog: dialog, presenter: presenter)
                    case .dice(let flow):
                        DiceRollCard(flow: flow)
                    }
                }
                .id(item.id)
                .transition(reduceMotion ? .opacity : .opacity.combined(with: .scale(scale: 0.94)))
            }
        }
        .animation(reduceMotion ? .easeOut(duration: 0.15) : .spring(duration: 0.28), value: presenter.current?.id)
    }
}

// MARK: - Cards

/// A sheet of parchment with a double ruled border, centred and no wider than reads well.
/// It hugs its content and scrolls only when the content is taller than the space (big text, keyboard up).
struct ParchmentCard<Content: View>: View {
    var identifier: String
    @ViewBuilder var content: Content
    @State private var contentHeight: CGFloat?

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 20, style: .continuous)
        ScrollView {
            inner
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { contentHeight = $0 }
        }
        .scrollBounceBehavior(.basedOnSize)
        .frame(maxHeight: contentHeight ?? 1)
        .opacity(contentHeight == nil ? 0 : 1)
        .frame(maxWidth: 440)
        .background {
            ZStack {
                Theme.parchment
                Image("Parchment").resizable().scaledToFill()
                Color(ThemePalette.card).opacity(0.55)
            }
            .clipShape(shape)
            .accessibilityHidden(true)
        }
        .clipShape(shape)
        .overlay(shape.strokeBorder(Theme.rule, lineWidth: 1.5))
        .overlay(shape.inset(by: 5).strokeBorder(Theme.rule.opacity(0.45), lineWidth: 0.75))
        .shadow(color: .black.opacity(0.3), radius: 24, y: 10)
        .padding(.horizontal, 20)
        .padding(.vertical, 24)
        .accessibilityElement(children: .contain)
        .accessibilityAddTraits(.isModal)
        .accessibilityIdentifier(identifier)
    }

    private var inner: some View {
        VStack(spacing: 14) { content }
            .padding(.horizontal, 22)
            .padding(.vertical, 24)
            .frame(maxWidth: .infinity)
    }
}

/// The title block shared by every dialog: an optional crimson seal, the gothic title and a ruled ornament.
struct DialogHeading: View {
    let title: String
    var systemImage: String?

    var body: some View {
        VStack(spacing: 10) {
            if let systemImage {
                Image(systemName: systemImage)
                    .font(.title2)
                    .foregroundStyle(Color(ThemePalette.card))
                    .frame(width: 52, height: 52)
                    .background(Theme.crimson, in: Circle())
                    .overlay(Circle().inset(by: 3).strokeBorder(Color(ThemePalette.card).opacity(0.5), lineWidth: 1))
                    .accessibilityHidden(true)
            }
            Text(title)
                .font(.gothic(.title2))
                .multilineTextAlignment(.center)
                .foregroundStyle(Theme.ink)
                .accessibilityAddTraits(.isHeader)
            HStack(spacing: 8) {
                Rectangle().frame(height: 1)
                Image(systemName: "diamond.fill").font(.system(size: 6))
                Rectangle().frame(height: 1)
            }
            .foregroundStyle(Theme.rule)
            .frame(maxWidth: 160)
            .accessibilityHidden(true)
        }
    }
}

private struct DialogCard: View {
    let dialog: ThemedDialog
    let presenter: DialogPresenter

    var body: some View {
        ParchmentCard(identifier: dialog.identifier) {
            DialogHeading(title: dialog.title, systemImage: dialog.systemImage)
            if let message = dialog.message, !message.isEmpty {
                Text(message)
                    .font(.serif(.body))
                    .foregroundStyle(Theme.ink)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("dialog.message")
            }
            VStack(spacing: 10) {
                ForEach(dialog.buttons) { button in
                    Button {
                        presenter.choose(button, in: dialog)
                    } label: {
                        Label {
                            Text(button.title)
                        } icon: {
                            if let icon = button.systemImage {
                                Image(systemName: icon)
                            }
                        }
                    }
                    .buttonStyle(ParchmentButtonStyle(kind: button.role == .standard ? .secondary : .primary))
                    .accessibilityIdentifier(button.identifier ?? button.title)
                }
                if let cancel = dialog.cancelTitle {
                    Button(cancel) { presenter.choose(nil, in: dialog) }
                        .buttonStyle(ParchmentButtonStyle(kind: .quiet))
                        .accessibilityIdentifier("dialog.cancel")
                }
            }
            .padding(.top, 4)
        }
    }
}

/// Buttons on parchment: filled crimson for the main choice, paper for others, plain crimson text for Cancel.
/// At least 48 points tall, so they're easy to hit.
struct ParchmentButtonStyle: ButtonStyle {
    enum Kind { case primary, secondary, quiet }
    var kind: Kind

    func makeBody(configuration: Configuration) -> some View {
        StyledLabel(configuration: configuration, kind: kind)
    }

    private struct StyledLabel: View {
        let configuration: Configuration
        let kind: Kind
        @Environment(\.isEnabled) private var isEnabled

        var body: some View {
            let shape = RoundedRectangle(cornerRadius: 12, style: .continuous)
            configuration.label
                .font(.serifBold(.body))
                .multilineTextAlignment(.center)
                .foregroundStyle(kind == .primary ? Color(ThemePalette.card) : Theme.crimson)
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
                .frame(maxWidth: .infinity, minHeight: 48)
                .background {
                    switch kind {
                    case .primary: shape.fill(Theme.crimson)
                    case .secondary: shape.fill(Color(ThemePalette.card))
                    case .quiet: Color.clear
                    }
                }
                .overlay {
                    if kind == .secondary { shape.strokeBorder(Theme.rule, lineWidth: 1) }
                }
                .contentShape(shape)
                .opacity(isEnabled ? (configuration.isPressed ? 0.75 : 1) : 0.45)
                .scaleEffect(configuration.isPressed ? 0.98 : 1)
                .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
        }
    }
}

// MARK: - Dice prompt

/// "Roll in the app, or with real dice?" and, for real dice, what to roll and boxes for the numbers.
private struct DiceRollCard: View {
    @Bindable var flow: DiceRollFlow
    @FocusState private var focused: Int?

    var body: some View {
        ParchmentCard(identifier: "dice.prompt") {
            switch flow.stage {
            case .choosing: choosing
            case .entering: entering
            }
        }
    }

    private var choosing: some View {
        Group {
            DialogHeading(title: flow.title, systemImage: "dice")
            Text("How do you want to roll?")
                .font(.serif(.body))
            VStack(spacing: 0) {
                ForEach(Array(flow.planned.enumerated()), id: \.offset) { index, request in
                    if index > 0 { Divider().overlay(Theme.rule.opacity(0.4)) }
                    HStack {
                        Text(request.purpose).font(.serifBold(.subheadline))
                        Spacer(minLength: 12)
                        Text(request.shorthand)
                            .font(.serif(.subheadline))
                            .monospacedDigit()
                            .multilineTextAlignment(.trailing)
                    }
                    .padding(.vertical, 8)
                    .accessibilityElement(children: .combine)
                }
            }
            .padding(.horizontal, 12)
            .paperCard(RoundedRectangle(cornerRadius: 12, style: .continuous))
            .accessibilityIdentifier("dice.summary")

            VStack(spacing: 10) {
                Button {
                    flow.rollInApp()
                } label: {
                    Label("Roll in the app", systemImage: "iphone")
                }
                .buttonStyle(ParchmentButtonStyle(kind: .primary))
                .accessibilityIdentifier("dice.inApp")

                Toggle(isOn: $flow.remembersInApp) {
                    Text("Always roll in the app").font(.serif(.subheadline))
                }
                .tint(Theme.crimson)
                .accessibilityHint("Stops asking before each roll. Turn it off again in Settings on the home screen.")
                .accessibilityIdentifier("dice.alwaysInApp")

                Button {
                    flow.rollAtTable()
                } label: {
                    Label("Roll real dice", systemImage: "dice")
                }
                .buttonStyle(ParchmentButtonStyle(kind: .secondary))
                .accessibilityHint("Shows what to roll, then you type in what the dice show")
                .accessibilityIdentifier("dice.atTable")

                Button("Cancel") { flow.finish(nil) }
                    .buttonStyle(ParchmentButtonStyle(kind: .quiet))
                    .accessibilityIdentifier("dice.cancel")
            }
            .padding(.top, 4)
        }
    }

    @ViewBuilder
    private var entering: some View {
        if let request = flow.request {
            DialogHeading(title: request.purpose)
            Text(request.instruction)
                .font(.serifBold(.title3))
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("dice.instruction")
            Text(request.entryHint)
                .font(.serif(.footnote))
                .foregroundStyle(Theme.inkSoft)
                .multilineTextAlignment(.center)

            HStack(spacing: 10) {
                ForEach(flow.entries.indices, id: \.self) { index in
                    entryBox(index, request: request)
                }
            }
            .frame(maxWidth: .infinity)

            Group {
                if let problem = flow.problem {
                    Text(problem).foregroundStyle(Theme.crimson)
                } else if let values = flow.validNumbers, let result = request.result(for: values) {
                    Text(resultText(result, values: values, request: request))
                } else {
                    Text(" ")
                }
            }
            .font(.serifBold(.body))
            .monospacedDigit()
            .accessibilityIdentifier("dice.result")

            VStack(spacing: 10) {
                Button {
                    flow.next()
                } label: {
                    Label(flow.isLastThrow ? "Done" : "Next", systemImage: flow.isLastThrow ? "checkmark" : "arrow.right")
                }
                .buttonStyle(ParchmentButtonStyle(kind: .primary))
                .disabled(flow.validNumbers == nil)
                .accessibilityIdentifier("dice.next")

                Button {
                    flow.back()
                } label: {
                    Label("Back", systemImage: "chevron.backward")
                }
                .buttonStyle(ParchmentButtonStyle(kind: .secondary))
                .accessibilityIdentifier("dice.back")

                Button("Cancel") { flow.finish(nil) }
                    .buttonStyle(ParchmentButtonStyle(kind: .quiet))
                    .accessibilityIdentifier("dice.cancel")
            }
            .padding(.top, 4)
            .onAppear { focused = 0 }
            .onChange(of: flow.step) { focused = 0 }
        }
    }

    private func entryBox(_ index: Int, request: DiceRequest) -> some View {
        let label = request.asksEachDie ? "d\(request.sides(ofDie: index))" : request.diceText
        let maxDigits = String(request.range(ofEntry: index).upperBound).count
        return VStack(spacing: 4) {
            TextField("", text: entryBinding(index, maxDigits: maxDigits))
                .keyboardType(.numberPad)
                .font(.serifBold(.title))
                .monospacedDigit()
                .multilineTextAlignment(.center)
                .focused($focused, equals: index)
                .frame(minWidth: 56, maxWidth: request.asksEachDie ? 72 : 120, minHeight: 56)
                .paperCard(RoundedRectangle(cornerRadius: 12, style: .continuous))
                .overlay {
                    if focused == index {
                        RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Theme.crimson, lineWidth: 2)
                    }
                }
                .accessibilityLabel(request.asksEachDie && flow.entries.count > 1
                                    ? "Die \(index + 1) of \(flow.entries.count), \(label)" : "\(label) result")
                .accessibilityIdentifier("dice.entry.\(index)")
            Text(label)
                .font(.serif(.caption))
                .foregroundStyle(Theme.inkSoft)
                .accessibilityHidden(true)
        }
    }

    /// The text in one box: digits only, no longer than the biggest number it can be, and on to the next box
    /// once a die is filled in. Safe when the boxes change for the next throw.
    private func entryBinding(_ index: Int, maxDigits: Int) -> Binding<String> {
        Binding(
            get: { index < flow.entries.count ? flow.entries[index] : "" },
            set: { text in
                guard index < flow.entries.count else { return }
                let digits = String(text.filter(\.isNumber).prefix(maxDigits))
                flow.entries[index] = digits
                if digits.count == maxDigits, index + 1 < flow.entries.count { focused = index + 1 }
            }
        )
    }

    private func resultText(_ result: Int, values: [Int], request: DiceRequest) -> String {
        switch request.keep {
        case .highest: return "Keeps \(values.max() ?? 0), total \(result)"
        case .lowest: return "Keeps \(values.min() ?? 0), total \(result)"
        case .dropLowest: return "Drops \(values.min() ?? 0), total \(result)"
        case .all, .each: return request.bonus == 0 && values.count == 1 ? "Rolled \(result)" : "Total \(result)"
        }
    }
}

extension Optional where Wrapped == DialogPresenter {
    /// Asks how to roll, or rolls in the app when there's no dialog host above the view.
    @MainActor
    func rollDice(_ title: String, dice: @escaping (DiceRoller) -> Void) async -> RollChoice? {
        guard let presenter = self else { return .inApp }
        return await presenter.rollDice(title, dice: dice)
    }

    @MainActor
    func present(_ dialog: ThemedDialog) {
        self?.present(dialog)
    }
}

extension Optional where Wrapped == DialogPresenter {
    /// Asks how to roll, then calls `apply` with the dice to use: `inApp`, or the real dice typed in.
    /// When the action rolls nothing, `apply` runs straight away without asking.
    @MainActor
    func roll(_ title: String, dice: @escaping (DiceRoller) -> Void, inApp: DiceRoller,
              apply: @escaping (DiceRoller) -> Void, cancelled: @escaping () -> Void = {}) {
        if TableRollSession.needsNoDice(dice) {
            apply(inApp)
            return
        }
        let presenter = self
        Task { @MainActor in
            guard let choice = await presenter.rollDice(title, dice: dice) else {
                cancelled()
                return
            }
            apply(choice.roller ?? inApp)
        }
    }
}
