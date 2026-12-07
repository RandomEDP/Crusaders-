import SwiftUI
import CrusadersKit

extension View {
    /// One row of a creature's drop-down: indented and tinted, so the rows under the creature read as one block.
    func dropDownRow() -> some View {
        padding(.leading, 14)
            .listRowBackground(Theme.parchment.opacity(0.85))
    }

    /// The inset card a drop-down sits in, under its row in the initiative order.
    func dropDownPanel() -> some View {
        padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Theme.parchment.opacity(0.7)))
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Theme.rule, lineWidth: 1))
            .accessibilityElement(children: .contain)
    }
}

/// A creature's drop-down on the DM's battle page: hit points (with −1 / +1, Damage and Heal), status effects,
/// one button per action (multiattacks roll every attack in one go), the last roll, and its stat block.
struct CreatureDropDown: View {
    let code: String
    let combatant: Combatant
    let battleCreature: BattleCreature
    /// The fight's round, for how long status effects have left.
    let round: Int
    @Binding var entry: BattleScreen.Entry?
    @Binding var conditionTarget: Combatant?
    @Binding var hitEffect: PendingHitEffect?
    @Binding var errorMessage: String?
    /// False on a player's phone for an ally the DM handed them: they see its status effects but only the DM
    /// gives or removes them.
    var managesConditions = true

    @Environment(AppModel.self) private var model
    @Environment(\.dialogs) private var dialogs
    @State private var isSharing = false
    @State private var isWorking = false

    /// Each part is its own list row (tinted as one block), so every button in it takes its own taps.
    var body: some View {
        let creature = model.creature(for: battleCreature)
        hitPoints(creature).dropDownRow()
        statusEffects.dropDownRow()
        if let lastRoll = model.battleRolls[code] {
            rollBox(lastRoll).dropDownRow()
        }
        if let creature {
            let multiattacks = creature.multiattacks
            let attacks = creature.attackOptions
            Text("Actions").font(.serifBold(.subheadline)).dropDownRow()
            ForEach(multiattacks) { multiattack in
                let limited = limitedFeature(multiattack.name, in: creature)
                actionButton(name: multiattack.name,
                             detail: [multiattack.summary, usesText(limited)].compactMap { $0 }.joined(separator: " · "),
                             badge: "× \(multiattack.attacks.count)", identifier: "battle.multiattack.\(multiattack.name)",
                             usedUp: isUsedUp(limited)) {
                    chooseHowToMultiattack(multiattack, spending: limited)
                }
                .dropDownRow()
            }
            ForEach(attacks) { attack in
                let limited = limitedFeature(attack.name, in: creature)
                actionButton(name: attack.name,
                             detail: [attack.damage.map { [$0.text, attack.damageType].compactMap { $0 }.joined(separator: " ") },
                                      usesText(limited)].compactMap { $0 }.joined(separator: " · "),
                             badge: attack.attackBonus.map(AbilityScores.signed) ?? attack.saveText ?? "",
                             identifier: "battle.attack.\(attack.name)",
                             usedUp: isUsedUp(limited)) {
                    chooseHowToAttack(attack, spending: limited)
                }
                .dropDownRow()
                if let effect = creature.feature(named: attack.name)?.hitEffect {
                    HitEffectButton(attackName: attack.name, effect: effect, isDisabled: combatant.isDefeated) {
                        hitEffect = PendingHitEffect(source: "\(combatant.name): \(attack.name)", effect: effect,
                                                     attackerID: combatant.id)
                    }
                    .dropDownRow()
                }
            }
            if multiattacks.isEmpty && attacks.isEmpty {
                Text("Nothing to roll. Actions set up as attacks or saving throws in Library > Creatures show here as buttons.")
                    .font(.serif(.caption))
                    .foregroundStyle(Theme.inkSoft)
                    .dropDownRow()
            }
            limitedUses(creature)
            Text("Saving throws").font(.serifBold(.subheadline)).dropDownRow()
            SavingThrowButtons(saves: creature.savingThrowOptions, identifierPrefix: "battle.save",
                               isDisabled: combatant.isDefeated) { save in
                chooseHowToSave(save)
            }
            .dropDownRow()
            DisclosureGroup("Stat block") {
                StatBlockText(creature: creature)
            }
            .font(.serif(.subheadline))
            .tint(Theme.ink)
            .accessibilityIdentifier("battle.statBlock")
            .dropDownRow()
        } else {
            Text("This creature isn't in the Library any more, so only its hit points and AC are here.")
                .font(.serif(.footnote))
                .foregroundStyle(Theme.inkSoft)
                .dropDownRow()
        }
        Text("Rolls stay on your phone unless you share them.")
            .font(.serif(.caption))
            .foregroundStyle(Theme.inkSoft)
            .dropDownRow()
    }

    // MARK: Hit points

