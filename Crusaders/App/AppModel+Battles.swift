import Foundation
import CrusadersKit

/// Which half of the battle screen the DM is looking at. Kept in the model, so folding iPhone Duo keeps it.
enum BattlePane: String {
    case battle
    case chat
}

extension AppModel {
    // MARK: Initiative

    /// What the user's character adds to initiative in a campaign: the number printed on an imported sheet,
    /// otherwise their Dexterity modifier. Nil when they have no character there.
    func initiativeBonus(inCampaign code: String) -> Int? {
        guard let campaign = campaigns.campaign(code: code),
              let characterID = campaign.player(id: campaigns.me.id)?.character?.id,
              let character = character(id: characterID) else { return nil }
        if let printed = character.importedSheet?.initiative { return printed }
        return sheet(for: characterID, campaignCode: code)?.initiative
    }

    /// The dice an initiative roll needs, for the dice prompt. Changes nothing.
    func initiativeDice(inCampaign code: String) -> (DiceRoller) -> Void {
        let bonus = initiativeBonus(inCampaign: code) ?? 0
        return { roller in _ = D20Roll.roll(bonus: bonus, mode: .normal, using: roller, purpose: "Initiative") }
    }

    /// Rolls the user's initiative for the fight going on (in the app, or with the real dice typed in),
    /// adds it to the DM's list and posts it in the party chat.
    @discardableResult
    func rollInitiative(inCampaign code: String, roller: DiceRoller? = nil) async throws -> ActionOutcome {
        let roller = roller ?? diceRoller
        let roll = D20Roll.roll(bonus: initiativeBonus(inCampaign: code) ?? 0, mode: .normal, using: roller,
                                purpose: "Initiative")
        let updated = try await campaigns.setInitiative(roll.total, natural: roll.natural, for: campaigns.me.id,
                                                        inCampaign: code)
        let name = updated.player(id: campaigns.me.id).map { $0.character?.name ?? $0.name } ?? campaigns.me.name
        return await post("🎲 \(name) rolls initiative: \(roll.breakdown)", campaign: updated, atTable: roller.isAtTable)
    }

    /// Whether the user should be asked to roll initiative now: a fight is on, they're in the party and
    /// haven't rolled for it.
    func needsInitiative(inCampaign code: String) -> Fight? {
        guard let campaign = campaigns.campaign(code: code), campaign.role(of: campaigns.me.id) == .player,
              let fight = campaign.activeFight,
              fight.waiting.contains(where: { $0.id == campaigns.me.id }) else { return nil }
        return fight
    }

    // MARK: Creatures in a fight

    /// The Library stat block of a creature in a fight, if it's still there.
    func creature(for battleCreature: BattleCreature) -> Creature? {
        creatureLibrary.catalog.creature(id: battleCreature.creatureID)
    }

    /// The dice a creature's attack rolls, for the dice prompt. Changes nothing.
    func creatureAttackDice(_ attack: AttackOption, mode: RollMode) -> (DiceRoller) -> Void {
        { roller in _ = attack.roll(mode: mode, using: roller) }
    }

    /// Rolls a creature's attack for the DM. Nothing is posted: the DM decides whether to share it.
    func rollCreatureAttack(_ attack: AttackOption, by name: String, mode: RollMode = .normal,
                            roller: DiceRoller? = nil) -> String {
        let roller = roller ?? diceRoller
        let text = attack.roll(mode: mode, using: roller).chatText(characterName: name)
        return roller.isAtTable ? text + "\n🎲 Rolled at the table" : text
    }

    /// The die a creature's saving throw rolls, for the dice prompt. Changes nothing.
    func creatureSaveDice(_ save: CreatureSave, mode: RollMode) -> (DiceRoller) -> Void {
        { roller in _ = save.roll(mode: mode, using: roller) }
    }

    /// Rolls a creature's (or mount's) saving throw. Nothing is posted: the caller decides whether to share it.
    func rollCreatureSave(_ save: CreatureSave, by name: String, mode: RollMode = .normal,
                          roller: DiceRoller? = nil) -> String {
        let roller = roller ?? diceRoller
        let text = save.chatText(save.roll(mode: mode, using: roller), by: name)
        return roller.isAtTable ? text + "\n🎲 Rolled at the table" : text
    }

