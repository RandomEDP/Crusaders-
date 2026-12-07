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