    private func hitPoints(_ creature: Creature?) -> some View {
        let current = combatant.hitPoints ?? battleCreature.maxHitPoints
        let maximum = max(1, battleCreature.maxHitPoints)
        return VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                Text(combatant.isDefeated ? "Defeated" : (combatant.hitPointsText ?? ""))
                    .font(.serifBold(.title3))
                    .foregroundStyle(combatant.isDefeated ? Theme.crimson : Theme.ink)
                    .accessibilityIdentifier("battle.creatureHP")
                Spacer()
                Text("AC \(combatant.armorClass ?? battleCreature.armorClass)")
                    .font(.serifBold(.headline))
                    .accessibilityIdentifier("battle.creatureAC")
            }
            ProgressView(value: Double(min(current, maximum)), total: Double(maximum))
                .tint(Double(current) / Double(maximum) > 0.5 ? Theme.ink : Theme.crimson)
                .accessibilityHidden(true)
            Text(detailLine(creature))
                .font(.serif(.subheadline))
                .foregroundStyle(Theme.inkSoft)
                .accessibilityIdentifier("battle.creatureDetails")
            HStack(spacing: 8) {
                Button {
                    change(by: -1)
                } label: {
                    Text("−1").font(.serifBold(.subheadline)).monospacedDigit()
                }
                .buttonStyle(.bordered)
                .disabled(current <= 0 || isWorking)
                .accessibilityLabel("Take 1 hit point")
                .accessibilityIdentifier("battle.creatureMinusOne")
                Button {
                    change(by: 1)
                } label: {
                    Text("+1").font(.serifBold(.subheadline)).monospacedDigit()
                }
                .buttonStyle(.bordered)
                .disabled(current >= maximum || isWorking)
                .accessibilityLabel("Give back 1 hit point")
                .accessibilityIdentifier("battle.creaturePlusOne")
                Button {
                    entry = .damage(combatant)
                } label: {
                    Label("Damage", systemImage: "burst").font(.serif(.subheadline))
                }
                .buttonStyle(.bordered)
                .accessibilityIdentifier("battle.creatureDamage")
                Button {
                    entry = .heal(combatant)
                } label: {
                    Label("Heal", systemImage: "cross.case").font(.serif(.subheadline))
                }
                .buttonStyle(.bordered)
                .accessibilityIdentifier("battle.creatureHeal")
            }
            .lineLimit(1)
        }
    }

    /// "Speed 30 ft. · Initiative 17 (d20 14 + 3)", with speed 0 when a condition holds it in place.
    private func detailLine(_ creature: Creature?) -> String {
        var parts: [String] = []
        if combatant.speedIsZero {
            let holding = combatant.conditions.filter(\.condition.effects.speedZero).map(\.condition.name)
            parts.append("Speed 0 (\(holding.joined(separator: ", ")))")
        } else if let creature {
            parts.append("Speed \(creature.speed)")
        }
        if let initiative = combatant.initiativeText { parts.append("Initiative \(initiative)") }
        return parts.joined(separator: " · ")
    }

    private func change(by amount: Int) {
        isWorking = true
        Task {
            defer { isWorking = false }
            do {
                _ = try await model.campaigns.changeCreatureHitPoints(battleCreature.id, by: amount, inCampaign: code)
                errorMessage = nil
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }

    // MARK: Status effects

    private var statusEffects: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Status effects").font(.serifBold(.subheadline))
            if combatant.conditions.isEmpty {
                Text("None").font(.serif(.caption)).foregroundStyle(Theme.inkSoft)
            } else {
                FlowLayout(spacing: 6) {
                    ForEach(combatant.conditions) { applied in
                        Button {
                            remove(applied)
                        } label: {
                            HStack(spacing: 4) {
                                Text(applied.label(atRound: round))
                                Image(systemName: "xmark.circle.fill").font(.caption2)
                            }
                            .font(.serif(.caption))
                            .foregroundStyle(Theme.crimson)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 5)
                            .background(Capsule().fill(Theme.crimson.opacity(0.1)))
                            .overlay(Capsule().strokeBorder(Theme.crimson.opacity(0.5), lineWidth: 1))
                        }
                        .buttonStyle(.plain)
                        .disabled(isWorking || !managesConditions)
                        .accessibilityLabel(managesConditions ? "\(applied.label(atRound: round)). Tap to remove." : applied.label(atRound: round))
                        .accessibilityIdentifier("battle.condition.\(applied.condition.name)")
                    }
                }
            }
            OngoingDamageList(code: code, combatant: combatant, errorMessage: $errorMessage)
            if let reason = combatant.attackModeReason {
                Text("\(combatant.attackMode == .advantage ? "Advantage" : "Disadvantage") on its attacks (\(reason)).")
                    .font(.serif(.caption))
                    .foregroundStyle(Theme.inkSoft)
                    .accessibilityIdentifier("battle.attackModeNote")
            }
            if let reason = combatant.cantActReason {
                Label("\(reason): it can't take actions.", systemImage: "exclamationmark.triangle")
                    .font(.serif(.caption))
                    .foregroundStyle(Theme.crimson)
                    .accessibilityIdentifier("battle.cantAct")
            }
            if managesConditions {
                Button {
                    conditionTarget = combatant
                } label: {
                    Label("Add status effect", systemImage: "plus.circle").font(.serif(.subheadline))
                }
                .buttonStyle(.borderless)
                .disabled(combatant.isDefeated)
                .accessibilityIdentifier("battle.addCondition")
            }
        }
    }

    private func remove(_ applied: AppliedCondition) {
        isWorking = true
        Task {
            defer { isWorking = false }
            do {
                _ = try await model.campaigns.removeCondition(applied.id, from: battleCreature.id, inCampaign: code)
                errorMessage = nil
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }

    // MARK: The last roll

    private func rollBox(_ lastRoll: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(lastRoll)
                .font(.serif(.subheadline))
                .accessibilityIdentifier("battle.lastRoll")
            HStack {
                Button {
                    Task { await share(lastRoll) }
                } label: {
                    Label("Share in party chat", systemImage: "bubble.left")
                }
                .disabled(isSharing)
                .accessibilityIdentifier("battle.shareRoll")
                Spacer()
                Button("Clear") { model.battleRolls[code] = nil }
                    .accessibilityIdentifier("battle.clearRoll")
            }
            .buttonStyle(.borderless)
            .font(.serif(.subheadline))
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 10).fill(Theme.card))
    }

    private func share(_ text: String) async {
        isSharing = true
        defer { isSharing = false }
        let outcome = await model.shareInPartyChat(text, inCampaign: code)
        if let problem = outcome.problem {
            errorMessage = problem
        } else {
            model.battleRolls[code] = nil
            errorMessage = nil
        }
    }

    // MARK: Actions

    // MARK: Limited uses (a party mount's, an NPC's, or this creature's)

    private var campaign: Campaign? { model.campaigns.campaign(code: code) }

    private var isDM: Bool { campaign?.role(of: model.campaigns.me.id) == .dungeonMaster }

    /// The mount as it is now, for a party mount in the fight.
    private var mountState: MountState? {
        guard let mount = combatant.mount else { return nil }
        return campaign?.mount(id: mount.id)
    }

    private var isNPC: Bool { model.creature(for: battleCreature)?.isNPC == true }

    /// Uses it has spent: a mount's own, an NPC's across the campaign, or this creature's in the fight.
    private var spentUses: FeatureUses {
        if combatant.mount != nil { return mountState?.uses ?? .none }
        return campaign?.uses(of: battleCreature, isNPC: isNPC) ?? .none
    }

    /// Whose uses these are, for resting just this one.
    private var usesHolderID: String { battleCreature.usesHolderID(isNPC: combatant.mount == nil && isNPC) }

    /// The DM, or the player the DM handed this ally or mount to.
    private var canSpendUses: Bool {
        if isDM { return true }
        let me = model.campaigns.me.id
        if let state = mountState { return state.mount.isUsable(by: me) }
        return combatant.isControlled(by: me)
    }

    /// Its trait or action called `name` when it has limited uses.
    private func limitedFeature(_ name: String, in creature: Creature) -> CreatureFeature? {
        creature.feature(named: name).flatMap { $0.limitedUses == nil ? nil : $0 }
    }

    private func usesText(_ feature: CreatureFeature?) -> String? {
        guard let feature else { return nil }
        return spentUses.usesLeftText(of: feature)
    }

    private func isUsedUp(_ feature: CreatureFeature?) -> Bool {
        guard let feature else { return false }
        return !spentUses.canUse(feature)
    }

    /// Spends a use of a limited action after a roll that counted, or from its Use button.
    private func spend(_ feature: CreatureFeature?) async {
        guard let feature, canSpendUses else { return }
        do {
            if let mount = combatant.mount {
                _ = try await model.campaigns.useMountFeature(feature, of: mount.id, inCampaign: code)
            } else {
                _ = try await model.campaigns.useCreatureFeature(feature, of: battleCreature, isNPC: isNPC, inCampaign: code)
            }
            errorMessage = nil
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    /// The DM gives back one use, e.g. after a mis-tap.
    private func giveBack(_ feature: CreatureFeature) {
        isWorking = true
        Task {
            defer { isWorking = false }
            do {
                if let mount = combatant.mount {
                    _ = try await model.campaigns.giveBackMountUse(feature, of: mount.id, inCampaign: code)
                } else {
                    _ = try await model.campaigns.giveBackCreatureUse(feature, of: battleCreature, isNPC: isNPC, inCampaign: code)
                }
                errorMessage = nil
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }

    private func rest(_ rest: UsesReset) {
        isWorking = true
        Task {
            defer { isWorking = false }
            do {
                try await model.restCreatures(rest, holderID: usesHolderID, name: combatant.name, inCampaign: code)
                errorMessage = nil
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }

    /// Every limited trait, action, bonus action and reaction: pips for the uses left (the DM taps an empty one to
    /// give a use back), a Use button for those that aren't roll buttons, and rest buttons for just this one.
    @ViewBuilder
    private func limitedUses(_ creature: Creature) -> some View {
        let features = creature.limitedFeatures
        if !features.isEmpty {
            let rolled = Set((creature.attackOptions.map(\.name) + creature.multiattacks.map(\.name)).map(FeatureUses.key))
            let uses = spentUses
            VStack(alignment: .leading, spacing: 8) {
                Text("Limited uses").font(.serifBold(.subheadline))
                ForEach(features, id: \.name) { feature in
                    let limit = feature.limitedUses ?? 0
                    let left = uses.usesLeft(of: feature) ?? 0
                    VStack(alignment: .leading, spacing: 4) {
                        HStack {
                            Text(feature.name).font(.serifBold(.subheadline))
                            Spacer()
                            if canSpendUses && !rolled.contains(FeatureUses.key(feature.name)) {
                                Button("Use") { Task { await spend(feature) } }
                                    .buttonStyle(.bordered)
                                    .disabled(left == 0 || isWorking || combatant.isDefeated)
                                    .accessibilityIdentifier("battle.use.\(feature.name)")
                            }
                        }
                        UsePips(name: feature.name, left: left, limit: limit, canGiveBack: isDM && !isWorking) {
                            giveBack(feature)
                        }
                        Text([feature.usesText, uses.usesLeftText(of: feature)].compactMap { $0 }.joined(separator: " · "))
                            .font(.serif(.caption))
                            .foregroundStyle(left == 0 ? Theme.crimson : Theme.inkSoft)
                            .accessibilityIdentifier("battle.usesLeft.\(feature.name)")
                    }
                }
                if canSpendUses {
                    HStack {
                        Button { rest(.shortRest) } label: { Label("Short rest", systemImage: "tent") }
                            .accessibilityIdentifier("battle.creatureShortRest")
                        Spacer()
                        Button { rest(.longRest) } label: { Label("Long rest", systemImage: "moon.zzz") }
                            .accessibilityIdentifier("battle.creatureLongRest")
                    }
                    .buttonStyle(.borderless)
                    .font(.serif(.subheadline))
                    .disabled(isWorking)
                }
                if isDM {
                    Text("Tap an empty circle to give a use back.").font(.serif(.caption)).foregroundStyle(Theme.inkSoft)
                }
            }
            // Only a creature with limited uses gets this row.
            .dropDownRow()
        }
    }

    private func actionButton(name: String, detail: String?, badge: String, identifier: String, usedUp: Bool = false,
                              action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(alignment: .center, spacing: 10) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(name).font(.serifBold(.headline))
                    if let detail, !detail.isEmpty {
                        Text(detail).font(.serif(.subheadline)).foregroundStyle(Theme.inkSoft)
                    }
                    if usedUp {
                        Text("No uses left").font(.serif(.caption)).foregroundStyle(Theme.crimson)
                    }
                }
                Spacer()
                Text(badge)
                    .font(.serifBold(.headline))
                    .monospacedDigit()
                Image(systemName: "dice.fill")
                    .foregroundStyle(Theme.crimson)
                    .accessibilityHidden(true)
            }
            .foregroundStyle(Theme.ink)
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Theme.card))
            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Theme.crimson.opacity(0.4), lineWidth: 1))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(combatant.isDefeated || usedUp)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
        .accessibilityIdentifier(identifier)
    }

    /// The modes in the order to offer them: the one its status effects suggest first.
    private var modesSuggestedFirst: [RollMode] {
        let suggested = combatant.attackMode
        return [suggested] + RollMode.allCases.filter { $0 != suggested }
    }

    /// e.g. "Poisoned: disadvantage is suggested."
    private var suggestion: String? {
        guard let reason = combatant.attackModeReason else { return nil }
        return "\(reason): \(combatant.attackMode == .advantage ? "advantage" : "disadvantage") is suggested."
    }

    private func chooseHowToAttack(_ attack: AttackOption, spending limited: CreatureFeature? = nil) {
        guard attack.attackBonus != nil else {
            roll(attack, mode: .normal, spending: limited)
            return
        }
        let suggested = combatant.attackMode
        dialogs.present(ThemedDialog(
            title: "\(combatant.name): \(attack.name)",
            message: suggestion,
            systemImage: "dice",
            buttons: modesSuggestedFirst.map { mode in
                DialogButton(title: mode.title, systemImage: mode.systemImage,
                             role: mode == suggested ? .primary : .standard,
                             identifier: "battle.attackMode.\(mode.rawValue)") {
                    roll(attack, mode: mode, spending: limited)
                }
            },
            identifier: "battle.attackDialog"
        ))
    }

    private func roll(_ attack: AttackOption, mode: RollMode, spending limited: CreatureFeature? = nil) {
        let name = combatant.name
        Task {
            let title = mode == .normal ? "\(name): \(attack.name)" : "\(name): \(attack.name), \(mode.shortTitle)"
            guard let choice = await dialogs.rollDice(title, dice: model.creatureAttackDice(attack, mode: mode)) else { return }
            model.battleRolls[code] = model.rollCreatureAttack(attack, by: name, mode: mode, roller: choice.roller)
            await spend(limited)
        }
    }

    /// Normal, advantage or disadvantage, then the real-dice-or-app prompt, then the save's total.
    private func chooseHowToSave(_ save: CreatureSave) {
        let name = combatant.name
        // Its conditions may decide the save: stunned creatures fail Dexterity saves, restrained ones roll with disadvantage.
        let suggested = combatant.suggestedSaveMode(save.ability)
        let label = "\(save.label)\(save.isProficient ? " (proficient)" : "")"
        dialogs.present(ThemedDialog(
            title: "\(name): \(save.ability.name) save",
            message: combatant.savingThrowNote(save.ability).map { "\(label)\n\($0)" } ?? label,
            systemImage: "shield",
            buttons: ([suggested] + RollMode.allCases.filter { $0 != suggested }).map { mode in
                DialogButton(title: mode.title, systemImage: mode.systemImage,
                             role: mode == suggested ? .primary : .standard,
                             identifier: "battle.saveMode.\(mode.rawValue)") {
                    Task {
                        let title = mode == .normal ? "\(name): \(save.ability.name) save"
                            : "\(name): \(save.ability.name) save, \(mode.shortTitle)"
                        guard let choice = await dialogs.rollDice(title, dice: model.creatureSaveDice(save, mode: mode)) else { return }
                        model.battleRolls[code] = model.rollCreatureSave(save, by: name, mode: mode, roller: choice.roller)
                    }
                }
            },
            identifier: "battle.saveDialog"
        ))
    }

    /// Advantage or disadvantage for every attack at once, or one at a time.
    private func chooseHowToMultiattack(_ multiattack: CreatureMultiattack, spending limited: CreatureFeature? = nil) {
        let suggested = combatant.attackMode
        var buttons = modesSuggestedFirst.map { mode in
            DialogButton(title: Self.allTitle(mode), systemImage: mode.systemImage,
                         role: mode == suggested ? .primary : .standard,
                         identifier: "battle.multiattackMode.\(mode.rawValue)") {
                rollMultiattack(multiattack, modes: Array(repeating: mode, count: multiattack.attacks.count), spending: limited)
            }
        }
        if multiattack.attacks.count > 1 {
            buttons.append(DialogButton(title: "Choose for each attack", systemImage: "list.number",
                                        identifier: "battle.multiattackMode.each") {
                askEachMode(multiattack, chosen: [], spending: limited)
            })
        }
        dialogs.present(ThemedDialog(
            title: "\(combatant.name): \(multiattack.name)",
            message: [multiattack.summary, suggestion].compactMap { $0 }.joined(separator: "\n"),
            systemImage: "dice",
            buttons: buttons,
            identifier: "battle.multiattackDialog"
        ))
    }

    /// Asks for the next attack's mode, then the next, then rolls them all.
    private func askEachMode(_ multiattack: CreatureMultiattack, chosen: [RollMode], spending limited: CreatureFeature? = nil) {
        let index = chosen.count
        guard index < multiattack.attacks.count else {
            rollMultiattack(multiattack, modes: chosen, spending: limited)
            return
        }
        let attack = multiattack.attacks[index]
        // A saving throw has nothing to roll with advantage.
        guard attack.attackBonus != nil else {
            askEachMode(multiattack, chosen: chosen + [.normal], spending: limited)
            return
        }
        let suggested = combatant.attackMode
        dialogs.present(ThemedDialog(
            title: "Attack \(index + 1) of \(multiattack.attacks.count): \(attack.name)",
            message: suggestion,
            systemImage: "dice",
            buttons: modesSuggestedFirst.map { mode in
                DialogButton(title: mode.title, systemImage: mode.systemImage,
                             role: mode == suggested ? .primary : .standard,
                             identifier: "battle.attackMode.\(mode.rawValue)") {
                    askEachMode(multiattack, chosen: chosen + [mode], spending: limited)
                }
            },
            identifier: "battle.attackDialog"
        ))
    }

    private func rollMultiattack(_ multiattack: CreatureMultiattack, modes: [RollMode], spending limited: CreatureFeature? = nil) {
        let name = combatant.name
        Task {
            guard let choice = await dialogs.rollDice("\(name): \(multiattack.name)",
                                                      dice: model.creatureMultiattackDice(multiattack, modes: modes)) else { return }
            model.battleRolls[code] = model.rollCreatureMultiattack(multiattack, by: name, modes: modes, roller: choice.roller)
            await spend(limited)
        }
    }

    /// "Roll all", "All with advantage", "All with disadvantage".
    static func allTitle(_ mode: RollMode) -> String {
        switch mode {
        case .normal: return "Roll all"
        case .advantage: return "All with advantage"
        case .disadvantage: return "All with disadvantage"
        }
    }
}

