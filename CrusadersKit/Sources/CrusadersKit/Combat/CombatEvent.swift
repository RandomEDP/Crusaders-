import Foundation

/// Changes an active effect makes to the character sheet while it lasts.
public struct EffectModifiers: Codable, Hashable, Sendable {
    /// Added to Armor Class (Haste: +2).
    public var armorClassBonus: Int
    /// Walking speed is multiplied by this (Haste: 2).
    public var speedMultiplier: Int
    /// Strength becomes this, unless it's already higher (Potion of Giant Strength).
    public var strengthScore: Int?
    /// Dice added to attack rolls and saving throws, e.g. "1d4" (Bless from Heroism).
    public var attackAndSaveDice: String?
    /// Dice added to (or, starting with "-", taken from) weapon damage, e.g. "1d4" (Enlarge) or "-1d4" (Reduce).
    public var weaponDamageDice: String?
    /// Gains a flying speed equal to walking speed.
    public var flies: Bool
    /// Gains a climbing speed equal to walking speed.
    public var climbs: Bool
    /// Anything else, shown on the sheet, e.g. "Advantage on Dexterity saving throws".
    public var notes: [String]

    public init(armorClassBonus: Int = 0, speedMultiplier: Int = 1, strengthScore: Int? = nil,
                attackAndSaveDice: String? = nil, weaponDamageDice: String? = nil,
                flies: Bool = false, climbs: Bool = false, notes: [String] = []) {
        self.armorClassBonus = armorClassBonus
        self.speedMultiplier = speedMultiplier
        self.strengthScore = strengthScore
        self.attackAndSaveDice = attackAndSaveDice
        self.weaponDamageDice = weaponDamageDice
        self.flies = flies
        self.climbs = climbs
        self.notes = notes
    }
}

/// A boost or condition that lasts a number of combat rounds (1 round = 6 seconds, 1 minute = 10 rounds).
public struct ActiveEffect: Identifiable, Codable, Hashable, Sendable {
    public let id: UUID
    /// e.g. "Potion of Speed"
    public var name: String
    /// The round it started in.
    public var startRound: Int
    public var durationRounds: Int
    public var modifiers: EffectModifiers

    public init(id: UUID = UUID(), name: String, startRound: Int, durationRounds: Int, modifiers: EffectModifiers) {
        self.id = id
        self.name = name
        self.startRound = startRound
        self.durationRounds = durationRounds
        self.modifiers = modifiers
    }

    /// Everything it does, for the sheet, e.g. ["Strength 21"], ["+2 AC", "Speed doubled", …].
    public var summary: [String] {
        var lines: [String] = []
        let m = modifiers
        if let strength = m.strengthScore { lines.append("Strength \(strength)") }
        if m.armorClassBonus != 0 { lines.append("\(m.armorClassBonus > 0 ? "+" : "")\(m.armorClassBonus) AC") }
        if m.speedMultiplier > 1 { lines.append(m.speedMultiplier == 2 ? "Speed doubled" : "Speed ×\(m.speedMultiplier)") }
        if m.flies { lines.append("Flying speed equal to walking speed") }
        if m.climbs { lines.append("Climbing speed equal to walking speed") }
        if let dice = m.weaponDamageDice {
            lines.append(dice.hasPrefix("-") ? "−\(dice.dropFirst()) weapon damage" : "+\(dice) weapon damage")
        }
        return lines + m.notes
    }

    /// Rounds left once the campaign is at `round`. 0 or less means it has worn off.
    public func roundsLeft(atRound round: Int) -> Int {
        startRound + durationRounds - round
    }

    /// e.g. "8 rounds left", "59 min left", "2 h left"
    public static func timeLeftText(_ rounds: Int) -> String {
        if rounds >= 600 {
            let hours = Double(rounds) / 600
            return "\(hours.formatted(.number.precision(.fractionLength(0...1)))) h left"
        }
        if rounds >= 20 { return "\(rounds / 10) min left" }
        return rounds == 1 ? "1 round left" : "\(rounds) rounds left"
    }
}

/// Something that happened to a character in play: damage, healing, temporary hit points, an effect starting
/// or ending, the DM moving the campaign on a number of rounds, or the player's phone reporting the character's
/// max hit points and AC so the DM can see them. Each is its own record, written by whoever did it.
public struct CombatEvent: Identifiable, Codable, Hashable, Sendable {
    public enum Kind: Codable, Hashable, Sendable {
        case damage(amount: Int, type: DamageType)
        case healing(amount: Int)
        /// Temporary hit points don't stack: the higher of the old and new amount is kept.
        case temporaryHitPoints(amount: Int)
        case effectStarted(ActiveEffect)
        case effectEnded(effectID: UUID)
        /// The DM moves the whole campaign on (playerID is empty).
        case roundsAdvanced(count: Int)
        /// Restores all hit points and ends every effect (playerID's character).
        case longRest
        /// From the player's phone, so the DM sees max HP and AC.
        case statusReport(maxHitPoints: Int, armorClass: Int)

