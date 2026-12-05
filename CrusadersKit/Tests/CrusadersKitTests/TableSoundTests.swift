import XCTest
@testable import CrusadersKit

/// The built-in sounds the app ships, read from the manifest scripts/sounds/generate.py writes.
private let builtInSounds: Set<String> = {
    let manifest = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent("Crusaders/Resources/Sounds/sounds.json")
    struct Manifest: Decodable { struct Entry: Decodable { let name: String }; let sounds: [Entry] }
    guard let data = try? Data(contentsOf: manifest),
          let decoded = try? JSONDecoder().decode(Manifest.self, from: data) else { return [] }
    return Set(decoded.sounds.map(\.name))
}()

final class SoundCueTests: XCTestCase {
    func testReadsAnAttackRollFromTheChat() throws {
        let attack = AttackOption(id: "a", name: "Longbow", attackBonus: 5, damage: DamageDice(count: 1, sides: 8, bonus: 3),
                                  damageType: "piercing")
        let text = attack.roll(using: .sequence([12, 6])).chatText(characterName: "Thalia", ammoName: "Arrows", ammoLeft: 19)
        let cue = try XCTUnwrap(SoundCue(chatText: text))
        XCTAssertEqual(cue, SoundCue(action: .attack, name: "Longbow", actor: "Thalia", damageType: .piercing))
    }

    func testCriticalsAndNaturalOnes() throws {
        let attack = AttackOption(id: "a", name: "Greatsword", attackBonus: 5, damage: DamageDice(count: 2, sides: 6, bonus: 3),
                                  damageType: "slashing")
        let critical = attack.roll(using: .sequence([20, 1, 2, 3, 4])).chatText(characterName: "Bo")
        XCTAssertEqual(SoundCue(chatText: critical)?.outcome, .critical)
        let fumble = attack.roll(using: .sequence([1])).chatText(characterName: "Bo")
        XCTAssertEqual(SoundCue(chatText: fumble)?.outcome, .fumble)
        XCTAssertNil(SoundCue(chatText: fumble)?.damageType, "A miss rolls no damage")
    }

    func testReadsASpellWithItsSlotAndDamage() throws {
        let wizard = CharacterSheet(character: PlayerCharacter(
            name: "Mira", race: "", characterClass: "", level: 5, classID: "wizard",
            baseAbilityScores: AbilityScores(str: 10, dex: 10, con: 10, int: 16, wis: 10, cha: 10)))
        let fireball = try XCTUnwrap(RulesCatalog.srd.spell(id: "fireball"))
        let text = wizard.cast(fireball, slotLevel: 3).roll(using: .sequence(Array(repeating: 3, count: 8)))
            .chatText(characterName: "Mira", slotsLeft: 1)
        XCTAssertTrue(text.hasPrefix("✨ Mira casts Fireball (3rd-level slot, 1 left)"))
        XCTAssertEqual(SoundCue(chatText: text), SoundCue(action: .spell, name: "Fireball", actor: "Mira", damageType: .fire))
    }

    func testHealingSpell() {
        let cue = SoundCue(chatText: "✨ Brother Tam casts Cure Wounds (2nd-level slot, 1 left)\nHealing: 12 HP (2d8: [5, 4] + 3)")
        XCTAssertEqual(cue?.name, "Cure Wounds")
        XCTAssertEqual(cue?.isHealing, true)
        XCTAssertNil(cue?.damageType)
    }

    func testAbilitiesTakeTheirDamageTypeFromTheDetail() throws {
        let breath = CharacterResource(name: "Breath Weapon", uses: 2, recharge: "Long Rest", detail: "DC 12 Dex, 1d10 Acid")
        let cue = try XCTUnwrap(SoundCue(chatText: breath.useText(characterName: "Ominakna Thirke", remaining: 1, roller: .sequence([7]))))
        XCTAssertEqual(cue, SoundCue(action: .ability, name: "Breath Weapon", actor: "Ominakna Thirke", damageType: .acid))
        let points = CharacterResource(name: "Sorcery Points", uses: 4)
        let plain = try XCTUnwrap(SoundCue(chatText: points.useText(characterName: "Omi", remaining: 3, roller: .sequence([1]))))
        XCTAssertEqual(plain.name, "Sorcery Points")
        XCTAssertNil(plain.damageType)
    }

