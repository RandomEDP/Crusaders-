import Foundation

/// A player character owned by the signed-in user.
public struct PlayerCharacter: Identifiable, Hashable, Codable, Sendable {
    public static let levelRange = 1...20

    public let id: UUID
    public var name: String
    /// Display name of the race, e.g. "Hill Dwarf".
    public var race: String
    /// Display name of the class, e.g. "Wizard".
    public var characterClass: String
    public var level: Int

    /// SRD ids. Nil for characters made before the character builder existed.
    public var raceID: String?
    public var subraceID: String?
    public var classID: String?
    /// Scores before racial bonuses and level-up improvements.
    public var baseAbilityScores: AbilityScores
    /// Abilities picked for a race's "choose your bonus" rule (Half-Elf).
    public var racialBonusChoices: [Ability]
    /// Points spent from Ability Score Improvements, one entry per point.
    public var improvementPoints: [Ability]
    public var skillProficiencies: Set<Skill>
    public var experiencePoints: Int
    /// Spells the character knows or has prepared.
    public var spellIDs: Set<String>
    /// Whether hit points use the fixed value per level or rolled hit dice.
    public var hitPointMethod: HitPointMethod
    /// Hit die rolls for levels 2, 3, 4… when `hitPointMethod` is `.rolled`. Level 1 always takes the full die.
    public var hitPointRolls: [Int]
    /// e.g. "Criminal"
    public var background: String
    /// e.g. "Chaotic Evil"
    public var alignment: String
    public var languages: [String]
    public var feats: [String]
    public var armorProficiencies: [String]
    public var weaponProficiencies: [String]
    public var toolProficiencies: [String]
    /// Limited uses, such as Sorcery Points or a Breath Weapon.
    public var resources: [CharacterResource]
    /// Backstory and world-building.
    public var lore: CharacterLore
    /// The sheet as printed by another app (D&D Beyond), for imported characters. Nil for characters made here.
    public var importedSheet: ImportedSheet?
    /// Spell slots spent since the last rest, for spell levels 1st to 9th (see `spendSpellSlot`).
    public var spellSlotsUsed: [Int]
    /// A small JPEG portrait the player picked (see `PictureLimits`). Shared with the DM in campaigns.
    public var picture: Data?
    /// What the character has written down in each campaign (maps, creatures, characters, notes), by join code.
    /// Only shown when the character is opened from that campaign.
    public var campaignLibraries: [String: CampaignLibrary]
    /// Hit dice spent on short rests since they last came back (a long rest returns half).
    public var hitDiceUsed: Int = 0
    /// Campaign events already applied to this character (the DM's long rests and XP awards), so each counts once.
    public var appliedCampaignEventIDs: Set<UUID> = []

    public init(
        id: UUID = UUID(),
        name: String,
        race: String,
        characterClass: String,
        level: Int = 1,
        raceID: String? = nil,
        subraceID: String? = nil,
        classID: String? = nil,
        baseAbilityScores: AbilityScores = AbilityScores(),
        racialBonusChoices: [Ability] = [],
        improvementPoints: [Ability] = [],
        skillProficiencies: Set<Skill> = [],
        experiencePoints: Int? = nil,
        spellIDs: Set<String> = [],
        hitPointMethod: HitPointMethod = .fixed,
        hitPointRolls: [Int] = [],
        background: String = "",
        alignment: String = "",
        languages: [String] = [],
        feats: [String] = [],
        armorProficiencies: [String] = [],
        weaponProficiencies: [String] = [],
        toolProficiencies: [String] = [],
        resources: [CharacterResource] = [],
        lore: CharacterLore = CharacterLore(),
        importedSheet: ImportedSheet? = nil,
        spellSlotsUsed: [Int] = [],
        picture: Data? = nil,
        campaignLibraries: [String: CampaignLibrary] = [:]
    ) {
        self.id = id
        self.name = name
        self.race = race
        self.characterClass = characterClass
        self.level = level
        self.raceID = raceID
        self.subraceID = subraceID
        self.classID = classID
        self.baseAbilityScores = baseAbilityScores
        self.racialBonusChoices = racialBonusChoices
        self.improvementPoints = improvementPoints
        self.skillProficiencies = skillProficiencies
        self.experiencePoints = experiencePoints ?? Experience.minimumXP(forLevel: level)
        self.spellIDs = spellIDs
        self.hitPointMethod = hitPointMethod
        self.hitPointRolls = hitPointRolls
        self.background = background
        self.alignment = alignment
        self.languages = languages
        self.feats = feats
        self.armorProficiencies = armorProficiencies
        self.weaponProficiencies = weaponProficiencies
        self.toolProficiencies = toolProficiencies
        self.resources = resources
        self.lore = lore
        self.importedSheet = importedSheet
        self.spellSlotsUsed = Array((spellSlotsUsed.map { max(0, $0) } + Array(repeating: 0, count: 9)).prefix(9))
        self.picture = picture
        self.campaignLibraries = campaignLibraries
    }

