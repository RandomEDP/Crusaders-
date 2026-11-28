import XCTest
@testable import CrusadersKit

/// Rolling real dice at the table: what the player is told to roll, and how their numbers become the result.
final class DiceRequestTests: XCTestCase {
    func testD20InstructionsShowTheBonusAndWhichDieCounts() {
        let normal = DiceRequest.d20(purpose: "To hit", bonus: 5, mode: .normal)
        XCTAssertEqual(normal.instruction, "Roll 1d20, then add 5.")
        XCTAssertEqual(normal.shorthand, "1d20 + 5")
        XCTAssertTrue(normal.asksEachDie)
        XCTAssertEqual(normal.entryCount, 1)
        XCTAssertEqual(normal.range(ofEntry: 0), 1...20)

        let advantage = DiceRequest.d20(purpose: "To hit", bonus: 5, mode: .advantage)
        XCTAssertEqual(advantage.instruction, "Roll 2d20 and keep the higher, then add 5.")
        XCTAssertEqual(advantage.shorthand, "2d20 (keep the higher) + 5")
        XCTAssertEqual(advantage.entryCount, 2, "Both dice are typed so the app can keep the right one")
        XCTAssertEqual(advantage.result(for: [7, 15]), 20)

        let disadvantage = DiceRequest.d20(purpose: "To hit", bonus: -1, mode: .disadvantage)
        XCTAssertEqual(disadvantage.instruction, "Roll 2d20 and keep the lower, then take away 1.")
        XCTAssertEqual(disadvantage.result(for: [7, 15]), 6)
    }

    func testDamageIsTypedAsOneTotalWithinTheDiceRange() {
        let request = DamageDice(count: 2, sides: 6, bonus: 3).request(purpose: "Damage")
        XCTAssertEqual(request.instruction, "Roll 2d6 and add them up, then add 3.")
        XCTAssertEqual(request.entryHint, "Type what the dice add up to. The app adds the 3.")
        XCTAssertFalse(request.asksEachDie)
        XCTAssertEqual(request.entryCount, 1)
        XCTAssertEqual(request.range(ofEntry: 0), 2...12)
        XCTAssertNil(request.faces(for: [13]), "2d6 can't make 13")
        XCTAssertNil(request.faces(for: [1]))
        XCTAssertEqual(request.faces(for: [9]), [9])
        XCTAssertEqual(request.result(for: [9]), 12)

        let mixed = DamageDice(terms: [.init(count: 1, sides: 8), .init(count: 2, sides: 6)], bonus: 0).request(purpose: "Damage")
        XCTAssertEqual(mixed.diceText, "1d8 + 2d6")
        XCTAssertEqual(mixed.totalRange, 3...20)
        XCTAssertEqual(mixed.instruction, "Roll 1d8 + 2d6 and add them up.")
    }

    func testAbilityScoresAskForEachDieAndDropTheLowest() {
        let request = AbilityRoll.request(purpose: "Ability score 1 of 6")
        XCTAssertEqual(request.instruction, "Roll 4d6 and drop the lowest.")
        XCTAssertEqual(request.entryHint, "Type what each die shows.")
        XCTAssertEqual(request.entryCount, 4)
        XCTAssertNil(request.faces(for: [6, 6, 7, 1]), "A d6 can't show 7")
        XCTAssertNil(request.faces(for: [6, 6, 6]), "Every die is needed")
        XCTAssertEqual(request.result(for: [6, 5, 1, 4]), 15)
    }

    func testDieByDieRollersStillRollEveryDieInTermOrder() {
        let roller = DiceRoller.sequence([3, 4, 5])
        let faces = roller.roll(DiceRequest(purpose: "Damage", terms: [.init(count: 1, sides: 8), .init(count: 2, sides: 6)]))
        XCTAssertEqual(faces, [3, 4, 5])
        XCTAssertFalse(roller.isAtTable)
    }

    func testDiceTypedAtTheTableShowAsRolledTotals() {
        let roller = DiceRoller(isAtTable: true) { _ in [9] }
        let rolled = DamageDice(count: 2, sides: 6, bonus: 3).roll(using: roller)
        XCTAssertEqual(rolled.total, 12)
        XCTAssertEqual(rolled.breakdown, "2d6: rolled 9 + 3")
    }

    func testFlatDamageRollsNothing() {
        var asked: [DiceRequest] = []
        let roller = DiceRoller(isAtTable: true) { asked.append($0); return [1] }
        let rolled = DamageDice(terms: [], bonus: 1).roll(using: roller)
        XCTAssertEqual(rolled.total, 1)
        XCTAssertTrue(asked.isEmpty, "An unarmed strike's flat 1 needs no dice")
    }
}

final class TableRollSessionTests: XCTestCase {
    private let longbow = AttackOption(id: "bow", name: "Longbow", attackBonus: 5,
                                       damage: DamageDice(count: 1, sides: 8, bonus: 3), damageType: "piercing")

    private func attack(_ mode: RollMode = .normal) -> (DiceRoller) -> Void {
        let longbow = self.longbow
        return { _ = longbow.roll(mode: mode, using: $0) }
    }

