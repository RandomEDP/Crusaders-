import XCTest
@testable import CrusadersKit

/// The damage type drop-down in the creature and mount attack form.
final class DamageTypeChoiceTests: XCTestCase {
    func testOffersThe13DamageTypesOfThe5eRules() {
        XCTAssertEqual(DamageTypeChoice.all.map(\.rawValue),
                       ["acid", "bludgeoning", "cold", "fire", "force", "lightning", "necrotic", "piercing",
                        "poison", "psychic", "radiant", "slashing", "thunder"])
        XCTAssertEqual(DamageTypeChoice.all.map(\.title).first, "Acid")
    }

    func testTypesWrittenByHandBeforeTheDropDownAreRecognised() {
        XCTAssertEqual(DamageTypeChoice.selection(for: "Fire"), "fire")
        XCTAssertEqual(DamageTypeChoice.selection(for: "  PIERCING "), "piercing")
        XCTAssertEqual(DamageTypeChoice.selection(for: "slashing damage"), "slashing")
        XCTAssertNil(DamageTypeChoice.handWritten("Fire"))
    }

    func testBlankIsNone() {
        XCTAssertEqual(DamageTypeChoice.selection(for: "  "), "")
        XCTAssertNil(DamageTypeChoice.type(in: ""))
        XCTAssertNil(DamageTypeChoice.type(in: "none"), "\"none\" isn't a damage type")
        XCTAssertNil(DamageTypeChoice.handWritten(""))
        XCTAssertEqual(DamageTypeChoice.title(for: ""), "None")
    }

    func testOtherHandWrittenTypesAreKeptAsTheirOwnChoice() {
        XCTAssertEqual(DamageTypeChoice.selection(for: " magical slashing "), "magical slashing")
        XCTAssertEqual(DamageTypeChoice.handWritten("magical slashing"), "magical slashing")
        XCTAssertEqual(DamageTypeChoice.title(for: "magical slashing"), "magical slashing (written)")
        XCTAssertEqual(DamageTypeChoice.title(for: "radiant"), "Radiant")
    }

    func testPickedTypesStillWriteTheAttackLine() {
        let roll = CreatureActionRoll(kind: .attack, attackBonus: 4, attackAbility: .str, damage: "1d6 + 2",
                                      damageType: DamageType.thunder.rawValue)
        let line = CreatureFeature(name: "Slam", description: "").withRoll(roll).description
        XCTAssertTrue(line.contains("thunder damage"), line)
    }
}