    enum CodingKeys: String, CodingKey {
        case id, name, race, characterClass, level
        case raceID, subraceID, classID, baseAbilityScores, racialBonusChoices
        case improvementPoints, skillProficiencies, experiencePoints, spellIDs
        case hitPointMethod, hitPointRolls, importedSheet
        case background, alignment, languages, feats, armorProficiencies, weaponProficiencies, toolProficiencies
        case resources, lore, spellSlotsUsed, picture, campaignLibraries, hitDiceUsed, appliedCampaignEventIDs
    }

    /// Reads saved characters. Anything missing gets a default, so characters saved by
    /// older versions of the app still load after new fields are added.
    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let level = try container.decodeIfPresent(Int.self, forKey: .level) ?? 1
        // A sheet that can't be read (saved by a newer version) never stops the character loading.
        var importedSheet = (try? container.decodeIfPresent(ImportedSheet.self, forKey: .importedSheet)) ?? nil
        // Sheets imported before coin lines were recognised get their "44 gp" lines moved into their coins.
        importedSheet?.moveCoinLinesToCoins()
        self.init(
            id: try container.decode(UUID.self, forKey: .id),
            name: try container.decodeIfPresent(String.self, forKey: .name) ?? "",
            race: try container.decodeIfPresent(String.self, forKey: .race) ?? "",
            characterClass: try container.decodeIfPresent(String.self, forKey: .characterClass) ?? "",
            level: min(max(level, PlayerCharacter.levelRange.lowerBound), PlayerCharacter.levelRange.upperBound),
            raceID: try container.decodeIfPresent(String.self, forKey: .raceID),
            subraceID: try container.decodeIfPresent(String.self, forKey: .subraceID),
            classID: try container.decodeIfPresent(String.self, forKey: .classID),
            baseAbilityScores: try container.decodeIfPresent(AbilityScores.self, forKey: .baseAbilityScores) ?? AbilityScores(),
            racialBonusChoices: try container.decodeIfPresent([Ability].self, forKey: .racialBonusChoices) ?? [],
            improvementPoints: try container.decodeIfPresent([Ability].self, forKey: .improvementPoints) ?? [],
            skillProficiencies: try container.decodeIfPresent(Set<Skill>.self, forKey: .skillProficiencies) ?? [],
            experiencePoints: try container.decodeIfPresent(Int.self, forKey: .experiencePoints),
            spellIDs: try container.decodeIfPresent(Set<String>.self, forKey: .spellIDs) ?? [],
            hitPointMethod: try container.decodeIfPresent(HitPointMethod.self, forKey: .hitPointMethod) ?? .fixed,
            hitPointRolls: try container.decodeIfPresent([Int].self, forKey: .hitPointRolls) ?? [],
            background: try container.decodeIfPresent(String.self, forKey: .background) ?? "",
            alignment: try container.decodeIfPresent(String.self, forKey: .alignment) ?? "",
            languages: try container.decodeIfPresent([String].self, forKey: .languages) ?? [],
            feats: try container.decodeIfPresent([String].self, forKey: .feats) ?? [],
            armorProficiencies: try container.decodeIfPresent([String].self, forKey: .armorProficiencies) ?? [],
            weaponProficiencies: try container.decodeIfPresent([String].self, forKey: .weaponProficiencies) ?? [],
            toolProficiencies: try container.decodeIfPresent([String].self, forKey: .toolProficiencies) ?? [],
            resources: try container.decodeIfPresent([CharacterResource].self, forKey: .resources) ?? [],
            lore: (try? container.decodeIfPresent(CharacterLore.self, forKey: .lore)) ?? CharacterLore(),
            importedSheet: importedSheet,
            spellSlotsUsed: (try? container.decodeIfPresent([Int].self, forKey: .spellSlotsUsed)) ?? [],
            picture: (try? container.decodeIfPresent(Data.self, forKey: .picture)) ?? nil,
            campaignLibraries: (try? container.decodeIfPresent([String: CampaignLibrary].self, forKey: .campaignLibraries)) ?? [:]
        )
        hitDiceUsed = max(0, (try? container.decodeIfPresent(Int.self, forKey: .hitDiceUsed)) ?? 0)
        appliedCampaignEventIDs = (try? container.decodeIfPresent(Set<UUID>.self, forKey: .appliedCampaignEventIDs)) ?? []
    }

    /// Hit dice left to spend on a short rest: one per level.
    public var hitDiceRemaining: Int { max(0, level - hitDiceUsed) }

    /// Spends hit dice on a short rest. Throws, spending nothing, when there aren't that many left.
    public mutating func spendHitDice(_ count: Int) throws {
        guard count > 0, count <= hitDiceRemaining else { throw CharacterError.noHitDiceLeft }
        hitDiceUsed += count
    }

    public var isImported: Bool { importedSheet != nil }

    /// e.g. "Level 3 Elf Wizard"
    public var summary: String {
        let parts = [race, characterClass].filter { !$0.isEmpty }
        return (["Level \(level)"] + parts).joined(separator: " ")
    }

    /// Adds XP and raises the level to match. Returns the levels gained, or nil if none.
    @discardableResult
    public mutating func addExperience(_ amount: Int) throws -> ClosedRange<Int>? {
        guard amount > 0 else { throw CharacterError.invalidExperience }
        experiencePoints += amount
        let newLevel = max(level, Experience.level(forXP: experiencePoints))
        guard newLevel > level else { return nil }
        let gained = (level + 1)...newLevel
        level = newLevel
        return gained
    }

    /// With rolled hit points, rolls the hit die for any level that doesn't have a roll yet.
    /// Returns the new rolls, oldest level first.
    @discardableResult
    public mutating func rollMissingHitPoints(hitDie: Int, roller: DiceRoller = .random) -> [Int] {
        guard hitPointMethod == .rolled else { return [] }
        var added: [Int] = []
        while hitPointRolls.count < level - 1 {
            let roll = roller.roll(hitDie, purpose: "Level \(hitPointRolls.count + 2) hit points")
            hitPointRolls.append(roll)
            added.append(roll)
        }
        return added
    }

    /// Spends one Ability Score Improvement point. Abilities can't go above 20.
    public mutating func spendImprovementPoint(on ability: Ability, catalog: RulesCatalog = .srd) throws {
        let sheet = CharacterSheet(character: self, catalog: catalog)
        guard sheet.unspentImprovementPoints > 0 else { throw CharacterError.noImprovementPoints }
        guard sheet.abilityScores[ability] < AbilityScores.maximum else { throw CharacterError.abilityAtMaximum }
        improvementPoints.append(ability)
    }

    /// Learns the spell if unknown, forgets it if known.
    public mutating func toggleSpell(_ spellID: String) {
        if spellIDs.contains(spellID) {
            spellIDs.remove(spellID)
        } else {
            spellIDs.insert(spellID)
        }
    }
}