/// A creature's six saving throws as small buttons ("STR +5"), wrapping onto more lines on a narrow screen.
/// Proficient ones are filled in.
struct SavingThrowButtons: View {
    let saves: [CreatureSave]
    let identifierPrefix: String
    var isDisabled = false
    let roll: (CreatureSave) -> Void

    var body: some View {
        FlowLayout(spacing: 8) {
            ForEach(saves) { save in
                Button {
                    roll(save)
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "dice").font(.caption).accessibilityHidden(true)
                        Text(save.label).monospacedDigit()
                    }
                    .font(.serifBold(.subheadline))
                    .foregroundStyle(save.isProficient ? Theme.parchment : Theme.ink)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(Capsule().fill(save.isProficient ? Theme.crimson : Theme.card))
                    .overlay(Capsule().strokeBorder(Theme.crimson.opacity(0.5), lineWidth: 1))
                    .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .disabled(isDisabled)
                .accessibilityLabel("\(save.ability.name) saving throw \(AbilityScores.signed(save.bonus))\(save.isProficient ? ", proficient" : "")")
                .accessibilityIdentifier("\(identifierPrefix).\(save.ability.rawValue)")
            }
        }
        .padding(.vertical, 2)
    }
}

/// Lays chips out in rows, wrapping onto a new line when one is full.
struct FlowLayout: Layout {
    var spacing: CGFloat = 6

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let rows = arrange(subviews, width: proposal.width ?? .infinity)
        let width = rows.map(\.width).max() ?? 0
        let height = rows.reduce(0) { $0 + $1.height } + spacing * CGFloat(max(0, rows.count - 1))
        return CGSize(width: proposal.width ?? width, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var y = bounds.minY
        for row in arrange(subviews, width: bounds.width) {
            var x = bounds.minX
            for index in row.indices {
                let size = subviews[index].sizeThatFits(.unspecified)
                subviews[index].place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(size))
                x += size.width + spacing
            }
            y += row.height + spacing
        }
    }

    private struct Row {
        var indices: [Int] = []
        var width: CGFloat = 0
        var height: CGFloat = 0
    }

    private func arrange(_ subviews: Subviews, width: CGFloat) -> [Row] {
        var rows: [Row] = []
        var row = Row()
        for index in subviews.indices {
            let size = subviews[index].sizeThatFits(.unspecified)
            let needed = row.indices.isEmpty ? size.width : row.width + spacing + size.width
            if needed > width, !row.indices.isEmpty {
                rows.append(row)
                row = Row()
            }
            row.width = row.indices.isEmpty ? size.width : row.width + spacing + size.width
            row.height = max(row.height, size.height)
            row.indices.append(index)
        }
        if !row.indices.isEmpty { rows.append(row) }
        return rows
    }
}

