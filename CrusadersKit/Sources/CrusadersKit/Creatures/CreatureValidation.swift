import Foundation

public enum CreatureValidationError: Error, Equatable {
    case emptyName
    case armorClassOutOfRange
    case hitPointsOutOfRange
    case abilityOutOfRange(Ability)
    case invalidChallengeRating
    case emptySpeed
    case unnamedFeature
    case pictureTooLarge
    case categoryTooLong
    case initiativeOutOfRange
    case invalidMountProgression
    /// Uses per long rest must be 1 to 20.
    case usesOutOfRange(feature: String)
    /// A venom or bleed effect with no damage (and, for venom, no Poisoned).
    case emptyHitEffect(action: String)
    /// An action's damage isn't dice such as "1d6 + 2".
    case unreadableDamage(action: String)
    /// An attack's to-hit bonus or a save's DC is out of range.
    case actionNumbersOutOfRange(action: String)
    /// A multiattack uses no actions, or one the creature doesn't have.
    case emptyMultiattack(action: String)
    case unknownMultiattackAction(action: String, uses: String)
}

extension CreatureValidationError: LocalizedError {
    public var errorDescription: String? {
        switch self {
        case .emptyName: return "Give the creature a name."
        case .armorClassOutOfRange: return "Armour Class must be between 1 and 30."
        case .hitPointsOutOfRange: return "Hit points must be between 1 and 1,000."
        case .abilityOutOfRange(let ability): return "\(ability.name) must be between 1 and 30."
        case .invalidChallengeRating: return "Pick a challenge rating from 0 to 30."
        case .emptySpeed: return "Give the creature a speed, such as 30 ft."
        case .unnamedFeature: return "Every trait and action needs a name."
        case .pictureTooLarge: return PictureLimits.tooLargeMessage
        case .categoryTooLong: return CreatureCategoryError.tooLong.errorDescription ?? ""
        case .initiativeOutOfRange: return "The initiative modifier must be between −10 and +20."
        case .invalidMountProgression: return "Each mount level needs more XP than the one before it."
        case .usesOutOfRange(let feature): return "\(feature): limited uses must be between 1 and 20."
        case .emptyHitEffect(let action): return "\(action): give its venom or bleed some damage, or turn the effect off."
        case .unreadableDamage(let action): return "\(action): write the damage as dice, such as 1d6 + 2."
        case .actionNumbersOutOfRange(let action):
            return "\(action): the to-hit bonus must be between −5 and +30, and a save DC between 1 and 30."
        case .emptyMultiattack(let action): return "\(action): pick at least one attack for it to use."
        case .unknownMultiattackAction(let action, let uses):
            return "\(action) uses \(uses), but the creature has no attack called that."
        }
    }
}

public enum CreatureValidator {
    /// Tidies a creature (trims text, drops empty optional text and blank features) and checks it makes sense.
    public static func validated(_ creature: Creature) throws -> Creature {
        var c = creature
        c.name = trim(c.name)
        c.alignment = trim(c.alignment)
        c.hitDice = trim(c.hitDice)
        c.speed = trim(c.speed)
        c.senses = trim(c.senses)
        c.languages = trim(c.languages)
        if c.alignment.isEmpty { c.alignment = "unaligned" }
        if c.languages.isEmpty { c.languages = "—" }
        c.subtype = optional(c.subtype)
        c.armorNote = optional(c.armorNote)
        c.savingThrows = optional(c.savingThrows)
        c.skills = optional(c.skills)
        c.damageVulnerabilities = optional(c.damageVulnerabilities)
        c.damageResistances = optional(c.damageResistances)
        c.damageImmunities = optional(c.damageImmunities)
        c.conditionImmunities = optional(c.conditionImmunities)
        c.description = optional(c.description)
        let category = CreatureCategories.tidy(c.category ?? "")
        c.category = c.isCustom && !category.isEmpty ? category : nil

        guard !c.name.isEmpty else { throw CreatureValidationError.emptyName }
        if let category = c.category, category.count > CreatureCategories.maxLength {
            throw CreatureValidationError.categoryTooLong
        }
        guard PictureLimits.accepts(c.picture) else { throw CreatureValidationError.pictureTooLarge }
        guard (1...30).contains(c.armorClass) else { throw CreatureValidationError.armorClassOutOfRange }
        guard (1...1000).contains(c.hitPoints) else { throw CreatureValidationError.hitPointsOutOfRange }
        for ability in Ability.allCases where !(1...30).contains(c.abilities[ability]) {
            throw CreatureValidationError.abilityOutOfRange(ability)
        }
        guard ChallengeRating.isValid(c.challengeRating) else { throw CreatureValidationError.invalidChallengeRating }
        guard !c.speed.isEmpty else { throw CreatureValidationError.emptySpeed }
        if let modifier = c.initiativeModifier, !(-10...20).contains(modifier) {
            throw CreatureValidationError.initiativeOutOfRange
        }

        if let mount = c.mount, !mount.isValid { throw CreatureValidationError.invalidMountProgression }
        // Mounts have their own section, not a category.
        if c.mount != nil { c.category = nil }
        // NPCs have their own section too. Only the creator's creatures can be NPCs, and never mounts.
        if !c.isCustom || c.mount != nil { c.npc = nil }
        if c.isNPC { c.category = nil }

        c.traits = try features(c.traits)
        c.actions = try features(c.actions)
        c = c.withComputedAttackBonuses()
        // An attack's text is its line with its effect underneath, so older app versions show both too.
        c.actions = c.actions.map { feature in
            guard feature.roll?.kind == .attack else { return feature }
            var synced = feature
            synced.description = feature.displayText
            return synced
        }
        // Saves worked out from the proficiency boxes are written out as text for older app versions.
        if c.saveProficiencies != nil { c.savingThrows = c.savingThrowsText }
        try checkActions(c)
        c.bonusActionList = try features(c.bonusActionList)
        c.reactions = try features(c.reactions)
        c.legendaryActions = try features(c.legendaryActions)
        return c
    }