    func testOrdinaryMessagesAreNotCues() {
        XCTAssertNil(SoundCue(chatText: "Anyone got a torch?"))
        XCTAssertNil(SoundCue(chatText: "🎲 Bo rolls initiative: 14 (d20: 12 + 2)"))
        XCTAssertNil(SoundCue(chatText: "✨ nobody here"))
        XCTAssertNil(SoundCue(chatText: ""))
    }
}

final class SoundBoardTests: XCTestCase {
    private let board = SoundBoard(
        available: ["spell-ray-of-frost", "attack-dagger", "ability-breath-weapon-acid", "damage-fire", "damage-cold",
                    "school-enchantment", "generic-spell", "generic-attack", "generic-ability", "generic-healing",
                    "stinger-critical", "stinger-fumble"],
        schoolOfSpell: { $0 == "charm-person" ? "Enchantment" : nil })

    func testSlugsMatchSRDSpellIDs() {
        XCTAssertEqual(SoundBoard.slug("Dragon's Breath"), "dragons-breath")
        XCTAssertEqual(SoundBoard.slug("Ray of Frost"), "ray-of-frost")
        XCTAssertEqual(SoundBoard.slug("  Tasha’s Hideous Laughter! "), "tashas-hideous-laughter")
        XCTAssertEqual(SoundBoard.slug("Longsword, +1"), "longsword-1")
        for spell in RulesCatalog.srd.spells {
            XCTAssertEqual(SoundBoard.slug(spell.name), spell.id, spell.name)
        }
    }

    func testTheMostSpecificSoundWins() {
        XCTAssertEqual(board.sounds(for: .init(action: .spell, name: "Ray of Frost", actor: "Omi", damageType: .cold)),
                       ["spell-ray-of-frost"])
        XCTAssertEqual(board.sounds(for: .init(action: .attack, name: "Ray of Frost", actor: "Omi", damageType: .cold)),
                       ["spell-ray-of-frost"], "Imported sheets list attack cantrips as attacks")
        XCTAssertEqual(board.sounds(for: .init(action: .ability, name: "Breath Weapon", actor: "Omi", damageType: .acid)),
                       ["ability-breath-weapon-acid"])
        XCTAssertEqual(board.sounds(for: .init(action: .ability, name: "Breath Weapon", actor: "Rex", damageType: .fire)),
                       ["damage-fire"], "Another dragonborn's fire breath doesn't get the acid sound")
    }

    func testFallbacks() {
        XCTAssertEqual(board.mainSound(for: .init(action: .spell, name: "Fireball", actor: "Mira", damageType: .fire)), "damage-fire")
        XCTAssertEqual(board.mainSound(for: .init(action: .spell, name: "Charm Person", actor: "Mira")), "school-enchantment")
        XCTAssertEqual(board.mainSound(for: .init(action: .spell, name: "Cure Wounds", actor: "Tam", isHealing: true)), "generic-healing")
        XCTAssertEqual(board.mainSound(for: .init(action: .spell, name: "Homebrew", actor: "Mira")), "generic-spell")
        XCTAssertEqual(board.mainSound(for: .init(action: .attack, name: "Claw", actor: "Wolf", damageType: .thunder)), "generic-attack")
        XCTAssertEqual(board.mainSound(for: .init(action: .ability, name: "Second Wind", actor: "Bo")), "generic-ability")
    }

    func testStingersLayerOnTop() {
        XCTAssertEqual(board.sounds(for: .init(action: .attack, name: "Dagger", actor: "Omi", damageType: .piercing, outcome: .critical)),
                       ["attack-dagger", "stinger-critical"])
        XCTAssertEqual(board.sounds(for: .init(action: .attack, name: "Dagger", actor: "Omi", outcome: .fumble)),
                       ["attack-dagger", "stinger-fumble"])
    }

    func testTheDMsChoiceWins() {
        var board = board
        board.overrides["spell-ray-of-frost"] = "custom-1234"
        XCTAssertEqual(board.mainSound(for: .init(action: .spell, name: "Ray of Frost", actor: "Omi")), "custom-1234")
    }

