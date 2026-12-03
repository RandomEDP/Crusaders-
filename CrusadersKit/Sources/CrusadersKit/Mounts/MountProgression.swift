import Foundation

/// How a mount levels up: the highest level it can reach, and the XP it needs for each level after 1.
/// Set on the mount's creature in Library > Custom creatures; levelling up doesn't change its stats (yet).
public struct MountProgression: Codable, Hashable, Sendable {
    /// Levels a mount can have.
    public static let levelRange = 1...20

    /// 1 to 20. Some mounts stop low, some go high.
    public var maxLevel: Int
    /// The XP needed to reach level 2, 3 … `maxLevel`, lowest first (one fewer than `maxLevel`).
    public var milestones: [Int]

    public init(maxLevel: Int, milestones: [Int]) {
        self.maxLevel = maxLevel
        self.milestones = milestones
    }

    /// Milestones from the character XP table (300, 900, 2,700 …) up to `maxLevel`.
    public static func standard(maxLevel: Int) -> MountProgression {
        let level = min(max(maxLevel, levelRange.lowerBound), levelRange.upperBound)
        return MountProgression(maxLevel: level, milestones: Array(Experience.thresholds[1..<level]))
    }

    /// What a mount made from a creature without its own progression uses.
    public static let `default` = standard(maxLevel: 5)

    /// Changes the max level, keeping the milestones already set and filling new ones from the character table
    /// (or above the last one, if that's already higher).
    public func withMaxLevel(_ level: Int) -> MountProgression {
        let level = min(max(level, Self.levelRange.lowerBound), Self.levelRange.upperBound)
        var milestones = Array(self.milestones.prefix(level - 1))
        while milestones.count < level - 1 {
            let standard = Experience.thresholds[milestones.count + 1]
            milestones.append(max(standard, (milestones.last ?? 0) + 1))
        }
        return MountProgression(maxLevel: level, milestones: milestones)
    }

    /// Whether it makes sense: a level from 1 to 20, one milestone per level after 1, each above the last.
    public var isValid: Bool {
        guard Self.levelRange.contains(maxLevel), milestones.count == maxLevel - 1 else { return false }
        var previous = 0
        for milestone in milestones {
            guard milestone > previous else { return false }
            previous = milestone
        }
        return true
    }

    /// The XP needed to reach `level` (0 for level 1).
    public func experience(forLevel level: Int) -> Int {
        guard level > 1 else { return 0 }
        return milestones[min(level, maxLevel) - 2]
    }

    /// The level a mount with this much XP has reached, never above the max.
    public func level(forExperience experience: Int) -> Int {
        1 + milestones.filter { experience >= $0 }.count
    }

    /// Where a mount is on its gauge: its level, the XP it has toward the next one and the XP that level needs.
    /// `fraction` is how full the gauge is (1 at the max level).
    public func progress(experience xp: Int) -> MountLevelProgress {
        let reached = self.level(forExperience: xp)
        let next = reached < maxLevel ? self.experience(forLevel: reached + 1) : nil
        return MountLevelProgress(level: reached, experience: xp, currentLevelXP: self.experience(forLevel: reached),
                                  nextLevelXP: next)
    }
}

/// A mount's XP gauge.
public struct MountLevelProgress: Hashable, Sendable {
    public var level: Int
    public var experience: Int
    /// The XP its current level started at.
    public var currentLevelXP: Int
    /// The XP the next level needs. Nil at the max level.
    public var nextLevelXP: Int?

    public var isAtMaxLevel: Bool { nextLevelXP == nil }

    /// How full the gauge is, 0 to 1.
    public var fraction: Double {
        guard let next = nextLevelXP else { return 1 }
        let span = max(1, next - currentLevelXP)
        return min(1, max(0, Double(experience - currentLevelXP) / Double(span)))
    }

    /// e.g. "450 / 900 XP to level 3", or "1,200 XP · max level".
    public var text: String {
        guard let next = nextLevelXP else { return "\(experience.formatted()) XP · max level" }
        return "\(experience.formatted()) / \(next.formatted()) XP to level \(level + 1)"
    }
}

extension Creature {
    /// A blank mount for the creator to fill in: a Large beast with hooves, levelling up to 5 on the character table.
    public static func newMount(id: String = Creature.customPrefix + UUID().uuidString.lowercased(),
                                category: String? = nil) -> Creature {
        var creature = Creature(id: id, name: "", size: .large, type: .beast, alignment: "unaligned", hitPoints: 13,
                                hitDice: "", speed: "60 ft.",
                                abilities: AbilityScores(str: 16, dex: 10, con: 12, int: 2, wis: 11, cha: 7),
                                actions: [CreatureFeature(name: "Hooves", description: "").withRoll(
                                    CreatureActionRoll(kind: .attack, attackBonus: 5, attackAbility: .str, damage: "2d4 + 3",
                                                       damageType: "bludgeoning"))])
        creature.category = category
        creature.mount = .default
        return creature
    }
}