    /// The dice a creature's multiattack rolls, for the dice prompt. Changes nothing.
    func creatureMultiattackDice(_ multiattack: CreatureMultiattack, modes: [RollMode]) -> (DiceRoller) -> Void {
        { roller in _ = multiattack.roll(modes: modes, using: roller) }
    }

    /// Rolls every attack in a creature's multiattack for the DM. Nothing is posted: the DM decides whether to share it.
    func rollCreatureMultiattack(_ multiattack: CreatureMultiattack, by name: String, modes: [RollMode],
                                 roller: DiceRoller? = nil) -> String {
        let roller = roller ?? diceRoller
        let results = multiattack.roll(modes: modes, using: roller)
        let text = CreatureMultiattack.chatText(results, characterName: name, name: multiattack.name)
        return roller.isAtTable ? text + "\n🎲 Rolled at the table" : text
    }

    // MARK: Attacking a target

    /// Everyone in the fight a combatant could attack: the other side first (the party and its allies and mounts for
    /// an enemy, the enemies for an ally or mount), then its own side. Not itself, and not creatures already down.
    func attackTargets(for attacker: Combatant, inCampaign code: String) -> [AttackTarget] {
        guard let campaign = campaigns.campaign(code: code), let fight = campaign.activeFight else { return [] }
        let attackerIsEnemy = Self.isEnemy(attacker)
        var opponents: [AttackTarget] = []
        var friends: [AttackTarget] = []
        for combatant in fight.combatants where combatant.id != attacker.id && !combatant.isDefeated {
            guard let target = attackTarget(combatant, in: campaign) else { continue }
            if Self.isEnemy(combatant) != attackerIsEnemy { opponents.append(target) } else { friends.append(target) }
        }
        let all = opponents + friends
        // Whoever it attacked last comes first.
        if let last = lastAttackTargets[attacker.id], let index = all.firstIndex(where: { $0.id == last }) {
            return [all[index]] + all.enumerated().filter { $0.offset != index }.map(\.element)
        }
        return all
    }

    /// The creatures the party fights (not allies or the party's mounts).
    static func isEnemy(_ combatant: Combatant) -> Bool {
        combatant.isCreature && !combatant.isAlly && !combatant.isMount
    }

    private func attackTarget(_ combatant: Combatant, in campaign: Campaign) -> AttackTarget? {
        if let player = combatant.player {
            // A player's AC and hit points come from their phone's last report.
            let state = campaign.combatState(of: player.id)
            let report = state.lastReport
            return AttackTarget(id: combatant.id, name: combatant.name, kind: .player(player.id),
                                armorClass: report?.armorClass,
                                hitPoints: report.map { state.health(maxHitPoints: $0.maxHitPoints).current },
                                isEnemy: false)
        }
        guard let id = UUID(uuidString: combatant.id), combatant.isCreature else { return nil }
        return AttackTarget(id: combatant.id, name: combatant.name, kind: .creature(id), armorClass: combatant.armorClass,
                            hitPoints: combatant.hitPoints, isEnemy: Self.isEnemy(combatant))
    }

    /// Rolls each attack with its own mode. The same dice, in the same order, as `attacksDice`.
    func rollAttacks(_ attacks: [AttackOption], modes: [RollMode], roller: DiceRoller? = nil) -> [AttackResult] {
        let roller = roller ?? diceRoller
        return attacks.enumerated().map { index, attack in
            attack.roll(mode: modes.indices.contains(index) ? modes[index] : .normal, using: roller)
        }
    }

    /// The dice `rollAttacks` rolls, for the dice prompt. Changes nothing.
    func attacksDice(_ attacks: [AttackOption], modes: [RollMode]) -> (DiceRoller) -> Void {
        { roller in
            for (index, attack) in attacks.enumerated() {
                _ = attack.roll(mode: modes.indices.contains(index) ? modes[index] : .normal, using: roller)
            }
        }
    }

    /// The DM's text (every number, as before) for rolls made with no target.
    func untargetedText(_ results: [AttackResult], by name: String, multiattack: String?, atTable: Bool) -> String {
        let text = multiattack.map { CreatureMultiattack.chatText(results, characterName: name, name: $0) }
            ?? results.map { $0.chatText(characterName: name) }.joined(separator: "\n\n")
        return atTable ? text + "\n🎲 Rolled at the table" : text
    }