public enum CharacterError: Error, Equatable, Sendable {
    case emptyName
    case levelOutOfRange
    case missingRace
    case missingClass
    case invalidSubrace
    case invalidAbilityScore
    case invalidRacialBonus
    case tooManySkills
    case invalidSkill
    case invalidExperience
    case noImprovementPoints
    case abilityAtMaximum
    case characterNotFound
    case invalidHitPointRolls
    case noHitDiceLeft
}

/// The user's list of characters plus the rules for adding and removing them.
public struct CharacterRoster: Equatable, Sendable {
    public private(set) var characters: [PlayerCharacter]

    public init(characters: [PlayerCharacter] = []) {
        self.characters = characters
    }

    @discardableResult
    public mutating func add(name: String, race: String, characterClass: String, level: Int) throws -> PlayerCharacter {
        let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedName.isEmpty else { throw CharacterError.emptyName }
        guard PlayerCharacter.levelRange.contains(level) else { throw CharacterError.levelOutOfRange }
        let character = PlayerCharacter(
            name: trimmedName,
            race: race.trimmingCharacters(in: .whitespacesAndNewlines),
            characterClass: characterClass.trimmingCharacters(in: .whitespacesAndNewlines),
            level: level
        )
        characters.append(character)
        return character
    }

    /// Builds a character from the creation form and adds it.
    @discardableResult
    public mutating func add(_ draft: CharacterDraft, catalog: RulesCatalog = .srd) throws -> PlayerCharacter {
        let character = try draft.build(catalog: catalog)
        characters.append(character)
        return character
    }

    /// Adds a character read from another app's sheet (D&D Beyond), after the player has checked it.
    @discardableResult
    public mutating func add(imported: SheetImport, catalog: RulesCatalog = .srd) throws -> PlayerCharacter {
        var character = imported.makeCharacter(catalog: catalog)
        character.name = character.name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !character.name.isEmpty else { throw CharacterError.emptyName }
        characters.append(character)
        return character
    }

    public func character(id: PlayerCharacter.ID) -> PlayerCharacter? {
        characters.first { $0.id == id }
    }

    /// Runs a change on one character and stores the result.
    @discardableResult
    public mutating func update<T>(
        id: PlayerCharacter.ID,
        _ change: (inout PlayerCharacter) throws -> T
    ) throws -> T {
        guard let index = characters.firstIndex(where: { $0.id == id }) else { throw CharacterError.characterNotFound }
        var copy = characters[index]
        let result = try change(&copy)
        characters[index] = copy
        return result
    }

    public mutating func remove(id: PlayerCharacter.ID) {
        characters.removeAll { $0.id == id }
    }

    public mutating func remove(atOffsets offsets: IndexSet) {
        for index in offsets.sorted(by: >) where characters.indices.contains(index) {
            characters.remove(at: index)
        }
    }
}
