import SwiftUI
import CrusadersKit

/// What the DM is applying: an attack's venom or bleed, and whose attack it was.
struct PendingHitEffect: Identifiable {
    let id = UUID()
    /// e.g. "Giant Spider: Bite"
    let source: String
    let effect: HitEffect
    /// The attacker, left out of the list of targets.
    let attackerID: String
}

/// "Hit: apply Venom" under an attack that has an automatic effect.
struct HitEffectButton: View {
    let attackName: String
    let effect: HitEffect
    var isDisabled = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Label("Hit: apply \(effect.kind.title.lowercased())", systemImage: effect.kind == .venom ? "drop.triangle" : "drop")
                .font(.serif(.subheadline))
                .foregroundStyle(Theme.crimson)
        }
        .buttonStyle(.borderless)
        .disabled(isDisabled)
        .accessibilityHint(effect.summary)
        .accessibilityIdentifier("battle.hitEffect.\(attackName)")
    }
}

/// Picks who the attack hit, asks about the save, then applies the effect.
struct HitEffectSheet: View {
    let code: String
    let pending: PendingHitEffect

    @Environment(AppModel.self) private var model
    @Environment(\.dialogs) private var dialogs
    @Environment(\.dismiss) private var dismiss
    @State private var isWorking = false
    @State private var errorMessage: String?

    var body: some View {
        NavigationStack {
            List {
                ThemedSection {
                    Text(pending.effect.summary)
                        .font(.serifItalic(.subheadline))
                        .accessibilityIdentifier("hitEffect.summary")
                    if let errorMessage {
                        Text(errorMessage)
                            .foregroundStyle(Theme.crimson)
                            .accessibilityIdentifier("hitEffect.error")
                    }
                }
                ThemedSection {
                    ForEach(targets) { target in
                        Button {
                            choose(target)
                        } label: {
                            HStack {
                                Text(target.name).font(.serifBold(.body)).foregroundStyle(Theme.ink)
                                Spacer()
                                Text(target.isMount ? "Mount" : target.isCreature ? "Creature" : "Player")
                                    .font(.serif(.caption))
                                    .foregroundStyle(Theme.inkSoft)
                            }
                            .contentShape(Rectangle())
                        }
                        .disabled(isWorking)
                        .accessibilityIdentifier("hitEffect.target.\(target.name)")
                    }
                } header: {
                    Text("Who did it hit?")
                }
            }
            .parchmentScreen()
            .navigationTitle(pending.source)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel", systemImage: "xmark") { dismiss() }
                        .accessibilityIdentifier("hitEffect.cancel")
                }
            }
        }
    }

    /// Everyone in the fight still standing, except the attacker.
    private var targets: [Combatant] {
        guard let fight = model.campaigns.campaign(code: code)?.activeFight else { return [] }
        return fight.combatants.filter { $0.id != pending.attackerID && !$0.isDefeated }
    }

    private func choose(_ target: Combatant) {
        guard let saveText = pending.effect.saveText else {
            apply(to: target, passed: false)
            return
        }
        let ability = pending.effect.saveAbility
        var buttons: [DialogButton] = []
        if let creature = target.creature.flatMap(model.creature(for:)),
           let save = creature.savingThrowOptions.first(where: { $0.ability == ability }) {
            buttons.append(DialogButton(title: "Roll it for me", systemImage: "dice", role: .primary,
                                        identifier: "hitEffect.rollSave") {
                rollSave(save, for: target)
            })
        }
        buttons.append(DialogButton(title: "Passed", systemImage: "checkmark.shield", identifier: "hitEffect.passed") {
            apply(to: target, passed: true)
        })
        buttons.append(DialogButton(title: "Failed", systemImage: "xmark.shield", identifier: "hitEffect.failed") {
            apply(to: target, passed: false)
        })
        dialogs.present(ThemedDialog(
            title: "\(target.name): \(saveText)",
            message: target.player != nil ? "Ask \(target.name) to roll it." : target.savingThrowNote(ability),
            systemImage: "shield",
            buttons: buttons,
            identifier: "hitEffect.saveDialog"
        ))
    }

    /// Rolls a creature's or mount's save (in the app or with real dice) and applies the effect from the total.
    /// Conditions that fail the save without rolling (stunned for a Dexterity save) do.
    private func rollSave(_ save: CreatureSave, for target: Combatant) {
        let dc = pending.effect.saveDC ?? 10
        if !target.conditionsFailingSave(save.ability).isEmpty {
            apply(to: target, passed: false)
            return
        }
        let mode = target.suggestedSaveMode(save.ability)
        Task {
            guard let choice = await dialogs.rollDice("\(target.name): \(save.ability.name) save",
                                                      dice: model.creatureSaveDice(save, mode: mode)) else { return }
            let roll = save.roll(mode: mode, using: choice.roller ?? model.diceRoller)
            apply(to: target, passed: roll.total >= dc, saveText: "\(save.ability.name) save \(roll.breakdown) vs DC \(dc)")
        }
    }

    private func apply(to target: Combatant, passed: Bool, saveText: String? = nil) {
        isWorking = true
        Task {
            defer { isWorking = false }
            do {
                let result = try await model.campaigns.applyHitEffect(pending.effect, source: pending.source, to: target.id,
                                                                     savePassed: passed, inCampaign: code,
                                                                     library: model.creatureLibrary.catalog,
                                                                     roller: model.diceRoller)
                model.showBattleRoll([saveText, result.message].compactMap { $0 }.joined(separator: "\n"), inCampaign: code)
                dismiss()
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }
}

/// Damage someone takes at the start of each of their turns (bleeding), with a Stop button for the DM.
struct OngoingDamageList: View {
    let code: String
    let combatant: Combatant
    @Binding var errorMessage: String?

    @Environment(AppModel.self) private var model
    @State private var isWorking = false

    var body: some View {
        if !combatant.ongoingDamage.isEmpty {
            VStack(alignment: .leading, spacing: 6) {
                ForEach(combatant.ongoingDamage) { damage in
                    HStack {
                        Label(damage.label, systemImage: "drop.fill")
                            .font(.serif(.caption))
                            .foregroundStyle(Theme.crimson)
                            .accessibilityIdentifier("battle.ongoing.\(damage.name)")
                        Spacer()
                        Button("Stop") { stop(damage) }
                            .buttonStyle(.borderless)
                            .font(.serif(.caption))
                            .disabled(isWorking)
                            .accessibilityIdentifier("battle.ongoing.stop")
                    }
                }
                Text("Taken at the start of each of their turns when you press Next turn.")
                    .font(.serif(.caption2))
                    .foregroundStyle(Theme.inkSoft)
            }
        }
    }

    private func stop(_ damage: OngoingDamage) {
        isWorking = true
        Task {
            defer { isWorking = false }
            do {
                _ = try await model.campaigns.endOngoingDamage(damage.id, on: combatant.id, inCampaign: code)
                errorMessage = nil
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }
}
