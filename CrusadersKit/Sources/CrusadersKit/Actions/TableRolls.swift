import Foundation

/// One throw of the dice the app asks for: what it's for, which dice, which of them count, and the flat
/// bonus added afterwards. The same request drives an in-app roll and the "roll at the table" prompt.
public struct DiceRequest: Hashable, Sendable {
    /// Which dice count towards the result.
    public enum Keep: Hashable, Sendable {
        /// Every die is added up (damage, healing). Asked for as one total at the table.
        case all
        /// Every die is kept apart and asked for one by one (an ability score's 4d6 before choosing, a single die).
        case each
        /// Advantage: two d20s, the higher counts.
        case highest
        /// Disadvantage: two d20s, the lower counts.
        case lowest
        /// 4d6 for an ability score: the lowest die doesn't count.
        case dropLowest
    }

    /// e.g. "To hit", "Damage", "Healing", "Level 3 hit points"
    public var purpose: String
    public var terms: [DamageDice.Term]
    /// Added after the dice, e.g. +5 to hit. Shown to the player but never typed in.
    public var bonus: Int
    public var keep: Keep

    public init(purpose: String, terms: [DamageDice.Term], bonus: Int = 0, keep: Keep = .all) {
        self.purpose = purpose
        self.terms = terms.filter { $0.count > 0 && $0.sides > 0 }
        self.bonus = bonus
        self.keep = keep
    }

    public init(purpose: String, count: Int, sides: Int, bonus: Int = 0) {
        self.init(purpose: purpose, terms: [.init(count: count, sides: sides)], bonus: bonus, keep: .each)
    }

    /// A d20 test: one die, or two for advantage or disadvantage.
    public static func d20(purpose: String, bonus: Int, mode: RollMode) -> DiceRequest {
        switch mode {
        case .normal: return DiceRequest(purpose: purpose, terms: [.init(count: 1, sides: 20)], bonus: bonus, keep: .each)
        case .advantage: return DiceRequest(purpose: purpose, terms: [.init(count: 2, sides: 20)], bonus: bonus, keep: .highest)
        case .disadvantage: return DiceRequest(purpose: purpose, terms: [.init(count: 2, sides: 20)], bonus: bonus, keep: .lowest)
        }
    }

    public var dieCount: Int { terms.reduce(0) { $0 + $1.count } }

    /// Whether each die is typed in on its own (because which one counts matters, or there's only one).
    /// Otherwise the player adds the dice up and types the total.
    public var asksEachDie: Bool { keep != .all || dieCount == 1 }

    /// The numbers one typed entry can be: a die's faces, or the lowest to highest total of the dice.
    /// Each-die entries for mixed dice use the matching term's sides (see `sides(ofDie:)`).
    public var totalRange: ClosedRange<Int> {
        dieCount...max(dieCount, terms.reduce(0) { $0 + $1.count * $1.sides })
    }

    /// The sides of the n-th die, in term order.
    public func sides(ofDie index: Int) -> Int {
        var remaining = index
        for term in terms {
            if remaining < term.count { return term.sides }
            remaining -= term.count
        }
        return terms.last?.sides ?? 1
    }

    /// How many numbers the player types in.
    public var entryCount: Int { asksEachDie ? dieCount : 1 }

    /// The numbers the n-th entry can be.
    public func range(ofEntry index: Int) -> ClosedRange<Int> {
        asksEachDie ? 1...max(1, sides(ofDie: index)) : totalRange
    }

    /// e.g. "1d20", "2d20", "8d6", "1d8 + 1d6"
    public var diceText: String {
        terms.map { "\($0.count)d\($0.sides)" }.joined(separator: " + ")
    }

    /// e.g. "+ 5", "− 1", nil when there's no bonus.
    public var bonusText: String? {
        switch bonus {
        case 0: return nil
        case let value where value > 0: return "+ \(value)"
        default: return "− \(-bonus)"
        }
    }

    /// The whole roll in table shorthand, e.g. "1d20 + 5", "2d20 (keep the higher) + 5", "4d6 (drop the lowest)".
    public var shorthand: String {
        var text = diceText
        switch keep {
        case .highest: text += " (keep the higher)"
        case .lowest: text += " (keep the lower)"
        case .dropLowest: text += " (drop the lowest)"
        case .all, .each: break
        }
        if let bonusText { text += " \(bonusText)" }
        return text
    }

    /// What to do with real dice, e.g. "Roll 2d20 and keep the higher, then add 5."
    public var instruction: String {
        var text = "Roll \(diceText)"
        switch keep {
        case .highest: text += " and keep the higher"
        case .lowest: text += " and keep the lower"
        case .dropLowest: text += " and drop the lowest"
        case .all where dieCount > 1: text += " and add them up"
        case .all, .each: break
        }
        switch bonus {
        case 0: break
        case let value where value > 0: text += ", then add \(value)"
        default: text += ", then take away \(-bonus)"
        }
        return text + "."
    }