    /// Hit or miss against the target for each attack, the words for the party chat (no numbers), and the numbers for
    /// the roller's own screen. `calledHits` are the DM's answers when the target's AC isn't known. `showsArmorClass`
    /// is false on a player's phone (an ally they run), so they don't learn the enemies' AC.
    func describeAttacks(_ results: [AttackResult], by name: String, multiattack: String?, at target: AttackTarget,
                         calledHits: [Bool] = [], atTable: Bool = false, showsArmorClass: Bool = true,
                         pick: (Int) -> Int = { Int.random(in: 0..<max(1, $0)) }) -> TargetedRollReport {
        let described = AttackFlavour.describe(results, attacker: name, target: target.name, armorClass: target.armorClass,
                                               hitPoints: target.hitPoints, calledHits: calledHits, pick: pick)
        var parts: [String] = []
        if let multiattack { parts.append("⚔️ \(name) uses \(multiattack) on \(target.name)") }
        for attack in described {
            var lines = [attack.result.chatText(characterName: name)]
            if let line = AttackFlavour.dungeonMasterLine(attack, target: target.name,
                                                          armorClass: showsArmorClass ? target.armorClass : nil) {
                lines.append(line)
            }
            parts.append(lines.joined(separator: "\n"))
        }
        var text = parts.joined(separator: "\n\n")
        if atTable { text += "\n🎲 Rolled at the table" }
        let flavour = described.compactMap(\.flavour)
        let damage = AttackFlavour.totalDamage(described)
        let type = described.first { $0.outcome?.isHit == true }?.result.attack.damageType
        return TargetedRollReport(text: text, chatText: flavour.isEmpty ? nil : flavour.joined(separator: "\n"),
                                  damage: damage > 0 ? TargetedRollDamage(target: target, amount: damage, damageType: type) : nil)
    }

    /// Deals a targeted roll's damage: to a creature or mount in the fight, or to a player's character.
    func dealDamage(_ damage: TargetedRollDamage, inCampaign code: String) async throws {
        switch damage.target.kind {
        case .creature(let id):
            _ = try await campaigns.changeCreatureHitPoints(id, by: -damage.amount, inCampaign: code)
        case .player(let id):
            let type = damage.damageType.flatMap { DamageTypeChoice.type(in: Self.firstDamageType($0)) } ?? DamageType.none
            _ = try await campaigns.dealDamage(damage.amount, type: type, to: id, inCampaign: code)
        }
        if battleRollTargets[code] == damage { battleRollTargets[code] = nil }
    }

    /// "piercing + poison" → "piercing".
    static func firstDamageType(_ text: String) -> String {
        String(text.split(whereSeparator: { "+,/".contains($0) }).first ?? "").trimmingCharacters(in: .whitespaces)
    }

    /// Shows a creature roll in the box on the battle screen, replacing the last one. `posted` says it was already
    /// described in the party chat; `damage` is what the DM can deal with one tap.
    func showBattleRoll(_ text: String, inCampaign code: String, posted: Bool = false, damage: TargetedRollDamage? = nil) {
        battleRolls[code] = text
        battleRollTargets[code] = damage
        if posted { battleRollsPosted.insert(code) } else { battleRollsPosted.remove(code) }
    }

    /// Empties the roll box.
    func clearBattleRoll(inCampaign code: String) {
        battleRolls[code] = nil
        battleRollTargets[code] = nil
        battleRollsPosted.remove(code)
    }

    /// The mode a combatant's attack rolls use: the one the DM picked for it, else what its status effects suggest.
    func rollMode(for combatant: Combatant) -> RollMode {
        battleRollModes[combatant.id] ?? combatant.attackMode
    }

    /// The mode a combatant's saving throw uses: the one the DM picked for it, else what its conditions suggest.
    func saveMode(for combatant: Combatant, ability: Ability) -> RollMode {
        battleRollModes[combatant.id] ?? combatant.suggestedSaveMode(ability)
    }

    /// The drop-down open on a campaign's battle screen: the one the DM picked, else whoever's turn it is.
    /// Nil when the DM closed it.
    func openCombatant(in fight: Fight, campaign code: String) -> Combatant? {
        if let id = battleFocus[code] {
            return id == Self.noBattleFocus ? nil : fight.combatant(id: id) ?? fight.current
        }
        return fight.current
    }

