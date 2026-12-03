import XCTest
import CrusadersKit
@testable import Crusaders

/// The DM (or a mount's controller) taps a creature's saving throw to roll it, with real dice or the app's.
@MainActor
final class CreatureSaveAppTests: XCTestCase {
    private func makeModel() -> AppModel {
        AppModel(campaigns: CampaignManager(directory: InMemoryCampaignDirectory(), persistence: InMemoryCampaignPersistence()),
                 chat: CampaignChat(service: InMemoryChatService()), diceRoller: .random)
    }

    func testTheDMRollsACreaturesSavingThrow() throws {
        let model = makeModel()
        var smilodon = Creature(id: "custom-smilodon", name: "Smilodon", size: .large, type: .beast,
                                abilities: AbilityScores(str: 18, dex: 12, con: 16), challengeRating: 2)
        smilodon.setSaveProficiency(.con, true)
        let con = try XCTUnwrap(smilodon.savingThrowOptions.first { $0.ability == .con })
        XCTAssertEqual(TableRollSession.plannedRequests(for: model.creatureSaveDice(con, mode: .advantage)).map(\.shorthand),
                       ["2d20 (keep the higher) + 5"])
        let text = model.rollCreatureSave(con, by: "Smilodon", mode: .normal, roller: .sequence([9]))
        XCTAssertEqual(text, "🛡️ Smilodon makes a Constitution saving throw\nTotal: 14 (d20: 9 + 5)")
    }

    func testTheKeyboardDoneButtonHasAnIdentifierForTests() {
        XCTAssertEqual(KeyboardDismissal.doneIdentifier, "keyboard.done")
        KeyboardDismissal.shared.start()
        KeyboardDismissal.shared.start() // safe to call twice
    }
}
