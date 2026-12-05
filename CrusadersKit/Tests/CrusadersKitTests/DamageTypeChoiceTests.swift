import XCTest
@testable import CrusadersKit

/// The damage type drop-down in the creature and mount attack form.
final class DamageTypeChoiceTests: XCTestCase {
    func testOffersThe13DamageTypesOfThe5eRulesAndCrusadersOwnAlphabetically() {
        XCTAssertEqual(DamageTypeChoice.all.map(\.rawValue),
                       ["acid", "aqua", "bludgeoning", "botanic", "cold", "demonic", "divine", "fire", "force",
                        "lightning", "necrotic", "piercing", "poison", "psychic", "radiant", "rock", "slashing",
                        "thunder", "wind"])
        XCTAssertEqual(DamageTypeChoice.all.map(\.title).first, "Acid")
        XCTAssertEqual(DamageType.rules.count, 13)
        XCTAssertEqual(DamageType.houseRules.map(\.title), ["Aqua", "Botanic", "Demonic", "Divine", "Rock", "Wind"])
    }

    /// Spino asked for fire, botanic, aqua, wind, divine, demonic and rock: fire was already a 5e type, so each
    /// is in the list exactly once.
    func testEachOfSpinosTypesIsListedOnce() {
        let titles = DamageTypeChoice.all.map(\.title)
        for wanted in ["Fire", "Botanic", "Aqua", "Wind", "Divine", "Demonic", "Rock"] {
            XCTAssertEqual(titles.filter { $0 == wanted }.count, 1, wanted)
        }
        XCTAssertEqual(Set(titles).count, titles.count)
    }

    func testHouseTypesWrittenByHandAreRecognised() {
        XCTAssertEqual(DamageTypeChoice.selection(for: "Divine"), "divine")
        XCTAssertEqual(DamageTypeChoice.selection(for: " AQUA damage"), "aqua")
        XCTAssertNil(DamageTypeChoice.handWritten("Rock"))
    }

    func testHouseTypesStillWriteTheAttackLineAndSurviveSaving() throws {
        let roll = CreatureActionRoll(kind: .attack, attackBonus: 4, attackAbility: .str, damage: "2d6",
                                      damageType: DamageType.botanic.rawValue)
        let line = CreatureFeature(name: "Vine Lash", description: "").withRoll(roll).description
        XCTAssertTrue(line.contains("botanic damage"), line)
        let weapon = WeaponStats(damage: "1d8", damageType: .wind)
        let decoded = try JSONDecoder().decode(WeaponStats.self, from: JSONEncoder().encode(weapon))
        XCTAssertEqual(decoded.damageType, .wind)
    }

    func testHouseTypesPlayTheSoundOfASimilar5eType() {
        let board = SoundBoard.standard(available: ["damage-radiant", "damage-wind"])
        XCTAssertEqual(board.mainSound(for: .init(action: .attack, name: "Smite", actor: "Paladin", damageType: .divine)),
                       "damage-radiant")
        XCTAssertEqual(board.mainSound(for: .init(action: .attack, name: "Gust", actor: "Djinni", damageType: .wind)),
                       "damage-wind", "a type's own sound wins once there is one")
        XCTAssertEqual(DamageType.rules.compactMap(\.soundStandIn), [])
        for type in DamageType.houseRules {
            XCTAssertTrue(DamageType.rules.contains(try XCTUnwrap(type.soundStandIn)), type.rawValue)
        }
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