    /// Opens a combatant's drop-down, or closes it if it's the one open.
    func toggleCombatant(_ id: String, in fight: Fight, campaign code: String) {
        battleFocus[code] = openCombatant(in: fight, campaign: code)?.id == id ? Self.noBattleFocus : id
    }

    /// Stored in `battleFocus` when the DM closed every drop-down.
    static let noBattleFocus = ""

    /// Posts a roll the DM chose to share in the party chat.
    func shareInPartyChat(_ text: String, inCampaign code: String) async -> ActionOutcome {
        await post(text, campaign: campaigns.campaign(code: code))
    }

    // MARK: Screen state

    func battlePane(inCampaign code: String) -> BattlePane {
        battlePanes[code] ?? .battle
    }

    func setBattlePane(_ pane: BattlePane, inCampaign code: String) {
        battlePanes[code] = pane
    }
}

// MARK: - Rests and experience from the table

extension AppModel {
    /// On a player's phone: applies the DM's long rests and XP awards in a campaign to the character, once each.
    /// Returns what happened, e.g. ["Thalia gained 50 XP and reached level 2"], for a notice.
    @discardableResult
    func applyCampaignEvents(inCampaign code: String) -> [String] {
        guard let campaign = campaigns.campaign(code: code),
              let characterID = campaign.player(id: campaigns.me.id)?.character?.id,
              let character = character(id: characterID) else { return [] }
        let pending = campaign.characterEvents(for: campaigns.me.id)
            .filter { !character.appliedCampaignEventIDs.contains($0.id) }
        guard !pending.isEmpty else { return [] }
        let hitDie = rules.characterClass(id: character.classID)?.hitDie ?? 8
        let roller = diceRoller
        var notes: [String] = []
        updateCharacter(characterID) { hero in
            for event in pending {
                switch event.kind {
                case .longRest:
                    hero.rest(long: true)
                    notes.append("\(hero.name) finished a long rest: spell slots, limited uses and half the hit dice are back.")
                case .useGivenBack(let giveBack):
                    hero.apply(giveBack)
                    notes.append("You got back one \(giveBack.name).")
                case .experienceAwarded(let amount, _):
                    let before = hero.level
                    if (try? hero.addExperience(amount)) != nil {
                        hero.rollMissingHitPoints(hitDie: hitDie, roller: roller)
                    }
                    notes.append(hero.level > before
                                 ? "\(hero.name) gained \(amount) XP and reached level \(hero.level)!"
                                 : "\(hero.name) gained \(amount) XP.")
                default:
                    break
                }
                hero.appliedCampaignEventIDs.insert(event.id)
            }
        }
        return notes
    }

    /// A rest from the character sheet. In every campaign the character plays in, it's posted in the party chat (so
    /// everyone sees who rests), and it rests the mounts and allies the DM handed the player. A long rest also
    /// restores the character's hit points there.
    func rest(long: Bool, characterID: PlayerCharacter.ID) async {
        updateCharacter(characterID) { $0.rest(long: long) }
        let name = character(id: characterID)?.name ?? "Someone"
        for campaign in campaigns(playing: characterID) {
            let code = campaign.joinCode
            if long {
                let eventID = UUID()
                // Already applied here, so the campaign's copy of the rest doesn't rest the character twice.
                updateCharacter(characterID) { $0.appliedCampaignEventIDs.insert(eventID) }
                _ = try? await campaigns.restOwnCharacter(inCampaign: code, eventID: eventID)
            } else if !campaign.restableHolders(for: campaigns.me.id).isEmpty {
                // A long rest already rests what they control (see `Campaign.mountReplay` and `creatureUses`).
                _ = try? await campaigns.restCreatures(.shortRest, inCampaign: code)
            }
            let controlled = controlledNames(in: campaign)
            let with = controlled.isEmpty ? "" : " with \(controlled.joined(separator: " and "))"
            _ = await shareInPartyChat("🏕️ \(name) took a \(long ? "long" : "short") rest\(with).", inCampaign: code)
        }
    }