    func testAnAttackAsksToHitThenDamage() throws {
        let session = TableRollSession(attack())
        XCTAssertEqual(session.next?.purpose, "To hit")
        XCTAssertEqual(session.next?.instruction, "Roll 1d20, then add 5.")
        XCTAssertFalse(session.answer([21]), "Out of range numbers are refused")
        XCTAssertEqual(session.step, 0)

        XCTAssertTrue(session.answer([12]))
        XCTAssertEqual(session.next?.purpose, "Damage")
        XCTAssertEqual(session.next?.instruction, "Roll 1d8, then add 3.")
        XCTAssertTrue(session.answer([6]))
        XCTAssertTrue(session.isComplete)

        let result = longbow.roll(using: session.makeRoller())
        XCTAssertEqual(result.toHit?.total, 17)
        XCTAssertEqual(result.damage?.total, 9)
        XCTAssertEqual(result.chatText(characterName: "Thirke"),
                       "⚔️ Thirke attacks with Longbow\nTo hit: 17 (d20: 12 + 5)\nDamage: 9 piercing (1d8: rolled 6 + 3)")
    }

    func testANatural20AsksForDoubledDamageDice() {
        let session = TableRollSession(attack())
        session.answer([20])
        XCTAssertEqual(session.next?.purpose, "Critical damage")
        XCTAssertEqual(session.next?.diceText, "2d8")
        XCTAssertEqual(session.next?.range(ofEntry: 0), 2...16)
        session.answer([11])
        let result = longbow.roll(using: session.makeRoller())
        XCTAssertTrue(result.toHit?.isCritical ?? false)
        XCTAssertEqual(result.damage?.total, 14)
    }

    func testANatural1NeedsNoDamageDice() {
        let session = TableRollSession(attack())
        session.answer([1])
        XCTAssertTrue(session.isComplete)
        XCTAssertNil(longbow.roll(using: session.makeRoller()).damage)
    }

    func testAdvantageAsksForBothDice() {
        let session = TableRollSession(attack(.advantage))
        XCTAssertEqual(session.next?.entryCount, 2)
        session.answer([4, 18])
        session.answer([5])
        let result = longbow.roll(mode: .advantage, using: session.makeRoller())
        XCTAssertEqual(result.toHit?.natural, 18)
        XCTAssertEqual(result.toHit?.total, 23)
    }

    func testUndoGoesBackOneThrow() {
        let session = TableRollSession(attack())
        session.answer([20])
        XCTAssertEqual(session.next?.diceText, "2d8")
        session.undo()
        XCTAssertEqual(session.next?.purpose, "To hit")
        session.answer([10])
        XCTAssertEqual(session.next?.diceText, "1d8", "No longer a critical")
    }

    func testPlannedRequestsSummariseTheRoll() {
        let planned = TableRollSession.plannedRequests(for: attack())
        XCTAssertEqual(planned.map(\.shorthand), ["1d20 + 5", "1d8 + 3"])
        XCTAssertEqual(planned.map(\.purpose), ["To hit", "Damage"])
    }

    func testActionsWithoutDiceNeedNoPrompt() {
        let save = AttackOption(id: "x", name: "Glare", attackBonus: nil, saveText: "DC 12", damage: nil, damageType: nil)
        XCTAssertTrue(TableRollSession.needsNoDice { _ = save.roll(using: $0) })
        XCTAssertTrue(TableRollSession(({ _ = save.roll(using: $0) })).isComplete)
        XCTAssertFalse(TableRollSession.needsNoDice(attack()))
    }

    func testPotionsAskForTheirHealing() throws {
        let potion = try XCTUnwrap(PotionEffect.srd("potion-of-healing"))
        let dice: (DiceRoller) -> Void = {
            _ = potion.events(itemName: "Potion of healing", playerID: "p", authorID: "p", round: 0, roller: $0)
        }
        let session = TableRollSession(dice)
        XCTAssertEqual(session.next?.purpose, "Potion of healing: healing")
        XCTAssertEqual(session.next?.instruction, "Roll 2d4 and add them up, then add 2.")
        session.answer([5])
        XCTAssertTrue(session.isComplete)
        let events = potion.events(itemName: "Potion of healing", playerID: "p", authorID: "p", round: 0,
                                   roller: session.makeRoller())
        XCTAssertEqual(events.first?.kind, .healing(amount: 7))
    }

    func testRollingAbilityScoresAtTheTableAsksSixTimes() {
        var probe = CharacterDraft.starter()
        let session = TableRollSession { roller in
            var draft = probe
            draft.rollAbilityScores(roller: roller)
        }
        for index in 0..<6 {
            XCTAssertEqual(session.next?.purpose, "Ability score \(index + 1) of 6")
            XCTAssertTrue(session.answer([6, 5, 4, 1]))
        }
        XCTAssertTrue(session.isComplete)
        probe.rollAbilityScores(roller: session.makeRoller())
        XCTAssertEqual(probe.abilityRolls.map(\.total), Array(repeating: 15, count: 6))
    }

    func testHitPointsAtTheTableAskOneDiePerLevel() {
        var draft = CharacterDraft.starter()
        draft.level = 3
        let start = draft
        let session = TableRollSession { roller in
            var copy = start
            copy.selectHitPointMethod(.rolled, roller: roller)
        }
        XCTAssertEqual(session.next?.purpose, "Level 2 hit points")
        session.answer([1])
        XCTAssertEqual(session.next?.purpose, "Level 3 hit points")
        session.answer([2])
        XCTAssertTrue(session.isComplete)
        draft.selectHitPointMethod(.rolled, roller: session.makeRoller())
        XCTAssertEqual(draft.hitPointRolls, [1, 2])
    }
}
