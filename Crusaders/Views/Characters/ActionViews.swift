import SwiftUI
import CrusadersKit

/// One attack on the character sheet. Tapping it asks how to attack (advantage, which ammunition), then
/// whether to roll in the app or with real dice, and posts the result in the campaign's party chat.
/// Bows, crossbows, slings and blowguns use one piece of ammunition per attack and can't be used when none is left.
struct AttackRollRow: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dialogs) private var dialogs
    let attack: AttackOption
    let characterID: PlayerCharacter.ID
    let campaignCode: String?
    @Binding var outcome: ActionOutcome?
    @Binding var errorMessage: String?

    @State private var isRolling = false

    var body: some View {
        let ammo = attack.ammunition.map { model.ammunition($0, for: characterID, campaignCode: campaignCode) } ?? []
        let ammoCount = ammo.reduce(0) { $0 + $1.quantity }
        let outOfAmmo = attack.ammunition != nil && ammoCount == 0
        Button {
            chooseHowToAttack(ammo: ammo)
        } label: {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(attack.name).font(.serifBold(.headline))
                    if let damage = attack.damage {
                        Text([damage.text, attack.damageType].compactMap { $0 }.joined(separator: " "))
                            .font(.serif(.subheadline))
                    }
                    if let kind = attack.ammunition {
                        Text(outOfAmmo ? "No \(kind.plural) left" : "\(ammoCount) \(kind.plural)")
                            .font(.serif(.caption))
                            .foregroundStyle(outOfAmmo ? Theme.crimson : Theme.inkSoft)
                            .accessibilityIdentifier("attack.ammo")
                    }
                    if !attack.notes.isEmpty {
                        Text(attack.notes.joined(separator: " · "))
                            .font(.serif(.caption))
                            .foregroundStyle(Theme.inkSoft)
                    }
                }
                Spacer()
                VStack(alignment: .trailing, spacing: 2) {
                    Text(attack.attackBonus.map(AbilityScores.signed) ?? attack.saveText ?? "")
                        .font(.serifBold(.headline))
                        .monospacedDigit()
                    Image(systemName: "dice")
                        .foregroundStyle(outOfAmmo ? Theme.inkSoft : Theme.crimson)
                        .accessibilityHidden(true)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(outOfAmmo || isRolling)
        .accessibilityElement(children: .combine)
        .accessibilityHint(outOfAmmo ? "Out of ammunition" : "Rolls the attack and posts it in the party chat")
        .accessibilityIdentifier("attack.roll.\(attack.name)")
    }

    /// Advantage or disadvantage, and which ammunition when there's a choice. Skipped when there's nothing to choose.
    private func chooseHowToAttack(ammo: [AmmoStack]) {
        let modes = attack.attackBonus == nil ? [RollMode.normal] : RollMode.allCases
        var buttons: [DialogButton] = []
        for mode in modes {
            let stacks: [AmmoStack?] = ammo.count > 1 ? ammo : [ammo.first]
            for stack in stacks {
                let title = ammo.count > 1 ? "\(mode.title), \(stack!.name) (\(stack!.quantity))" : mode.title
                buttons.append(DialogButton(title: title, systemImage: mode.systemImage,
                                            role: buttons.isEmpty ? .primary : .standard) {
                    roll(mode, ammo: stack?.itemID)
                })
            }
        }
        guard buttons.count > 1 else {
            roll(.normal, ammo: ammo.first?.itemID)
            return
        }
        dialogs.present(ThemedDialog(
            title: "Attack with \(attack.name)",
            message: attack.ammunition.map { "Uses 1 of your \($0.plural). The roll goes in the party chat." }
                ?? "The roll goes in the party chat.",
            systemImage: "shield.lefthalf.filled",
            buttons: buttons,
            identifier: "attack.dialog"
        ))
    }

    private func roll(_ mode: RollMode, ammo: String?) {
        isRolling = true
        Task {
            defer { isRolling = false }
            let dice = model.attackDice(attack, characterID: characterID, campaignCode: campaignCode,
                                        mode: mode, ammoItemID: ammo)
            let title = mode == .normal ? attack.name : "\(attack.name), \(mode.shortTitle)"
            guard let choice = await dialogs.rollDice(title, dice: dice) else { return }
            do {
                outcome = try await model.rollAttack(attack, characterID: characterID, campaignCode: campaignCode,
                                                     mode: mode, ammoItemID: ammo, roller: choice.roller)
                errorMessage = nil
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }
}

extension RollMode {
    var systemImage: String {
        switch self {
        case .normal: return "dice"
        case .advantage: return "arrow.up.circle"
        case .disadvantage: return "arrow.down.circle"
        }
    }

    /// e.g. "with advantage"
    var shortTitle: String {
        switch self {
        case .normal: return "normal roll"
        case .advantage: return "with advantage"
        case .disadvantage: return "with disadvantage"
        }
    }
}

/// A "Cast" button next to a spell. Cantrips cast for free; leveled spells spend a slot, chosen from the
/// levels that still have one, and can't be cast when none are left. Any dice can be rolled in the app or for real.
struct CastSpellButton: View {
    @Environment(\.dialogs) private var dialogs
    let name: String
    let spellLevel: Int
    /// Whether the spell makes an attack roll, so advantage can be chosen.
    let rollsToHit: Bool
    let sheet: CharacterSheet
    /// How the spell would be cast with a slot, for the dice it rolls. Changes nothing.
    let plan: (_ slotLevel: Int?) -> SpellCast?
    let cast: (_ slotLevel: Int?, _ mode: RollMode, _ roller: DiceRoller?) async throws -> ActionOutcome
    @Binding var outcome: ActionOutcome?
    @Binding var errorMessage: String?

    @State private var isCasting = false

    var body: some View {
        let levels = sheet.castingLevels(forSpellLevel: spellLevel)
        let canCast = spellLevel == 0 || levels.contains { $0.left > 0 }
        Button {
            chooseHowToCast(levels: levels)
        } label: {
            Label(canCast ? "Cast" : "No slots", systemImage: "sparkles")
                .font(.serif(.subheadline))
        }
        .buttonStyle(.bordered)
        .disabled(!canCast || isCasting)
        .accessibilityLabel(canCast ? "Cast \(name)" : "\(name): no spell slots left")
        .accessibilityIdentifier("spell.cast.\(name)")
    }

    /// Which slot to spend and advantage or disadvantage. A cantrip with nothing to choose casts straight away.
    private func chooseHowToCast(levels: [SlotLevel]) {
        let modes = rollsToHit ? RollMode.allCases : [.normal]
        var buttons: [DialogButton] = []
        func add(_ title: String, slot: Int?, mode: RollMode) {
            buttons.append(DialogButton(title: title, systemImage: mode.systemImage,
                                        role: buttons.isEmpty ? .primary : .standard) { run(slot, mode) })
        }
        if spellLevel == 0 {
            for mode in modes { add(mode == .normal ? "Cast" : "Cast, \(mode.title.lowercased())", slot: nil, mode: mode) }
        } else {
            for slot in levels where slot.left > 0 {
                for mode in modes {
                    let modeText = mode == .normal ? "" : ", \(mode.title.lowercased())"
                    add("\(Spell.ordinal(slot.level))-level slot (\(slot.left) left)\(modeText)", slot: slot.level, mode: mode)
                }
            }
        }
        if spellLevel == 0, buttons.count == 1 {
            run(nil, .normal)
            return
        }
        dialogs.present(ThemedDialog(
            title: "Cast \(name)",
            message: spellLevel == 0 ? "Cantrips don't use a slot. The roll goes in the party chat."
                : "Uses a spell slot. The roll goes in the party chat.",
            systemImage: "sparkles",
            buttons: buttons,
            identifier: "spell.dialog"
        ))
    }

    private func run(_ slotLevel: Int?, _ mode: RollMode) {
        isCasting = true
        Task {
            defer { isCasting = false }
            let spell = plan(slotLevel)
            let title = mode == .normal ? name : "\(name), \(mode.shortTitle)"
            guard let choice = await dialogs.rollDice(title, dice: { roller in _ = spell?.roll(mode: mode, using: roller) })
            else { return }
            do {
                outcome = try await cast(slotLevel, mode, choice.roller)
                errorMessage = nil
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }
}

/// Spell slots left at each level, with a way to give one back after a mis-tap (outside campaigns, where the DM does it).
struct SpellSlotTracker: View {
    @Environment(AppModel.self) private var model
    let sheet: CharacterSheet

    var body: some View {
        let maximums = sheet.spellSlotMaximums
        VStack(alignment: .leading, spacing: 6) {
            Text("Spell slots").font(.serif(.subheadline))
            ForEach(1...9, id: \.self) { level in
                let maximum = maximums[level - 1]
                if maximum > 0 {
                    let left = sheet.spellSlotsLeft(atLevel: level)
                    HStack(spacing: 6) {
                        Text(Spell.ordinal(level)).font(.serifBold(.subheadline)).frame(width: 36, alignment: .leading)
                        ForEach(0..<maximum, id: \.self) { index in
                            Image(systemName: index < left ? "circle.fill" : "circle")
                                .foregroundStyle(index < left ? Theme.crimson : Theme.inkSoft)
                        }
                        Spacer()
                        Text("\(left) of \(maximum)").font(.serif(.caption)).foregroundStyle(Theme.inkSoft)
                        // In a campaign only the DM gives slots back (outside rests).
                        if model.campaigns(playing: sheet.character.id).isEmpty {
                            Button {
                                model.restoreSpellSlot(level: level, for: sheet.character.id)
                            } label: {
                                Image(systemName: "arrow.uturn.backward.circle")
                            }
                            .buttonStyle(.borderless)
                            .disabled(left == maximum)
                            .accessibilityLabel("Give back a \(Spell.ordinal(level))-level slot")
                        }
                    }
                    .accessibilityElement(children: .contain)
                    .accessibilityIdentifier("slots.\(level)")
                    .accessibilityValue("\(left) of \(maximum) left")
                }
            }
            Text(sheet.character.usesPactMagic ? "Pact Magic slots come back on a short or long rest."
                 : "Slots come back on a long rest.")
                .font(.serif(.caption))
                .foregroundStyle(Theme.inkSoft)
        }
    }
}

extension View {
    /// Shows what an attack, spell or ability rolled and where it was posted, or why it couldn't be used,
    /// on a parchment card. One dialog for both, so they never stack.
    func actionOutcomeAlert(_ outcome: Binding<ActionOutcome?>, error: Binding<String?>) -> some View {
        themedDialog(isPresented: Binding(
            get: { outcome.wrappedValue != nil || error.wrappedValue != nil },
            set: { if !$0 { outcome.wrappedValue = nil; error.wrappedValue = nil } }
        )) {
            guard let result = outcome.wrappedValue else {
                return .notice("Can't do that", message: error.wrappedValue, systemImage: "exclamationmark.circle",
                               identifier: "action.error")
            }
            let message = [result.text, result.problem ?? (result.postedTo == nil
                ? "Join a campaign with this character to share rolls in its party chat." : nil)]
                .compactMap { $0 }.joined(separator: "\n\n")
            return .notice(result.postedTo.map { "Posted in \($0)" } ?? "Rolled", message: message,
                           systemImage: "dice", identifier: "action.outcome")
        }
    }
}