// MARK: - Picking a status effect

/// The DM picks a condition for a creature: one of the 5e ones or their own, for a number of rounds or until
/// removed. Their own conditions can be made, changed and deleted here too.
struct ConditionPickerSheet: View {
    let code: String
    let combatant: Combatant

    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dialogs) private var dialogs
    @State private var lastsUntilRemoved = true
    @State private var rounds = 1
    /// Whether the DM set a length here, rather than leaving each condition's own.
    @State private var lengthChosen = false
    @State private var editing: ConditionEdit?
    @State private var errorMessage: String?
    @State private var isSaving = false

    /// A condition of the DM's being made or changed.
    struct ConditionEdit: Identifiable {
        var condition: BattleCondition
        var isNew: Bool
        var id: String { condition.id }
    }

    var body: some View {
        let custom = model.campaigns.campaign(code: code)?.customConditions ?? []
        let creature = combatant.creature.flatMap { model.creature(for: $0) }
        NavigationStack {
            List {
                if let errorMessage {
                    Text(errorMessage)
                        .foregroundStyle(Theme.crimson)
                        .accessibilityIdentifier("conditionPicker.error")
                        .parchmentRow()
                }
                ThemedSection {
                    Toggle("Until I remove it", isOn: $lastsUntilRemoved)
                        .accessibilityIdentifier("conditionPicker.untilRemoved")
                    if !lastsUntilRemoved {
                        Stepper("Lasts \(rounds) round\(rounds == 1 ? "" : "s")", value: $rounds, in: BattleCondition.roundsRange)
                            .accessibilityIdentifier("conditionPicker.rounds")
                    }
                } header: {
                    Text("How long")
                } footer: {
                    Text("A round is 6 seconds; 10 rounds is a minute. It drops off by itself when its rounds run out.")
                }
                .onChange(of: lastsUntilRemoved) { lengthChosen = true }
                .onChange(of: rounds) { lengthChosen = true }

                ThemedSection {
                    ForEach(BattleCondition.standard) { condition in
                        conditionRow(condition, creature: creature, canEdit: false)
                    }
                } header: {
                    Text("Conditions")
                }

                ThemedSection {
                    ForEach(custom) { condition in
                        conditionRow(condition, creature: creature, canEdit: true)
                    }
                    Button {
                        editing = ConditionEdit(condition: .newCustom(), isNew: true)
                    } label: {
                        Label("New condition", systemImage: "plus.circle")
                    }
                    .accessibilityIdentifier("conditionPicker.new")
                } header: {
                    Text("Your conditions")
                } footer: {
                    Text("Conditions you make are saved to this campaign, ready for any fight.")
                }
            }
            .navigationTitle("Status effect for \(combatant.name)")
            .parchmentScreen()
            .navigationBarTitleDisplayMode(.inline)
            .disabled(isSaving)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel", systemImage: "xmark") { dismiss() }
                        .accessibilityIdentifier("conditionPicker.cancel")
                }
            }
            .sheet(item: $editing) { edit in
                CustomConditionEditor(code: code, condition: edit.condition, isNew: edit.isNew)
                    .dialogHost()
            }
        }
        .centredSheet()
    }

    private func conditionRow(_ condition: BattleCondition, creature: Creature?, canEdit: Bool) -> some View {
        let immune = creature?.isImmune(toCondition: condition.name) ?? false
        let has = combatant.conditions.contains { $0.condition.id == condition.id }
        return HStack(alignment: .top, spacing: 10) {
            Button {
                pick(condition, immune: immune)
            } label: {
                VStack(alignment: .leading, spacing: 3) {
                    HStack {
                        Text(condition.name).font(.serifBold(.body))
                        if has {
                            Text("(has it: starts over)").font(.serif(.caption)).foregroundStyle(Theme.inkSoft)
                        }
                    }
                    if !condition.details.isEmpty {
                        Text(condition.details).font(.serif(.caption)).foregroundStyle(Theme.inkSoft)
                    }
                    let effects = condition.effects.summary
                    if !effects.isEmpty {
                        Text(effects.joined(separator: " · ")).font(.serif(.caption)).foregroundStyle(Theme.crimson)
                    }
                    if let rounds = condition.defaultRounds {
                        Text("Usually lasts \(rounds) round\(rounds == 1 ? "" : "s")").font(.serif(.caption)).foregroundStyle(Theme.inkSoft)
                    }
                    if immune {
                        Label("Immune, says its stat block", systemImage: "shield.slash")
                            .font(.serif(.caption))
                            .foregroundStyle(Theme.crimson)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("conditionPicker.condition.\(condition.name)")
            if canEdit {
                Button {
                    editing = ConditionEdit(condition: condition, isNew: false)
                } label: {
                    Image(systemName: "pencil")
                }
                .buttonStyle(.borderless)
                .accessibilityLabel("Edit \(condition.name)")
                .accessibilityIdentifier("conditionPicker.edit.\(condition.name)")
            }
        }
    }

    /// The length picked here, or the condition's own when the DM didn't pick one.
    private func length(for condition: BattleCondition) -> Int? {
        if !lengthChosen, let usual = condition.defaultRounds { return usual }
        return lastsUntilRemoved ? nil : rounds
    }

    private func pick(_ condition: BattleCondition, immune: Bool) {
        guard immune else {
            give(condition)
            return
        }
        dialogs.present(ThemedDialog(
            title: "\(combatant.name) is immune",
            message: "Its stat block says it can't be \(condition.name.lowercased()). Give it anyway?",
            systemImage: "shield.slash",
            buttons: [DialogButton(title: "Give it anyway", role: .primary, identifier: "conditionPicker.anyway") {
                give(condition)
            }],
            identifier: "conditionPicker.immuneDialog"
        ))
    }

    private func give(_ condition: BattleCondition) {
        guard let creature = combatant.creature else { return }
        isSaving = true
        Task {
            defer { isSaving = false }
            do {
                _ = try await model.campaigns.addCondition(condition, rounds: length(for: condition), to: creature.id,
                                                           inCampaign: code)
                dismiss()
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }
}

/// Makes or changes one of the DM's own conditions: its name, what it means, and what it does.
struct CustomConditionEditor: View {
    let code: String
    let isNew: Bool

    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dialogs) private var dialogs
    @State private var draft: BattleCondition
    @State private var hasLength: Bool
    @State private var errorMessage: String?
    @State private var isSaving = false

    init(code: String, condition: BattleCondition, isNew: Bool) {
        self.code = code
        self.isNew = isNew
        _draft = State(initialValue: condition)
        _hasLength = State(initialValue: condition.defaultRounds != nil)
    }

    var body: some View {
        NavigationStack {
            Form {
                if let errorMessage {
                    ThemedSection {
                        Text(errorMessage)
                            .foregroundStyle(Theme.crimson)
                            .accessibilityIdentifier("conditionEditor.error")
                    }
                }
                ThemedSection("Condition") {
                    TextField("Name", text: $draft.name, prompt: Text("Webbed"))
                        .accessibilityIdentifier("conditionEditor.name")
                    TextField("What it means", text: $draft.details, prompt: Text("Stuck in sticky webs until it breaks free."),
                              axis: .vertical)
                        .lineLimit(2...6)
                        .accessibilityIdentifier("conditionEditor.details")
                }
                ThemedSection {
                    Picker("Its attacks", selection: $draft.effects.attackMode) {
                        Text("No change").tag(RollMode.normal)
                        Text("Advantage").tag(RollMode.advantage)
                        Text("Disadvantage").tag(RollMode.disadvantage)
                    }
                    .accessibilityIdentifier("conditionEditor.attacks")
                    Stepper("AC change: \(AbilityScores.signed(draft.effects.armorClassChange))",
                            value: $draft.effects.armorClassChange, in: BattleCondition.armorClassRange)
                        .accessibilityIdentifier("conditionEditor.ac")
                    Toggle("Speed 0", isOn: $draft.effects.speedZero)
                        .accessibilityIdentifier("conditionEditor.speed")
                    Toggle("Can't take actions", isOn: $draft.effects.cantAct)
                        .accessibilityIdentifier("conditionEditor.cantAct")
                } header: {
                    Text("What it does")
                } footer: {
                    Text("Advantage or disadvantage is picked for you when the creature attacks; you can still change it.")
                }
                ThemedSection {
                    Toggle("Lasts a set number of rounds", isOn: $hasLength)
                        .accessibilityIdentifier("conditionEditor.hasLength")
                    if hasLength {
                        let rounds = draft.defaultRounds ?? 1
                        Stepper("Usually \(rounds) round\(rounds == 1 ? "" : "s")",
                                value: Binding(get: { draft.defaultRounds ?? 1 }, set: { draft.defaultRounds = $0 }),
                                in: BattleCondition.roundsRange)
                            .accessibilityIdentifier("conditionEditor.rounds")
                    }
                } header: {
                    Text("How long")
                }
                if !isNew {
                    ThemedSection {
                        Button("Delete condition", role: .destructive) { confirmDelete() }
                            .accessibilityIdentifier("conditionEditor.delete")
                    } footer: {
                        Text("Creatures that already have it keep it until it runs out or you remove it.")
                    }
                }
            }
            .navigationTitle(isNew ? "New condition" : "Edit \(draft.name)")
            .parchmentScreen()
            .navigationBarTitleDisplayMode(.inline)
            .disabled(isSaving)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel", systemImage: "xmark") { dismiss() }
                        .accessibilityIdentifier("conditionEditor.cancel")
                }
                ToolbarItem(placement: .pinnedConfirmation) {
                    Button(isNew ? "Add" : "Save", systemImage: isNew ? "plus" : "checkmark") { save() }
                        .accessibilityIdentifier("conditionEditor.save")
                }
            }
        }
        .centredSheet()
    }

    private func save() {
        var condition = draft
        condition.defaultRounds = hasLength ? (draft.defaultRounds ?? 1) : nil
        isSaving = true
        Task {
            defer { isSaving = false }
            do {
                _ = try await model.campaigns.saveCustomCondition(condition, inCampaign: code)
                dismiss()
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }

    private func confirmDelete() {
        dialogs.present(ThemedDialog(
            title: "Delete \(draft.name)?",
            message: "It won't be offered any more in this campaign.",
            systemImage: "trash",
            buttons: [DialogButton(title: "Delete condition", role: .destructive, identifier: "conditionEditor.confirmDelete") {
                isSaving = true
                Task {
                    defer { isSaving = false }
                    do {
                        _ = try await model.campaigns.deleteCustomCondition(draft.id, inCampaign: code)
                        dismiss()
                    } catch {
                        errorMessage = error.localizedDescription
                    }
                }
            }],
            identifier: "conditionEditor.deleteDialog"
        ))
    }
}

/// A row of circles, one per use: filled for each use left, empty for each spent. With `canGiveBack`, tapping an
/// empty one gives a use back.
struct UsePips: View {
    let name: String
    let left: Int
    let limit: Int
    var canGiveBack = false
    let giveBack: () -> Void

    var body: some View {
        HStack(spacing: 6) {
            ForEach(0..<max(0, limit), id: \.self) { index in
                let full = index < left
                Button(action: giveBack) {
                    Image(systemName: full ? "circle.fill" : "circle")
                        .font(.body)
                        .foregroundStyle(full ? Theme.crimson : Theme.inkSoft)
                        .frame(minWidth: 28, minHeight: 28)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.borderless)
                .disabled(full || !canGiveBack)
                .accessibilityHidden(true)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(name): \(left) of \(limit) uses left")
        .accessibilityIdentifier("uses.pips.\(name)")
        .accessibilityAction(named: Text("Give back a use")) { if canGiveBack && left < limit { giveBack() } }
    }
}