        // Battles (see Battles/). All of these are the DM's, except a player rolling their own initiative.
        // Older app versions can't read them and skip them.

        /// A new version of one of the DM's battle folders (playerID is empty).
        case battleFolderSaved(BattleFolder)
        case battleFolderDeleted(folderID: UUID)
        /// The DM started an encounter; the creatures' initiative is in it (playerID is empty).
        case fightStarted(FightStart)
        /// playerID's initiative in the fight: rolled by the player, or typed in by the DM.
        case initiativeRolled(fightID: UUID, total: Int, natural: Int?)
        /// The DM moved the fight on to someone's turn (playerID is empty).
        case turnPassed(fightID: UUID, combatantID: String, round: Int)
        /// Damage (negative) or healing (positive) for one of the fight's creatures (playerID is empty).
        case creatureHitPoints(fightID: UUID, creatureID: UUID, change: Int)
        case fightEnded(fightID: UUID)

        /// The DM started session `number` of the campaign (playerID is empty). Shown as a line in the chat,
        /// and it gives everyone a fresh notes allowance. Older app versions can't read it and skip it.
        case sessionStarted(number: Int)

        /// The DM gives playerID's character experience, e.g. their share of a fight's XP. The player's phone
        /// adds it to the character once (see `PlayerCharacter.appliedCampaignEventIDs`).
        case experienceAwarded(amount: Int, fightID: UUID?)

        // Conditions (see Battles/Conditions.swift). All the DM's (playerID is empty). Older app versions skip them.

        /// The DM gave one of the fight's creatures a condition, e.g. Poisoned for 3 rounds.
        case creatureConditionAdded(fightID: UUID, creatureID: UUID, condition: AppliedCondition)
        /// The DM took a condition off a creature before it ran out.
        case creatureConditionRemoved(fightID: UUID, creatureID: UUID, appliedID: UUID)
        /// A new version of a condition the DM made for the campaign, e.g. "Webbed".
        case customConditionSaved(BattleCondition)
        case customConditionDeleted(conditionID: String)

        // Mounts (see Mounts/). Older app versions skip them.

        /// A new version of a mount the DM gave the party or one character: new, renamed or given to someone else
        /// (playerID is empty).
        case mountSaved(Mount)
        /// The DM took a mount away: it was sold, ran off or died (playerID is empty).
        case mountReleased(mountID: UUID)
        /// Damage (negative) or healing (positive) for a mount, in or out of a fight (playerID is empty).
        case mountHitPoints(mountID: UUID, change: Int)
        /// playerID's character got into the saddle, controlling the mount or letting it act on its own.
        case mounted(mountID: UUID, control: MountControl)
        /// playerID's character got off the mount.
        case dismounted(mountID: UUID)
        /// Items put into or taken out of a mount's saddlebags, by the DM or a player who can use the mount.
        case saddlebagChanged(SaddlebagChange)
        /// An independent mount's initiative in a fight, rolled by the app or typed in by the DM (playerID is empty).
        case mountInitiativeRolled(fightID: UUID, mountID: UUID, total: Int, natural: Int?)
        /// The DM gave a mount experience (playerID is empty).
        case mountExperience(mountID: UUID, amount: Int)
        /// `count` uses of a mount's limited trait or action, e.g. its Charge (3/Long Rest), were spent: by the DM
        /// (playerID empty) or by the player the DM handed it to. A negative count is the DM giving uses back.
        case mountFeatureUsed(mountID: UUID, featureName: String, count: Int)

        // Effects that take hold on a hit (see Battles/HitEffects.swift). All the DM's (playerID is empty).
        // Older app versions skip them.

        /// A new version of damage someone in the fight takes at the start of each of their turns, e.g. bleeding.
        /// `targetID` is a player's id or a creature's or mount's id as text.
        case ongoingDamageSaved(fightID: UUID, targetID: String, damage: OngoingDamage)
        /// It stopped: it ran out, or the DM took it off.
        case ongoingDamageEnded(fightID: UUID, targetID: String, damageID: UUID)

        // NPC allies (see Battles/Fight.swift). Older app versions skip it.

        /// The DM handed control of an ally in the fight to playerID, or took it back (playerID is empty).
        case allyControlGiven(fightID: UUID, creatureID: UUID)

        // Creatures changed for one fight (see Battles/BattleFolders.swift). The DM's (playerID is empty).
        // Older app versions skip it.

        /// The DM changed a creature in the fight going on, e.g. more hit points for an ambush: its new name, AC,
        /// max hit points and to-hit and damage changes. Only this fight; the Library and the battle folder keep theirs.
        case creatureModified(fightID: UUID, creature: BattleCreature)