    func testEveryOneOfOminaknasSpellsAttacksAndAbilitiesHasItsOwnSound() throws {
        XCTAssertFalse(builtInSounds.isEmpty, "Crusaders/Resources/Sounds/sounds.json should list the built-in sounds")
        let url = try XCTUnwrap(Bundle.module.url(forResource: "ddb-ominakna-thirke-2024", withExtension: "pdf", subdirectory: "Fixtures"))
        let sheet = try DDBSheetParser.parse(pdf: Data(contentsOf: url)).sheet
        let board = SoundBoard.standard(available: builtInSounds)
        let fallbacks = ["damage-", "school-", "generic-"]
        func isOwn(_ name: String?) -> Bool { name.map { n in !fallbacks.contains { n.hasPrefix($0) } } ?? false }

        for spell in sheet.spells {
            XCTAssertTrue(isOwn(board.mainSound(for: .init(action: .spell, name: spell.name, actor: "Ominakna Thirke"))), spell.name)
        }
        for attack in sheet.attacks {
            let type = attack.damageType.flatMap { DamageType(rawValue: $0.lowercased()) }
            XCTAssertTrue(isOwn(board.mainSound(for: .init(action: .attack, name: attack.name, actor: "Ominakna Thirke", damageType: type))),
                          attack.name)
        }
        for resource in sheet.resources {
            let cue = SoundCue(chatText: CharacterResource(name: resource.name, uses: resource.uses, recharge: resource.recharge,
                                                            detail: resource.detailText)
                .useText(characterName: "Ominakna Thirke", remaining: 0, roller: .sequence([1])))
            XCTAssertTrue(isOwn(cue.flatMap(board.mainSound(for:))), resource.name)
        }
    }

    func testHouseDamageTypesPlayTheirOwnBuiltInSound() {
        let board = SoundBoard.standard(available: builtInSounds)
        for type in DamageType.houseRules {
            XCTAssertEqual(board.mainSound(for: .init(action: .attack, name: "Mystery Strike", actor: "Someone", damageType: type)),
                           "damage-\(type.rawValue)", type.rawValue)
        }
    }

    func testEveryDamageTypeAndSchoolHasAFallback() {
        XCTAssertFalse(builtInSounds.isEmpty)
        for type in DamageType.allCases where type != .none {
            // Every damage type, Crusaders' own included, has a sound of its own: no borrowed 5e sounds.
            XCTAssertTrue(builtInSounds.contains("damage-\(type.rawValue)"), type.rawValue)
        }
        for school in Set(RulesCatalog.srd.spells.map(\.school)) {
            XCTAssertTrue(builtInSounds.contains("school-\(SoundBoard.slug(school))"), school)
        }
        for name in ["generic-spell", "generic-attack", "generic-ability", "generic-healing", "stinger-critical", "stinger-fumble"] {
            XCTAssertTrue(builtInSounds.contains(name), name)
        }
    }
}

final class TableSoundWatcherTests: XCTestCase {
    private func message(_ text: String, at date: Date = Date(), channel: ChatChannel = .party,
                         narration: Bool = false) -> ChatMessage {
        ChatMessage(channel: channel, senderID: "p", senderName: "P", text: text, isNarration: narration, sentAt: date)
    }

    func testOnlyRollsAfterTheFirstCheckPlayOnce() {
        var watcher = TableSoundWatcher()
        let old = message("⚔️ Bo attacks with Dagger")
        XCTAssertEqual(watcher.newCues(in: [old]), [], "What's already in the chat never plays")
        let new = message("⚔️ Bo attacks with Whip\nTo hit: 9 (d20: 8 + 1)")
        XCTAssertEqual(watcher.newCues(in: [old, new]).map(\.name), ["Whip"])
        XCTAssertEqual(watcher.newCues(in: [old, new]), [], "Each roll plays once")
    }

    func testSkipsChatterNarrationWhispersAndStaleRolls() {
        var watcher = TableSoundWatcher()
        _ = watcher.newCues(in: [])
        let now = Date()
        let messages = [
            message("Nice hit!"),
            message("⚔️ The wind attacks with Gust", narration: true),
            message("⚔️ Bo attacks with Dagger", channel: .whisper(playerID: "p")),
            message("⚔️ Bo attacks with Spear", at: now.addingTimeInterval(-600)),
            message("✨ Omi casts Sleep (1st-level slot, 3 left)", at: now)
        ]
        XCTAssertEqual(watcher.newCues(in: messages, now: now).map(\.name), ["Sleep"])
    }

    func testABurstPlaysOnlyTheLatestFew() {
        var watcher = TableSoundWatcher()
        _ = watcher.newCues(in: [])
        let burst = (1...6).map { message("⚔️ Goblin \($0) attacks with Scimitar") }
        XCTAssertEqual(watcher.newCues(in: burst).map(\.actor), ["Goblin 4", "Goblin 5", "Goblin 6"])
    }
}
