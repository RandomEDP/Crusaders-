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
