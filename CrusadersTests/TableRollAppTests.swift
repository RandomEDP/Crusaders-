import XCTest
import CrusadersKit
@testable import Crusaders

/// Rolling with real dice: the prompt asks what each action rolls, and the typed numbers drive the same
/// attack, spell, ability, potion and level-up code as an in-app roll.
@MainActor
final class TableRollAppTests: XCTestCase {
    private func makeModel(roller: DiceRoller = .random) -> AppModel {
        AppModel(campaigns: CampaignManager(directory: InMemoryCampaignDirectory(), persistence: InMemoryCampaignPersistence()),
                 chat: CampaignChat(service: InMemoryChatService()), diceRoller: roller)
    }

    private func hero(_ model: AppModel, classID: String = "fighter", rolledHitPoints: Bool = false) throws -> PlayerCharacter {
        var draft = CharacterDraft.starter(catalog: model.rules)
        draft.name = "Thalia"
        draft.selectClass(classID, catalog: model.rules)
        if rolledHitPoints { draft.selectHitPointMethod(.rolled, catalog: model.rules) }
        return try model.createCharacter(from: draft)
    }

    private let club = AttackOption(id: "club", name: "Club", attackBonus: 3,
                                    damage: DamageDice(count: 1, sides: 4, bonus: 1), damageType: "bludgeoning")

    /// Types these numbers into a session for `dice`, one throw at a time.
    private func typed(_ throwsTyped: [[Int]], for dice: @escaping (DiceRoller) -> Void) throws -> DiceRoller {
        let session = TableRollSession(dice)
        for numbers in throwsTyped {
            XCTAssertTrue(session.answer(numbers), "\(numbers) for \(String(describing: session.next))")
        }
        XCTAssertTrue(session.isComplete)
        return session.makeRoller()
    }

    func testAnAttackRolledWithRealDiceUsesTheTypedNumbers() async throws {
        let model = makeModel(roller: .sequence([1]))
        let thalia = try hero(model)
        let dice = model.attackDice(club, characterID: thalia.id)
        XCTAssertEqual(TableRollSession.plannedRequests(for: dice).map(\.shorthand), ["1d20 + 3", "1d4 + 1"])

        let roller = try typed([[15], [3]], for: dice)
        let outcome = try await model.rollAttack(club, characterID: thalia.id, roller: roller)
        XCTAssertEqual(outcome.text, """
            ⚔️ Thalia attacks with Club
            To hit: 18 (d20: 15 + 3)
            Damage: 4 bludgeoning (1d4: rolled 3 + 1)
            🎲 Rolled at the table
            """)
    }

    func testInAppRollsStillUseTheModelsDice() async throws {
        let model = makeModel(roller: .sequence([15, 3]))
        let thalia = try hero(model)
        let outcome = try await model.rollAttack(club, characterID: thalia.id)
        XCTAssertTrue(outcome.text.contains("To hit: 18 (d20: 15 + 3)"))
        XCTAssertTrue(outcome.text.contains("(1d4: [3] + 1)"))
        XCTAssertFalse(outcome.text.contains("Rolled at the table"))
    }

    func testASpellCastWithRealDice() async throws {
        let model = makeModel()
        let aria = try hero(model, classID: "wizard")
        model.toggleSpell("fire-bolt", for: aria.id)
        let fireBolt = try XCTUnwrap(model.rules.spells(ids: ["fire-bolt"]).first)
        let cast = try XCTUnwrap(model.spellCast(fireBolt, slotLevel: nil, characterID: aria.id))
        let roller = try typed([[20], [17]], for: { _ = cast.roll(using: $0) })
        let outcome = try await model.castSpell(fireBolt, slotLevel: nil, characterID: aria.id, roller: roller)
        XCTAssertTrue(outcome.text.contains("Critical hit!"))
        XCTAssertTrue(outcome.text.contains("Damage: 17 fire (2d10: rolled 17)"), outcome.text)
        XCTAssertTrue(outcome.text.hasSuffix("🎲 Rolled at the table"))
    }

    func testAbilityAndPotionDiceAreFoundBeforeAnythingIsSpent() throws {
        let model = makeModel()
        let omi = try hero(model)
        let breath = CharacterResource(name: "Breath Weapon", uses: 1, detail: "DC 12 Dex, 1d10 Acid")
        model.updateCharacter(omi.id) { $0.resources = [breath] }

        let abilityDice = TableRollSession.plannedRequests(for: model.abilityDice(breath.id, characterID: omi.id))
        XCTAssertEqual(abilityDice.map(\.purpose), ["Breath Weapon"])
        XCTAssertEqual(abilityDice.map(\.shorthand), ["1d10"])
        XCTAssertEqual(model.character(id: omi.id)?.resources.first?.remaining, 1, "Asking what to roll spends nothing")

        let potion = TableRollSession.plannedRequests(for: model.potionDice("potion-of-healing", named: "Potion of healing"))
        XCTAssertEqual(potion.map(\.shorthand), ["2d4 + 2"])
        XCTAssertTrue(TableRollSession.needsNoDice(model.potionDice("potion-of-flying", named: "Potion of flying")))
    }