    /// The names of the mounts and allies the DM handed this player in a campaign.
    private func controlledNames(in campaign: Campaign) -> [String] {
        let me = campaigns.me.id
        var names = campaign.mounts.filter { $0.mount.isUsable(by: me) }.map(\.mount.name)
        names += campaign.activeFight?.allies(controlledBy: me).map(\.name) ?? []
        return names
    }

    /// A short or long rest for creatures, NPCs and mounts: the DM's for all of them (`holderID` nil) or one, or a
    /// player's for one they were handed. A player's rest is posted in the party chat.
    @discardableResult
    func restCreatures(_ rest: UsesReset, holderID: String? = nil, name: String? = nil,
                       inCampaign code: String) async throws -> Campaign {
        let campaign = try await campaigns.restCreatures(rest, holderID: holderID, name: name, inCampaign: code)
        guard campaign.role(of: campaigns.me.id) == .player else { return campaign }
        let who = campaign.characterName(of: campaigns.me.id)
        _ = await shareInPartyChat("🏕️ \(who) gave \(name ?? "their mounts and allies") a \(rest == .shortRest ? "short" : "long") rest.",
                                   inCampaign: code)
        return campaign
    }

    /// The dice spending `count` hit dice rolls (each die plus the Constitution modifier), for the dice prompt.
    func hitDiceDice(_ count: Int, characterID: PlayerCharacter.ID) -> (DiceRoller) -> Void {
        let request = hitDiceRequest(count, characterID: characterID)
        return { roller in _ = request.map { roller.roll($0) } }
    }

    private func hitDiceRequest(_ count: Int, characterID: PlayerCharacter.ID) -> DiceRequest? {
        guard count > 0, let sheet = sheet(for: characterID) else { return nil }
        return DiceRequest(purpose: "Hit dice", terms: [.init(count: count, sides: sheet.hitDie)],
                           bonus: count * sheet.modifier(.con))
    }

    /// Spends hit dice on a short rest and heals the character in the campaign by what they roll.
    /// Outside a campaign the dice are still spent and the roll shown.
    func spendHitDice(_ count: Int, characterID: PlayerCharacter.ID, campaignCode: String? = nil,
                      roller: DiceRoller? = nil) async throws -> ActionOutcome {
        guard let character = character(id: characterID),
              let request = hitDiceRequest(count, characterID: characterID) else { throw CharacterError.characterNotFound }
        guard count <= character.hitDiceRemaining else { throw CharacterError.noHitDiceLeft }
        updateCharacter(characterID) { try? $0.spendHitDice(count) }
        let roller = roller ?? diceRoller
        let healed = max(0, roller.roll(request).reduce(0, +) + request.bonus)
        let text = "🏕️ \(character.name) spends \(count) hit \(count == 1 ? "die" : "dice") (\(request.shorthand)) and regains \(healed) HP"
        let campaign = playedCampaign(for: characterID, code: campaignCode)
        if let campaign, healed > 0 {
            _ = try? await campaigns.healWithHitDice(healed, dice: request.shorthand, inCampaign: campaign.joinCode)
        }
        return await post(text, campaign: campaign, atTable: roller.isAtTable)
    }
}


/// Someone in the fight a creature's attack can be aimed at.
struct AttackTarget: Identifiable, Hashable {
    enum Kind: Hashable {
        /// A creature, ally or mount in the fight (its id).
        case creature(UUID)
        /// A player's character (the player's id).
        case player(String)

        var isPlayer: Bool {
            if case .player = self { return true }
            return false
        }
    }

    let id: String
    let name: String
    let kind: Kind
    /// Nil for a player whose phone hasn't reported their AC yet: the DM is asked whether it hits.
    let armorClass: Int?
    let hitPoints: Int?
    /// One of the creatures the party fights.
    let isEnemy: Bool
}

/// The damage a targeted roll did, until the DM deals it or clears the roll.
struct TargetedRollDamage: Hashable {
    let target: AttackTarget
    let amount: Int
    /// e.g. "slashing"
    let damageType: String?
}

/// A creature's attack (or multiattack) against a target.
struct TargetedRollReport: Hashable {
    /// For the roller's own screen: every number, and hit or miss against the target.
    let text: String
    /// For the party chat: words only, no numbers. Nil when there's nothing to describe (a saving-throw attack).
    let chatText: String?
    /// Nil when nothing hit (or the hits did no damage).
    let damage: TargetedRollDamage?
}