    /// What the player is asked to type, e.g. "Type each die." or "Type what the dice add up to. The app adds the 3."
    public var entryHint: String {
        let ask: String
        if asksEachDie {
            ask = entryCount == 1 ? "Type what the die shows." : "Type what each die shows."
        } else {
            ask = "Type what the dice add up to."
        }
        switch bonus {
        case 0: return ask
        case let value where value > 0: return ask + " The app adds the \(value)."
        default: return ask + " The app takes away the \(-bonus)."
        }
    }

    /// The faces the roller hands back for these typed numbers, or nil when one is out of range or missing.
    public func faces(for entries: [Int]) -> [Int]? {
        guard entries.count == entryCount else { return nil }
        for (index, value) in entries.enumerated() where !range(ofEntry: index).contains(value) { return nil }
        return entries
    }

    /// What the typed dice come to, with the bonus, e.g. 17 for a kept 12 + 5. Nil until every entry is valid.
    public func result(for entries: [Int]) -> Int? {
        guard let faces = faces(for: entries) else { return nil }
        switch keep {
        case .highest: return (faces.max() ?? 0) + bonus
        case .lowest: return (faces.min() ?? 0) + bonus
        case .dropLowest: return faces.reduce(0, +) - (faces.min() ?? 0) + bonus
        case .all, .each: return faces.reduce(0, +) + bonus
        }
    }

    /// Stand-in faces used while working out which dice an action needs: middling, never a 1 or a 20,
    /// so no critical hit or miss changes the dice asked for later.
    func placeholderFaces() -> [Int] {
        if asksEachDie {
            return (0..<dieCount).map { Self.placeholder(sides: sides(ofDie: $0)) }
        }
        let total = terms.reduce(0) { sum, term in sum + term.count * Self.placeholder(sides: term.sides) }
        return [total]
    }

    private static func placeholder(sides: Int) -> Int {
        sides <= 2 ? 1 : min(sides - 1, max(2, (sides + 1) / 2))
    }
}

/// Turns any roll the app makes into a walk through real dice: it finds the first throw the action needs,
/// takes the player's numbers for it, and repeats until nothing is left to throw. Because later throws are
/// found after earlier ones are answered, a natural 20 asks for the doubled damage dice and a natural 1 asks
/// for none, exactly as an in-app roll would.
///
/// `dice` must only roll: it is run several times with stand-in numbers, so it must not change anything.
public final class TableRollSession {
    private let dice: (DiceRoller) -> Void
    /// The faces typed for each throw so far, in order.
    public private(set) var answers: [[Int]] = []
    /// The next throw to ask for, or nil when everything has been rolled.
    public private(set) var next: DiceRequest?

    public init(_ dice: @escaping (DiceRoller) -> Void) {
        self.dice = dice
        refresh()
    }

    /// Every throw the action needs if nothing special is rolled, for a summary before choosing.
    public static func plannedRequests(for dice: (DiceRoller) -> Void) -> [DiceRequest] {
        var requests: [DiceRequest] = []
        dice(DiceRoller(isAtTable: true) { request in
            requests.append(request)
            return request.placeholderFaces()
        })
        return requests
    }

    /// True when the action needs no dice at all, so there's nothing to ask.
    public static func needsNoDice(_ dice: (DiceRoller) -> Void) -> Bool {
        plannedRequests(for: dice).isEmpty
    }

    public var isComplete: Bool { next == nil }

    /// How many throws have been answered.
    public var step: Int { answers.count }

    /// Takes the typed numbers for `next`. Returns false, changing nothing, when they don't fit its dice.
    @discardableResult
    public func answer(_ entries: [Int]) -> Bool {
        guard let request = next, let faces = request.faces(for: entries) else { return false }
        answers.append(faces)
        refresh()
        return true
    }

    /// Goes back one throw.
    public func undo() {
        guard !answers.isEmpty else { return }
        answers.removeLast()
        refresh()
    }

    /// A roller that plays back the typed numbers in order, for the real action once the session is complete.
    /// If the action asks for more than was typed, the rest are rolled in the app.
    public func makeRoller() -> DiceRoller {
        let answers = self.answers
        var index = 0
        return DiceRoller(isAtTable: true) { request in
            defer { index += 1 }
            if index < answers.count { return answers[index] }
            let faces = DiceRoller.random.roll(DiceRequest(purpose: request.purpose, terms: request.terms, keep: .each))
            return request.asksEachDie ? faces : [faces.reduce(0, +)]
        }
    }

    private func refresh() {
        let answers = self.answers
        var index = 0
        var found: DiceRequest?
        dice(DiceRoller(isAtTable: true) { request in
            defer { index += 1 }
            if index < answers.count { return answers[index] }
            if found == nil { found = request }
            return request.placeholderFaces()
        })
        next = found
    }
}