    func testLevellingUpWithRolledHitPointsAsksForEachNewHitDie() throws {
        let model = makeModel()
        let rolled = try hero(model, rolledHitPoints: true)
        let dice = model.experienceDice(900, to: rolled.id)
        XCTAssertEqual(TableRollSession.plannedRequests(for: dice).map(\.purpose), ["Level 2 hit points", "Level 3 hit points"])
        XCTAssertEqual(model.character(id: rolled.id)?.level, 1, "Asking what to roll changes nothing")

        let roller = try typed([[9], [4]], for: dice)
        try model.addExperience(900, to: rolled.id, roller: roller)
        XCTAssertEqual(model.character(id: rolled.id)?.hitPointRolls, [9, 4])

        let fixed = try hero(model)
        XCTAssertTrue(TableRollSession.needsNoDice(model.experienceDice(900, to: fixed.id)))
    }

    // MARK: The prompt

    func testThePromptIsSkippedWhenNothingIsRolled() async {
        let presenter = DialogPresenter()
        let choice = await presenter.rollDice("Glare") { _ in }
        guard case .inApp = choice else { return XCTFail("Expected an in-app roll") }
        XCTAssertNil(presenter.current)
    }

    func testThePromptWalksThroughRealDice() async throws {
        let presenter = DialogPresenter()
        let club = self.club
        let pending = Task { await presenter.rollDice("Club") { _ = club.roll(using: $0) } }
        let flow = try await waitForFlow(presenter)
        XCTAssertEqual(flow.stage, .choosing)
        XCTAssertEqual(flow.planned.map(\.purpose), ["To hit", "Damage"])

        flow.rollAtTable()
        XCTAssertEqual(flow.request?.instruction, "Roll 1d20, then add 3.")
        flow.entries = ["25"]
        XCTAssertNil(flow.validNumbers)
        XCTAssertEqual(flow.problem, "A d20 shows 1 to 20.")
        flow.entries = ["20"]
        XCTAssertFalse(flow.isLastThrow)
        flow.next()
        XCTAssertEqual(flow.request?.purpose, "Critical damage")
        XCTAssertEqual(flow.request?.diceText, "2d4")
        flow.entries = ["6"]
        XCTAssertTrue(flow.isLastThrow)
        flow.next()

        let choice = await pending.value
        let roller = try XCTUnwrap(choice?.roller)
        XCTAssertTrue(roller.isAtTable)
        let result = club.roll(using: roller)
        XCTAssertEqual(result.toHit?.total, 23)
        XCTAssertEqual(result.damage?.total, 7)
        XCTAssertNil(presenter.current, "The prompt closes when the last throw is in")
    }

    func testCancellingThePromptRollsNothing() async throws {
        let presenter = DialogPresenter()
        let club = self.club
        let pending = Task { await presenter.rollDice("Club") { _ = club.roll(using: $0) } }
        let flow = try await waitForFlow(presenter)
        flow.rollAtTable()
        flow.back()
        XCTAssertEqual(flow.stage, .choosing, "Back from the first throw returns to the choice")
        presenter.dismissCurrent()
        let choice = await pending.value
        XCTAssertNil(choice)
    }

    func testDialogsShowOneAtATimeAndRunTheChosenButton() {
        let presenter = DialogPresenter()
        var chosen: [String] = []
        var dismissed = 0
        presenter.present(ThemedDialog(title: "First", buttons: [DialogButton(title: "Go") { chosen.append("go") }],
                                       onDismiss: { dismissed += 1 }))
        presenter.present(.notice("Second", message: nil))
        guard case .dialog(let first) = presenter.current else { return XCTFail("First dialog not showing") }
        XCTAssertEqual(first.title, "First")
        presenter.choose(first.buttons[0], in: first)
        XCTAssertEqual(chosen, ["go"])
        XCTAssertEqual(dismissed, 1)
        guard case .dialog(let second) = presenter.current else { return XCTFail("Second dialog not showing") }
        XCTAssertEqual(second.title, "Second")
        XCTAssertNil(second.cancelTitle, "A notice closes with Done")
        presenter.dismissCurrent()
        XCTAssertNil(presenter.current)
    }

    private func waitForFlow(_ presenter: DialogPresenter) async throws -> DiceRollFlow {
        for _ in 0..<100 {
            if case .dice(let flow) = presenter.current { return flow }
            await Task.yield()
        }
        XCTFail("The dice prompt never appeared")
        throw CancellationError()
    }
}