    /// Drops rows left completely blank; a row with a description but no name is an error.
    private static func features(_ list: [CreatureFeature]) throws -> [CreatureFeature] {
        try list.compactMap { feature in
            let name = trim(feature.name)
            let description = trim(feature.description)
            if name.isEmpty && description.isEmpty { return nil }
            guard !name.isEmpty else { throw CreatureValidationError.unnamedFeature }
            var roll = feature.roll
            if var tidy = roll {
                tidy.distance = trim(tidy.distance)
                tidy.minimumDistance = trim(tidy.minimumDistance)
                tidy.onHit = trim(tidy.onHit)
                tidy.target = trim(tidy.target)
                tidy.damage = trim(tidy.damage)
                tidy.damageType = trim(tidy.damageType).lowercased()
                tidy.extraDamage = trim(tidy.extraDamage)
                tidy.extraDamageType = trim(tidy.extraDamageType).lowercased()
                tidy.steps = tidy.steps.filter { $0.count > 0 }
                if var effect = tidy.hitEffect {
                    effect.damage = trim(effect.damage)
                    effect.damageType = trim(effect.damageType).lowercased()
                    // Only attacks take hold on a hit.
                    tidy.hitEffect = tidy.kind == .attack ? effect : nil
                }
                roll = tidy
            }
            // 0 or less means no limit; rests giving back more than the limit give back the limit.
            let uses = feature.usesPerRest.flatMap { $0 > 0 ? $0 : nil }
            if let uses, !CreatureFeature.usesRange.contains(uses) { throw CreatureValidationError.usesOutOfRange(feature: name) }
            return CreatureFeature(name: name, description: description, roll: roll).withUses(uses, shortRestRegain: feature.shortRestRegain, longRestRegain: feature.longRestRegain)
        }
    }

    /// Action buttons need readable damage, sensible numbers, and multiattacks that use the creature's own attacks.
    private static func checkActions(_ creature: Creature) throws {
        let attackNames = creature.attackOptions.map { $0.name.lowercased() }
        for action in creature.actions {
            guard let roll = action.roll else { continue }
            switch roll.kind {
            case .attack, .savingThrow:
                guard roll.damageIsReadable else { throw CreatureValidationError.unreadableDamage(action: action.name) }
                guard (-5...30).contains(roll.attackBonus), (1...30).contains(roll.saveDC) else {
                    throw CreatureValidationError.actionNumbersOutOfRange(action: action.name)
                }
                if let effect = roll.hitEffect {
                    guard effect.damageIsReadable else { throw CreatureValidationError.unreadableDamage(action: action.name) }
                    guard effect.isUsable else { throw CreatureValidationError.emptyHitEffect(action: action.name) }
                    let dcIsValid = effect.saveDC.map { HitEffect.saveDCRange.contains($0) } ?? true
                    let poisonedIsValid = effect.kind == .bleed || effect.poisonedRounds == 0
                        || HitEffect.roundsRange.contains(effect.poisonedRounds)
                    let turnsAreValid = effect.turns.map { HitEffect.roundsRange.contains($0) } ?? true
                    guard dcIsValid, poisonedIsValid, turnsAreValid else {
                        throw CreatureValidationError.actionNumbersOutOfRange(action: action.name)
                    }
                }
            case .multiattack:
                guard !roll.steps.isEmpty else { throw CreatureValidationError.emptyMultiattack(action: action.name) }
                for step in roll.steps where !attackNames.contains(step.actionName.lowercased()) {
                    throw CreatureValidationError.unknownMultiattackAction(action: action.name, uses: step.actionName)
                }
            case .other:
                break
            }
        }
    }

    private static func trim(_ text: String) -> String {
        text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func optional(_ text: String?) -> String? {
        guard let text else { return nil }
        let trimmed = trim(text)
        return trimmed.isEmpty ? nil : trimmed
    }
}