        // Limited uses of creatures and NPCs (see Creatures/LimitedUses.swift). Older app versions skip them.

        /// `count` uses of a creature's or NPC's limited feature, e.g. its Shield Bash (1/Short Rest), were spent:
        /// by the DM (playerID empty) or by the player the DM handed the ally to. A negative count is the DM giving
        /// uses back. `holderID` is `BattleCreature.usesHolderID(isNPC:)`.
        case creatureFeatureUsed(holderID: String, featureName: String, count: Int)
        /// A short or long rest for the creatures, NPCs and party mounts: the DM's (playerID empty) for all of them
        /// or one `holderID`, or a player's for the mounts and allies the DM handed them (all of them, or one).
        case creaturesRested(rest: UsesReset, holderID: String?)

        // Players' limited uses in a campaign (see Characters/UseGiveBack.swift). Older app versions skip them.

        /// From the player's phone: what their character has left, so the DM can give one back.
        case usesReported(PlayerUsesReport)
        /// The DM gave playerID's character back one use of an ability or a spell slot. Their phone applies it once.
        case useGivenBack(UseGiveBack)
    }

    public let id: UUID
    /// The player whose character it happened to. Empty for `roundsAdvanced`.
    public var playerID: String
    public var kind: Kind
    public var authorID: String
    public var date: Date
    /// Shown in the log, e.g. "Potion of Healing: regained 7 HP (2d4 + 2)".
    public var note: String?

    public init(id: UUID = UUID(), playerID: String, kind: Kind, authorID: String, date: Date = Date(), note: String? = nil) {
        self.id = id
        self.playerID = playerID
        self.kind = kind
        self.authorID = authorID
        self.date = date
        self.note = note
    }
}

/// A character's hit points right now.
public struct HealthState: Hashable, Sendable {
    public var current: Int
    public var maximum: Int
    public var temporary: Int

    public init(current: Int, maximum: Int, temporary: Int = 0) {
        self.current = current
        self.maximum = maximum
        self.temporary = temporary
    }

    public var isDown: Bool { current <= 0 }

    /// e.g. "15 / 22 HP + 5 temp"
    public var text: String {
        temporary > 0 ? "\(current) / \(maximum) HP + \(temporary) temp" : "\(current) / \(maximum) HP"
    }
}

/// One character's combat situation in a campaign: the round, their events, and what's active.
public struct CombatState: Hashable, Sendable {
    /// The campaign's current round (starts at 0).
    public var round: Int
    /// This character's allowed events, oldest first.
    public var events: [CombatEvent]

    public init(round: Int = 0, events: [CombatEvent] = []) {
        self.round = round
        self.events = events
    }

    public static let none = CombatState()

    /// Effects that have started, not ended, and not worn off.
    public var activeEffects: [ActiveEffect] {
        var effects: [ActiveEffect] = []
        for event in events {
            switch event.kind {
            case .effectStarted(let effect): effects.append(effect)
            case .effectEnded(let id): effects.removeAll { $0.id == id }
            case .longRest: effects.removeAll()
            default: break
            }
        }
        return effects.filter { $0.roundsLeft(atRound: round) > 0 }
    }

    /// Hit points after every event, starting from full. Damage takes temporary hit points first;
    /// healing never goes above the maximum and never below 0 to start with.
    public func health(maxHitPoints: Int) -> HealthState {
        var state = HealthState(current: maxHitPoints, maximum: maxHitPoints)
        for event in events {
            switch event.kind {
            case .damage(let amount, _):
                let absorbed = min(state.temporary, max(0, amount))
                state.temporary -= absorbed
                state.current = max(0, state.current - (max(0, amount) - absorbed))
            case .healing(let amount):
                state.current = min(maxHitPoints, state.current + max(0, amount))
            case .temporaryHitPoints(let amount):
                state.temporary = max(state.temporary, amount)
            case .longRest:
                state.current = maxHitPoints
                state.temporary = 0
            default:
                break
            }
        }
        return state
    }

    /// The latest max HP and AC the player's phone reported, for the DM's screen.
    public var lastReport: (maxHitPoints: Int, armorClass: Int)? {
        for event in events.reversed() {
            if case let .statusReport(maxHitPoints, armorClass) = event.kind { return (maxHitPoints, armorClass) }
        }
        return nil
    }

    /// Damage and healing totals, for when no max HP has been reported yet.
    public var netDamage: Int {
        health(maxHitPoints: 10_000).maximum - health(maxHitPoints: 10_000).current
    }
}

public enum CombatError: Error, Equatable, Sendable {
    case invalidAmount
    /// Only the DM moves rounds on, deals damage to others, or gives healing and temporary hit points.
    case onlyDungeonMaster
    case notYourCharacter
    /// That item has no effect the app knows how to apply.
    case cantUseItem
}
